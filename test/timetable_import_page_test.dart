import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/schedule/timetable_image_parser.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/timetable_import.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

Map<String, dynamic> _fixture() => jsonDecode(
  File('fixtures/expected_timetable.json').readAsStringSync(),
) as Map<String, dynamic>;

String _rawWeeks(Map<String, dynamic> course) {
  final weeks = (course['weeksList'] as List).cast<int>()..sort();
  switch (course['weeksType']) {
    case 'all':
      return '${weeks.first}-${weeks.last}周';
    case 'odd':
      return '${weeks.first}-${weeks.last}周(单)';
    case 'even':
      return '${weeks.first}-${weeks.last}周(双)';
    default:
      final runs = <List<int>>[];
      for (final week in weeks) {
        if (runs.isEmpty || week != runs.last.last + 1) {
          runs.add([week]);
        } else {
          runs.last.add(week);
        }
      }
      return runs
          .map(
            (run) => run.length == 1
                ? '${run.first}周'
                : '${run.first}-${run.last}周',
          )
          .join(',');
  }
}

TimetableParseResult _result() {
  final data = _fixture();
  final times = (data['slotTimes'] as Map).cast<String, dynamic>();
  final courses = <ImportedCourse>[];
  for (final raw in (data['courses'] as List).cast<Map<String, dynamic>>()) {
    final sections = raw['sections'] as String;
    final parts = sections.split('-').map(int.parse).toList();
    final name = raw['name'] as String;
    final group = RegExp(r'Group\s*([0-9]+)').firstMatch(name);
    final type = raw['weeksType'] as String;
    final slot = (times[sections] as Map).cast<String, dynamic>();
    courses.add(
      ImportedCourse(
        name: name,
        teacher: raw['teacher'] as String,
        room: raw['location'] as String,
        day: raw['weekday'] as int,
        firstSection: parts.first,
        lastSection: parts.last,
        weeks: (raw['weeksList'] as List).cast<int>(),
        rawWeeks: _rawWeeks(raw),
        rawText: name,
        hours: '48',
        credits: '3.0',
        note: group != null
            ? '分组课，Group${group.group(1)}'
            : type == 'odd'
            ? '仅单周'
            : type == 'even'
            ? '仅双周'
            : '',
        timeRange: '${slot['start']}-${slot['end']}',
        timeAutoFilled: true,
        isGroup: group != null,
      ),
    );
  }
  final semester = (data['semester'] as Map).cast<String, dynamic>();
  DateTime? date(String key) => DateTime.tryParse('${semester[key] ?? ''}');
  return TimetableParseResult(
    courses: courses,
    semester: ImportedSemester(
      name: '${semester['name']}',
      startDate: date('startDate'),
      endDate: date('endDate'),
      totalWeeks: (semester['totalWeeks'] as num?)?.toInt() ?? 20,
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
  return store;
}

Widget _app(SettingsStore store, Widget home) => ChangeNotifierProvider.value(
  value: store,
  child: MaterialApp(theme: AppTheme.light(), home: home),
);

Future<void> _openImportPage(
  WidgetTester tester, {
  required SettingsStore store,
  required TimetableParseResult result,
}) async {
  tester.view.physicalSize = const Size(1290, 2790);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      store,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<bool>(
                  builder: (_) => TimetableImportPage(result: result),
                ),
              ),
              child: const Text('打开识别结果'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开识别结果'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('preview shows 20 courses, semester, groups and auto-fill status', (
    tester,
  ) async {
    final store = await _store();
    await _openImportPage(tester, store: store, result: _result());
    expect(find.text('识别结果'), findsOneWidget);
    expect(find.textContaining('共识别到 20 门课程'), findsOneWidget);
    expect(find.textContaining('2026-2027年第1学期'), findsOneWidget);
    expect(find.textContaining('共 20 周'), findsOneWidget);
    expect(find.textContaining('已自动填充时间'), findsWidgets);
    expect(find.textContaining('有 2 门分组课，请选择你所在的组'), findsOneWidget);
    expect(find.text('导入 (20)'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.textContaining('这是分组课，请选择你所在的组'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('这是分组课，请选择你所在的组'), findsWidgets);
    // Thursday chemistry is split by teacher/week set, not merged.
    await tester.scrollUntilVisible(
      find.textContaining('9-14周,17-18周'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('9-14周,17-18周'), findsWidgets);
    expect(find.textContaining('12:35-13:55'), findsWidgets);
  });

  testWidgets('editing and deleting one candidate affects only the preview list', (
    tester,
  ) async {
    final store = await _store();
    await _openImportPage(tester, store: store, result: _result());
    await tester.tap(find.byKey(const ValueKey('import-edit-0')));
    await tester.pumpAndSettle();
    expect(find.text('修改课程'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), '新教师');
    await tester.enterText(find.byType(TextFormField).at(2), '新教室');
    await tester.enterText(find.byType(TextFormField).at(4), '09:05-10:25');
    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();
    expect(find.textContaining('09:05-10:25'), findsOneWidget);
    expect(find.textContaining('新教师'), findsOneWidget);
    expect(find.textContaining('新教室'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('import-delete-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('共识别到 19 门课程'), findsOneWidget);
    expect(find.text('导入 (19)'), findsOneWidget);
    expect(store.schedule, isNull, reason: 'preview must not write before import');
  });

  testWidgets('low-confidence fields are highlighted and can be corrected', (
    tester,
  ) async {
    final store = await _store();
    final source = _result();
    source.courses[0].reviewFields.addAll({
      ImportedCourse.fieldTeacher,
      ImportedCourse.fieldWeeks,
    });
    await _openImportPage(tester, store: store, result: source);
    expect(find.textContaining('含低置信度字段'), findsOneWidget);
    expect(find.textContaining('需人工确认：教师、周次'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-edit-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('请确认'), findsWidgets);
    await tester.enterText(find.byType(TextFormField).at(1), '新教师');
    await tester.enterText(find.byType(TextFormField).at(3), '3-18周(双)');
    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需人工确认：教师、周次'), findsNothing);
  });

  testWidgets('importing all 20 candidates writes timed courses and 20 weeks', (
    tester,
  ) async {
    final store = await _store();
    await _openImportPage(tester, store: store, result: _result());
    await tester.tap(find.text('导入所选 20 门课程'));
    await tester.pumpAndSettle();
    expect(find.text('识别结果'), findsNothing);
    expect(store.schedule, isNotNull);
    expect(store.schedule!.courses.length, 20);
    expect(store.schedule!.courses.every((c) => c.timeRange.isNotEmpty), isTrue);
    expect(store.maxWeek, 20);
    expect(store.semesterStart, DateTime(2026, 9, 7));
    expect(store.semesterEnd, DateTime(2027, 1, 24));
    expect(store.semesterTotalWeeks, 20);
    final writing = store.schedule!.courses.firstWhere(
      (c) => c.name.contains('写作'),
    );
    expect(writing.timeRange, '12:35-13:55');
    final health = store.schedule!.courses.firstWhere(
      (c) => c.name == '心理健康教育',
    );
    expect(health.timeRange, '08:35-09:55');
  });
}
