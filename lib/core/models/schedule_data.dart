import 'course.dart';

class ScheduleSlot {
  const ScheduleSlot({
    required this.label,
    required this.sections,
    required this.timeRange,
  });

  final String label;
  final List<int> sections;
  final String timeRange;

  /// Built-in bell schedule for Shanghai Zhongqiao. It is used whenever the
  /// school response has no usable times, and is the starting point for the
  /// editable timetable in Settings.
  static const defaults = [
    ScheduleSlot(label: '1-2节', sections: [1, 2], timeRange: '08:35-09:55'),
    ScheduleSlot(label: '3-4节', sections: [3, 4], timeRange: '10:10-11:30'),
    ScheduleSlot(label: '5-6节', sections: [5, 6], timeRange: '12:35-13:55'),
    ScheduleSlot(label: '7-8节', sections: [7, 8], timeRange: '14:10-15:30'),
    ScheduleSlot(label: '9-10节', sections: [9, 10], timeRange: '15:45-17:05'),
    ScheduleSlot(label: '11-12节', sections: [11, 12], timeRange: '18:15-19:35'),
  ];

  static const fallback = defaults;

  /// Resolves a section range from the built-in table. A single section uses
  /// the full row, so a lone `(3-3节)` still gets 10:10-11:30 before it is
  /// merged with its `(4-4节)` sibling.
  static String defaultRangeFor(List<int> sections) {
    if (sections.isEmpty) return '';
    final first = sections.reduce((a, b) => a < b ? a : b);
    final last = sections.reduce((a, b) => a > b ? a : b);
    ScheduleSlot? startSlot;
    ScheduleSlot? endSlot;
    for (final slot in defaults) {
      if (slot.sections.contains(first)) startSlot = slot;
      if (slot.sections.contains(last)) endSlot = slot;
    }
    // Sections beyond the six rows still get a deterministic non-empty clock:
    // the next default row, or the last row for late classes.
    startSlot ??= defaults.firstWhere(
      (slot) => slot.sections.last >= first,
      orElse: () => defaults.last,
    );
    endSlot ??= defaults.firstWhere(
      (slot) => slot.sections.first >= last,
      orElse: () => defaults.last,
    );
    final start = startSlot.timeRange.split('-');
    final end = endSlot.timeRange.split('-');
    return '${start.first.trim()}-${end.last.trim()}';
  }

  /// Keeps the school's rows and labels where possible, fills empty times
  /// from the built-in table and appends any missing default rows (notably
  /// 11-12) so every imported course has a visible, timed row.
  static List<ScheduleSlot> withDefaults(List<ScheduleSlot>? source) {
    if (source == null || source.isEmpty) return defaults;
    final result = <ScheduleSlot>[];
    final covered = <int>{};
    for (final slot in source) {
      if (slot.sections.isEmpty) continue;
      final time = slot.timeRange.trim().isNotEmpty
          ? slot.timeRange.trim()
          : defaultRangeFor(slot.sections);
      result.add(
        ScheduleSlot(
          label: slot.label,
          sections: slot.sections,
          timeRange: time,
        ),
      );
      covered.addAll(slot.sections);
    }
    for (final slot in defaults) {
      if (slot.sections.every(covered.contains)) continue;
      result.add(slot);
      covered.addAll(slot.sections);
    }
    return result;
  }

  static String rangeFor(List<ScheduleSlot> slots, List<int> sections) {
    if (sections.isEmpty) return '';
    final source = withDefaults(slots);
    final first = source
        .where((s) => s.sections.contains(sections.first))
        .firstOrNull;
    final last = source
        .where((s) => s.sections.contains(sections.last))
        .firstOrNull;
    final start = first?.timeRange.split('-');
    final end = last?.timeRange.split('-');
    if (start == null || end == null || start.length != 2 || end.length != 2) {
      return defaultRangeFor(sections);
    }
    final range = '${start.first.trim()}-${end.last.trim()}';
    return range == '-' ? defaultRangeFor(sections) : range;
  }

  Map<String, dynamic> toJson() => {
    'label': label,
    'sections': sections,
    'timeRange': timeRange,
  };

  factory ScheduleSlot.fromJson(Map<String, dynamic> json) => ScheduleSlot(
    label: '${json['label'] ?? ''}',
    sections: (json['sections'] as List? ?? const [])
        .map((item) => item is num ? item.toInt() : int.tryParse('$item'))
        .whereType<int>()
        .toList(growable: false),
    timeRange: '${json['timeRange'] ?? ''}',
  );
}

