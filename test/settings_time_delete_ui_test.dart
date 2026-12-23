import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/settings/settings_screen.dart';
import 'package:newclass/features/schedule/slot_times_page.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

Course _course(
  String name, {
  int day = 1,
  List<int> sections = const [5, 6],
  String timeRange = '',
}) => Course(
  name: name,
  day: day,
  sections: sections,
  weeks: const [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18],
  timeRange: timeRange,
  room: '教学楼 101',
  teacher: '老师',
);

Future<SettingsStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final credentials = FakeCredentialStore()
    ..account = 'tester'
    ..password = 'secret';
  final store = SettingsStore(prefs, credentials);
  await store.load();
  return store;
}

Future<void> _seedImported(SettingsStore store) async {
  var edits = store.edits.add(_course('英语 I：写作', sections: [5, 6]));
  edits = edits.add(
    _course('心理健康教育', day: 4, sections: [1, 2]),
  );
  await store.saveImportedEdits(
    edits,
    semesterId: '2026-2027-1',
    semesterStart: DateTime(2026, 9, 7),
    semesterEnd: DateTime(2027, 1, 24),
    totalWeeks: 20,
  );
}

Future<void> _pumpSettings(WidgetTester tester, SettingsStore store) async {
  tester.view.physicalSize = const Size(1290, 2790);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        Provider.value(value: WidgetPublisher(enabled: false)),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: SettingsScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    350,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('delete all uses an explicit confirmation and restores from backup', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('newclass/native'),
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('newclass/native'),
        null,
      ),
    );
    final store = await _store();
    await _seedImported(store);
    expect(store.schedule!.courses.length, 2);
    await _pumpSettings(tester, store);

    final row = find.byKey(const ValueKey('delete-all-courses-row'));
    await _scrollTo(tester, row);
    expect(find.text('删除全部课程'), findsOneWidget);
    expect(find.textContaining('将删除当前全部 2 门课程及其提醒'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('删除全部课程？'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('将删除当前全部 2 门课程及其提醒'),
      ),
      findsOneWidget,
    );
    expect(find.text('删除全部'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(store.schedule!.courses.length, 2, reason: 'cancel has not happened yet');

    await tester.tap(find.byKey(const ValueKey('delete-all-courses-confirm')));
    await tester.pumpAndSettle();
    expect(store.schedule, isNull);
    expect(store.deleteAllBackup, isNotNull);
    expect(find.textContaining('已删除全部 2 门课程，已自动备份'), findsOneWidget);
    expect(find.text('恢复删除前的课表'), findsOneWidget);
    expect(find.textContaining('2 门 · '), findsOneWidget);

    await tester.tap(find.text('恢复删除前的课表'));
    await tester.pumpAndSettle();
    expect(find.text('恢复删除前的课表？'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('restore-deleted-courses-confirm')),
    );
    await tester.pumpAndSettle();
    expect(store.deleteAllBackup, isNull);
    expect(store.schedule!.courses.length, 2);
    expect(find.textContaining('已恢复删除前的课表'), findsOneWidget);
    for (final course in store.schedule!.courses) {
      expect(course.timeRange, isNotEmpty);
    }
  });

  testWidgets('legacy missing times can be backfilled from Settings', (
    tester,
  ) async {
    final store = await _store();
    final data = ScheduleData(
      semester: '2025-2026-1',
      timeModeId: 'legacy',
      weekdays: ScheduleData.weekdayNames,
      slots: ScheduleSlot.defaults,
      courses: [
        _course('旧课程', sections: [1, 2]),
        _course('已有时刻', day: 2, sections: [3, 4], timeRange: '09:05-10:25'),
      ],
      notes: const [],
      fetchedAt: DateTime(2025, 9, 1, 8),
      weekCount: 20,
    );
    await store.saveSchedule(data);
    expect(store.missingTimeCount, 1);
    expect(store.schedule!.courses.first.timeRange, '08:35-09:55');
    await _pumpSettings(tester, store);

    await _scrollTo(tester, find.text('按节次补全时间'));
    expect(find.text('1 门待补全'), findsOneWidget);
    await tester.tap(find.text('按节次补全时间'));
    await tester.pumpAndSettle();
    expect(store.missingTimeCount, 0);
    expect(find.textContaining('已按节次为 1 门课程补全时间'), findsOneWidget);
    expect(find.text('无需补全'), findsOneWidget);
  });

  testWidgets('section timetable editor persists times and updates auto courses', (
    tester,
  ) async {
    final store = await _store();
    await _seedImported(store);
    await _pumpSettings(tester, store);
    await _scrollTo(tester, find.text('节次时间表'));
    expect(find.textContaining('1-2节 08:35-09:55'), findsOneWidget);
    await tester.tap(find.text('节次时间表'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsOneWidget);
    expect(find.text('节次时间表'), findsWidgets);
    await tester.enterText(
      find.byKey(const ValueKey('slot-time-1-2')),
      '08:40-10:00',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsNothing);
    expect(store.schedulePreferences.mode.name, 'custom');
    expect(store.schedule!.slots.first.timeRange, '08:40-10:00');
    expect(
      store.schedule!.courses
          .firstWhere((course) => course.name == '心理健康教育')
          .timeRange,
      '08:40-10:00',
    );
    expect(find.textContaining('1-2节 08:40-10:00'), findsOneWidget);
  });
}
