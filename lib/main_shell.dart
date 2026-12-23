part of 'app.dart';

bool get _usesNativeTabBar =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// One main destination: Flutter icons for the non-iOS fallback and rail, plus
/// the SF Symbol used by the native iOS tab bar.
class _MainDestination {
  const _MainDestination({
    required this.label,
    required this.icon,
    required this.active,
    required this.symbol,
    this.fallbackSymbols = const <String>[],
    this.selectedSymbol,
  });

  final String label;
  final IconData icon;
  final IconData active;

  /// Preferred SF Symbol. SF Symbols are not all available on every supported
  /// iOS version, so each item also carries older fallbacks the native side
  /// tries in order before falling back to a generic circle.
  final String symbol;
  final List<String> fallbackSymbols;
  final String? selectedSymbol;
}

class _MainShell extends StatefulWidget {
  const _MainShell({super.key, required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell>
    with SingleTickerProviderStateMixin {
  static const _pageSpring = SpringDescription(
    mass: 1.0,
    stiffness: 680.0,
    damping: 50.0,
  );
  final Set<_MainTab> _visited = {_MainTab.today};
  late final _pageMotion = AnimationController.unbounded(
    vsync: this,
    value: 1.0,
  );
  late _MainTab _currentTab;
  _MainTab _scheduleTab = _MainTab.today;
  double _motionDirection = 0;
  bool _reduceMotion = false;
  static const _items = <_MainTab, _MainDestination>{
    _MainTab.today: _MainDestination(
      label: '今日课表',
      icon: Icons.today_outlined,
      active: Icons.today_rounded,
      symbol: 'calendar.day.timeline.left',
      fallbackSymbols: ['calendar.badge.clock', 'calendar'],
    ),
    _MainTab.week: _MainDestination(
      label: '课表',
      icon: Icons.grid_view_outlined,
      active: Icons.grid_view_rounded,
      symbol: 'calendar',
    ),
    _MainTab.study: _MainDestination(
      label: '学习',
      icon: Icons.menu_book_outlined,
      active: Icons.menu_book_rounded,
      symbol: 'book',
      selectedSymbol: 'book.fill',
    ),
    _MainTab.campus: _MainDestination(
      label: '校园',
      icon: Icons.account_balance_outlined,
      active: Icons.account_balance_rounded,
      symbol: 'building.columns',
      fallbackSymbols: ['building'],
      selectedSymbol: 'building.columns.fill',
    ),
    _MainTab.settings: _MainDestination(
      label: '设置',
      icon: Icons.settings_outlined,
      active: Icons.settings_rounded,
      symbol: 'gearshape',
      selectedSymbol: 'gearshape.fill',
    ),
  };

  @override
  void initState() {
    super.initState();
    _currentTab = widget.destination.value.main;
    _rememberDestination();
    widget.destination.addListener(_rememberDestination);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _pageMotion.value = 1.0;
  }

  @override
  void dispose() {
    widget.destination.removeListener(_rememberDestination);
    _pageMotion.dispose();
    super.dispose();
  }

  void _rememberDestination() {
    final main = widget.destination.value.main;
    _visited.add(main);
    if (main == _MainTab.today || main == _MainTab.week) _scheduleTab = main;
    if (main == _currentTab) return;
    _motionDirection = main.index > _currentTab.index ? 1 : -1;
    _currentTab = main;
    if (!_reduceMotion) {
      _pageMotion.animateWith(SpringSimulation(_pageSpring, 0.0, 1.0, 0.5));
    }
  }

  void _select(_MainTab tab) {
    if (tab != _currentTab) unawaited(AppHaptics.tap());
    FocusManager.instance.primaryFocus?.unfocus();
    widget.destination.value = (
      main: tab,
      campus: widget.destination.value.campus,
    );
  }

  void _selectCampus(CampusTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.destination.value = (main: _MainTab.campus, campus: tab);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 840;
    final extended = width >= 1100;
    final railLabelWidth = MediaQuery.textScalerOf(context).scale(14) * 4;
    return ValueListenableBuilder<_Destination>(
      valueListenable: widget.destination,
      builder: (context, destination, _) {
        final tab = destination.main;
        return AppBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: !wide,
            body: Row(
              children: [
                if (wide)
                  SafeArea(
                    right: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                      child: LiquidGlass(
                        borderRadius: BorderRadius.circular(28),
                        blur: 20,
                        child: NavigationRail(
                          backgroundColor: Colors.transparent,
                          extended: extended,
                          labelType: extended
                              ? NavigationRailLabelType.none
                              : NavigationRailLabelType.all,
                          minExtendedWidth: (railLabelWidth + 92).clamp(
                            184.0,
                            width / 3,
                          ),
                          scrollable: true,
                          selectedIndex: tab.index,
                          onDestinationSelected: (index) =>
                              _select(_MainTab.values[index]),
                          destinations: [
                            for (final MapEntry(key: item, value: destination)
                                in _items.entries)
                              NavigationRailDestination(
                                icon: Icon(destination.icon),
                                selectedIcon: Icon(destination.active),
                                label: Text(
                                  destination.label,
                                  key: ValueKey('main-${item.name}'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  key: const ValueKey('pages'),
                  child: AnimatedBuilder(
                    animation: _pageMotion,
                    builder: (context, child) {
                      final progress = _pageMotion.value.clamp(0.0, 1.0);
                      return ClipRect(
                        child: FractionalTranslation(
                          translation: Offset(
                            _motionDirection * .026 * (1 - progress),
                            0,
                          ),
                          child: Transform.scale(
                            scale: 0.988 + 0.012 * progress,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: IndexedStack(
                      index: switch (tab) {
                        _MainTab.today || _MainTab.week => 0,
                        _MainTab.study => 1,
                        _MainTab.campus => 2,
                        _MainTab.settings => 3,
                      },
                      sizing: StackFit.expand,
                      children: [
                        _limit(
                          _scheduleTab == _MainTab.week || width >= 740
                              ? 1160
                              : 680,
                          ScheduleScreen(
                            now: widget.now,
                            showToday: _scheduleTab == _MainTab.today,
                            active: tab == _MainTab.today,
                          ),
                        ),
                        if (tab == _MainTab.study)
                          _limit(760, StudyScreen(now: widget.now))
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(_MainTab.campus))
                          _limit(
                            760,
                            CampusScreen(
                              tab: destination.campus,
                              onSelected: _selectCampus,
                              active: tab == _MainTab.campus,
                            ),
                          )
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(_MainTab.settings))
                          _limit(680, const SettingsScreen())
                        else
                          const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: wide ? null : _bottomBar(context, tab),
          ),
        );
      },
    );
  }

  Widget _limit(double width, Widget page) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: page,
    ),
  );

  Widget _navigationButton(ThemeData theme, _MainTab item, bool selected) {
    final destination = _items[item]!;
    final colors = theme.colorScheme;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;
    // The bottom bar is icon-only. The destination name stays available to
    // VoiceOver (and to the widget tests) through the Semantics label.
    return Semantics(
      label: destination.label,
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('main-${item.name}'),
        customBorder: const StadiumBorder(),
        onTap: () => _select(item),
        child: SizedBox(
          height: 48,
          child: Center(
            child: LiquidSparkIcon(
              icon: selected ? destination.active : destination.icon,
              selected: selected,
              color: foreground,
              size: 24,
              reduceMotion: _reduceMotion,
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context, _MainTab tab) {
    final theme = Theme.of(context);
    if (_usesNativeTabBar) {
      final colors = theme.colorScheme;
      final highContrast = MediaQuery.highContrastOf(context);
      return ValueListenableBuilder<bool>(
        valueListenable: liquidGlassEnabled,
        builder: (context, glassEnabled, _) => NativeTabBar(
          items: [
            for (final MapEntry(key: item, value: destination)
                in _items.entries)
              NativeTabItem(
                id: item.name,
                label: destination.label,
                symbol: destination.symbol,
                fallbackSymbols: destination.fallbackSymbols,
                selectedSymbol: destination.selectedSymbol,
              ),
          ],
          index: tab.index,
          onSelected: (index) => _select(_MainTab.values[index]),
          selectedColor: colors.primary,
          unselectedColor: colors.onSurfaceVariant,
          backgroundColor: colors.surfaceContainerLowest,
          brightness: theme.brightness,
          // System Liquid Glass stays on by default; the app's glass switch,
          // high contrast and Reduce Motion ask UIKit for an opaque bar.
          glassEnabled: glassEnabled && !highContrast && !_reduceMotion,
        ),
      );
    }
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(15, 0, 15, 10),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(35),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          blur: 16,
          refraction: 1.12,
          child: LiquidNavigation(
            mainBar: true,
            index: tab.index,
            onSelected: (index) => _select(_MainTab.values[index]),
            children: [
              for (final item in _items.keys)
                _navigationButton(theme, item, item == tab),
            ],
          ),
        ),
      ),
    );
  }
}
