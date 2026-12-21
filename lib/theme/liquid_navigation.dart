import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// Shared by the main and campus tab bars. Dragging previews a destination
/// without creating the intermediate pages or starting their network requests.
class LiquidNavigation extends StatefulWidget {
  const LiquidNavigation({
    super.key,
    required this.index,
    required this.onSelected,
    required this.children,
    this.mainBar = false,
  });

  final int index;
  final ValueChanged<int> onSelected;
  final List<Widget> children;
  final bool mainBar;

  @override
  State<LiquidNavigation> createState() => _LiquidNavigationState();
}

class _LiquidNavigationState extends State<LiquidNavigation>
    with TickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 820,
    damping: 57,
  );
  static const _liftSpring = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 32,
  );
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );
  late final _lift = AnimationController.unbounded(vsync: this);
  late final _motion = Listenable.merge([_position, _lift]);
  bool _dragging = false;
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _lift.value = 0;
      if (!_dragging) _position.value = widget.index.toDouble();
    }
  }

  @override
  void didUpdateWidget(LiquidNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _dragging = false;
      _settle();
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _lift.dispose();
    super.dispose();
  }

  void _settle() {
    final end = widget.index.toDouble();
    if (_reduceMotion) {
      _position.value = end;
      return;
    }
    _position.animateWith(
      SpringSimulation(
        _spring,
        _position.value,
        end,
        _position.velocity.clamp(-14.0, 14.0),
      ),
    );
    if (_lift.isAnimating || _lift.value != 0) {
      _lift.animateWith(SpringSimulation(_liftSpring, _lift.value, 0, 0));
    }
  }

  void _finish({required bool commit}) {
    if (!_dragging) return;
    _dragging = false;
    final target = _position.value.round();
    if (commit && target != widget.index) widget.onSelected(target);
    // A changed selection will settle in didUpdateWidget instead.
    if (!commit || target == widget.index) _settle();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return LayoutBuilder(
      builder: (context, constraints) {
        final slot = constraints.maxWidth / widget.children.length;
        void preview(double dx) {
          if (!_dragging || slot <= 0) return;
          final x = rtl ? constraints.maxWidth - dx : dx;
          _position.value = (x / slot - .5).clamp(
            0.0,
            widget.children.length - 1.0,
          );
        }

        // Flutter can dispatch dragEnd for an already accepted pointer that
        // the system cancels. Invalidate the preview before that callback.
        return Listener(
          onPointerCancel: (_) => _finish(commit: false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: (event) {
              _dragging = true;
              preview(event.localPosition.dx);
              if (!_reduceMotion) {
                _lift.animateWith(
                  SpringSimulation(_liftSpring, _lift.value, 1, 0),
                );
              }
            },
            onHorizontalDragUpdate: (event) => preview(event.localPosition.dx),
            onHorizontalDragEnd: (_) => _finish(commit: true),
            onHorizontalDragCancel: () => _finish(commit: false),
            child: Stack(
              children: [
                AnimatedBuilder(
                  animation: _motion,
                  builder: (context, _) => _indicator(context, slot),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final child in widget.children) Expanded(child: child),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _indicator(BuildContext context, double slot) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final main = widget.mainBar;
    final lift = _lift.value.clamp(0.0, 1.2);
    final speed = _position.velocity.abs();
    final stretch = (speed * 2.4 + lift * 6).clamp(0.0, 16.0);
    final width = (main ? (slot * .88).clamp(0.0, 64.0) : slot) + stretch;
    return PositionedDirectional(
      start: slot * _position.value + (slot - width) / 2,
      top: main ? 6 : 0,
      height: main ? 36 : null,
      bottom: main ? null : 0,
      width: width,
      child: IgnorePointer(
        key: ValueKey(main ? 'main-indicator' : 'campus-indicator'),
        child: Transform.scale(
          scaleY: 1 + lift * .07 + (speed * .01).clamp(0.0, .04),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? [
                        colors.primary.withValues(alpha: .34 + lift * .12),
                        colors.primaryContainer.withValues(alpha: .72),
                      ]
                    : [
                        Colors.white.withValues(alpha: .92),
                        colors.primaryContainer.withValues(alpha: .88),
                      ],
              ),
              border: Border.all(
                color: Colors.white.withValues(
                  alpha: dark ? .36 + lift * .16 : .96,
                ),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: colors.primary.withValues(
                    alpha: (dark ? .24 : .14) + lift * .08,
                  ),
                  blurRadius: 12 + lift * 6,
                  offset: Offset(0, 3 + lift * 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
