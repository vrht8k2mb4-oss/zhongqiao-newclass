import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/timetable_image_parser.dart';
import 'package:newclass/data/timetable_ocr.dart';

OcrTextItem _t(
  String text,
  double x,
  double y, {
  double w = 0.12,
  double h = 0.012,
}) => OcrTextItem(text: text, x: x, y: y, width: w, height: h);

List<OcrTextItem> _grid() => [
  // 星期表头（周四/周末为空列，也不能报错）
  _t('星期一', 0.115, 0.04, w: 0.065),
  _t('星期二', 0.295, 0.04, w: 0.065),
  _t('星期三', 0.475, 0.04, w: 0.065),
  _t('星期四', 0.655, 0.04, w: 0.065),
  _t('星期五', 0.835, 0.04, w: 0.065),
  // 左侧节次轴
  _t('1/2', 0.02, 0.144, w: 0.06),
  _t('3/4', 0.02, 0.444, w: 0.06),
  _t('5/6', 0.02, 0.744, w: 0.06),
  // 周一 1-2 节
  _t('高等数学/(1-2节)1-16周/图文楼203/李四/48/3.0', 0.12, 0.14, w: 0.16),
  // 周三 3-4 节，双周
  _t('大学英语/(3-4节)2-16周(双)/1号楼101/王五/48/3.0', 0.48, 0.44, w: 0.16),
  // 周五 5-6 节，节次写在课程格内
  _t('体育/(5-6节)1-8周/操场/赵六/48/3.0', 0.84, 0.74, w: 0.16),
  // 无法确定节次的孤立文字（应计入 skipped）
  _t('临时通知', 0.18, 0.65, w: 0.10),
];

void main() {
  test('parses courses from a weekly timetable grid', () {
    final result = TimetableImageParser.parse(_grid());
    expect(result.problem, isNull);
    expect(result.courses.length, 3);
    expect(result.skipped, 1);

    final math = result.courses[0];
    expect(math.name, '高等数学');
    expect(math.teacher, '李四');
    expect(math.room, '图文楼203');
    expect(math.day, 1);
    expect(math.firstSection, 1);
    expect(math.lastSection, 2);
    expect(math.weeks, List.generate(16, (i) => i + 1));
    expect(math.timeRange, '08:35-09:55');
    expect(math.timeAutoFilled, isTrue);

    final english = result.courses[1];
    expect(english.name, '大学英语');
    expect(english.teacher, '王五');
    expect(english.room, '1号楼101');
    expect(english.day, 3);
    expect(english.firstSection, 3);
    expect(english.lastSection, 4);
    expect(english.weeks, [2, 4, 6, 8, 10, 12, 14, 16]);
    expect(english.timeRange, '10:10-11:30');

    final pe = result.courses[2];
    expect(pe.name, '体育');
    expect(pe.teacher, '赵六');
    expect(pe.room, '操场');
    expect(pe.day, 5);
    expect(pe.firstSection, 5);
    expect(pe.lastSection, 6);
    expect(pe.weeks, List.generate(8, (i) => i + 1));
    expect(pe.timeRange, '12:35-13:55');
  });

  test('reports a clear problem when weekday headers are missing', () {
    final result = TimetableImageParser.parse([
      _t('高等数学', 0.2, 0.3),
      _t('1-16周', 0.2, 0.33),
    ]);
    expect(result.courses, isEmpty);
    expect(result.problem, contains('星期一'));
  });

  test('parses user-edited week expressions', () {
    expect(TimetableImageParser.parseWeeksExpression('1-8周,10-16周(双)'), [
      1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16,
    ]);
    expect(TimetableImageParser.parseWeeksExpression('1-4'), [1, 2, 3, 4]);
    expect(TimetableImageParser.parseWeeksExpression('5周'), [5]);
    expect(TimetableImageParser.parseWeeksExpression(''), isEmpty);
  });
}
