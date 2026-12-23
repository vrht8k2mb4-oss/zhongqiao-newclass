import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/timetable_image_parser.dart';
import 'package:newclass/data/timetable_ocr.dart';

OcrTextItem _t(
  String text,
  double x,
  double y, {
  double w = 0.12,
  double h = 0.012,
  double confidence = 1.0,
}) => OcrTextItem(
  text: text,
  x: x,
  y: y,
  width: w,
  height: h,
  confidence: confidence,
);

/// A compact 3-day grid with one populated Monday cell. Body lines are stacked
/// around [rowCenter] so each test controls the exact OCR text and geometry.
List<OcrTextItem> _oneCell(
  List<String> lines, {
  String rowLabel = '3/4',
  double rowCenter = 0.45,
  String? rowTime,
  List<OcrTextItem> extra = const [],
}) {
  const centers = [0.15, 0.45, 0.75];
  final items = <OcrTextItem>[
    for (var d = 0; d < 3; d++)
      _t(
        ['星期一', '星期二', '星期三'][d],
        [0.115, 0.295, 0.475][d],
        0.04,
        w: 0.065,
        h: 0.014,
      ),
    for (var r = 0; r < 3; r++)
      _t(
        ['1/2', '3/4', '5/6'][r],
        0.02,
        centers[r] - 0.006,
        w: 0.06,
        h: 0.012,
      ),
  ];
  if (rowTime != null) {
    final r = centers.indexOf(rowCenter);
    items.add(
      _t(
        rowTime,
        0.075,
        centers[r] - 0.006,
        w: 0.09,
        h: 0.012,
      ),
    );
  }
  // Row label to replace if the caller uses a custom time-bearing label.
  if (rowLabel != '3/4') {
    items.removeWhere((item) => item.text == '3/4');
    items.add(_t(rowLabel, 0.02, rowCenter - 0.006, w: 0.06, h: 0.012));
  }
  const step = 0.012;
  final start = rowCenter - step * (lines.length - 1) / 2 - 0.006;
  for (var i = 0; i < lines.length; i++) {
    items.add(_t(lines[i], 0.12, start + i * step, w: 0.16, h: 0.010));
  }
  items.addAll(extra);
  return items;
}

