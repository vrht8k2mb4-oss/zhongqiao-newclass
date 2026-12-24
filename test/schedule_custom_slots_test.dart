import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_preferences.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

ScheduleSlot _slot(List<int> sections, String time) => ScheduleSlot(
  label: sections.length == 1
      ? '第${sections.first}节'
      : '${sections.first}-${sections.last}节',
  sections: sections,
  timeRange: time,
);

ScheduleData _raw(List<Course> courses) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.defaults,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime(2026, 9, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('validCustomSlots enforces continuous numbering, ordering and overlap', () {
    expect(SchedulePreferences.validCustomSlots(ScheduleSlot.defaults), isTrue);
    expect(SchedulePreferences.validCustomSlots(const []), isFalse);
    expect(
      SchedulePreferences.validCustomSlots([
        _slot([1], '08:00-08:40'),
        _slot([2], '08:40-09:20'),
        _slot([3, 4], '09:20-10:40'),
      ]),
      isTrue,
      reason: 'touching endpoints are allowed and rows may hold 1-4 sections',
    );
    expect(
      SchedulePreferences.validCustomSlots([_slot([2, 3], '08:00-09:30')]),
      isFalse,
      reason: 'must start at section 1',
    );
    expect(
      SchedulePreferences.validCustomSlots([
        _slot([1, 2], '08:00-09:30'),
        _slot([4, 5], '09:30-11:00'),
      ]),
      isFalse,
      reason: 'section numbers may not skip 3',
    );
    expect(
      SchedulePreferences.validCustomSlots([
        _slot([1, 2], '08:00-09:30'),
        _slot([2, 3], '09:30-11:00'),
      ]),
      isFalse,
      reason: 'duplicate section 2',
    );
    expect(
      SchedulePreferences.validCustomSlots([
        _slot([1, 2, 3, 4, 5], '08:00-12:00'),
      ]),
      isFalse,
      reason: 'a row may hold at most 4 sections',
    );
    expect(
      SchedulePreferences.validCustomSlots([_slot([1, 2], '09:30-09:00')]),
      isFalse,
      reason: 'end must be later than start',
    );
    expect(
      SchedulePreferences.validCustomSlots([_slot([1, 2], '25:00-26:00')]),
      isFalse,
    );
    expect(
      SchedulePreferences.validCustomSlots([
        _slot([1, 2], '08:00-09:30'),
        _slot([3, 4], '09:20-10:40'),
      ]),
      isFalse,
      reason: 'adjacent rows may not overlap',
    );
    expect(
      SchedulePreferences.validCustomSlots([
        for (var i = 0; i < 33; i++)
          _slot([i * 2 + 1, i * 2 + 2], '08:00-08:30'),
      ]),
      isFalse,
      reason: 'at most 32 rows',
    );
  });

  test('buildCustomSlots renumbers rows continuously and labels single sections', () {
    final slots = SchedulePreferences.buildCustomSlots(
      [1, 3, 2],
      ['08:00-08:45', '08:55-11:00', '11:10-12:30'],
    );
    expect(slots.map((s) => s.label), ['第1节', '2-4节', '5-6节']);
    expect(slots.map((s) => s.sections), [
      [1],
      [2, 3, 4],
      [5, 6],
    ]);
    expect(slots.map((s) => s.timeRange), [
      '08:00-08:45',
      '08:55-11:00',
      '11:10-12:30',
    ]);
    expect(SchedulePreferences.validCustomSlots(slots), isTrue);
  });

  test('SchedulePreferences JSON round-trips customSlots and keeps v5 codes readable', () {
    final custom = [
      _slot([1, 2], '09:00-10:20'),
      _slot([3], '10:30-11:10'),
      _slot([4, 5], '11:20-12:50'),
    ];
    const source = SchedulePreferences(
      mode: BellMode.custom,
      profiles: {
        BellMode.winter: {'1,2': '08:00-09:30'},
      },
      teacher: true,
      opacity: 0.8,
    );
    final withCustom = SchedulePreferences(
      mode: source.mode,
      profiles: source.profiles,
      customSlots: custom,
      teacher: source.teacher,
      opacity: source.opacity,
    );
    final json = jsonDecode(jsonEncode(withCustom.toJson())) as Map<String, dynamic>;
    expect(json['customSlots'], hasLength(3));
    final restored = SchedulePreferences.fromJson(json);
    expect(restored.mode, BellMode.custom);
    expect(restored.teacher, isTrue);
    expect(restored.opacity, 0.8);
    expect(restored.profiles[BellMode.winter], {'1,2': '08:00-09:30'});
    expect(restored.customSlots, isNotNull);
    expect(restored.customSlots!.map((s) => s.sections), [
      [1, 2],
      [3],
      [4, 5],
    ]);
    expect(restored.customSlots!.map((s) => s.timeRange), [
      '09:00-10:20',
      '10:30-11:10',
      '11:20-12:50',
    ]);

    // 旧版（v5）设置码/本机配置没有 customSlots 字段，仍按原逻辑解析。
    final legacy = Map<String, dynamic>.of(json)..remove('customSlots');
    final old = SchedulePreferences.fromJson(legacy);
    expect(old.customSlots, isNull);
    expect(old.mode, BellMode.custom);
    expect(old.toJson().containsKey('customSlots'), isFalse);

    for (final bad in <Object?>[
      'not-a-list',
      <Object?>[],
      [1],
      [
        {'label': '1-2节', 'sections': [2, 3], 'timeRange': '08:00-09:30'},
      ],
      [
        {'label': '1-2节', 'sections': [1, 2], 'timeRange': '08:00-09:30'},
        {'label': '3-4节', 'sections': [3, 4], 'timeRange': '09:20-10:40'},
      ],
      [
        {'label': '1-2节', 'sections': [1, 2], 'timeRange': '10:00-09:00'},
      ],
    ]) {
      expect(
        () => SchedulePreferences.fromJson({...legacy, 'customSlots': bad}),
        throwsFormatException,
      );
    }
  });

  test('custom timetable drives slotsFor and effectiveCourse while keeping manual times', () {
    final custom = [
      _slot([1, 2], '09:00-10:20'),
      _slot([3, 4], '10:30-11:50'),
    ];
    final preferences = SchedulePreferences(
      mode: BellMode.custom,
      customSlots: custom,
    );
    final raw = _raw([
      Course(name: '自动课程', day: 1, sections: [1, 2], weeks: [1], timeRange: '08:35-09:55'),
      Course(name: '手动课程', day: 2, sections: [1, 2], weeks: [1], timeRange: '14:20-15:40'),
      Course(name: '超范围历史课程', day: 3, sections: [13, 14], weeks: [1]),
    ]);
    expect(preferences.slotsFor(raw), same(custom));
    final applied = preferences.apply(raw);
    expect(applied.slots, hasLength(2));
    expect(applied.slots.map((s) => s.timeRange), ['09:00-10:20', '10:30-11:50']);
    final byName = {for (final c in applied.courses) c.name: c};
    expect(byName['自动课程']!.timeRange, '09:00-10:20');
    expect(byName['手动课程']!.timeRange, '14:20-15:40');
    expect(byName['超范围历史课程']!.timeRange, isNotEmpty);

    // 未设置 customSlots 时仍沿用旧的 profiles 逻辑。
    const legacy = SchedulePreferences(
      mode: BellMode.winter,
      profiles: {
        BellMode.winter: {'1,2': '08:10-09:50'},
      },
    );
    expect(legacy.slotsFor(raw).first.timeRange, '08:10-09:50');
    expect(legacy.slotsFor(raw), hasLength(ScheduleSlot.defaults.length));
  });

  test('SettingsStore persists custom timetable and updates courses after reload', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final credentials = FakeCredentialStore()
      ..account = 'tester'
      ..password = 'secret';
    final store = SettingsStore(prefs, credentials);
    await store.load();
    await store.saveSchedule(_raw([
      Course(name: '自动课程', day: 1, sections: [1, 2], weeks: [1], timeRange: '08:35-09:55'),
    ]));
    var edits = store.edits.add(
      const Course(name: '手动课程', day: 2, sections: [3, 4], weeks: [1], timeRange: '19:00-20:20'),
    );
    await store.saveEdits(edits);
    final custom = [
      _slot([1, 2], '09:00-10:20'),
      _slot([3, 4], '10:30-11:50'),
    ];
    await store.saveSchedulePreferences(
      SchedulePreferences(
        mode: BellMode.custom,
        customSlots: custom,
        teacher: true,
        opacity: 0.9,
      ),
    );
    expect(store.schedulePreferences.customSlots!.map((s) => s.timeRange), [
      '09:00-10:20',
      '10:30-11:50',
    ]);
    expect(store.schedule!.slots.map((s) => s.timeRange), ['09:00-10:20', '10:30-11:50']);
    expect(store.effectiveSlots, hasLength(2));
    final byName = {for (final c in store.schedule!.courses) c.name: c};
    expect(byName['自动课程']!.timeRange, '09:00-10:20');
    expect(byName['手动课程']!.timeRange, '19:00-20:20');
    final saved = jsonDecode(prefs.getString(store.schedulePreferencesKey)!) as Map<String, dynamic>;
    expect(saved['customSlots'], hasLength(2));
    expect(saved['teacher'], isTrue);
    expect(saved['opacity'], 0.9);

    final reloaded = SettingsStore(prefs, credentials);
    await reloaded.load();
    expect(reloaded.schedulePreferences.mode, BellMode.custom);
    expect(reloaded.schedulePreferences.customSlots!.map((s) => s.sections), [
      [1, 2],
      [3, 4],
    ]);
    expect(reloaded.schedule!.slots, hasLength(2));
    final reloadedByName = {for (final c in reloaded.schedule!.courses) c.name: c};
    expect(reloadedByName['自动课程']!.timeRange, '09:00-10:20');
    expect(reloadedByName['手动课程']!.timeRange, '19:00-20:20');
  });
}
