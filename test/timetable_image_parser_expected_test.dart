import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/timetable_image_parser.dart';
import 'package:newclass/data/timetable_ocr.dart';

OcrTextItem _t(
  String text,
  double x,
  double y, {
  double w = 0.1,
  double h = 0.014,
}) => OcrTextItem(text: text, x: x, y: y, width: w, height: h);

Map<String, dynamic> _fixture() => jsonDecode(
  File('fixtures/expected_timetable.json').readAsStringSync(),
) as Map<String, dynamic>;

const _rowCenters = [0.20, 0.35, 0.50, 0.65, 0.80, 0.90];
const _headerBottom = 0.07;
const _columnCenters = [0.18, 0.295, 0.41, 0.525, 0.64, 0.755, 0.87];
const _rowLabels = ['1/2', '3/4', '5/6', '7/8', '9/10', '11/12'];

int _rowOf(int section) => ((section - 1) ~/ 2).clamp(0, 5);

({double top, double bottom}) _band(int row) {
  final top = row == 0
      ? _headerBottom
      : (_rowCenters[row - 1] + _rowCenters[row]) / 2;
  final gap = row == 0
      ? math.max(_rowCenters[0] - _headerBottom, 0.05)
      : row == _rowCenters.length - 1
      ? _rowCenters[row] - _rowCenters[row - 1]
      : _rowCenters[row + 1] - _rowCenters[row];
  final bottom = row == _rowCenters.length - 1
      ? _rowCenters[row] + gap * 0.58
      : (_rowCenters[row] + _rowCenters[row + 1]) / 2;
  return (top: top, bottom: bottom);
}

String _rawWeeks(Map<String, dynamic> course) {
  final weeks = (course['weeksList'] as List).cast<int>()..sort();
  switch (course['weeksType']) {
    case 'all':
      return '${weeks.first}-${weeks.last}周';
    case 'odd':
      return '${weeks.first}-${weeks.last}周(单)';
    case 'even':
      return '${weeks.first}-${weeks.last}周(双)';
    case 'custom':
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
  throw StateError('unknown weeks type');
}

List<int> _sections(Map<String, dynamic> course) {
  final parts = '${course['sections']}'.split('-').map(int.parse).toList();
  return [for (var s = parts.first; s <= parts.last; s++) s];
}

class _Record {
  _Record(this.course, this.section);
  final Map<String, dynamic> course;
  final int section;
  String get name => '${course['name']}';
  String get room => '${course['location']}';
  String get teacher => '${course['teacher']}';
  String get core => '($section-$section节)${_rawWeeks(course)}';
  List<String> get fields => [
    name,
    core,
    room,
    teacher,
    '48',
    if (name != '形势与政策') '3.0',
  ];
}

List<OcrTextItem> _layout({required bool oneLine}) {
  final data = _fixture();
  final courses = (data['courses'] as List).cast<Map<String, dynamic>>();
  final cells = <(int, int), List<_Record>>{};
  for (final course in courses) {
    for (final section in _sections(course)) {
      cells
          .putIfAbsent((course['weekday'] as int, _rowOf(section)), () => [])
          .add(_Record(course, section));
    }
  }
  final items = <OcrTextItem>[
    _t(
      '2026-2027年第1学期 26营养中外2 课程表',
      0.03,
      0.012,
      w: 0.42,
      h: 0.018,
    ),
    for (var day = 0; day < 7; day++)
      _t(
        '星期${['一', '二', '三', '四', '五', '六', '日'][day]}',
        _columnCenters[day] - 0.0325,
        0.045,
        w: 0.065,
        h: 0.018,
      ),
    for (var row = 0; row < _rowLabels.length; row++)
      _t(
        _rowLabels[row],
        0.02,
        _rowCenters[row] - 0.007,
        w: 0.06,
        h: 0.014,
      ),
    _t('上午', 0.004, 0.258, w: 0.028, h: 0.010),
    _t('下午', 0.004, 0.585, w: 0.028, h: 0.010),
    _t('晚上', 0.004, 0.835, w: 0.028, h: 0.010),
    _t(
      '本学期2026-09-07正式上课至2027-01-24结束，共20周',
      0.03,
      0.965,
      w: 0.5,
      h: 0.014,
    ),
  ];
  final cellKeys = cells.keys.toList()
    ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  for (final key in cellKeys) {
    final records = cells[key]!;
    final centerX = _columnCenters[key.$1 - 1];
    final band = _band(key.$2);
    if (oneLine) {
      final step = 0.022;
      final start =
          (band.top + band.bottom) / 2 - step * (records.length - 1) / 2;
      for (var i = 0; i < records.length; i++) {
        items.add(
          _t(
            records[i].fields.join('/'),
            centerX - 0.055,
            start + step * i - 0.007,
            w: 0.11,
            h: 0.014,
          ),
        );
      }
    } else {
      final total = records.fold<int>(
        0,
        (sum, record) => sum + record.fields.length,
      );
      final available = band.bottom - band.top;
      final step = math.min(0.0105, available * 0.84 / math.max(1, total - 1));
      final height = step * 0.70;
      final start =
          band.top + (available - step * (total - 1)) / 2 - height / 2;
      var line = 0;
      for (final record in records) {
        for (final field in record.fields) {
          items.add(
            _t(
              field,
              centerX - 0.055,
              start + step * line,
              w: 0.11,
              h: height,
            ),
          );
          line++;
        }
      }
    }
  }
  return items;
}

String _normalize(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      buffer.writeCharCode(rune - 0xFF10 + 0x30);
    } else if (rune >= 0xFF21 && rune <= 0xFF3A) {
      buffer.writeCharCode(rune - 0xFF21 + 0x41);
    } else if (rune >= 0xFF41 && rune <= 0xFF5A) {
      buffer.writeCharCode(rune - 0xFF41 + 0x61);
    } else {
      switch (rune) {
        case 0xFF1A:
        case 0x2236:
          buffer.write(':');
        case 0xFF08:
          buffer.write('(');
        case 0xFF09:
          buffer.write(')');
        case 0xFF0C:
          buffer.write(',');
        case 0x2160:
          buffer.write('I');
        case 0x2161:
          buffer.write('II');
        case 0x2162:
          buffer.write('III');
        case 0x2013:
        case 0x2014:
        case 0x2010:
        case 0xFF0D:
          buffer.write('-');
        default:
          if (rune == 0x20 || rune == 0x3000 || rune == 0x09) {
            // Ignore whitespace for comparison.
          } else {
            buffer.writeCharCode(rune);
          }
      }
    }
  }
  return buffer.toString().toUpperCase();
}

