import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_edits.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/widgets/widget_options.dart';
import '../../theme/background_settings.dart';
import '../../theme/palette.dart';
import '../schedule/cat_profile.dart';
import '../schedule/home_layout.dart';

enum BackupItem {
  appearance('主题、首页布局与背景调节'),
  preferences('课表显示与作息（含节次时间表）'),
  courses('课程与活动数据'),
  widgets('桌面组件默认设置'),
  cat('猫咪昵称与开关');

  const BackupItem(this.label);
  final String label;

  // Preserve the complete wire schema when reading codes from another OS.
  bool get supported =>
      defaultTargetPlatform != TargetPlatform.iOS || this != widgets;

  static Iterable<BackupItem> get available => values.where((i) => i.supported);
}

class BackupError implements Exception {
  const BackupError(this.message);
  final String message;
}

typedef _Json = Map<String, dynamic>;
const _invalid = BackupError('设置码内容不完整或格式无效');

void _check(bool valid) {
  if (!valid) throw _invalid;
}

void _fields(_Json value, Set<String> keys) {
  _check(value.length == keys.length && value.keys.every(keys.contains));
}

void _range(Object? value, int min, int max) {
  _check(value is int && value >= min && value <= max);
}

/// The platform supplies the encryption status after opening the envelope.
/// Keep the validated document immutable, including nested lists and profiles.
final class BackupData {
  BackupData._(this._document, this.items, this.account, this.password);

  final String _document;
  final Set<BackupItem> items;
  final String? account;
  final String? password;

  String encode() => _document;

  Map<String, dynamic> get settings => jsonDecode(_document)['items'] as _Json;

  factory BackupData.decode(String document, {required bool encrypted}) {
    try {
      final root = jsonDecode(document) as _Json;
      _fields(root, {'version', 'items', if (encrypted) 'credentials'});
      // v1: 外观/作息/组件/猫咪；v2: 新增「课程与活动数据」项。
      // 旧版设置码（v1、无 courses）继续按原规则校验与恢复。
      _check(
        root['version'] is int &&
            ((root['version'] as int) == 1 || (root['version'] as int) == 2),
      );
      final version = root['version'] as int;
      String? account, password;
      if (encrypted) {
        final credentials = root['credentials'] as _Json;
        _fields(credentials, {'account', 'password'});
        account = credentials['account'] as String;
        password = credentials['password'] as String;
        _check(account.isNotEmpty && account == account.trim());
        _check(password.trim().isNotEmpty);
      }
      final items = <BackupItem>{};
      final settings = root['items'] as _Json;
      _check(settings.isNotEmpty);
      // Older v1 codes can include retired settings. Never re-export them.
      settings.remove('reminders');
      settings.remove('updates');
      for (final entry in settings.entries) {
        final item = BackupItem.values.byName(entry.key);
        final value = entry.value as _Json;
        switch (item) {
          case BackupItem.appearance:
            _appearance(value);
          case BackupItem.preferences:
            _preferences(value);
          case BackupItem.courses:
            _check(version >= 2);
            _courses(value);
          case BackupItem.widgets:
            _widgets(value);
          case BackupItem.cat:
            _fields(value, {'nickname', 'enabled'});
            CatProfile.fromJson({...value, 'role': 'ginger', 'rewarded': []});
            _check(!(value['nickname'] as String).contains(RegExp(r'[/\\]')));
        }
        items.add(item);
      }
      return BackupData._(
        jsonEncode(root),
        Set.unmodifiable(items),
        account,
        password,
      );
    } catch (_) {
      // Parser errors can contain the original document, including credentials.
      throw _invalid;
    }
  }
}

void _appearance(_Json value) {
  _fields(value, {'palette', 'layout', 'background'});
  _check(AppPalette.lookup(value['palette'] as String) != null);
  final layout = List<String>.from(value['layout'] as List);
  final names = HomeModule.values.asNameMap().keys.toSet();
  _check(layout.isNotEmpty);
  for (final entry in layout) {
    _check(names.remove(entry.startsWith('-') ? entry.substring(1) : entry));
  }
  final background = value['background'] as _Json;
  _fields(background, {
    'enabled',
    'x',
    'y',
    'zoom',
    'brightness',
    'blur',
    'opacity',
  });
  _check(mapEquals(background, BackgroundStyle.fromJson(background).toJson()));
}

