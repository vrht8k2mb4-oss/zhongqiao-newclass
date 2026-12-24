import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/schedule_parser.dart';

Map<String, dynamic> _course({
  required String name,
  String teacher = '张三',
  String room = '1号楼101',
  Object day = '1',
  Object jcs = '1-2',
  Object jc = '1-2节',
  String zcd = '1-16周',
}) => {
  'kcmc': name,
  'xm': teacher,
  'cdmc': room,
  'xqj': day,
  'jcs': jcs,
  'jc': jc,
  'zcd': zcd,
};

void main() {
  final slots = List<ScheduleSlot>.generate(
    12,
    (i) => ScheduleSlot(
      label: '第${i + 1}节',
      sections: [i + 1],
      timeRange: i == 0 ? '08:30-09:15' : (i == 1 ? '09:25-10:10' : ''),
    ),
  );

  test('parses week expressions from the Zhengfang timetable', () {
    final data = ScheduleParser.parseZhengfang({
      'xsxx': {'XNM': '2026', 'XQM': '3'},
      'kbList': [
        _course(name: 'A', zcd: '1-6周,9-17周'),
        _course(name: 'B', zcd: '2-6周(双),12-16周(双)'),
        _course(name: 'C', zcd: '1-3周(单),7周,11-15周(单)'),
        _course(name: 'D', zcd: '1周,7-15周(单)'),
        _course(name: 'E', zcd: '5周,9周'),
        _course(name: 'F', zcd: '15周'),
      ],
    }, slots: slots);
    expect(data.semester, '2026-2027-1');
    final weeks = {for (final c in data.courses) c.name: c.weeks};
    expect(weeks['A'], [1, 2, 3, 4, 5, 6, 9, 10, 11, 12, 13, 14, 15, 16, 17]);
    expect(weeks['B'], [2, 4, 6, 12, 14, 16]);
    expect(weeks['C'], [1, 3, 7, 11, 13, 15]);
    expect(weeks['D'], [1, 7, 9, 11, 13, 15]);
    expect(weeks['E'], [5, 9]);
    expect(weeks['F'], [15]);
  });

  test('maps courses, sections, rooms and times', () {
    final data = ScheduleParser.parseZhengfang({
      'xsxx': {'XNM': '2026', 'XQM': '12'},
      'kbList': [
        _course(
          name: '高等数学',
          teacher: '李四',
          room: '图文楼203',
          day: '2',
          jcs: '3-5',
          jc: '3-5节',
          zcd: '1-8周',
        ),
        _course(name: '体育', jcs: '1-2,4', jc: '1-2,4节', zcd: '1周'),
      ],
      'sjkList': [
        {'kcmc': '实训', 'jsxm': '王五', 'qsjsz': '第17周'},
      ],
    }, slots: slots);
    expect(data.semester, '2026-2027-2');
    final math = data.courses.first;
    expect(math.name, '高等数学');
    expect(math.teacher, '李四');
    expect(math.room, '图文楼203');
    expect(math.day, 2);
    expect(math.sections, [3, 4, 5]);
    expect(math.weeks, [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(math.rawWeeks, '1-8周');
    expect(math.rawPeriod, '3-5节');
    final pe = data.courses[1];
    expect(pe.sections, [1, 2, 4]);
    // v5：没有时间的节次会用内置节次时间表补齐，4 节末尾落在 3-4 节的 11:30。
    expect(pe.timeRange, '08:30-11:30');
    expect(data.notes.join(), contains('实训'));
    expect(data.slots.length, 12);
  });

  test('keeps rows without a usable weekday in notes instead of dropping them', () {
    final data = ScheduleParser.parseZhengfang({
      'xsxx': {'XNM': '2026', 'XQM': '3'},
      'kbList': [
        _course(name: '线上课', day: '', zcd: '1-4周'),
        _course(name: '正常课', day: '3'),
      ],
    }, slots: slots);
    expect(data.courses.map((c) => c.name), ['正常课']);
    expect(data.notes.join(), contains('线上课'));
  });

  test('falls back to 12 single-period slots when no bell schedule is available', () {
    final data = ScheduleParser.parseZhengfang({
      'kbList': [_course(name: '晚课', day: '5', jcs: '11-12', jc: '11-12节')],
    });
    expect(data.slots.length, 12);
    expect(data.slots[10].sections, [11]);
    expect(data.courses.single.sections, [11, 12]);
    expect(data.maxWeek, 16);
  });
}
