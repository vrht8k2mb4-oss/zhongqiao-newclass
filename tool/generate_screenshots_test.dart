// Generates the review screenshots used in the delivery notes.
//
// Run explicitly from the project root (it is intentionally outside `test/`
// so the regular test suite does not depend on golden images or local fonts):
//
//   flutter test --no-pub --update-goldens tool/generate_screenshots_test.dart
//
// On Windows the test loads SimHei as a fallback text face so Chinese labels
// are readable. These are Flutter-rendered screenshots from the current tree;
// the iOS 26 system glass / UITabBar chrome itself cannot be rendered on
// Windows and must be verified on a Mac or iPhone.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/schedule/timetable_image_parser.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/timetable_import.dart';
import 'package:newclass/features/settings/about_page.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/fakes.dart';

const _screenshotFont = 'ScreenshotSans';

Future<void> _loadFonts() async {
  // Material Icons are not automatically registered by every `flutter test`
  // invocation; load the copy from the test asset bundle explicitly.
  for (final iconPath in [
    'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
  ]) {
    final iconFile = File(iconPath);
    if (!iconFile.existsSync()) continue;
    final loader = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(Uint8List.fromList(iconFile.readAsBytesSync())),
        ),
      );
    await loader.load();
  }
  final candidates = [
    r'C:\Windows\Fonts\simhei.ttf',
    r'C:\Windows\Fonts\msyh.ttf',
    '/System/Library/Fonts/PingFang.ttc',
  ];
  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    for (final family in [_screenshotFont, 'Roboto', 'Ahem']) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
      await loader.load();
    }
    return;
  }
}

ThemeData _theme() {
  final base = AppTheme.light();
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: _screenshotFont),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: _screenshotFont),
  );
}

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

Future<SettingsStore> _seedStore() async {
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final credentials = FakeCredentialStore()
    ..account = '2026123456'
    ..password = 'secret';
  final store = SettingsStore(prefs, credentials);
  await store.load();
  await store.saveSetup(
    account: '2026123456',
    password: 'secret',
  );
  var edits = store.edits;
  final data = _fixture();
  final times = (data['slotTimes'] as Map).cast<String, dynamic>();
  for (final raw in (data['courses'] as List).cast<Map<String, dynamic>>()) {
    final sections = raw['sections'] as String;
    final parts = sections.split('-').map(int.parse).toList();
    final slot = (times[sections] as Map).cast<String, dynamic>();
    final name = raw['name'] as String;
    final group = RegExp(r'Group\s*([0-9]+)').firstMatch(name);
    final type = raw['weeksType'] as String;
    edits = edits.add(
      Course(
        name: name,
        teacher: raw['teacher'] as String,
        room: raw['location'] as String,
        day: raw['weekday'] as int,
        sections: [
          for (var section = parts.first; section <= parts.last; section++)
            section,
        ],
        weeks: (raw['weeksList'] as List).cast<int>(),
        rawWeeks: _rawWeeks(raw),
        timeRange: '${slot['start']}-${slot['end']}',
        timeLabel: parts.first == parts.last
            ? '第${parts.first}节'
            : '第${parts.first}-${parts.last}节',
        note: group != null
            ? '分组课，Group${group.group(1)}'
            : type == 'odd'
            ? '仅单周'
            : type == 'even'
            ? '仅双周'
            : '',
      ),
    );
  }
  await store.saveImportedEdits(
    edits,
    semesterId: '2026-2027-1',
    semesterStart: DateTime(2026, 9, 7),
    semesterEnd: DateTime(2027, 1, 24),
    totalWeeks: 20,
  );
  return store;
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required SettingsStore store,
  DateTime? now,
}) async {
  tester.view.physicalSize = const Size(860, 1864);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final widgets = WidgetPublisher(enabled: false);
  final electricityApi = ElectricityApi(
    client: MockClient((_) async => http.Response('unavailable', 500)),
    baseUrl: 'https://example.test/epay/wxpage/wanxiao',
  );
  addTearDown(electricityApi.close);
  await tester.pumpWidget(
    NewClassApp(
      store: store,
      electricityService: ElectricityService(
        api: electricityApi,
        store: store,
        widgets: widgets,
      ),
      scheduleService: ScheduleService(store: store, widgets: widgets),
      widgets: widgets,
      enablePlatformServices: false,
      now: () => now ?? DateTime(2026, 9, 24, 10),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets('preview confirmation', (tester) async {
    tester.view.physicalSize = const Size(860, 1864);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          home: TimetableImportPage(result: _result()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/01_preview_confirmation.png'),
    );
  });

  testWidgets('preview group courses', (tester) async {
    tester.view.physicalSize = const Size(860, 1864);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          home: TimetableImportPage(result: _result()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('这是分组课，请选择你所在的组'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/02_preview_group_warning.png'),
    );
  });

  testWidgets('imported week 3 timetable with packed times and bottom tabs', (
    tester,
  ) async {
    final store = await _seedStore();
    await _pumpApp(tester, store: store);
    await tester.tap(find.byKey(const ValueKey('main-week')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 3 周'), findsWidgets);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/03_week3_imported_timetable.png'),
    );
  });

  testWidgets('about page', (tester) async {
    tester.view.physicalSize = const Size(860, 1864);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme(),
        home: const AboutPage(),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/04_about_page.png'),
    );
  });

  testWidgets('delete all courses confirmation', (tester) async {
    final store = await _seedStore();
    await _pumpApp(tester, store: store);
    await tester.tap(find.byKey(const ValueKey('main-settings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('delete-all-courses-row')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('delete-all-courses-row')));
    await tester.pumpAndSettle();
    expect(find.text('删除全部课程？'), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/05_delete_all_confirmation.png'),
    );
  });
}
