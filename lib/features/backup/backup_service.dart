import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/schedule/schedule_edits.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/storage/settings_store.dart';
import '../../core/widgets/widget_options.dart';
import '../../theme/appearance.dart';
import '../../theme/background_settings.dart';
import '../../theme/palette.dart';
import '../schedule/cat_profile.dart';
import '../schedule/home_layout.dart';
import 'backup_data.dart';

const _palette = 'app_palette';
const _layout = 'home.modules.v1';
const _changed = BackupError('账号已变化，请重新操作');
typedef _Json = Map<String, dynamic>;

/// 恢复课程数据时，本机已有手动课程/修改等，需要用户明确确认后才能替换。
class BackupConflictException implements Exception {
  const BackupConflictException({
    required this.localAdded,
    required this.localChanged,
    required this.localHidden,
    required this.incomingAdded,
    required this.incomingChanged,
    required this.incomingHidden,
  });

  final int localAdded;
  final int localChanged;
  final int localHidden;
  final int incomingAdded;
  final int incomingChanged;
  final int incomingHidden;

  String get message =>
      '本机现有：$localAdded 门手动课程、$localChanged 项修改/调课、$localHidden 门隐藏课程；\n'
      '备份包含：$incomingAdded 门手动课程、$incomingChanged 项修改/调课、$incomingHidden 门隐藏课程。\n'
      '继续恢复将替换本机的手动课程与修改，不影响教务同步的原始课表。';
}

int _courseChanges(ScheduleEdits edits) =>
    edits.changedCount + edits.movedCount + edits.adjustments.length;

int _courseHidden(ScheduleEdits edits) =>
    edits.hidden.where((id) => !edits.added.containsKey(id)).length;

class BackupService {
  BackupService(this.store);
  final SettingsStore store;

