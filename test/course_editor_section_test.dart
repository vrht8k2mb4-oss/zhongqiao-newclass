import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/schedule_tools.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _Host extends StatelessWidget {
  const _Host({this.course});
  final Course? course;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () => openScheduleEditor(
          context,
          week: 1,
          day: 1,
          course: course,
        ),
        child: const Text('打开编辑器'),
      ),
    ),
  );
}

Future<SettingsStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final credentials = FakeCredentialStore()
    ..account = 'tester'
    ..password = 'secret';
  final store = SettingsStore(prefs, credentials);
  await store.load();
  await store.saveSetup(account: 'tester', password: 'secret', roomNo: '1001');
  return store;
}

Future<void> _pumpEditor(WidgetTester tester, SettingsStore store, {Course? course}) async {
  tester.view.physicalSize = const Size(430, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsStore>.value(
      value: store,
      child: MaterialApp(home: _Host(course: course)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('打开编辑器'));
  await tester.pumpAndSettle();
}

// 表单里共有三个 DropdownButton<int>：0 星期、1 开始节次、2 结束节次。
Finder get _dropdowns => find.byType(DropdownButton<int>);

int? _value(WidgetTester tester, int index) =>
    tester.widget<DropdownButton<int>>(_dropdowns.at(index)).value;

List<int?> _items(WidgetTester tester, int index) => tester
    .widget<DropdownButton<int>>(_dropdowns.at(index))
    .items!
    .map((item) => item.value)
    .toList();

Future<void> _pick(WidgetTester tester, int index, int section) async {
  await tester.tap(_dropdowns.at(index));
  await tester.pumpAndSettle();
  await tester.tap(find.text('第 $section 节').hitTestable().last);
  await tester.pumpAndSettle();
}

String _timeText(WidgetTester tester) {
  final field = find.byType(TextFormField).at(1);
  return tester.widget<TextFormField>(field).controller!.text;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('changing start section auto sets end to start + 1 and keeps manual end', (
    tester,
  ) async {
    final store = await _store();
    addTearDown(store.dispose);
    await _pumpEditor(tester, store);
    expect(find.text('添加课程或活动'), findsOneWidget);
    expect(_value(tester, 1), 1);
    expect(_value(tester, 2), 2);
    expect(_items(tester, 1), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
    expect(_items(tester, 2), [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
    expect(_timeText(tester), '08:35-09:55');

    // 修改开始节次：结束节次自动变为开始节次 + 1。
    await _pick(tester, 1, 3);
    expect(_value(tester, 1), 3);
    expect(_value(tester, 2), 4);
    expect(_timeText(tester), '10:10-11:30');

    // 用户手动修改结束节次后保留手动值。
    await _pick(tester, 2, 7);
    expect(_value(tester, 1), 3);
    expect(_value(tester, 2), 7);
    expect(_timeText(tester), '10:10-15:30');

    // 再次修改开始节次时重新触发联动。
    await _pick(tester, 1, 5);
    expect(_value(tester, 1), 5);
    expect(_value(tester, 2), 6);
    expect(_timeText(tester), '12:35-13:55');

    await tester.enterText(find.byType(TextFormField).at(0), '自习');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('添加课程或活动'), findsNothing);
    final saved = store.edits.added.values.single;
    expect(saved.name, '自习');
    expect(saved.sections, [5, 6]);
    expect(saved.timeLabel, '第5-6节');
    expect(store.schedule!.courses.single.sections, [5, 6]);
    expect(store.schedule!.courses.single.timeRange, '12:35-13:55');
  });

  testWidgets('start section excludes the maximum and end sections are limited to the timetable', (
    tester,
  ) async {
    final store = await _store();
    addTearDown(store.dispose);
    await _pumpEditor(tester, store);
    // 最大节次 12 不能作为开始节次。
    await _pick(tester, 1, 11);
    expect(_value(tester, 1), 11);
    expect(_value(tester, 2), 12);
    expect(_items(tester, 2), [12], reason: '结束节次不得超过当前时间表最大节次');
    expect(_timeText(tester), '18:15-19:35');
    await tester.enterText(find.byType(TextFormField).at(0), '晚课');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('添加课程或活动'), findsNothing);
    expect(store.edits.added.values.single.sections, [11, 12]);
  });

  testWidgets('editing an existing course does not overwrite its end section', (
    tester,
  ) async {
    final store = await _store();
    addTearDown(store.dispose);
    final schedule = ScheduleData(
      semester: '2026-2027-1',
      timeModeId: '',
      weekdays: ScheduleData.weekdayNames,
      slots: ScheduleSlot.defaults,
      courses: const [
        Course(
          name: '实验课',
          day: 1,
          sections: [3, 5],
          weeks: [1, 2],
          timeRange: '10:10-13:55',
        ),
      ],
      notes: const [],
      fetchedAt: DateTime(2026, 9, 1),
    );
    await store.saveSchedule(schedule);
    final course = store.schedule!.courses.single;
    await _pumpEditor(tester, store, course: course);
    expect(find.text('编辑全部周次'), findsOneWidget);
    expect(_value(tester, 1), 3);
    expect(_value(tester, 2), 5, reason: '打开编辑页不能把原结束节次 5 改成 4');
    expect(_timeText(tester), '10:10-13:55');

    await tester.enterText(find.byType(TextFormField).at(0), '实验课（改）');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('编辑全部周次'), findsNothing);
    expect(store.edits.added, isEmpty);
    expect(store.edits.changedIds, [course.editId]);
    final updated = store.schedule!.courses.single;
    expect(updated.name, '实验课（改）');
    expect(updated.sections, [3, 5]);
    expect(updated.timeRange, '10:10-13:55');
  });

  testWidgets('a single-section timetable blocks adding a course with clear hints', (
    tester,
  ) async {
    final store = await _store();
    addTearDown(store.dispose);
    await store.saveSchedulePreferences(
      const SchedulePreferences(
        mode: BellMode.custom,
        customSlots: [
          ScheduleSlot(label: '第1节', sections: [1], timeRange: '08:35-09:55'),
        ],
      ),
    );
    await _pumpEditor(tester, store);
    expect(_items(tester, 1), isEmpty);
    expect(_items(tester, 2), isEmpty);
    expect(find.text('节次时间表至少需要 2 个节次才能添加课程'), findsOneWidget);
    expect(find.text('开始节次已是最后一节，请先调小开始节次'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), '无法保存');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('添加课程或活动'), findsOneWidget);
    expect(find.text('请选择可用的开始节次'), findsOneWidget);
    expect(find.text('请选择大于开始节次的结束节次'), findsOneWidget);
    expect(store.edits.isEmpty, isTrue);
  });

  testWidgets('custom timetable drives section options and default clock times', (
    tester,
  ) async {
    final store = await _store();
    addTearDown(store.dispose);
    await store.saveSchedulePreferences(
      const SchedulePreferences(
        mode: BellMode.custom,
        customSlots: [
          ScheduleSlot(label: '1-2节', sections: [1, 2], timeRange: '09:00-10:20'),
          ScheduleSlot(label: '3-4节', sections: [3, 4], timeRange: '10:30-11:50'),
        ],
      ),
    );
    await _pumpEditor(tester, store);
    expect(_items(tester, 1), [1, 2, 3]);
    expect(_items(tester, 2), [2, 3, 4]);
    expect(_timeText(tester), '09:00-10:20');
    await _pick(tester, 1, 3);
    expect(_value(tester, 2), 4);
    expect(_timeText(tester), '10:30-11:50');
    await tester.enterText(find.byType(TextFormField).at(0), '晚自习');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final saved = store.edits.added.values.single;
    expect(saved.sections, [3, 4]);
    expect(store.schedule!.courses.single.timeRange, '10:30-11:50');
  });
}
