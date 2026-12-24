import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/slot_times_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _Fixture {
  _Fixture(this.store, this.prefs, this.credentials);
  final SettingsStore store;
  final SharedPreferences prefs;
  final FakeCredentialStore credentials;
}

Future<_Fixture> _fixture() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final credentials = FakeCredentialStore()
    ..account = 'tester'
    ..password = 'secret';
  final store = SettingsStore(prefs, credentials);
  await store.load();
  await store.saveSetup(account: 'tester', password: 'secret', roomNo: '1001');
  return _Fixture(store, prefs, credentials);
}

ScheduleData _schedule(List<Course> courses) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.defaults,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime(2026, 9, 1),
);

Future<void> _open(WidgetTester tester, SettingsStore store) async {
  tester.view.physicalSize = const Size(430, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsStore>.value(
      value: store,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const SlotTimesPage(),
                  ),
                ),
                child: const Text('打开节次时间表'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('打开节次时间表'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    150,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

String _time(WidgetTester tester, int index) {
  final field = find.byKey(ValueKey('slot-time-$index'));
  return tester.widget<TextFormField>(field).controller!.text;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('adds a row, validates and persists the custom timetable after restart', (
    tester,
  ) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await _open(tester, f.store);
    expect(_time(tester, 0), '08:35-09:55');
    expect(find.text('第 1-2 节'), findsOneWidget);

    await _scrollTo(tester, find.byKey(const ValueKey('slot-add-row')));
    await tester.tap(find.byKey(const ValueKey('slot-add-row')));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const ValueKey('slot-time-6')));
    expect(_time(tester, 6), '19:45-21:05');
    expect(find.text('第 13-14 节'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('slot-time-6')), '19:50-21:10');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsNothing);
    expect(find.text('已保存节次时间表'), findsOneWidget);
    expect(f.store.schedulePreferences.mode, BellMode.custom);
    final slots = f.store.schedulePreferences.customSlots!;
    expect(slots, hasLength(7));
    expect(slots.last.label, '13-14节');
    expect(slots.last.sections, [13, 14]);
    expect(slots.last.timeRange, '19:50-21:10');
    expect(f.store.effectiveSlots, hasLength(7));
    expect(f.store.effectiveSlots.last.timeRange, '19:50-21:10');

    // 重启后仍保留。
    final reloaded = SettingsStore(f.prefs, f.credentials);
    await reloaded.load();
    expect(reloaded.schedulePreferences.customSlots, hasLength(7));
    expect(reloaded.schedulePreferences.customSlots!.last.timeRange, '19:50-21:10');
    expect(reloaded.effectiveSlots.last.sections, [13, 14]);
    reloaded.dispose();
  });

  testWidgets('rejects malformed, reversed and overlapping times without saving', (
    tester,
  ) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await _open(tester, f.store);

    await tester.enterText(find.byKey(const ValueKey('slot-time-1')), '10:00-09:00');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsOneWidget);
    expect(find.text('请填写有效时段，开始须早于结束，如 08:35-09:55'), findsOneWidget);

    // 相邻行重叠：3-4 节开始时间 09:30 早于 1-2 节结束时间 09:55。
    await tester.enterText(find.byKey(const ValueKey('slot-time-1')), '09:30-10:30');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsOneWidget);
    expect(find.textContaining('开始时间早于上一行（1-2节）的结束时间'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('slot-time-1')), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写时间，如 08:35-09:55'), findsOneWidget);
    expect(f.store.schedulePreferences.customSlots, isNull);
    expect(f.store.schedulePreferences.mode, BellMode.school);
  });

  testWidgets('deleting referenced rows is blocked with course names, unreferenced rows renumber', (
    tester,
  ) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await f.store.saveSchedule(_schedule(const [
      Course(
        name: '英语',
        day: 1,
        sections: [5, 6],
        weeks: [1],
        timeRange: '12:35-13:55',
      ),
    ]));
    await _open(tester, f.store);

    await _scrollTo(tester, find.byKey(const ValueKey('slot-delete-2')));
    await tester.tap(find.byKey(const ValueKey('slot-delete-2')));
    await tester.pumpAndSettle();
    expect(find.text('无法删除该节次'), findsOneWidget);
    expect(find.textContaining('第 5-6 节被 1 门课程引用（英语）'), findsOneWidget);
    expect(find.textContaining('请先在课表中删除或修改这些课程'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('无法删除该节次'), findsNothing);
    expect(find.byKey(const ValueKey('slot-time-2')), findsOneWidget);

    // 11-12 节没有被课程引用，可以删除并自动连续重编号。
    await _scrollTo(tester, find.byKey(const ValueKey('slot-delete-5')));
    await tester.tap(find.byKey(const ValueKey('slot-delete-5')));
    await tester.pumpAndSettle();
    expect(find.text('无法删除该节次'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsNothing);
    final slots = f.store.schedulePreferences.customSlots!;
    expect(slots, hasLength(5));
    expect(slots.expand((s) => s.sections).toList(), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    expect(slots.last.label, '9-10节');
    expect(slots.last.timeRange, '15:45-17:05');
    expect(f.store.schedule!.courses.single.sections, [5, 6]);
    expect(f.store.schedule!.courses.single.timeRange, '12:35-13:55');
  });

  testWidgets('the last remaining row cannot be deleted', (tester) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await f.store.saveSchedulePreferences(
      const SchedulePreferences(
        mode: BellMode.custom,
        customSlots: [
          ScheduleSlot(label: '第1节', sections: [1], timeRange: '08:35-09:55'),
        ],
      ),
    );
    await _open(tester, f.store);
    expect(_time(tester, 0), '08:35-09:55');
    await tester.tap(find.byKey(const ValueKey('slot-delete-0')));
    await tester.pumpAndSettle();
    expect(find.text('至少保留 1 个节次'), findsOneWidget);
    expect(find.byKey(const ValueKey('slot-time-0')), findsOneWidget);
  });

  testWidgets('reordering asks for confirmation and renumbers references', (tester) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await f.store.saveSchedule(_schedule(const [
      Course(
        name: '早课',
        day: 1,
        sections: [1, 2],
        weeks: [1],
        timeRange: '08:35-09:55',
      ),
    ]));
    await _open(tester, f.store);

    await tester.tap(find.byKey(const ValueKey('slot-down-0')));
    await tester.pumpAndSettle();
    expect(find.text('调整节次顺序'), findsOneWidget);
    expect(find.textContaining('已有课程所在节次对应的时间将按新顺序变化'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(_time(tester, 0), '08:35-09:55');

    await tester.tap(find.byKey(const ValueKey('slot-down-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(_time(tester, 0), '10:10-11:30');
    expect(_time(tester, 1), '08:35-09:55');
    expect(find.text('第 1-2 节'), findsWidgets);

    // 顺序变化后时间必须仍按行递增且不重叠，保存前给出明确提示。
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsOneWidget);
    expect(find.textContaining('的开始时间早于上一行'), findsOneWidget);
    expect(f.store.schedulePreferences.customSlots, isNull);

    await tester.enterText(find.byKey(const ValueKey('slot-time-1')), '11:40-12:00');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SlotTimesPage), findsNothing);
    final slots = f.store.schedulePreferences.customSlots!;
    expect(slots.take(2).map((s) => s.timeRange), ['10:10-11:30', '11:40-12:00']);
    expect(slots.take(2).map((s) => s.sections), [
      [1, 2],
      [3, 4],
    ]);
    expect(f.store.schedule!.courses.single.timeRange, '10:10-11:30');
  });

  testWidgets('reducing a referenced row section count is blocked', (tester) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await f.store.saveSchedule(_schedule(const [
      Course(
        name: '晚课',
        day: 1,
        sections: [11, 12],
        weeks: [1],
        timeRange: '18:15-19:35',
      ),
    ]));
    await _open(tester, f.store);
    await _scrollTo(tester, find.byKey(const ValueKey('slot-time-5')));
    final dropdowns = find.byType(DropdownButton<int>);
    expect(dropdowns, findsNWidgets(6));
    await tester.tap(dropdowns.at(5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每行 1 节').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('无法删除该节次'), findsOneWidget);
    expect(find.textContaining('减少节数会移除第 12 节，共有 1 门课程正在使用相关节次（晚课）'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<int>>(dropdowns.at(5)).value, 2);
    expect(f.store.schedulePreferences.customSlots, isNull);
  });

  testWidgets('restore defaults brings back the built-in six rows after saving', (
    tester,
  ) async {
    final f = await _fixture();
    addTearDown(f.store.dispose);
    await f.store.saveSchedulePreferences(
      const SchedulePreferences(
        mode: BellMode.custom,
        customSlots: [
          ScheduleSlot(label: '1-2节', sections: [1, 2], timeRange: '09:00-10:20'),
        ],
      ),
    );
    await _open(tester, f.store);
    expect(_time(tester, 0), '09:00-10:20');
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已恢复默认时间表'), findsOneWidget);
    expect(_time(tester, 0), '08:35-09:55');
    await _scrollTo(tester, find.byKey(const ValueKey('slot-time-5')));
    expect(_time(tester, 5), '18:15-19:35');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final slots = f.store.schedulePreferences.customSlots!;
    expect(slots, hasLength(6));
    expect(slots.map((s) => s.timeRange), ScheduleSlot.defaults.map((s) => s.timeRange));
    expect(slots.map((s) => s.sections), ScheduleSlot.defaults.map((s) => s.sections));
    expect(f.store.effectiveSlots.first.timeRange, '08:35-09:55');
    expect(f.store.effectiveSlots.last.timeRange, '18:15-19:35');
  });
}