  Future<T> _locked<T>(
    Future<T> Function(SharedPreferences, void Function()) action,
  ) async {
    final account = store.account;
    final revision = store.revision;
    try {
      return await withCacheLock(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        void check() {
          if (account.trim().isEmpty ||
              store.account != account ||
              store.revision != revision ||
              (prefs.getInt('settings.identity_revision') ?? 0) != revision) {
            throw _changed;
          }
        }

        check();
        return action(prefs, check);
      });
    } on BackupError {
      rethrow;
    } on BackupConflictException {
      rethrow;
    } catch (_) {
      throw const BackupError('无法读取本机设置，请检查所选项目后重试');
    }
  }

  Future<BackupData> capture(
    Set<BackupItem> selected, {
    required bool includeCredentials,
  }) async {
    final selection = selected.where((item) => item.supported).toSet();
    if (selection.isEmpty) {
      throw const BackupError('请至少选择一项设置');
    }
    return _locked((prefs, check) async {
      final items = <String, dynamic>{};
      for (final item in selection) {
        items[item.name] = switch (item) {
          BackupItem.appearance => _appearance(prefs),
          BackupItem.preferences =>
            _read(prefs, store.schedulePreferencesKey) ??
                const SchedulePreferences().toJson(),
          BackupItem.courses => _courses(prefs, store),
          BackupItem.widgets => _widgetSettings(await WidgetOptions.load(null)),
          BackupItem.cat => _catSettings(_profile(prefs)),
        };
      }
      await prefs.reload();
      check();
      return BackupData.decode(
        jsonEncode({
          // v2: 含「课程与活动数据」；旧版设置码保持 v1。
          'version': selection.contains(BackupItem.courses) ? 2 : 1,
          'items': items,
          if (includeCredentials)
            'credentials': {
              'account': store.account,
              'password': store.password,
            },
        }),
        encrypted: includeCredentials,
      );
    });
  }

  Future<void> apply(
    BackupData data,
    Set<BackupItem> selected, {
    bool replaceCourses = false,
  }) async {
    final selection = selected.where((item) => item.supported).toSet();
    if (data.account != null && data.account != store.account) {
      throw const BackupError('设置码中的教务账号与当前账号不符');
    }
    if (selection.isEmpty) return;
    if (!data.items.containsAll(selection)) {
      throw const BackupError('设置码未包含所选项目');
    }
    await _locked((prefs, check) async {
      final items = data.settings;
      final writes = <String, Object?>{};
      _Json? widgets;
      for (final item in selection) {
        final value = items[item.name] as _Json;
        switch (item) {
          case BackupItem.appearance:
            writes[_palette] = value['palette'] as String;
            writes[_layout] = List<String>.from(value['layout'] as List);
            final image = _read(prefs, appBackgroundKey)?['image'] as String?;
            writes[appBackgroundKey] = jsonEncode({
              ...value['background'] as _Json,
              if (image == null) 'enabled': false,
              'image': ?image,
            });
          case BackupItem.preferences:
            writes[store.schedulePreferencesKey] = jsonEncode(value);
          case BackupItem.courses:
            final semester = value['semester'] as String;
            final localSemester =
                store.schedule?.semester ??
                store.originalSchedule?.semester ??
                '';
            if (localSemester.isNotEmpty &&
                semester.isNotEmpty &&
                semester != localSemester) {
              throw BackupError(
                '设置码中的课程属于 $semester 学期，当前课表为 $localSemester 学期，未修改课程',
              );
            }
            final incoming = ScheduleEdits.fromJson(value['edits'] as _Json);
            var local = store.edits;
            final localRaw = _read(prefs, store.scheduleEditsKey);
            if (localRaw != null) {
              try {
                local = ScheduleEdits.fromJson(localRaw);
              } catch (_) {
                local = store.edits;
              }
            }
            if (!replaceCourses && !local.isEmpty) {
              throw BackupConflictException(
                localAdded: local.added.length,
                localChanged: _courseChanges(local),
                localHidden: _courseHidden(local),
                incomingAdded: incoming.added.length,
                incomingChanged: _courseChanges(incoming),
                incomingHidden: _courseHidden(incoming),
              );
            }
            writes[store.scheduleEditsKey] = jsonEncode(incoming.toJson());
            // 覆盖课程后，旧的「删除全部课程」撤销快照已过期，一并清除。
            writes[store.deleteAllBackupKey] = null;
            if (value['semesterStart'] case final String start) {
              writes[SettingsStore.semesterStartKey] = start;
              writes[SettingsStore.semesterStartForKey] = semester;
            }
            if (value['semesterEnd'] case final String end) {
              writes[SettingsStore.importedSemesterEndKey] = end;
            }
            if (value['importedSemesterId'] case final String id) {
              writes[SettingsStore.importedSemesterKey] = id;
            } else if (localSemester.isEmpty && semester.isNotEmpty) {
              // 本机还没有课表时，让新建的本地学期沿用备份中的学期名称。
              writes[SettingsStore.importedSemesterKey] = semester;
            }
            if (value['semesterTotalWeeks'] case final int weeks) {
              writes[SettingsStore.importedSemesterWeeksKey] = weeks;
            }
          case BackupItem.widgets:
            widgets = value;
          case BackupItem.cat:
            final local = _profile(prefs);
            writes[catProfileKey(store.account)] = jsonEncode({
              ...local.toJson(),
              ...value,
            });
        }
      }
      await _commit(prefs, check, writes, widgets);
    });

    // reloadCaches acquires the same lock. Publication happens after commit.
    try {
      if (selection.contains(BackupItem.cat)) {
        refreshCatProfile();
        await syncCatWidget(store);
      }
      if (selection.contains(BackupItem.appearance)) {
        homeLayout.value = HomeLayout.load(
          await SharedPreferences.getInstance(),
        );
        await loadAppearance();
      }
      if (selection.contains(BackupItem.preferences) ||
          selection.contains(BackupItem.courses)) {
        await store.reloadCaches(publish: true);
      }
    } catch (_) {
      throw const BackupError('设置已恢复，部分页面刷新失败，请重新打开应用');
    }
  }

  CatProfile _profile(SharedPreferences prefs) => CatProfile.fromJson(
    _read(prefs, catProfileKey(store.account)) ??
        {'enabled': true, 'nickname': '小橘', 'role': 'ginger', 'rewarded': []},
  );
}

_Json? _read(SharedPreferences prefs, String key) {
  final raw = prefs.getString(key);
  return raw == null ? null : jsonDecode(raw) as _Json;
}

_Json _appearance(SharedPreferences prefs) {
  final layout = HomeLayout.load(prefs);
  final background = _read(prefs, appBackgroundKey);
  return {
    'palette': prefs.getString(_palette) ?? AppPalette.standard.name,
    'layout': [
      for (final m in layout.order)
        '${layout.hidden.contains(m) ? '-' : ''}${m.name}',
    ],
    'background': BackgroundStyle.fromJson(background ?? {}).toJson(),
  };
}