void _compare(List<ImportedCourse> actual, Map<String, dynamic> fixture) {
  final expected = (fixture['courses'] as List).cast<Map<String, dynamic>>();
  expect(actual.length, expected.length, reason: 'course count');
  final used = <int>{};
  for (var e = 0; e < expected.length; e++) {
    final want = expected[e];
    final wantWeeks = (want['weeksList'] as List).cast<int>();
    final match = actual.indexed.where((entry) {
      if (used.contains(entry.$1)) return false;
      final c = entry.$2;
      return c.day == want['weekday'] &&
          c.periodLabel ==
              '第${(want['sections'] as String).replaceAll('-', '-')}节' &&
          _normalize(c.name) == _normalize('${want['name']}') &&
          _normalize(c.teacher) == _normalize('${want['teacher']}') &&
          _normalize(c.room) == _normalize('${want['location']}') &&
          _weeksEqual(c.weeks, wantWeeks);
    }).firstOrNull;
    expect(
      match,
      isNotNull,
      reason:
          'missing expected #$e ${want['name']} 周${want['weekday']} '
          '${want['sections']} ${want['weeks']} ${want['location']} '
          '${want['teacher']}',
    );
    if (match != null) used.add(match.$1);
  }
  expect(used.length, expected.length);
}

bool _weeksEqual(List<int> actual, List<int> expected) {
  final a = [...actual]..sort();
  final b = [...expected]..sort();
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void main() {
  test('recognises 20 courses from one-line records and matches the golden JSON', () {
    final fixture = _fixture();
    final result = TimetableImageParser.parse(_layout(oneLine: true));
    expect(result.problem, isNull);
    _compare(result.courses, fixture);
    expect(result.semester.name, '2026-2027年第1学期');
    expect(result.semester.startDate, DateTime(2026, 9, 7));
    expect(result.semester.endDate, DateTime(2027, 1, 24));
    expect(result.semester.totalWeeks, 20);
    final writing = result.courses.firstWhere(
      (c) => _normalize(c.name) == _normalize('英语 I：写作'),
    );
    expect(writing.timeRange, '12:35-13:55');
    expect(writing.timeAutoFilled, isTrue);
    final health = result.courses.firstWhere((c) => c.name == '心理健康教育');
    expect(health.timeRange, '08:35-09:55');
    final grouped = result.courses.where((c) => c.isGroup).toList();
    expect(grouped.length, 2);
    expect(grouped.every((c) => c.note.contains('分组课')), isTrue);
    final all = result.courses;
    expect(all.every((c) => c.timeRange.isNotEmpty), isTrue);
  });

  test('recognises stacked multi-line fields inside cells', () {
    final fixture = _fixture();
    final result = TimetableImageParser.parse(_layout(oneLine: false));
    expect(result.problem, isNull);
    _compare(result.courses, fixture);
  });
}