class ScheduleData {
  const ScheduleData({
    required this.semester,
    required this.timeModeId,
    required this.weekdays,
    required this.slots,
    required this.courses,
    required this.notes,
    required this.fetchedAt,
    this.currentWeekHint,
    this.weekCount = 0,
  });

  static const weekdayNames = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];

  final String semester;
  final String timeModeId;
  final List<String> weekdays;
  final List<ScheduleSlot> slots;
  final List<Course> courses;
  final List<String> notes;
  final DateTime fetchedAt;
  final int? currentWeekHint;

  /// Keep the semester navigable when hiding or moving its final lesson.
  final int weekCount;

  ScheduleData copyWith({
    String? semester,
    String? timeModeId,
    List<String>? weekdays,
    List<ScheduleSlot>? slots,
    List<Course>? courses,
    List<String>? notes,
    DateTime? fetchedAt,
    int? currentWeekHint,
    int? weekCount,
  }) => ScheduleData(
    semester: semester ?? this.semester,
    timeModeId: timeModeId ?? this.timeModeId,
    weekdays: weekdays ?? this.weekdays,
    slots: slots ?? this.slots,
    courses: courses ?? this.courses,
    notes: notes ?? this.notes,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    currentWeekHint: currentWeekHint ?? this.currentWeekHint,
    weekCount: weekCount ?? this.weekCount,
  );

  int get maxWeek {
    var max = weekCount;
    for (final course in courses) {
      for (final week in course.weeks) {
        if (week > max) max = week;
      }
    }
    return max == 0 ? 20 : max;
  }

  List<Course> coursesFor({required int week, int? day}) => courses
      .where(
        (course) =>
            (course.weeks.isEmpty || course.weeks.contains(week)) &&
            (day == null || course.day == day),
      )
      .toList(growable: false);

  Map<String, dynamic> toJson() => {
    'semester': semester,
    'timeModeId': timeModeId,
    'weekdays': weekdays,
    'slots': slots.map((slot) => slot.toJson()).toList(),
    'courses': courses.map((course) => course.toJson()).toList(),
    'notes': notes,
    'fetchedAt': fetchedAt.toIso8601String(),
    if (currentWeekHint != null) 'currentWeekHint': currentWeekHint,
    if (weekCount > 0) 'weekCount': weekCount,
  };

  factory ScheduleData.fromJson(Map<String, dynamic> json) => ScheduleData(
    semester: '${json['semester'] ?? ''}',
    timeModeId: '${json['timeModeId'] ?? ''}',
    weekdays: (json['weekdays'] as List? ?? const [])
        .map((item) => '$item')
        .toList(growable: false),
    slots: (json['slots'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => ScheduleSlot.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false),
    courses: (json['courses'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Course.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false),
    notes: (json['notes'] as List? ?? const [])
        .map((item) => '$item')
        .toList(growable: false),
    fetchedAt:
        DateTime.tryParse('${json['fetchedAt'] ?? ''}') ?? DateTime.now(),
    currentWeekHint: (json['currentWeekHint'] as num?)?.toInt(),
    weekCount: (json['weekCount'] as num?)?.toInt() ?? 0,
  );
}

class SemesterCalendar {
  const SemesterCalendar._();

  /// Fall term starts around the first Monday on/after Sep 5, spring term
  /// around the first Monday on/after Feb 20. It can be overridden in settings.
  static DateTime defaultStart(String semester) {
    final match = RegExp(r'^(\d{4})-(\d{4})-([12])$').firstMatch(semester);
    if (match == null) return mondayOf(DateTime.now());
    final year = int.parse(match.group(1)!);
    final term = match.group(3)!;
    final base = term == '1' ? DateTime(year, 9, 5) : DateTime(year + 1, 2, 20);
    return mondayOnOrAfter(base);
  }

  static DateTime mondayOf(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return day.subtract(Duration(days: day.weekday - DateTime.monday));
  }

  static DateTime mondayOnOrAfter(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final delta = (DateTime.monday - day.weekday) % 7;
    return day.add(Duration(days: delta));
  }

  static DateTime startOfWeek(DateTime semesterStart, int week) {
    return mondayOf(semesterStart).add(Duration(days: (week - 1) * 7));
  }

  static int weekForDate(DateTime date, DateTime semesterStart) {
    final start = mondayOf(semesterStart);
    final day = DateTime(date.year, date.month, date.day);
    final diff = day.difference(start).inDays;
    if (diff < 0) return 1;
    return diff ~/ 7 + 1;
  }
}
