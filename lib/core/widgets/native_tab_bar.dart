// Native iOS chrome for the main shell: a real `UITabBar` (task 3) and the
// platform-view bridge that lets `LiquidGlass` host Apple's Liquid Glass (task 4).
//
// Both views are registered in `ios/Runner/AppDelegate.swift` and implemented at
// the end of `ios/Runner/IOSPlatform.swift`. Widget tests (and Android, desktop,
// web) never construct these: `_bottomBar` only uses `NativeTabBar` on iOS and
// `LiquidGlass` falls back to a Flutter material everywhere else.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A destination shown by the native iOS tab bar.
@immutable
class NativeTabItem {
  const NativeTabItem({
    required this.id,
    required this.label,
    required this.symbol,
    this.fallbackSymbols = const <String>[],
    this.selectedSymbol,
    this.badge,
  });

  /// Stable name used for the accessibility identifier (`main-<id>`).
  final String id;

  /// Chinese accessibility label. The bar itself shows only the icon.
  final String label;

  /// Preferred SF Symbol name.
  final String symbol;

  /// SF Symbols tried in order when [symbol] is unavailable on this iOS version.
  final List<String> fallbackSymbols;

  /// Selected-state SF Symbol. Falls back to [symbol] when it does not resolve.
  final String? selectedSymbol;

  /// Optional badge text passed to `UITabBarItem.badgeValue`. The current main
  /// destinations have no badges; this keeps UIKit's native badge intact if one
  /// is ever added.
  final String? badge;

  Map<String, Object?> toMessage() => <String, Object?>{
    'id': id,
    'label': label,
    'symbol': symbol,
    'fallbacks': <String>[symbol, ...fallbackSymbols],
    if (selectedSymbol != null) 'selectedSymbol': selectedSymbol,
    if (badge != null) 'badge': badge,
  };
}

/// The iOS main tab bar, drawn by a real `UITabBar` inside a platform view.
///
/// UIKit supplies the selected state, the SF Symbols, the VoiceOver labels, the
/// drag lens and — on iOS 26 — the floating Liquid Glass bar itself. Flutter
/// never paints a background or a selection highlight for this widget, so the
/// selected state is the system's own.
class NativeTabBar extends StatefulWidget {
  const NativeTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onSelected,
    required this.selectedColor,
    required this.unselectedColor,
    required this.backgroundColor,
    required this.brightness,
    this.glassEnabled = true,
  });

  final List<NativeTabItem> items;
  final int index;
  final ValueChanged<int> onSelected;
  final Color selectedColor;
  final Color unselectedColor;
  final Color backgroundColor;
  final Brightness brightness;

  /// `false` (app switch, high contrast, Reduce Motion) asks UIKit for an
  /// opaque system tab bar instead of glass/material.
  final bool glassEnabled;

  @override
  State<NativeTabBar> createState() => _NativeTabBarState();
}

class _NativeTabBarState extends State<NativeTabBar> {
  static const String _viewType = 'newclass/native_tab_bar';

  /// iOS 26's floating glass slot. Older iOS versions report the classic
  /// `49 + safe area` height back through the channel and shrink this.
  static const double _initialSlotHeight = 96;

  MethodChannel? _channel;
  String? _viewSignature;
  double _slotHeight = _initialSlotHeight;

  /// Bumped when UIKit reports that Reduce Transparency was switched off.
  /// UIKit cannot reliably bring back the iOS 26 glass look after a custom
  /// appearance was installed, so a fresh, appearance-free platform view is
  /// built instead (`UITabBar` defaults + the system material/glass).
  int _restoreToken = 0;

  /// The index UIKit is believed to be showing, so a selection that originated
  /// in UIKit is not echoed back to it.
  int? _nativeSelected;

  String get _look => <Object>[
    _restoreToken,
    widget.glassEnabled,
    widget.brightness.name,
    widget.selectedColor.toARGB32(),
    widget.unselectedColor.toARGB32(),
    widget.backgroundColor.toARGB32(),
    for (final item in widget.items)
      '${item.id}\u0001${item.label}\u0001${item.symbol}\u0001'
          '${item.fallbackSymbols.join(',')}\u0001${item.selectedSymbol ?? ''}'
          '\u0001${item.badge ?? ''}',
  ].join('\u0002');

