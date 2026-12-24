import '../models/course.dart';
import '../models/schedule_data.dart';
import 'schedule_lessons.dart';

enum BellMode {
  school('跟随教务'),
  winter('冬季'),
  summer('夏季'),
  custom('自定义');

  const BellMode(this.label);
  final String label;
}

/// Key by section numbers, never row position. A different timetable may
/// contain extra evening classes or use a different grouping of sections.
class SchedulePreferences {
  const SchedulePreferences({
    this.mode = BellMode.school,
    this.profiles = const {},
    this.customSlots,
    this.weekends = true,
    this.room = true,
    this.teacher = false,
    this.note = true,
    this.opacity = 1,
  });

  final BellMode mode;
  final Map<BellMode, Map<String, String>> profiles;

  /// User-defined section timetable. When present it replaces the school /
  /// default rows for every screen, import and export. Null keeps the legacy
  /// behaviour (school rows + profiles).
  final List<ScheduleSlot>? customSlots;
  final bool weekends, room, teacher, note;
  final double opacity;

  // Editable examples only. Never activate a template without confirmation.
  static String example(BellMode mode, ScheduleSlot slot) {
    final summer = mode == BellMode.summer;
    if (!summer && mode != BellMode.winter) return slot.timeRange;
    return switch (slot.sections.join(',')) {
      '1,2' => '08:00-09:40',
      '3,4' => '10:00-11:40',
      '5,6' => summer ? '14:30-16:10' : '14:00-15:40',
      '7,8' => summer ? '16:30-18:10' : '16:00-17:40',
      '9,10' => summer ? '19:00-20:40' : '18:30-20:10',
      _ => slot.timeRange,
    };
  }

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'profiles': {for (final e in profiles.entries) e.key.name: e.value},
    if (customSlots != null)
      'customSlots': [for (final slot in customSlots!) slot.toJson()],
    'weekends': weekends,
    'room': room,
    'teacher': teacher,
    'note': note,
    'opacity': opacity,
  };

  factory SchedulePreferences.fromJson(Map<String, dynamic> json) {
    final profiles = <BellMode, Map<String, String>>{};
    final raw = json['profiles'] as Map? ?? const {};
    for (final mode in BellMode.values.skip(1)) {
      if (raw[mode.name] case final Map values) {
        final times = Map<String, String>.from(values);
        if (times.values.any((s) => lessonTime(s) == null)) {
          throw const FormatException('作息时间无效');
        }
        profiles[mode] = times;
      }
    }
    List<ScheduleSlot>? customSlots;
    if (json['customSlots'] case final List rawSlots) {
      final parsed = <ScheduleSlot>[];
      for (final entry in rawSlots) {
        if (entry is! Map) throw const FormatException('节次时间表无效');
        parsed.add(ScheduleSlot.fromJson(Map<String, dynamic>.from(entry)));
      }
      if (!validCustomSlots(parsed)) {
        throw const FormatException('节次时间表无效');
      }
      customSlots = List.unmodifiable(parsed);
    } else if (json.containsKey('customSlots') && json['customSlots'] != null) {
      throw const FormatException('节次时间表无效');
    }
    return SchedulePreferences(
      mode: BellMode.values.byName(json['mode'] as String? ?? 'school'),
      profiles: profiles,
      customSlots: customSlots,
      weekends: json['weekends'] as bool? ?? true,
      room: json['room'] as bool? ?? true,
      teacher: json['teacher'] as bool? ?? false,
      note: json['note'] as bool? ?? true,
      opacity: (json['opacity'] as num? ?? 1).toDouble().clamp(.2, 1.0),
    );
  }

  /// A custom timetable must keep section numbers continuous: rows are listed
  /// in display order, each row owns 1–4 consecutive sections, and the
  /// flattened sequence must be exactly 1..N. At least one row is required;
  /// every row needs a valid clock span (end after start) and neighbouring
  /// rows must not overlap (touching endpoints are allowed).
  static bool validCustomSlots(List<ScheduleSlot> slots) {
    if (slots.isEmpty || slots.length > 32) return false;
    var expected = 1;
    var previousEnd = -1;
    for (final slot in slots) {
      if (slot.sections.isEmpty || slot.sections.length > 4) return false;
      for (final section in slot.sections) {
        if (section != expected) return false;
        expected++;
      }
      final time = lessonTime(slot.timeRange);
      if (time == null || time.end <= time.start) return false;
      if (previousEnd >= 0 && time.start < previousEnd) return false;
      previousEnd = time.end;
    }
    return true;
  }

  /// Builds numbered rows from display order and per-row section counts.
  static List<ScheduleSlot> buildCustomSlots(
    List<int> counts,
    List<String> times,
  ) {
    final slots = <ScheduleSlot>[];
    var next = 1;
    for (var i = 0; i < counts.length; i++) {
      final count = counts[i].clamp(1, 4);
      final sections = [for (var s = 0; s < count; s++) next + s];
      next += count;
      final label = sections.length == 1
          ? '第${sections.first}节'
          : '${sections.first}-${sections.last}节';
      slots.add(
        ScheduleSlot(
          label: label,
          sections: sections,
          timeRange: i < times.length ? times[i] : '',
        ),
      );
    }
    return slots;
  }

  static List<ScheduleSlot> baseSlots(ScheduleData? raw) =>
      ScheduleSlot.withDefaults(raw?.slots);

  static bool ordered(Iterable<String> times) {
    var end = 0;
    for (final value in times) {
      final time = lessonTime(value);
      if (time == null || time.start < end) return false;
      end = time.end;
    }
    return true;
  }

  List<ScheduleSlot> slotsFor(ScheduleData? raw) {
    final custom = customSlots;
    if (custom != null) return custom;
    final base = baseSlots(raw);
    final times = profiles[mode];
    if (mode == BellMode.school || times == null) return base;
    final slots = [
      for (final s in base)
        ScheduleSlot(
          label: s.label,
          sections: s.sections,
          timeRange: times[s.sections.join(',')] ?? s.timeRange,
        ),
    ];
    return ordered(slots.map((s) => s.timeRange)) ? slots : base;
  }

  /// Individual clock overrides take priority over the bell schedule. Derive
  /// times from the original snapshot each time, never from a previous profile.
  ///
  /// An empty course time is never allowed to survive: if the school response
  /// (or a legacy local record) has no clock time, the resolved section slots
  /// fill it automatically. This runs in every bell mode, including school.
  Course effectiveCourse(Course c, ScheduleData? raw) {
    final base = ScheduleSlot.rangeFor(baseSlots(raw), c.sections);
    if (c.timeRange.isNotEmpty && c.timeRange != base) return c;
    final time = ScheduleSlot.rangeFor(slotsFor(raw), c.sections);
    if (time.isNotEmpty) return c.copyWith(timeRange: time);
    final fallback = ScheduleSlot.defaultRangeFor(c.sections);
    if (fallback.isNotEmpty) return c.copyWith(timeRange: fallback);
    // Last-resort guarantee: a course row must never reach details, widgets
    // or calendar export with an empty clock span.
    return c.copyWith(timeRange: ScheduleSlot.defaults.first.timeRange);
  }

  ScheduleData apply(ScheduleData merged) {
    return ScheduleData(
      semester: merged.semester,
      timeModeId: merged.timeModeId,
      weekdays: merged.weekdays,
      slots: slotsFor(merged),
      courses: [for (final c in merged.courses) effectiveCourse(c, merged)],
      notes: merged.notes,
      fetchedAt: merged.fetchedAt,
      currentWeekHint: merged.currentWeekHint,
      weekCount: merged.weekCount,
    );
  }
}