void main() {
  test('supports every week expression in the specification', () {
    expect(TimetableImageParser.parseWeeksExpression('3-18周'), [
      for (var i = 3; i <= 18; i++) i,
    ]);
    expect(TimetableImageParser.parseWeeksExpression('4-18周(双)'), [
      for (var i = 4; i <= 18; i += 2) i,
    ]);
    expect(TimetableImageParser.parseWeeksExpression('3-17周(单)'), [
      for (var i = 3; i <= 17; i += 2) i,
    ]);
    expect(TimetableImageParser.parseWeeksExpression('3-8周,15-16周'), [
      3, 4, 5, 6, 7, 8, 15, 16,
    ]);
    expect(TimetableImageParser.parseWeeksExpression('9-14周,17-18周'), [
      9, 10, 11, 12, 13, 14, 17, 18,
    ]);
    expect(TimetableImageParser.parseWeeksExpression('5-8周'), [5, 6, 7, 8]);
    expect(TimetableImageParser.parseWeeksExpression('1-8,10-16周(双)'), [
      2, 4, 6, 8, 10, 12, 14, 16,
    ]);
  });

  test('parses an inline record without slashes and fills the default time', () {
    final result = TimetableImageParser.parse(
      _oneCell([
        '大学信息技术 (3-3节)4-18周(双) 本部 35-311 王红 48 3.0',
      ]),
    );
    expect(result.problem, isNull);
    expect(result.courses.length, 1);
    final course = result.courses.single;
    expect(course.name, '大学信息技术');
    expect(course.room, '本部 35-311');
    expect(course.teacher, '王红');
    expect(course.hours, '48');
    expect(course.credits, '3.0');
    expect(course.day, 1);
    expect(course.firstSection, 3);
    expect(course.lastSection, 3);
    expect(course.timeRange, '10:10-11:30');
    expect(course.timeAutoFilled, isTrue);
    expect(course.reviewFields, isEmpty);
  });

  test('merges per-section siblings and splits by teacher or week set', () {
    final result = TimetableImageParser.parse(
      _oneCell([
        '有机化学无机化学',
        '(3-3节)3-8周,15-16周',
        '本部 10-303',
        '徐国财',
        '48',
        '3.0',
        '有机化学无机化学',
        '(4-4节)3-8周,15-16周',
        '本部 10-303',
        '徐国财',
        '48',
        '3.0',
        '有机化学无机化学',
        '(3-3节)9-14周,17-18周',
        '本部 10-303',
        '于子涵',
        '48',
        '3.0',
        '有机化学无机化学',
        '(4-4节)9-14周,17-18周',
        '本部 10-303',
        '于子涵',
        '48',
        '3.0',
      ]),
    );
    expect(result.courses.length, 2);
    expect(result.courses[0].teacher, '徐国财');
    expect(result.courses[0].periodLabel, '第3-4节');
    expect(result.courses[0].weeks, [3, 4, 5, 6, 7, 8, 15, 16]);
    expect(result.courses[0].timeRange, '10:10-11:30');
    expect(result.courses[1].teacher, '于子涵');
    expect(result.courses[1].periodLabel, '第3-4节');
    expect(result.courses[1].weeks, [9, 10, 11, 12, 13, 14, 17, 18]);
  });

  test('keeps alternating odd/even courses from the same cell separate', () {
    final result = TimetableImageParser.parse(
      _oneCell([
        '习近平新时代中国特色社会主义思想概论',
        '(3-3节)3-17周(单)',
        '本部 10-501',
        '王瑶',
        '48',
        '3.0',
        '习近平新时代中国特色社会主义思想概论',
        '(4-4节)3-17周(单)',
        '本部 10-501',
        '王瑶',
        '48',
        '3.0',
        '思想道德与法治',
        '(3-3节)4-18周(双)',
        '本部 42-409',
        '李英平',
        '48',
        '3.0',
        '思想道德与法治',
        '(4-4节)4-18周(双)',
        '本部 42-409',
        '李英平',
        '48',
        '3.0',
      ]),
    );
    expect(result.courses.length, 2);
    expect(result.courses[0].name, '习近平新时代中国特色社会主义思想概论');
    expect(result.courses[0].periodLabel, '第3-4节');
    expect(result.courses[0].weeksType, 'odd');
    expect(result.courses[1].name, '思想道德与法治');
    expect(result.courses[1].periodLabel, '第3-4节');
    expect(result.courses[1].weeksType, 'even');
  });

  test('honours an explicitly printed time and a time on the row label', () {
    final explicit = TimetableImageParser.parse(
      _oneCell([
        '大学物理',
        '(3-4节)3-18周',
        '本部 10-202',
        '张三',
        '8:40-10:00',
        '48',
        '3.0',
      ]),
    );
    expect(explicit.courses.single.timeRange, '08:40-10:00');
    expect(explicit.courses.single.timeAutoFilled, isFalse);

    final rowTime = TimetableImageParser.parse(
      _oneCell(
        [
          '大学物理',
          '(3-4节)3-18周',
          '本部 10-202',
          '张三',
          '48',
          '3.0',
        ],
        rowTime: '10:15-11:35',
      ),
    );
    expect(rowTime.courses.single.timeRange, '10:15-11:35');
    expect(rowTime.courses.single.timeAutoFilled, isFalse);
  });

  test('uses the left section row when a record omits its section', () {
    final result = TimetableImageParser.parse(
      _oneCell([
        '大学物理',
        '3-18周',
        '本部 10-202',
        '张三',
        '48',
        '3.0',
      ]),
    );
    final course = result.courses.single;
    expect(course.periodLabel, '第3-4节');
    expect(course.timeRange, '10:10-11:30');
    expect(course.timeAutoFilled, isTrue);
  });

  test('tolerates five fields and flags missing or low-confidence fields', () {
    final result = TimetableImageParser.parse(
      _oneCell([
        '大学物理',
        '(3-4节)3-18周',
        '本部 10-202',
        '张三',
        '48',
      ]),
    );
    final course = result.courses.single;
    expect(course.hours, '48');
    expect(course.credits, '');
    expect(course.reviewFields, isNot(contains(ImportedCourse.fieldRoom)));
    expect(course.reviewFields, isNot(contains(ImportedCourse.fieldTeacher)));

    final normal = TimetableImageParser.parse(
      _oneCell([
        '大学物理',
        '(3-4节)3-18周',
        '本部 10-202',
        '张三',
        '48',
        '3.0',
      ]),
    );
    expect(normal.courses.single.reviewFields, isEmpty);

    // Vision confidence below the review threshold must highlight the field.
    final uncertainItems = [
      for (final item in _oneCell([
        '大学物理',
        '(3-4节)3-18周',
        '本部 10-202',
        '张三',
        '48',
        '3.0',
      ]))
        item.text == '张三'
            ? _t(
                item.text,
                item.x,
                item.y,
                w: item.width,
                h: item.height,
                confidence: 0.25,
              )
            : item,
    ];
    final uncertain = TimetableImageParser.parse(uncertainItems);
    expect(uncertain.courses.single.teacher, '张三');
    expect(
      uncertain.courses.single.reviewFields,
      contains(ImportedCourse.fieldTeacher),
    );

    final missing = TimetableImageParser.parse(
      _oneCell([
        '大学物理',
        '(3-4节)3-18周',
        '张三',
      ]),
    );
    final flagged = missing.courses.single;
    expect(flagged.room, isEmpty);
    expect(flagged.reviewFields, contains(ImportedCourse.fieldRoom));
  });

  test('reports a clear Chinese problem for a non-timetable image', () {
    final missingHeader = TimetableImageParser.parse([
      _t('大学物理', 0.2, 0.2),
      _t('(3-4节)3-18周', 0.2, 0.23),
    ]);
    expect(missingHeader.courses, isEmpty);
    expect(missingHeader.problem, contains('星期一'));

    final empty = TimetableImageParser.parse(const []);
    expect(empty.courses, isEmpty);
    expect(empty.problem, contains('没有识别到文字'));

    final noCourses = TimetableImageParser.parse(_oneCell([]));
    expect(noCourses.courses, isEmpty);
    expect(noCourses.problem, isNotNull);
  });
}
