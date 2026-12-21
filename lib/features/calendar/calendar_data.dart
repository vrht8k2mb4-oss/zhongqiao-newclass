import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

typedef SchoolTerm = ({DateTime start, DateTime end, int weeks});

// Bundled reference data from the original open-source project. Replace with
// Zhongqiao's own calendar feed once it is available.
const schoolSource = 'builtin';

// Civil dates are local. Only subtract UTC representations of their fields so
// that a 23- or 25-hour local day still counts as exactly one calendar day.
DateTime localDay(DateTime instant) {
  final d = instant.toLocal();
  return DateTime(d.year, d.month, d.day);
}

int daysBetween(DateTime from, DateTime to) {
  DateTime utc(DateTime value) {
    final d = value.toLocal();
    return DateTime.utc(d.year, d.month, d.day);
  }

  return utc(to).difference(utc(from)).inDays;
}

String dateKey(DateTime date) =>
    localDay(date).toIso8601String().split('T').first;

void _check(bool valid) {
  if (!valid) throw const FormatException('校历数据无效');
}

DateTime _date(String value) {
  final result = DateTime.parse(value);
  _check(
    dateKey(result) == value && result.year >= 1900 && result.year <= 2200,
  );
  return result;
}

enum EventKind { vacation, holiday, opening, registration, makeup, custom }

class CalendarEvent {
  CalendarEvent(
    this.kind,
    this.title,
    this.date, {
    DateTime? end,
    this.tentative = false,
  }) : end = end ?? date;

  final EventKind kind;
  final String title;
  final DateTime date;
  final DateTime end;
  final bool tentative;

  bool active(DateTime now) =>
      daysBetween(date, now) >= 0 && daysBetween(now, end) >= 0;
  int get duration => daysBetween(date, end) + 1;
  String get label => tentative ? '$title（暂定）' : title;
  String status(DateTime now) {
    final until = daysBetween(now, date);
    if (until > 0) return '还有 $until 天';
    if (daysBetween(now, end) < 0) return '已结束';
    if (duration == 1) return '今天';
    return '第 ${1 - until} 天 / 共 $duration 天';
  }

  Map<String, dynamic> toItem() => {
    'title': title,
    'date': dateKey(date),
    if (end != date) 'end': dateKey(end),
    'tentative': tentative,
  };

  factory CalendarEvent.read(Map<String, dynamic> json, {bool custom = false}) {
    final kind = custom
        ? EventKind.custom
        : EventKind.values.byName(json['kind']);
    final title = (json['title'] as String).trim();
    final date = _date(json['date']);
    final end = json['end'] == null ? date : _date(json['end']);
    _check(
      title.isNotEmpty && title.characters.length <= 40 && !end.isBefore(date),
    );
    _check(custom || kind != EventKind.custom);
    return CalendarEvent(
      kind,
      title,
      date,
      end: end,
      tentative: json['tentative'] as bool? ?? false,
    );
  }
}

class CalendarYear {
  CalendarYear(this.year, this.terms, this.events);
  final int year;
  final List<SchoolTerm> terms;
  final List<CalendarEvent> events;

