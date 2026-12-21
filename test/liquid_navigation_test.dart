import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:newclass/theme/appearance.dart';
import 'package:newclass/theme/liquid_glass.dart';
import 'package:newclass/theme/liquid_navigation.dart';

void main() {
  testWidgets('glass off uses an opaque bar without any backdrop filtering', (
    tester,
  ) async {
    final previous = liquidGlassEnabled.value;
    addTearDown(() => liquidGlassEnabled.value = previous);
    liquidGlassEnabled.value = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiquidGlass(
            borderRadius: BorderRadius.circular(28),
            child: const Text('navigation'),
          ),
        ),
      ),
    );
    expect(find.text('navigation'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(FutureBuilder<dynamic>), findsNothing);
  });

  testWidgets(
    'dragging through several tabs commits only the final one in RTL',
    (tester) async {
      final selected = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Directionality(
              textDirection: TextDirection.rtl,
              child: StatefulBuilder(
                builder: (_, update) => LiquidNavigation(
                  index: selected.lastOrNull ?? 0,
                  onSelected: (index) => update(() => selected.add(index)),
                  children: [
                    for (var i = 0; i < 4; i++)
                      SizedBox(height: 48, child: Center(child: Text('$i'))),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final drag = await tester.startGesture(tester.getCenter(find.text('0')));
      for (final name in ['1', '2', '3', '2']) {
        await drag.moveTo(tester.getCenter(find.text(name)));
        await tester.pump();
        expect(selected, isEmpty);
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(selected, [2]);
    },
  );

  testWidgets('iOS Material routes still support swipe to go back', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: Text('home')),
        ),
      );
      Navigator.of(tester.element(find.text('home'))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('detail')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('detail'), findsOneWidget);
      final gesture = await tester.startGesture(const Offset(1, 200));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(640, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(find.text('detail'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
