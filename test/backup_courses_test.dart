import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_edits.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/backup/backup_data.dart';
import 'package:newclass/features/backup/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

typedef _Json = Map<String, dynamic>;
final _invalid = throwsA(isA<BackupError>());

ScheduleData _raw(String semester, List<Course> courses) => ScheduleData(
  semester: semester,
  timeModeId: 'zf',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.defaults,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime(2026, 9, 1),
);

const _normalCourses = [
  Course(
    name: '教务课程',
    day: 1,
    sections: [1, 2],
    weeks: [1, 2, 3],
    timeRange: '08:35-09:55',
    teacher: '王老师',
    room: 'A101',
  ),
  Course(
    name: '另一门教务课',
    day: 2,
    sections: [3, 4],
    weeks: [1, 2, 3],
    timeRange: '10:10-11:30',
  ),
];

Future<SettingsStore> _freshStore(String account, SharedPreferences prefs) async {
  final credentials = FakeCredentialStore()
    ..account = account
    ..password = 'secret';
  final store = SettingsStore(prefs, credentials);
  await store.load();
  await store.saveSetup(account: account, password: 'secret', roomNo: '1001');
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('courses capture is version 2 with edits, term metadata, and v1 stays for other items', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = await _freshStore('owner', prefs);
    await store.saveSchedule(_raw('2026-2027-1', _normalCourses));
    var edits = store.edits.add(
      const Course(
        name: '手动活动',
        day: 5,
        sections: [5, 6],
        weeks: [1, 2],
        timeRange: '12:35-13:55',
        room: '社团',
        note: '带资料',
      ),
    );
    final hidden = store.schedule!.courses
        .firstWhere((c) => c.name == '另一门教务课')
        .editId;
    edits = edits.hide(hidden);
    final first = store.schedule!.courses.firstWhere((c) => c.name == '教务课程');
    edits = edits.update(store.originalSchedule, first.copyWith(name: '教务课程（改）'));
    await store.saveImportedEdits(
      edits,
      semesterId: '2026-2027-1',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      totalWeeks: 20,
    );
    final service = BackupService(store);
    final data = await service.capture({BackupItem.courses}, includeCredentials: false);
    final root = jsonDecode(data.encode()) as _Json;
    expect(root['version'], 2);
    expect((root['items'] as _Json).keys, ['courses']);
    final courses = (root['items'] as _Json)['courses'] as _Json;
    expect(courses['version'], 1);
    expect(courses['semester'], '2026-2027-1');
    expect(courses['semesterStart'], DateTime(2026, 9, 7).toIso8601String());
    expect(courses['semesterEnd'], DateTime(2027, 1, 24).toIso8601String());
    expect(courses['importedSemesterId'], '2026-2027-1');
    expect(courses['semesterTotalWeeks'], 20);
    final parsed = ScheduleEdits.fromJson(courses['edits'] as _Json);
    final added = parsed.added.values.single;
    expect(added.name, '手动活动');
    expect(added.sections, [5, 6]);
    expect(added.timeRange, '12:35-13:55');
    expect(added.room, '社团');
    expect(added.note, '带资料');
    expect(parsed.hidden, contains(hidden));
    expect(parsed.changedIds, [first.editId]);
    expect(parsed.changedCount, 1);
    expect(parsed.movedCount, 0);
    // 编码应包含开始/结束节次与时间配置。
    expect(jsonEncode(courses['edits']), contains('"sections":[5,6]'));
    expect(jsonEncode(courses['edits']), contains('12:35-13:55'));

    // 只备份其它项目时仍输出 v1，结构不变。
    final legacy = await service.capture({BackupItem.preferences}, includeCredentials: false);
    final legacyRoot = jsonDecode(legacy.encode()) as _Json;
    expect(legacyRoot['version'], 1);
    expect((legacyRoot['items'] as _Json).keys, ['preferences']);
    expect(legacy.items, {BackupItem.preferences});

    // 加密版本同样携带课程数据与账号凭据。
    final secure = await service.capture({BackupItem.courses}, includeCredentials: true);
    final secureRoot = jsonDecode(secure.encode()) as _Json;
    expect(secureRoot['version'], 2);
    expect((secureRoot['credentials'] as _Json)['account'], 'owner');
    final decodedSecure = BackupData.decode(secure.encode(), encrypted: true);
    expect(decodedSecure.items, {BackupItem.courses});
    store.dispose();
  });

  test('restoring courses replaces local edits after explicit confirmation and refreshes files', () async {
    // 源设备生成设置码。
    SharedPreferences.setMockInitialValues({});
    final sourcePrefs = await SharedPreferences.getInstance();
    final source = await _freshStore('owner', sourcePrefs);
    await source.saveSchedule(_raw('2026-2027-1', _normalCourses));
    var edits = source.edits.add(
      const Course(
        name: '手动活动',
        day: 5,
        sections: [5, 6],
        weeks: [1, 2],
        timeRange: '12:35-13:55',
      ),
    );
    final hidden = source.schedule!.courses
        .firstWhere((c) => c.name == '另一门教务课')
        .editId;
    edits = edits.hide(hidden);
    await source.saveImportedEdits(
      edits,
      semesterId: '2026-2027-1',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      totalWeeks: 20,
    );
    final document = (await BackupService(source).capture(
      {BackupItem.courses},
      includeCredentials: false,
    )).encode();
    source.dispose();

    // 目标设备：相同学期、本机没有手动改动。
    SharedPreferences.setMockInitialValues({});
    final targetPrefs = await SharedPreferences.getInstance();
    final target = await _freshStore('owner', targetPrefs);
    await target.saveSchedule(_raw('2026-2027-1', _normalCourses));
    expect(target.edits.isEmpty, isTrue);
    final data = BackupData.decode(document, encrypted: false);
    await BackupService(target).apply(data, {BackupItem.courses});
    expect(target.originalSchedule!.courses.length, 2, reason: '不改动教务同步快照');
    expect(target.edits.added.values.single.name, '手动活动');
    expect(target.edits.hidden, contains(hidden));
    final names = target.schedule!.courses.map((c) => c.name).toSet();
    expect(names, {'教务课程', '手动活动'});
    final manual = target.schedule!.courses.firstWhere((c) => c.name == '手动活动');
    expect(manual.sections, [5, 6]);
    expect(manual.timeRange, '12:35-13:55');
    expect(target.semesterStart, DateTime(2026, 9, 7));
    expect(target.semesterEnd, DateTime(2027, 1, 24));
    expect(target.importedSemesterId, '2026-2027-1');
    expect(target.semesterTotalWeeks, 20);
    expect(target.maxWeek, 20);
    expect(target.deleteAllBackup, isNull);
    // 重新读取后仍保留。
    final reloaded = SettingsStore(
      targetPrefs,
      FakeCredentialStore()
        ..account = 'owner'
        ..password = 'secret',
    );
    await reloaded.load();
    expect(reloaded.edits.added.values.single.name, '手动活动');
    expect(
      reloaded.schedule!.courses.firstWhere((c) => c.name == '手动活动').timeRange,
      '12:35-13:55',
    );
    expect(reloaded.semesterStart, DateTime(2026, 9, 7));
    target.dispose();
    reloaded.dispose();
  });

  test('local course edits require explicit replacement and conflicts write nothing', () async {
    SharedPreferences.setMockInitialValues({});
    final sourcePrefs = await SharedPreferences.getInstance();
    final source = await _freshStore('owner', sourcePrefs);
    await source.saveSchedule(_raw('2026-2027-1', _normalCourses));
    var sourceEdits = source.edits.add(
      const Course(name: '备份活动', day: 5, sections: [5, 6], weeks: [1], timeRange: '12:35-13:55'),
    );
    final hidden = source.schedule!.courses
        .firstWhere((c) => c.name == '另一门教务课')
            .editId;
    sourceEdits = sourceEdits.hide(hidden);
    final first = source.schedule!.courses.firstWhere((c) => c.name == '教务课程');
    sourceEdits = sourceEdits.update(source.originalSchedule, first.copyWith(name: '教务课程（改）'));
    await source.saveEdits(sourceEdits);
    final service = BackupService(source);
    final coursesDoc = (await service.capture({BackupItem.courses}, includeCredentials: false)).encode();
    await source.saveSchedulePreferences(const SchedulePreferences(teacher: true));
    final prefsDoc = (await service.capture({BackupItem.preferences}, includeCredentials: false)).encode();
    source.dispose();

    SharedPreferences.setMockInitialValues({});
    final targetPrefs = await SharedPreferences.getInstance();
    final target = await _freshStore('owner', targetPrefs);
    await target.saveSchedule(_raw('2026-2027-1', _normalCourses));
    await target.saveEdits(
      target.edits.add(const Course(name: '本机手动', day: 3, sections: [1, 2], weeks: [1])),
    );
    final before = {for (final k in targetPrefs.getKeys()) k: targetPrefs.get(k)};
    final courses = BackupData.decode(coursesDoc, encrypted: false);
    final preferences = BackupData.decode(prefsDoc, encrypted: false);
    // 同时勾选两项：课程冲突时两项都不应写入。
    final combined = jsonDecode(courses.encode()) as _Json;
    combined['items'] = {
      ...combined['items'] as _Json,
      ...preferences.settings,
    };
    final both = BackupData.decode(jsonEncode(combined), encrypted: false);
    BackupConflictException? conflict;
    try {
      await BackupService(target).apply(both, {BackupItem.preferences, BackupItem.courses});
    } on BackupConflictException catch (error) {
      conflict = error;
    }
    expect(conflict, isNotNull);
    expect(conflict!.localAdded, 1);
    expect(conflict.localChanged, 0);
    expect(conflict.localHidden, 0);
    expect(conflict.incomingAdded, 1);
    expect(conflict.incomingChanged, 1);
    expect(conflict.incomingHidden, 1);
    expect(conflict.message, contains('本机现有：1 门手动课程'));
    expect(conflict.message, contains('替换本机的手动课程与修改'));
    targetPrefs.reload();
    expect({for (final k in targetPrefs.getKeys()) k: targetPrefs.get(k)}, before);
    expect(target.edits.added.values.single.name, '本机手动');
    expect(target.schedulePreferences.teacher, isFalse);

    // 明确替换后才覆盖本机课程。
    await BackupService(target).apply(
      both,
      {BackupItem.preferences, BackupItem.courses},
      replaceCourses: true,
    );
    expect(target.schedulePreferences.teacher, isTrue);
    expect(target.edits.added.values.single.name, '备份活动');
    expect(target.schedule!.courses.map((c) => c.name).toSet(), {'教务课程（改）', '备份活动'});
    target.dispose();
  });

  test('mismatched semester refuses to touch courses', () async {
    SharedPreferences.setMockInitialValues({});
    final sourcePrefs = await SharedPreferences.getInstance();
    final source = await _freshStore('owner', sourcePrefs);
    await source.saveSchedule(_raw('2026-2027-1', _normalCourses));
    await source.saveEdits(
      source.edits.add(const Course(name: '备份活动', day: 5, sections: [5, 6], weeks: [1])),
    );
    final document = (await BackupService(source).capture(
      {BackupItem.courses},
      includeCredentials: false,
    )).encode();
    source.dispose();

    SharedPreferences.setMockInitialValues({});
    final targetPrefs = await SharedPreferences.getInstance();
    final target = await _freshStore('owner', targetPrefs);
    await target.saveSchedule(_raw('2025-2026-2', _normalCourses));
    final before = {for (final k in targetPrefs.getKeys()) k: targetPrefs.get(k)};
    final data = BackupData.decode(document, encrypted: false);
    await expectLater(
      BackupService(target).apply(data, {BackupItem.courses}),
      throwsA(
        isA<BackupError>().having(
          (e) => e.message,
          'message',
          allOf(contains('2026-2027-1'), contains('2025-2026-2'), contains('未修改课程')),
        ),
      ),
    );
    targetPrefs.reload();
    expect({for (final k in targetPrefs.getKeys()) k: targetPrefs.get(k)}, before);
    expect(target.edits.isEmpty, isTrue);
    expect(target.schedule!.courses.map((c) => c.name).toSet(), {'教务课程', '另一门教务课'});
    target.dispose();
  });

  test('courses backup works on an empty device and validates payload boundaries', () async {
    SharedPreferences.setMockInitialValues({});
    final sourcePrefs = await SharedPreferences.getInstance();
    final source = await _freshStore('owner', sourcePrefs);
    await source.saveSchedule(_raw('2026-2027-1', _normalCourses));
    var edits = source.edits.add(
      const Course(name: '手动活动', day: 5, sections: [5, 6], weeks: [1, 2], timeRange: '12:35-13:55'),
    );
    await source.saveImportedEdits(
      edits,
      semesterId: '2026-2027-1',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      totalWeeks: 20,
    );
    final document = (await BackupService(source).capture(
      {BackupItem.courses},
      includeCredentials: false,
    )).encode();
    source.dispose();

    // 新设备尚未同步教务课表：恢复后先建立含手动课程的本地学期。
    SharedPreferences.setMockInitialValues({});
    final targetPrefs = await SharedPreferences.getInstance();
    final target = await _freshStore('owner', targetPrefs);
    expect(target.schedule, isNull);
    await BackupService(target).apply(
      BackupData.decode(document, encrypted: false),
      {BackupItem.courses},
    );
    expect(target.schedule, isNotNull);
    expect(target.schedule!.semester, '2026-2027-1');
    expect(target.schedule!.courses.single.name, '手动活动');
    expect(target.schedule!.courses.single.timeRange, '12:35-13:55');
    expect(target.semesterStart, DateTime(2026, 9, 7));
    expect(target.semesterEnd, DateTime(2027, 1, 24));
    expect(target.semesterTotalWeeks, 20);
    expect(target.maxWeek, 20);
    target.dispose();

    final root = jsonDecode(document) as _Json;
    final corruptions = <void Function(_Json)>[
      (c) => c['version'] = 2,
      (c) => c['version'] = 0,
      (c) => c['edits'] = 'bad',
      (c) => c['edits'] = {
        'changes': {
          'abc': {'day': 9},
        },
      },
      (c) => c['semester'] = 7,
      (c) => c['semester'] = 'x' * 33,
      (c) => c['extra'] = true,
      (c) => c['semesterStart'] = 'not-a-date',
      (c) => c['semesterEnd'] = 12,
      (c) => c['importedSemesterId'] = 5,
      (c) => c['semesterTotalWeeks'] = 0,
      (c) => c['semesterTotalWeeks'] = 61,
      (c) => c.remove('semester'),
      (c) => c.remove('edits'),
    ];
    for (final corrupt in corruptions) {
      final copy = jsonDecode(jsonEncode(root)) as _Json;
      corrupt((((copy['items'] as _Json)['courses'] as _Json)));
      expect(() => BackupData.decode(jsonEncode(copy), encrypted: false), _invalid);
    }
    // v1 设置码不允许携带课程项。
    final wrongVersion = jsonDecode(jsonEncode(root)) as _Json..['version'] = 1;
    expect(() => BackupData.decode(jsonEncode(wrongVersion), encrypted: false), _invalid);
  });

  test('preferences backup accepts custom timetable and rejects malformed rows', () async {
    SharedPreferences.setMockInitialValues({});
    final sourcePrefs = await SharedPreferences.getInstance();
    final source = await _freshStore('owner', sourcePrefs);
    await source.saveSchedule(_raw('2026-2027-1', [
      const Course(name: '教务课程', day: 1, sections: [1, 2], weeks: [1], timeRange: '08:35-09:55'),
    ]));
    final custom = [
      const ScheduleSlot(label: '1-2节', sections: [1, 2], timeRange: '09:00-10:20'),
      const ScheduleSlot(label: '3-4节', sections: [3, 4], timeRange: '10:30-11:50'),
    ];
    await source.saveSchedulePreferences(
      SchedulePreferences(mode: BellMode.custom, customSlots: custom, teacher: true),
    );
    final data = await BackupService(source).capture({BackupItem.preferences}, includeCredentials: false);
    final root = jsonDecode(data.encode()) as _Json;
    final preferences = (root['items'] as _Json)['preferences'] as _Json;
    expect(preferences['customSlots'], isA<List>());
    expect((preferences['customSlots'] as List).length, 2);
    final decoded = BackupData.decode(data.encode(), encrypted: false);
    expect(decoded.items, {BackupItem.preferences});

    // 恢复自定义节次时间表到另一台设备（同账号）。
    SharedPreferences.setMockInitialValues({});
    final targetPrefs = await SharedPreferences.getInstance();
    final target = await _freshStore('owner', targetPrefs);
    await target.saveSchedule(_raw('2026-2027-1', [
      const Course(name: '教务课程', day: 1, sections: [1, 2], weeks: [1], timeRange: '08:35-09:55'),
    ]));
    await BackupService(target).apply(decoded, {BackupItem.preferences});
    expect(target.schedulePreferences.customSlots!.map((s) => s.timeRange), ['09:00-10:20', '10:30-11:50']);
    expect(target.schedule!.courses.single.timeRange, '09:00-10:20');
    target.dispose();

    final corruptions = <void Function(_Json)>[
      (p) => p['customSlots'] = null,
      (p) => p['customSlots'] = 'bad',
      (p) => p['customSlots'] = <dynamic>[],
      (p) => p['customSlots'] = [
        {'label': '1-2节', 'sections': [2, 3], 'timeRange': '08:00-09:30'},
      ],
      (p) => p['customSlots'] = [
        {'label': '1-2节', 'sections': [1, 2], 'timeRange': '08:00-09:30'},
        {'label': '3-4节', 'sections': [3, 4], 'timeRange': '09:20-10:40'},
      ],
      (p) => (p['customSlots'] as List)[0]['timeRange'] = '10:00-09:00',
      (p) => (p['customSlots'] as List)[0]['extra'] = 1,
      (p) => (p['customSlots'] as List)[0]['sections'] = ['1', '2'],
    ];
    for (final corrupt in corruptions) {
      final copy = jsonDecode(jsonEncode(root)) as _Json;
      corrupt(((copy['items'] as _Json)['preferences'] as _Json));
      expect(() => BackupData.decode(jsonEncode(copy), encrypted: false), _invalid);
    }
    // 旧版没有 customSlots 字段：继续可读，且不额外写出该字段。
    final legacy = jsonDecode(jsonEncode(root)) as _Json;
    (((legacy['items'] as _Json)['preferences'] as _Json)).remove('customSlots');
    final legacyData = BackupData.decode(jsonEncode(legacy), encrypted: false);
    expect(legacyData.settings['preferences'].containsKey('customSlots'), isFalse);
    expect(legacyData.items, {BackupItem.preferences});
  });
}
