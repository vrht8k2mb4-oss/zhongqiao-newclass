import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/widgets/widget_data.dart';
import 'background_settings.dart';
import 'palette.dart';

const _appPaletteKey = 'app_palette';
const _liquidGlassKey = 'liquid_glass_enabled';
const _interactionRefreshKey = 'interaction_high_refresh_enabled';
const _native = MethodChannel('newclass/native');
bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final ValueNotifier<String> appPalette = ValueNotifier(
  AppPalette.standard.name,
);
final ValueNotifier<bool> liquidGlassEnabled = ValueNotifier(true);
final _interactionRefreshEnabled = ValueNotifier(false);

Future<void> loadAppearance({bool syncWidgets = true}) async {
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    // Unavailable preferences must not prevent startup.
  }
  final key = prefs?.get(_appPaletteKey);
  final saved = AppPalette.lookup(key is String ? key : null);
  appPalette.value =
      (saved != null && AppPalette.selectable.contains(saved)
              ? saved
              : AppPalette.standard)
          .name;
  liquidGlassEnabled.value = prefs?.get(_liquidGlassKey) != false;
  _interactionRefreshEnabled.value =
      _isAndroid && prefs?.get(_interactionRefreshKey) == true;
  await Future.wait([
    // The native window starts in system mode; don't block normal startup on a channel call.
    if (_interactionRefreshEnabled.value) _applyInteractionRefresh(true),
    if (syncWidgets) syncWidgetPalette(),
    loadAppBackground(),
  ]);
}

Future<void> _applyInteractionRefresh(bool enabled) async {
  try {
    await _native.invokeMethod<void>('setInteractionHighRefresh', {
      'enabled': enabled,
    });
  } on MissingPluginException {
    // Some hosts do not implement this optional window hint.
  } on PlatformException {
    // Keep the preference for the next launch if the host is unavailable.
  }
}

Future<void> syncWidgetPalette() => _syncWidgets(appPalette.value);

Future<void> refreshAppearanceWidgets() => Future.wait([
  for (final provider in [
    WidgetPublisher.scheduleProvider,
    WidgetPublisher.electricityProvider,
    'CombinedWidgetProvider',
  ])
    HomeWidget.updateWidget(
      androidName: provider,
      qualifiedAndroidName:
          '${WidgetPublisher.androidPackage}.widget.$provider',
    ),
]);

Future<void> _syncWidgets(String key) async {
  if (!_isAndroid) return;
  try {
    final current = await HomeWidget.getWidgetData<String>(_appPaletteKey);
    if (current == key || (current == null && key == AppPalette.cream.name)) {
      return;
    }
    if (await HomeWidget.saveWidgetData(_appPaletteKey, key) == true) {
      await refreshAppearanceWidgets();
    }
  } catch (_) {
    // The app preference is authoritative. Retry on the next startup if the
    // optional Android widget store was unavailable.
  }
}

class AppearancePreferences extends StatefulWidget {
  const AppearancePreferences({super.key});

  @override
  State<AppearancePreferences> createState() => _AppearancePreferencesState();
}

class _AppearancePreferencesState extends State<AppearancePreferences> {
  bool _saving = false;
  final _pendingSwitches = <String>{};

  Widget _switchTile({
    required String preference,
    required ValueNotifier<bool> enabled,
    required String title,
    required String subtitle,
    Future<void> Function(bool)? apply,
  }) => ValueListenableBuilder<bool>(
    valueListenable: enabled,
    builder: (context, value, _) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: (next) async {
        if (!_pendingSwitches.add(preference)) return;
        try {
          final prefs = await SharedPreferences.getInstance();
          if (!await prefs.setBool(preference, next)) {
            throw StateError('无法保存$title');
          }
          enabled.value = next;
          await apply?.call(next);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('$title未能保存，请重试')));
          }
        } finally {
          _pendingSwitches.remove(preference);
        }
      },
    ),
  );

  Future<void> _select(AppPalette palette) async {
    if (_saving || appPalette.value == palette.name) return;
    _saving = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_appPaletteKey, palette.name)) {
        throw StateError('无法保存应用主题');
      }
      appPalette.value = palette.name;
      await _syncWidgets(palette.name);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('应用主题未能保存，请重试')));
      }
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('应用主题', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '浅色和深色模式跟随系统',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<String>(
              valueListenable: appPalette,
              builder: (context, selected, _) => Wrap(
                spacing: 8,
                children: [
                  for (final palette in AppPalette.selectable)
                    ChoiceChip(
                      label: Text(palette.label),
                      selected: selected == palette.name,
                      avatar: CircleAvatar(
                        backgroundColor: palette
                            .colors(theme.brightness)
                            .accent,
                      ),
                      onSelected: (_) => _select(palette),
                    ),
                ],
              ),
            ),
            const Divider(),
            _switchTile(
              preference: _liquidGlassKey,
              enabled: liquidGlassEnabled,
              title: '液态玻璃',
              subtitle: '显示玻璃折射和高光效果',
            ),
            if (_isAndroid)
              _switchTile(
                preference: _interactionRefreshKey,
                enabled: _interactionRefreshEnabled,
                title: '交互高刷',
                subtitle: '触摸时请求更高刷新率，松手后跟随系统。开启后可能增加耗电',
                apply: _applyInteractionRefresh,
              ),
          ],
        ),
      ),
    );
  }
}
