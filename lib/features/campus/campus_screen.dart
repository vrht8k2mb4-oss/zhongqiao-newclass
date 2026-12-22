import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_ui.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/liquid_navigation.dart';

enum CampusTab {
  overview('总览'),
  identity('快递身份码');

  const CampusTab(this.label);

  final String label;
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

const _identityChannel = MethodChannel('newclass/native');

/// Opens Taobao's parcel pickup identity code (淘宝身份码) directly.
Future<bool> openTaobaoIdentity(BuildContext context) async {
  String? failure;
  if (!_isAndroid && !_isIOS) {
    failure = '请在淘宝应用内查看身份码';
  } else {
    try {
      final accepted = await _identityChannel.invokeMethod<bool>(
        'openCampusIdentity',
        {'target': 'taobao'},
      );
      if (accepted != true) {
        failure = '无法打开淘宝，请确认已安装淘宝 App。';
      }
    } on PlatformException {
      failure = '无法打开淘宝，请确认已安装淘宝 App。';
    } on MissingPluginException {
      failure = '无法打开淘宝，请确认已安装淘宝 App。';
    }
  }
  if (failure != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failure)));
  }
  return failure == null;
}

class CampusScreen extends StatefulWidget {
  const CampusScreen({
    super.key,
    required this.tab,
    required this.onSelected,
    required this.active,
  });

  final CampusTab tab;
  final ValueChanged<CampusTab> onSelected;
  final bool active;

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen> {
  final _overviewKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(covariant CampusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _reveal();
  }

  void _reveal() {
    if (!widget.active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active) return;
      final tabContext = _overviewKey.currentContext;
      if (tabContext != null) {
        Scrollable.ensureVisible(tabContext, alignment: .5);
      }
    });
  }

  void _selectTab(CampusTab tab) {
    if (tab == CampusTab.identity) {
      // 快递身份码直接跳转到淘宝身份码，不再进入二级页。
      unawaited(AppHaptics.tap());
      unawaited(openTaobaoIdentity(context));
      return;
    }
    if (tab != widget.tab) unawaited(AppHaptics.tap());
    widget.onSelected(tab);
  }

  Widget _buildTab(CampusTab tab, ThemeData theme) {
    final selected = widget.tab == tab && tab == CampusTab.overview;
    final colors = theme.colorScheme;
    return Semantics(
      key: tab == CampusTab.overview ? _overviewKey : null,
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('campus-${tab.name}'),
        customBorder: const StadiumBorder(),
        onTap: () => _selectTab(tab),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Text(
            tab.label,
            maxLines: 1,
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13.5,
              color: selected ? colors.primary : colors.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiquidTabBar(BuildContext context, ThemeData theme) {
    final minSlot = MediaQuery.textScalerOf(context).scale(13.5) * 5 + 10;
    final selectedIndex = widget.tab == CampusTab.identity
        ? 0
        : widget.tab.index;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(28),
        padding: const EdgeInsets.all(4),
        refraction: 1.08,
        shadow: false,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final items = [
              for (final tab in CampusTab.values) _buildTab(tab, theme),
            ];
            if (minSlot * items.length > bounds.maxWidth) {
              return SingleChildScrollView(
                primary: false,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (index, item) in items.indexed)
                      Material(
                        color: index == selectedIndex
                            ? theme.colorScheme.primaryContainer
                            : Colors.transparent,
                        shape: const StadiumBorder(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: item,
                        ),
                      ),
                  ],
                ),
              );
            }
            return LiquidNavigation(
              index: selectedIndex,
              onSelected: (index) => _selectTab(CampusTab.values[index]),
              children: items,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        bottom: false,
        child: ExcludeFocus(
          excluding: !widget.active,
          child: Column(
            children: [
              if (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom >=
                  560)
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: PageHeader(title: '校园'),
                ),
              _buildLiquidTabBar(context, theme),
              Expanded(
                child: TickerMode(
                  enabled: widget.active,
                  child: const _CampusOverview(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CampusOverview extends StatelessWidget {
  const _CampusOverview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = theme.textTheme;
    return ListView(
      primary: false,
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('open-taobao-identity'),
            onTap: () => unawaited(openTaobaoIdentity(context)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  IconBadge(
                    icon: Icons.qr_code_rounded,
                    color: colors.primary,
                    background: colors.primary.withValues(alpha: .11),
                    iconSize: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text('快递身份码', style: type.titleMedium),
                        Text(
                          '直接跳转到淘宝身份码，需已安装淘宝 App',
                          style: type.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.arrow_outward_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _isIOS
              ? '点击卡片或上方「快递身份码」即可打开淘宝身份码；也可在应用内搜索「身份码」。'
              : '点击卡片或上方「快递身份码」即可打开淘宝身份码。',
          style: type.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

class IdentityPage extends StatefulWidget {
  const IdentityPage({super.key});

  @override
  State<IdentityPage> createState() => _IdentityPageState();
}

class _IdentityPageState extends State<IdentityPage> {
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    if (_opening || !mounted) return;
    setState(() => _opening = true);
    try {
      await openTaobaoIdentity(context);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('快递身份码')),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconBadge(
                  icon: Icons.qr_code_rounded,
                  size: 64,
                  radius: 20,
                  color: colors.primary,
                  background: colors.primary.withValues(alpha: .11),
                ),
                const SizedBox(height: 16),
                Text('正在打开淘宝身份码…', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '需要安装并登录淘宝 App。若没有自动跳转，请点击下方按钮重试。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _opening ? null : _open,
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('打开淘宝身份码'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