  factory CalendarYear.read(Map<String, dynamic> json) {
    final year = json['year'] as int;
    final terms = [
      for (final t in json['terms'] as List)
        (
          start: _date(t['start']),
          end: _date(t['end']),
          weeks: t['weeks'] as int,
        ),
    ];
    _check(
      year >= 2026 && year <= DateTime.now().year + 1 && terms.length == 2,
    );
    final events = [
      for (final e in json['events'] as List) CalendarEvent.read(e),
    ];
    _check(events.length <= 100);
    final keys = <String>{};
    for (final event in events) {
      _check(
        !event.date.isBefore(DateTime(year, 8)) &&
            event.end.isBefore(DateTime(year + 1, 10)) &&
            keys.add('${event.title}/${dateKey(event.date)}'),
      );
      _check(event.duration <= (event.kind == EventKind.vacation ? 101 : 15));
    }
    for (final term in terms) {
      _check(
        term.weeks >= 15 &&
            term.weeks <= 24 &&
            daysBetween(term.start, term.end) ~/ 7 + 1 == term.weeks &&
            events.any(
              (e) => e.kind == EventKind.opening && e.date == term.start,
            ) &&
            events.any(
              (e) =>
                  e.kind == EventKind.registration &&
                  daysBetween(e.date, term.start) >= 0 &&
                  daysBetween(e.date, term.start) <= 7,
            ),
      );
    }
    final holidays = events
        .where((e) => e.kind == EventKind.holiday)
        .map((e) => e.title)
        .toSet();
    _check(holidays.containsAll({'中秋节', '国庆节', '元旦', '清明节', '劳动节', '端午节'}));
    final breaks = events.where((e) => e.kind == EventKind.vacation).toList();
    _check(breaks.length == 2 && breaks.every((e) => e.duration >= 15));
    final winter = breaks.singleWhere((e) => e.title == '寒假');
    final summer = breaks.singleWhere((e) => e.title == '暑假');
    _check(
      terms.first.start.year == year &&
          terms.first.end.year == year + 1 &&
          terms.last.start.year == year + 1 &&
          terms.last.end.year == year + 1 &&
          winter.date.isAfter(terms.first.end) &&
          winter.end.isBefore(terms.last.start) &&
          summer.date.isAfter(terms.last.end),
    );
    return CalendarYear(year, terms, events);
  }
}

class CalendarFeed {
  CalendarFeed(this.updated, this.years);
  final DateTime updated;
  final List<CalendarYear> years;

  factory CalendarFeed.decode(String raw) {
    _check(raw.length <= 128 * 1024);
    final json = jsonDecode(raw) as Map<String, dynamic>;
    _check(json['version'] == 1 && json['source'] == schoolSource);
    final updated = DateTime.parse(json['updated']);
    _check(
      updated.isUtc &&
          !updated.isAfter(DateTime.now().toUtc().add(const Duration(days: 1))),
    );
    final years = [
      for (final y in json['calendars'] as List) CalendarYear.read(y),
    ];
    _check(years.isNotEmpty && years.length <= 3);
    for (var i = 1; i < years.length; i++) {
      _check(years[i].year > years[i - 1].year);
    }
    return CalendarFeed(updated, years);
  }
}

// 2026–2027 reference calendar bundled with the original project. Holiday
// dates are generic; term dates are for reference only until replaced.
const builtInYear = {
  'year': 2026,
  'terms': [
    {'start': '2026-09-07', 'end': '2027-01-15', 'weeks': 19},
    {'start': '2027-02-22', 'end': '2027-06-25', 'weeks': 18},
  ],
  'events': [
    {'kind': 'registration', 'title': '老生报到', 'date': '2026-09-06'},
    {'kind': 'opening', 'title': '老生开始上课', 'date': '2026-09-07'},
    {'kind': 'registration', 'title': '普本新生报到', 'date': '2026-09-14'},
    {'kind': 'registration', 'title': '专转本新生报到', 'date': '2026-09-15'},
    {'kind': 'opening', 'title': '专转本新生开始上课', 'date': '2026-09-16'},
    {'kind': 'holiday', 'title': '中秋节', 'date': '2026-09-25'},
    {
      'kind': 'holiday',
      'title': '国庆节',
      'date': '2026-10-01',
      'end': '2026-10-07',
    },
    {'kind': 'opening', 'title': '普本新生开始上课', 'date': '2026-10-08'},
    {'kind': 'holiday', 'title': '元旦', 'date': '2027-01-01'},
    {
      'kind': 'vacation',
      'title': '寒假',
      'date': '2027-01-16',
      'end': '2027-02-20',
    },
    {'kind': 'registration', 'title': '报到注册', 'date': '2027-02-21'},
    {'kind': 'opening', 'title': '开始上课', 'date': '2027-02-22'},
    {'kind': 'holiday', 'title': '清明节', 'date': '2027-04-05'},
    {'kind': 'holiday', 'title': '劳动节', 'date': '2027-05-01'},
    {'kind': 'holiday', 'title': '端午节', 'date': '2027-06-09'},
    {
      'kind': 'vacation',
      'title': '暑假',
      'date': '2027-06-26',
      'end': '2027-08-28',
      'tentative': true,
    },
  ],
};