  String _signature(BuildContext context) =>
      '${Directionality.of(context).name}\u0002$_look';

  Map<String, Object?> _creationParams(BuildContext context) =>
      <String, Object?>{
        'items': <Map<String, Object?>>[
          for (final item in widget.items) item.toMessage(),
        ],
        'selected': widget.index,
        'selectedColor': widget.selectedColor.toARGB32(),
        'unselectedColor': widget.unselectedColor.toARGB32(),
        'backgroundColor': widget.backgroundColor.toARGB32(),
        'brightness': widget.brightness.name,
        'glass': widget.glassEnabled,
      };

  @override
  void didUpdateWidget(NativeTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) _syncSelection();
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  void _onCreated(int id) {
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('newclass/native_tab_bar_$id');
    _channel = channel;
    _nativeSelected = null;
    channel.setMethodCallHandler(_handleNativeCall);
    // Creation params can be one frame behind if the selection or appearance
    // changed while the view was being created; push the current state.
    unawaited(_syncSelection());
    unawaited(_queryPreferredHeight(channel));
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case 'onSelected':
        final value = call.arguments;
        if (value is num) {
          final index = value.toInt();
          if (index >= 0 && index < widget.items.length) {
            _nativeSelected = index;
            widget.onSelected(index);
          }
        }
        break;
      case 'onHeightChanged':
        final value = call.arguments;
        if (value is num) _applyHeight(value.toDouble());
        break;
      case 'onReduceTransparencyChanged':
        // UIKit already switched to an opaque bar when the setting turned on.
        // When it turns off, replace the platform view so a brand-new
        // UITabBar (with no custom appearance) restores the system glass.
        if (call.arguments == false && widget.glassEnabled && mounted) {
          setState(() => _restoreToken++);
        }
        break;
      default:
        break;
    }
  }

  void _applyHeight(double height) {
    if (!mounted || !height.isFinite) return;
    if (height < 40 || height > 160) return;
    if ((height - _slotHeight).abs() <= 0.5) return;
    setState(() => _slotHeight = height);
  }

  Future<void> _queryPreferredHeight(MethodChannel channel) async {
    try {
      final value = await channel.invokeMethod<num>('preferredHeight');
      if (value != null) _applyHeight(value.toDouble());
    } on MissingPluginException {
      // No native side attached (for example in a widget test): keep the slot.
    } on PlatformException {
      // A later layout change reports the height again.
    }
  }

  Future<void> _syncSelection() async {
    final channel = _channel;
    if (channel == null || _nativeSelected == widget.index) return;
    final index = widget.index;
    try {
      await channel.invokeMethod<void>('setSelectedIndex', index);
      _nativeSelected = index;
    } on MissingPluginException {
      // No native side attached (for example in a widget test).
    } on PlatformException {
      // UIKit keeps its current selection; Dart stays the source of truth.
    }
  }

  @override
  Widget build(BuildContext context) {
    final signature = _signature(context);
    if (_viewSignature != null && _viewSignature != signature) {
      // Appearance, items or direction changed: a fresh platform view is
      // created below with new creation params. Drop the old channel first.
      _channel?.setMethodCallHandler(null);
      _channel = null;
      _nativeSelected = null;
    }
    _viewSignature = signature;

    return SizedBox(
      width: double.infinity,
      height: _slotHeight,
      child: UiKitView(
        key: ValueKey<String>('native-tab-bar-$signature'),
        viewType: _viewType,
        layoutDirection: Directionality.of(context),
        creationParams: _creationParams(context),
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _onCreated,
        // The system bar owns touches so its selection lens can track the
        // finger while dragging. The slot is only as tall as the bar plus the
        // glass that UIKit draws outside the bar's own bounds.
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
        },
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
    );
  }
}
