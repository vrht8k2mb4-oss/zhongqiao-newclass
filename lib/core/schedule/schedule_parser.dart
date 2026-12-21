import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/course.dart';
import '../models/schedule_data.dart';

class ScheduleParseException implements Exception {
  const ScheduleParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ScheduleParser {
  const ScheduleParser._();

  static ScheduleData parse(String html, {DateTime? fetchedAt}) {
    final document = html_parser.parse(html);
    final table = document.querySelector('table#kbtable');
    if (table == null) {
      throw const ScheduleParseException('未找到课表表格');
    }

    final rows = table.querySelectorAll('tr');
    if (rows.isEmpty) {
      throw const ScheduleParseException('课表为空');
    }

    final headerCells = rows.first.children
        .where((node) => node.localName == 'th' || node.localName == 'td')
        .toList();
    var weekdays = headerCells
        .skip(1)
        .take(7)
        .map((node) => _collapse(node.text))
        .toList();
    if (weekdays.length != 7 || weekdays.any((day) => day.isEmpty)) {
      weekdays = List<String>.from(ScheduleData.weekdayNames);
    }

    final slots = <ScheduleSlot>[];
    final courses = <Course>[];
    final notes = <String>[];

    for (final row in rows.skip(1)) {
      final rowChildren = row.children;
      dom.Element? head;
      for (final node in rowChildren) {
        if (node.localName == 'th') {
          head = node;
          break;
        }
      }
      if (head == null) continue;

      final headText = _collapse(head.text);
      if (!headText.contains('节')) {
        final cells = row.children
            .where((node) => node.localName == 'td')
            .toList();
        final source = cells.isEmpty
            ? row.text
            : cells.map((cell) => cell.text).join(' ');
        final text = _collapse(source).replaceFirst(
          RegExp(r'^备注\s*[:：]\s*'),
          '',
        );
        if (text.isNotEmpty) notes.add(text);
        continue;
      }

      final sectionMatch = RegExp(r'([\d,，]+)\s*节').firstMatch(headText);
      final sections = sectionMatch == null
          ? const <int>[]
          : _expandIntRanges(sectionMatch.group(1)!);
      final timeMatch = RegExp(
        r'(\d{1,2}:\d{2}\s*-\s*\d{1,2}:\d{2})',
      ).firstMatch(headText);
      final timeRange = timeMatch?.group(1)?.replaceAll(' ', '') ?? '';
      final timeLabel = timeRange.isNotEmpty
          ? headText.split(timeRange).first.trim()
          : headText;
      slots.add(
        ScheduleSlot(
          label: timeLabel,
          sections: sections,
          timeRange: timeRange,
        ),
      );

      final cells = row.children
          .where((node) => node.localName == 'td')
          .take(7)
          .toList();
      for (var index = 0; index < cells.length; index++) {
        final day = index + 1;
        final cell = cells[index];
        final contentDivs = cell.querySelectorAll('div.kbcontent');
        for (final div in contentDivs) {
          if (div.classes.contains('kbcontent1')) continue;
          if (_collapse(div.text).isEmpty) continue;
          final blocks = div.innerHtml.split(RegExp(r'-{3,}'));
          for (final block in blocks) {
            if (block.trim().isEmpty) continue;
            final parsed = _parseBlock(block);
            if (parsed.name.isEmpty) continue;
            courses.add(
              Course(
                name: parsed.name,
                teacher: parsed.teacher,
                room: parsed.room,
                day: day,
                sections: parsed.sections.isEmpty
                    ? sections
                    : parsed.sections,
                weeks: parsed.weeks,
                rawWeeks: parsed.rawWeeks,
                rawPeriod: parsed.rawPeriod,
                flag: parsed.flag,
                timeLabel: timeLabel,
                timeRange: timeRange,
              ),
            );
          }
        }
      }
    }

    return ScheduleData(
      semester: _selectedValue(document, 'xnxq01id'),
      timeModeId: _selectedValue(document, 'kbjcmsid'),
      weekdays: weekdays,
      slots: slots,
      courses: courses,
      notes: notes,
      fetchedAt: fetchedAt ?? DateTime.now(),
      currentWeekHint: int.tryParse(_selectedValue(document, 'zc')),
    );
  }

  /// Parses the JSON timetable returned by the Zhengfang new academic system
  /// (`kbcx/xskbcx_cxXsgrkb.html`), used by Shanghai Zhongqiao Vocational and
  /// Technical University.
  static ScheduleData parseZhengfang(
    Map<String, dynamic> json, {
    List<ScheduleSlot> slots = const [],
    String semester = '',
    int weekCount = 0,
    DateTime? fetchedAt,
  }) {
    final rawList = json['kbList'];
    final courses = <Course>[];
    final notes = <String>[];
    final resolvedSlots = slots.isNotEmpty
        ? slots
        : List<ScheduleSlot>.generate(
            12,
            (index) => ScheduleSlot(
              label: '第${index + 1}节',
              sections: [index + 1],
              timeRange: '',
            ),
          );

    if (rawList is List) {
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final name = _cleanZfText(item['kcmc']);
        if (name.isEmpty) continue;
        final day = int.tryParse('${item['xqj'] ?? ''}'.trim());
        final rawPeriod = _cleanZfText(item['jc']).isNotEmpty
            ? _cleanZfText(item['jc'])
            : '${_cleanZfText(item['jcs'])}节';
        final sections = _zfSections(item['jcs'], fallback: item['jc']);
        final rawWeeks = _cleanZfText(item['zcd']);
        final weeks = _parseZfWeeks(rawWeeks);
        if (day == null || day < 1 || day > 7 || sections.isEmpty) {
          final where = [
            if (rawWeeks.isNotEmpty) rawWeeks,
            if (rawPeriod.isNotEmpty) rawPeriod,
            if (_cleanZfText(item['cdmc']).isNotEmpty)
              _cleanZfText(item['cdmc']),
          ].join(' · ');
          notes.add(where.isEmpty ? name : '$name（$where）');
          continue;
        }
        final start = sections.reduce((a, b) => a < b ? a : b);
        final end = sections.reduce((a, b) => a > b ? a : b);
        final range = ScheduleSlot.rangeFor(resolvedSlots, sections);
        final slot = resolvedSlots
            .where((s) => s.sections.contains(start))
            .firstOrNull;
        final teacher = _cleanZfText(item['xm']);
        courses.add(
          Course(
            name: name,
            teacher: teacher.isNotEmpty
                ? teacher
                : _cleanZfText(item['jsxm']),
            room: _cleanZfText(item['cdmc']),
            day: day,
            sections: sections,
            weeks: weeks,
            rawWeeks: rawWeeks,
            rawPeriod: rawPeriod,
            timeLabel: start == end ? '第$start节' : '第$start-$end节',
            timeRange: range.isNotEmpty ? range : slot?.timeRange ?? '',
          ),
        );
      }
    }

    final practice = json['sjkList'];
    if (practice is List) {
      for (final raw in practice) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final name = _cleanZfText(item['kcmc']);
        if (name.isEmpty) continue;
        final detail = [
          _cleanZfText(item['jsxm']),
          _cleanZfText(item['qsjsz']),
          _cleanZfText(item['sjkcgs']),
          _cleanZfText(item['qtkcgs']),
        ].where((e) => e.isNotEmpty).join(' · ');
        notes.add(detail.isEmpty ? name : '$name（$detail）');
      }
    }
    final links = json['jxhjkcList'];
    if (links is List) {
      for (final raw in links) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final name = _cleanZfText(item['kcmc'] ?? item['jxjmc'] ?? item['mc']);
        if (name.isEmpty) continue;
        final detail = _cleanZfText(
          item['qsjsz'] ?? item['kxrq'] ?? item['sj'],
        );
        notes.add(detail.isEmpty ? name : '$name（$detail）');
      }
    }

    final xsxx = json['xsxx'];
    final resolvedSemester = semester.isNotEmpty
        ? semester
        : (xsxx is Map ? _zfSemester(xsxx) : '');
    return ScheduleData(
      semester: resolvedSemester,
      timeModeId: '',
      weekdays: List<String>.from(ScheduleData.weekdayNames),
      slots: resolvedSlots,
      courses: courses,
      notes: notes,
      fetchedAt: fetchedAt ?? DateTime.now(),
      weekCount: weekCount > 0
          ? weekCount
          : courses.fold<int>(
              0,
              (max, c) =>
                  c.weeks.isNotEmpty && c.weeks.last > max ? c.weeks.last : max,
            ),
    );
  }

  /// Converts the `xsxx` block (XNM / XQM) into the app's term id, for
  /// example `2026-2027-1`.
  static String zhengfangSemester(Object? xsxx) =>
      xsxx is Map ? _zfSemester(xsxx) : '';

  static String _zfSemester(Map xsxx) {
    final yearMatch = RegExp(
      r'(\d{4})',
    ).firstMatch('${xsxx['XNM'] ?? xsxx['XNMC'] ?? ''}');
    if (yearMatch == null) return '';
    final year = int.parse(yearMatch.group(1)!);
    final xqm = '${xsxx['XQM'] ?? xsxx['XQ'] ?? ''}'.trim();
    final term = switch (xqm) {
      '3' || '1' => 1,
      '12' || '2' => 2,
      '16' || '3' => 3,
      _ => 1,
    };
    return '$year-${year + 1}-$term';
  }

  static String _cleanZfText(Object? value) {
    if (value == null) return '';
    return _collapse(
      '$value'
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&'),
    ).trim();
  }

  static List<int> _zfSections(Object? jcs, {Object? fallback}) {
    for (final candidate in [jcs, fallback]) {
      final text = '${candidate ?? ''}'
          .replaceAll('，', ',')
          .replaceAll('、', ',')
          .replaceAll('－', '-')
          .replaceAll('—', '-')
          .replaceAll('~', '-')
          .replaceAll('～', '-');
      final tokens = RegExp(r'\d+\s*-\s*\d+|\d+').allMatches(text);
      if (tokens.isEmpty) continue;
      final sections = <int>{};
      for (final token in tokens) {
        final t = token.group(0)!.replaceAll(' ', '');
        final range = RegExp(r'^(\d+)-(\d+)$').firstMatch(t);
        if (range != null) {
          var a = int.parse(range.group(1)!);
          var b = int.parse(range.group(2)!);
          if (a > b) {
            final tmp = a;
            a = b;
            b = tmp;
          }
          if (b - a > 20) continue;
          for (var v = a; v <= b; v++) {
            if (v > 0) sections.add(v);
          }
        } else {
          final v = int.parse(t);
          if (v > 0) sections.add(v);
        }
      }
      if (sections.isNotEmpty) {
        final sorted = sections.toList()..sort();
        return sorted;
      }
    }
    return const [];
  }

  /// Parses expressions such as `1-6周,9-17周`, `2-6周(双)`, `1-3周(单),7周`
  /// or `5周,9周`. The parity marker applies to its own comma segment.
  static List<int> _parseZfWeeks(String raw) {
    if (raw.isEmpty) return const [];
    final text = raw
        .replaceAll('，', ',')
        .replaceAll('、', ',')
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll('－', '-')
        .replaceAll('—', '-')
        .replaceAll('~', '-')
        .replaceAll('～', '-')
        .replaceAll(' ', '');
    final weeks = <int>{};
    for (final segment in text.split(',')) {
      if (segment.isEmpty) continue;
      final parity = segment.contains('双')
          ? 'even'
          : segment.contains('单')
          ? 'odd'
          : '';
      final cleaned = segment
          .replaceAll(RegExp(r'\([^)]*\)'), '')
          .replaceAll(RegExp(r'第|周|[单双]'), '');
      if (cleaned.isEmpty) continue;
      final tokens = RegExp(r'\d+\s*-\s*\d+|\d+').allMatches(cleaned);
      for (final token in tokens) {
        final t = token.group(0)!.replaceAll(' ', '');
        final range = RegExp(r'^(\d+)-(\d+)$').firstMatch(t);
        final values = <int>[];
        if (range != null) {
          var a = int.parse(range.group(1)!);
          var b = int.parse(range.group(2)!);
          if (a > b) {
            final tmp = a;
            a = b;
            b = tmp;
          }
          if (b - a > 60) continue;
          for (var v = a; v <= b; v++) {
            values.add(v);
          }
        } else {
          values.add(int.parse(t));
        }
        for (final week in values) {
          if (week <= 0) continue;
          if (parity == 'even' && week.isOdd) continue;
          if (parity == 'odd' && week.isEven) continue;
          weeks.add(week);
        }
      }
    }
    final result = weeks.toList()..sort();
    return result;
  }

  static _ParsedBlock _parseBlock(String blockHtml) {
    final fragment = html_parser.parseFragment('<div>$blockHtml</div>');
    dom.Element? wrapper;
    for (final node in fragment.nodes) {
      if (node is dom.Element && node.localName == 'div') {
        wrapper = node;
        break;
      }
    }
    wrapper ??= fragment.children.isNotEmpty ? fragment.children.first : null;
    if (wrapper == null) return const _ParsedBlock(name: '');

    var flag = '';
    final parts = <String>[];
    for (final node in List<dom.Node>.from(wrapper.nodes)) {
      if (node is dom.Element) {
        if (node.localName == 'font' && node.attributes.containsKey('title')) {
          break;
        }
        if (node.localName == 'br') continue;
        final isRedSelf =
            node.localName == 'font' &&
            node.attributes['color'] == 'red';
        final red = isRedSelf
            ? node
            : node.querySelector('font[color="red"]');
        if (red != null && red.text.contains('P')) {
          flag = 'P';
          if (red == node) {
            node.remove();
            continue;
          }
          red.remove();
        }
        final text = _collapse(node.text);
        if (text.isNotEmpty) parts.add(text);
      } else if (node is dom.Text) {
        final text = _collapse(node.text);
        if (text.isNotEmpty) parts.add(text);
      }
    }

    final name = _collapse(parts.join(' ')).replaceAll('&nbsp', '').trim();
    final rawWeeks = _fontTitleText(wrapper, '周次(节次)');
    final periodMatch = RegExp(r'\[([\d,\-\s]+)节\]').firstMatch(rawWeeks);
    final periodText = periodMatch?.group(0) ?? '';
    final weekSections = periodMatch == null
        ? const <int>[]
        : _expandIntRanges(periodMatch.group(1)!);

    var weekPart = rawWeeks.replaceAll(RegExp(r'\[.*?\]'), '');
    var parity = '';
    if (weekPart.contains('双周')) {
      parity = 'even';
    } else if (weekPart.contains('单周')) {
      parity = 'odd';
    }
    final weekExpr = weekPart
        .replaceAll(RegExp(r'[（(][^）)]*[）)]'), '')
        .replaceAll(RegExp(r'[第周]'), '')
        .trim();
    var weeks = _expandIntRanges(weekExpr);
    if (parity == 'even') {
      weeks = weeks.where((week) => week.isEven).toList(growable: false);
    } else if (parity == 'odd') {
      weeks = weeks.where((week) => week.isOdd).toList(growable: false);
    }

    return _ParsedBlock(
      name: name,
      teacher: _fontTitleText(wrapper, '老师'),
      room: _fontTitleText(wrapper, '教室'),
      flag: flag,
      rawWeeks: rawWeeks,
      rawPeriod: periodText,
      sections: weekSections,
      weeks: weeks,
    );
  }

  static String _fontTitleText(dom.Element root, String title) {
    final element = root.querySelector('font[title="$title"]');
    return element == null ? '' : _collapse(element.text);
  }

  static String _selectedValue(dom.Document document, String name) {
    final select = document.querySelector('select[name="$name"]');
    if (select == null) return '';
    final options = select.querySelectorAll('option');
    for (final option in options) {
      if (option.attributes.containsKey('selected')) {
        return option.attributes['value'] ?? '';
      }
    }
    return options.isEmpty ? '' : (options.first.attributes['value'] ?? '');
  }

  static List<int> _expandIntRanges(String expression) {
    final values = <int>{};
    for (final rawToken in expression.split(RegExp('[,，]'))) {
      final token = rawToken.trim();
      if (token.isEmpty) continue;
      final range = RegExp(r'^(\d+)\s*[-~]\s*(\d+)$').firstMatch(token);
      if (range != null) {
        final a = int.parse(range.group(1)!);
        final b = int.parse(range.group(2)!);
        final start = a <= b ? a : b;
        final end = a <= b ? b : a;
        for (var value = start; value <= end; value++) {
          values.add(value);
        }
      } else if (RegExp(r'^\d+$').hasMatch(token)) {
        values.add(int.parse(token));
      }
    }
    final result = values.toList()..sort();
    return result;
  }

  static String _collapse(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

class _ParsedBlock {
  const _ParsedBlock({
    required this.name,
    this.teacher = '',
    this.room = '',
    this.flag = '',
    this.rawWeeks = '',
    this.rawPeriod = '',
    this.sections = const [],
    this.weeks = const [],
  });

  final String name;
  final String teacher;
  final String room;
  final String flag;
  final String rawWeeks;
  final String rawPeriod;
  final List<int> sections;
  final List<int> weeks;
}