void _preferences(_Json value) {
  const required = {
    'mode',
    'profiles',
    'weekends',
    'room',
    'teacher',
    'note',
    'opacity',
  };
  _check(
    value.keys.every((k) => k == 'customSlots' || required.contains(k)) &&
        required.every(value.containsKey),
  );
  for (final key in ['weekends', 'room', 'teacher', 'note']) {
    _check(value[key] is bool);
  }
  BellMode.values.byName(value['mode'] as String);
  final opacity = value['opacity'] as num;
  _check(opacity >= .2 && opacity <= 1);
  for (final profile in (value['profiles'] as _Json).entries) {
    _check(BellMode.values.byName(profile.key) != BellMode.school);
    final times = Map<String, String>.from(profile.value as Map);
    // A profile is keyed by section numbers, independent of JSON field order.
    final slots = <int, String>{};
    final seen = <int>{};
    for (final entry in times.entries) {
      var previous = 0;
      for (final part in entry.key.split(',')) {
        final section = int.parse(part);
        _check('$section' == part && section > previous && section <= 100);
        _check(seen.add(section));
        if (previous == 0) slots[section] = entry.value;
        previous = section;
      }
    }
    final order = slots.keys.toList()..sort();
    _check(SchedulePreferences.ordered(order.map((key) => slots[key]!)));
  }
  // 可选：自定义节次时间表（v5 之后的新字段，旧码没有该字段仍然合法）。
  if (value.containsKey('customSlots')) {
    final rawSlots = value['customSlots'];
    _check(rawSlots is List);
    final slots = <ScheduleSlot>[];
    for (final entry in rawSlots) {
      _check(entry is _Json);
      _fields(entry, {'label', 'sections', 'timeRange'});
      _check(entry['label'] is String && entry['timeRange'] is String);
      final sections = entry['sections'];
      _check(sections is List && sections.every((s) => s is int));
      slots.add(ScheduleSlot.fromJson(entry));
    }
    _check(SchedulePreferences.validCustomSlots(slots));
  }
}

void _courses(_Json value) {
  const required = {'version', 'semester', 'edits'};
  const allowed = {
    'version',
    'semester',
    'edits',
    'semesterStart',
    'semesterEnd',
    'importedSemesterId',
    'semesterTotalWeeks',
  };
  _check(
    value.keys.every(allowed.contains) && required.every(value.containsKey),
  );
  _check(value['version'] == 1);
  final semester = value['semester'];
  _check(semester is String && semester.length <= 32);
  final rawEdits = value['edits'];
  _check(rawEdits is _Json);
  final edits = ScheduleEdits.fromJson(rawEdits);
  _check(
    edits.added.length <= 2000 &&
        edits.hidden.length <= 5000 &&
        edits.adjustments.length <= 2000,
  );
  for (final key in ['semesterStart', 'semesterEnd']) {
    final raw = value[key];
    if (raw != null) {
      _check(raw is String && DateTime.tryParse(raw) != null);
    }
  }
  final id = value['importedSemesterId'];
  if (id != null) _check(id is String && id.length <= 32);
  final weeks = value['semesterTotalWeeks'];
  if (weeks != null) _range(weeks, 1, 60);
}

void _widgets(_Json value) {
  _fields(value, {
    'palette',
    'opacity',
    'tomorrow',
    'font',
    'radius',
    'mode',
    'weather',
    'tasks',
    'trend',
  });
  final palette = value['palette'] as String;
  _check(
    palette == 'system' ||
        palette == 'dark' ||
        AppPalette.values.any(
          (p) => [p.name, 'auto:${p.name}', 'dark:${p.name}'].contains(palette),
        ),
  );
  _range(value['opacity'], 0, 100);
  _range(value['font'], 80, 130);
  _check(
    value['radius'] is int && WidgetOptions.radii.contains(value['radius']),
  );
  _check(const {'card', 'text', 'image'}.contains(value['mode']));
  for (final key in ['tomorrow', 'weather', 'tasks', 'trend']) {
    _check(value[key] is bool);
  }
}