_Json _catSettings(CatProfile cat) => {
  'nickname': cat.nickname,
  'enabled': cat.enabled,
};

_Json _courses(SharedPreferences prefs, SettingsStore store) {
  final raw = _read(prefs, store.scheduleEditsKey);
  var edits = store.edits;
  if (raw != null) {
    try {
      edits = ScheduleEdits.fromJson(raw);
    } catch (_) {
      edits = store.edits;
    }
  }
  return {
    'version': 1,
    'semester':
        store.schedule?.semester ?? store.originalSchedule?.semester ?? '',
    'edits': edits.toJson(),
    if (store.semesterStart != null)
      'semesterStart': store.semesterStart!.toIso8601String(),
    if (store.semesterEnd != null)
      'semesterEnd': store.semesterEnd!.toIso8601String(),
    if (store.importedSemesterId != null)
      'importedSemesterId': store.importedSemesterId,
    if (store.semesterTotalWeeks != null)
      'semesterTotalWeeks': store.semesterTotalWeeks,
  };
}

_Json _widgetSettings(WidgetOptions options) => {
  'palette': options.palette,
  'opacity': options.opacity,
  'tomorrow': options.tomorrow,
  'font': options.font,
  'radius': options.radius,
  'mode': options.mode,
  'weather': options.weather,
  'tasks': options.tasks,
  'trend': options.trend,
};

Future<void> _commit(
  SharedPreferences prefs,
  void Function() check,
  Map<String, Object?> writes,
  _Json? widgets,
) async {
  final undo = <Future<void> Function()>[];
  check();
  try {
    for (final entry in writes.entries) {
      final old = prefs.get(entry.key);
      // SharedPreferences updates its local cache even on a failed write.
      undo.add(() => _save(prefs, entry.key, old));
      await _save(prefs, entry.key, entry.value);
    }
    if (widgets != null) await _saveWidgets(widgets, undo);
    await prefs.reload();
    check();
  } catch (error) {
    var complete = true;
    for (final revert in undo.reversed) {
      try {
        await revert();
      } catch (_) {
        complete = false;
      }
    }
    if (!complete) throw const BackupError('恢复失败且回滚未完成，请检查本机设置');
    if (error == _changed) throw const BackupError('账号已变化，已回滚更改，请重新操作');
    throw const BackupError('恢复失败，已回滚更改，请重试');
  }
}

Future<void> _save(SharedPreferences prefs, String key, Object? value) async {
  final ok = await switch (value) {
    null => prefs.remove(key),
    String s => prefs.setString(key, s),
    List values => prefs.setStringList(key, values.cast<String>()),
    bool b => prefs.setBool(key, b),
    int n => prefs.setInt(key, n),
    double n => prefs.setDouble(key, n),
    _ => throw StateError('设置类型无效'),
  };
  if (!ok) throw StateError('设置写入失败');
}

Future<void> _saveWidgets(
  _Json value,
  List<Future<void> Function()> undo,
) async {
  // Snapshot raw keys as save(null) can fail partway through, and the default
  // model cannot distinguish missing keys from explicitly stored defaults.
  final options = await WidgetOptions.load(null);
  final previous = {
    for (final key in const [
      'widget_palette',
      'widget_opacity',
      'widget_show_tomorrow',
      WidgetOptions.globalKey,
    ])
      key: await HomeWidget.getWidgetData<Object>(key),
  };
  undo.add(() async {
    final provider = CampusWidget.schedule;
    await HomeWidget.updateWidget(
      androidName: provider.provider,
      qualifiedAndroidName: provider.qualified,
    );
  });
  for (final MapEntry(key: key, value: old) in previous.entries) {
    undo.add(() async {
      if (await HomeWidget.saveWidgetData(key, old, deleteFile: false) !=
          true) {
        throw StateError('组件设置回滚失败');
      }
    });
  }
  final mode = value['mode'] as String;
  options
    ..palette = value['palette'] as String
    ..opacity = value['opacity'] as int
    ..tomorrow = value['tomorrow'] as bool
    ..font = value['font'] as int
    ..radius = value['radius'] as int
    ..mode = mode == 'image' && options.image == null ? 'card' : mode
    ..weather = value['weather'] as bool
    ..tasks = value['tasks'] as bool
    ..trend = value['trend'] as bool;
  await options.save(null);
}
