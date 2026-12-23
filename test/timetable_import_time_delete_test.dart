import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/schedule/schedule_export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _allWeeks = [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18];

Course _course(
  String name, {
  int day = 1,
  List<int> sections = const [5, 6],
  List<int> weeks = _allWeeks,
  String timeRange = '',
  String teacher = '',
  String room = '',
}) => Course(
  name: name,
  day: day,
  sections: sections,
  weeks: weeks,
  timeRange: timeRange,
  teacher: teacher,
  room: room,
);

ScheduleData _legacyData() => ScheduleData(
  semester: '2025-2026-1',
  timeModeId: 'legacy',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.defaults,
  courses: [
    _course('历史课程', sections: [1, 2], room: '10-101', teacher: '王老师'),
    _course(
      '已有时刻课程',
      day: 2,
      sections: [3, 4],
      timeRange: '09:05-10:25',
    ),
  ],
  notes: const [],
  fetchedAt: DateTime(2025, 9, 1, 8),
  weekCount: 20,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late SettingsStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore()
      ..account = 'tester'
      ..password = 'secret';
    store = SettingsStore(prefs, credentials);
    await store.load();
  });

  test('defaults match the Zhongqiao timetable and remain editable', () {
    expect(
      {
        for (final slot in ScheduleSlot.defaults)
          slot.sections.join('-'): slot.timeRange,
      },
      {
        '1-2': '08:35-09:55',
        '3-4': '10:10-11:30',
        '5-6': '12:35-13:55',
        '7-8': '14:10-15:30',
        '9-10': '15:45-17:05',
        '11-12': '18:15-19:35',
      },
    );
    expect(ScheduleSlot.withDefaults(const []).length, 6);
    expect(ScheduleSlot.withDefaults(null).length, 6);
    expect(ScheduleSlot.rangeFor(const [], const [1, 2]), '08:35-09:55');
    expect(ScheduleSlot.rangeFor(const [], const [5, 6]), '12:35-13:55');
    expect(
      SchedulePreferences.baseSlots(null).length,
      6,
      reason: 'the fallback schedule must include 11-12 too',
    );
  });

  test('import applies clock times, a 20-week term, widgets and calendar', () async {
    var edits = store.edits;
    edits = edits.add(
      _course('英语 I：写作', sections: [5, 6], room: '10-304', teacher: 'Gregory Houser'),
    );
    edits = edits.add(
      _course('心理健康教育', day: 4, sections: [1, 2], room: '10-405', teacher: '王田震'),
    );
    edits = edits.add(
      _course(
        '大学信息技术',
        sections: [3, 4],
        weeks: [4, 6, 8, 10, 12, 14, 16, 18],
        room: '35-311',
        teacher: '王红',
      ),
    );
    edits = edits.add(
      _course(
        '单独时间课程',
        day: 5,
        sections: [7, 8],
        timeRange: '14:20-15:40',
      ),
    );
    await store.saveImportedEdits(
      edits,
      semesterId: '2026-2027-1',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      totalWeeks: 20,
    );

    expect(store.schedule, isNotNull);
    expect(store.schedule!.semester, '2026-2027-1');
    expect(store.schedule!.courses.length, 4);
    expect(store.semesterStart, DateTime(2026, 9, 7));
    expect(store.semesterEnd, DateTime(2027, 1, 24));
    expect(store.semesterTotalWeeks, 20);
    expect(store.maxWeek, 20);
    expect(store.schedule!.courses.every((c) => c.timeRange.isNotEmpty), isTrue);
    final byName = {for (final c in store.schedule!.courses) c.name: c};
    expect(byName['英语 I：写作']!.timeRange, '12:35-13:55');
    expect(byName['心理健康教育']!.timeRange, '08:35-09:55');
    expect(byName['大学信息技术']!.timeRange, '10:10-11:30');
    expect(byName['单独时间课程']!.timeRange, '14:20-15:40');

    // Week 3 starts on Monday 2026-09-21. The widget gets the filled clocks.
    final widget = ScheduleWidgetData.build(
      schedule: store.schedule,
      semesterStart: store.semesterStart,
      now: DateTime(2026, 9, 24, 9),
    );
    expect(widget['week'], 3);
    expect(widget['maxWeek'], 20);
    final widgetCourses = (widget['courses'] as List)
        .cast<Map<String, dynamic>>();
    final writing = widgetCourses.firstWhere((c) => c['name'] == '英语 I：写作');
    expect(writing['startTime'], '12:35');
    expect(writing['endTime'], '13:55');
    final health = widgetCourses.firstWhere((c) => c['name'] == '心理健康教育');
    expect(health['startTime'], '08:35');
    expect(health['endTime'], '09:55');

    // Calendar exports use the same clocks; week 3 Monday 5-6 is 04:35Z-05:55Z.
    final ics = String.fromCharCodes(
      scheduleCalendar(
        store.schedule!,
        store.semesterStart!,
        now: DateTime.utc(2026, 9, 1),
      ),
    );
    expect(ics, contains('DTSTART:20260921T043500Z'));
    expect(ics, contains('DTEND:20260921T055500Z'));
    expect(ics, contains('DTSTART:20260924T003500Z'));
    expect(ics, contains('DTEND:20260924T015500Z'));

    // Reloading a fresh store keeps the imported term metadata.
    final reloaded = SettingsStore(prefs, credentials);
    await reloaded.load();
    expect(reloaded.maxWeek, 20);
    expect(reloaded.semesterStart, DateTime(2026, 9, 7));
    expect(reloaded.schedule!.courses.length, 4);
    expect(reloaded.schedule!.courses.every((c) => c.timeRange.isNotEmpty), isTrue);
  });

  test('editing the section timetable persists and updates auto-filled times', () async {
    var edits = store.edits.add(
      _course('英语 I：写作', sections: [5, 6], room: '10-304'),
    );
    edits = edits.add(
      _course('心理健康教育', day: 4, sections: [1, 2], room: '10-405'),
    );
    edits = edits.add(
      _course(
        '单独时间课程',
        day: 5,
        sections: [7, 8],
        timeRange: '14:20-15:40',
      ),
    );
    await store.saveImportedEdits(
      edits,
      semesterId: '2026-2027-1',
      semesterStart: DateTime(2026, 9, 7),
      totalWeeks: 20,
    );
    await store.saveSchedulePreferences(
      const SchedulePreferences(
        mode: BellMode.custom,
        profiles: {
          BellMode.custom: {
            '1,2': '08:40-10:00',
            '3,4': '10:10-11:30',
            '5,6': '12:35-13:55',
            '7,8': '14:10-15:30',
            '9,10': '15:45-17:05',
            '11,12': '18:15-19:35',
          },
        },
      ),
    );
    final byName = {for (final c in store.schedule!.courses) c.name: c};
    expect(byName['心理健康教育']!.timeRange, '08:40-10:00');
    expect(byName['英语 I：写作']!.timeRange, '12:35-13:55');
    expect(byName['单独时间课程']!.timeRange, '14:20-15:40');
    expect(store.schedule!.slots.first.timeRange, '08:40-10:00');

    final reloaded = SettingsStore(prefs, credentials);
    await reloaded.load();
    expect(reloaded.schedulePreferences.mode, BellMode.custom);
    expect(reloaded.schedule!.slots.first.timeRange, '08:40-10:00');
    expect(
      reloaded.schedule!.courses
          .firstWhere((c) => c.name == '心理健康教育')
          .timeRange,
      '08:40-10:00',
    );
  });

  test('legacy empty times display immediately and can be backfilled once', () async {
    await store.saveSchedule(_legacyData());
    expect(store.missingTimeCount, 1);
    final before = {
      for (final c in store.schedule!.courses) c.name: c.timeRange,
    };
    expect(before['历史课程'], '08:35-09:55');
    expect(before['已有时刻课程'], '09:05-10:25');

    final filled = await store.backfillMissingTimes();
    expect(filled, 1);
    expect(store.missingTimeCount, 0);
    expect(await store.backfillMissingTimes(), 0);
    final raw = store.edits
        .series(store.originalSchedule)
        .values
        .firstWhere((course) => course.name == '历史课程');
    expect(raw.timeRange, '08:35-09:55');
    expect(
      store.schedule!.courses.firstWhere((c) => c.name == '历史课程').timeRange,
      '08:35-09:55',
    );
  });

  test('a server schedule with a local addition deletes and restores atomically', () async {
    await store.saveSchedule(_legacyData());
    await store.backfillMissingTimes();
    var edits = store.edits.add(
      _course('本地新增', day: 3, sections: [5, 6], room: '10-999'),
    );
    await store.saveEdits(edits);
    expect(store.schedule!.courses.length, 3);

    final removed = await store.deleteAllCourses();
    expect(removed, 3);
    expect(store.schedule, isNotNull);
    expect(store.schedule!.courses, isEmpty);
    expect(store.deleteAllBackup, isNotNull);
    expect(store.deleteAllBackup!.courseCount, 3);
    expect(prefs.getString(store.deleteAllBackupKey), isNotNull);
    expect(store.deleteAllBackup!.semester, '2025-2026-1');

    // A new engine sees the backup and restores the exact courses and times.
    final other = SettingsStore(prefs, credentials);
    await other.load();
    expect(other.schedule!.courses, isEmpty);
    expect(other.deleteAllBackup, isNotNull);
    expect(await other.restoreDeleteAllBackup(), isTrue);
    expect(other.deleteAllBackup, isNull);
    expect(other.schedule!.courses.length, 3);
    final byName = {for (final c in other.schedule!.courses) c.name: c};
    expect(byName['历史课程']!.timeRange, '08:35-09:55');
    expect(byName['已有时刻课程']!.timeRange, '09:05-10:25');
    expect(byName['本地新增']!.room, '10-999');
    expect(prefs.getString(other.deleteAllBackupKey), isNull);
  });

  test('restoring local-only courses recreates the term and their times', () async {
    var edits = store.edits.add(
      _course('本地一', sections: [1, 2], room: 'A101'),
    );
    edits = edits.add(
      _course('本地二', day: 2, sections: [5, 6], room: 'A102'),
    );
    await store.saveImportedEdits(
      edits,
      semesterId: '2026-2027-1',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      totalWeeks: 20,
    );
    expect(store.schedule!.courses.length, 2);
    expect(await store.deleteAllCourses(), 2);
    expect(store.schedule, isNull);
    expect(store.deleteAllBackup!.courseCount, 2);

    final reloaded = SettingsStore(prefs, credentials);
    await reloaded.load();
    expect(reloaded.deleteAllBackup, isNotNull);
    expect(await reloaded.restoreDeleteAllBackup(), isTrue);
    expect(reloaded.schedule!.courses.length, 2);
    expect(reloaded.maxWeek, 20);
    expect(reloaded.semesterStart, DateTime(2026, 9, 7));
    final byName = {for (final c in reloaded.schedule!.courses) c.name: c};
    expect(byName['本地一']!.timeRange, '08:35-09:55');
    expect(byName['本地二']!.timeRange, '12:35-13:55');
  });
}
