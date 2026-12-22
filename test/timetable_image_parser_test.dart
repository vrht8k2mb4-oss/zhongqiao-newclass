import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/schedule/timetable_image_parser.dart';
import 'package:newclass/data/timetable_ocr.dart';

OcrTextItem _t(String text, double x, double y, {double w = 0.1, double h = 0.02}) =>
    OcrTextItem(text: text, x: x, y: y, width: w, height: h);

List<OcrTextItem> _grid() => [
  // 星期表头
  _t('星期一', 0.20, 0.10, w: 0.08),
  _t('星期二', 0.34, 0.10, w: 0.08),
  _t('星期三', 0.48, 0.10, w: 0.08),
  _t('星期四', 0.62, 0.10, w: 0.08),
  _t('星期五', 0.76, 0.10, w: 0.08),
  // 左侧节次轴
  _t('1-2节', 0.02, 0.27, w: 0.06),
  _t('3-4节', 0.02, 0.47, w: 0.06),
  _t('5-6节', 0.02, 0.70, w: 0.06),
  // 周一 1-2 节（节次由左侧轴推断）
  _t('高等数学', 0.18, 0.23, w: 0.12),
  _t('李四', 0.18, 0.255, w: 0.12),
  _t('1-16周', 0.18, 0.28, w: 0.12),
  _t('图文楼203', 0.18, 0.305, w: 0.12),
  // 周三 3-4 节，双周
  _t('大学英语', 0.46, 0.43, w: 0.12),
  _t('王五', 0.46, 0.455, w: 0.12),
  _t('2-16周(双)', 0.46, 0.48, w: 0.12),
  _t('1号楼101', 0.46, 0.505, w: 0.12),
  // 周五 5-6 节，节次写在课程格内
  _t('体育', 0.74, 0.65, w: 0.12),
  _t('(5-6节)1-8周', 0.74, 0.675, w: 0.12),
  _t('赵六', 0.74, 0.70, w: 0.12),
  _t('操场', 0.74, 0.725, w: 0.12),
  // 无法确定节次的孤立文字（应计入 skipped）
  _t('临时通知', 0.18, 0.58, w: 0.12),
];

void main() {
  test('parses courses from a typical weekly timetable screenshot', () {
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

    final english = result.courses[1];
    expect(english.name, '大学英语');
    expect(english.teacher, '王五');
    expect(english.room, '1号楼101');
    expect(english.day, 3);
    expect(english.firstSection, 3);
    expect(english.lastSection, 4);
    expect(english.weeks, [2, 4, 6, 8, 10, 12, 14, 16]);

    final pe = result.courses[2];
    expect(pe.name, '体育');
    expect(pe.teacher, '赵六');
    expect(pe.room, '操场');
    expect(pe.day, 5);
    expect(pe.firstSection, 5);
    expect(pe.lastSection, 6);
    expect(pe.weeks, List.generate(8, (i) => i + 1));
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
