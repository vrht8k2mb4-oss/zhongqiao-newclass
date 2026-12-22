import '../../data/timetable_ocr.dart';

/// A course parsed from a timetable screenshot, ready for the import preview.
class ImportedCourse {
  ImportedCourse({
    required this.name,
    this.teacher = '',
    this.room = '',
    required this.day,
    required this.firstSection,
    required this.lastSection,
    required this.weeks,
    required this.rawWeeks,
    required this.rawText,
  });

  String name;
  String teacher;
  String room;
  int day;
  int firstSection;
  int lastSection;
  List<int> weeks;
  String rawWeeks;
  String rawText;

  List<int> get sections => [
    for (var i = firstSection; i <= lastSection; i++) i,
  ];

  ImportedCourse copyWith({
    String? name,
    String? teacher,
    String? room,
    int? day,
    int? firstSection,
    int? lastSection,
    List<int>? weeks,
    String? rawWeeks,
  }) => ImportedCourse(
    name: name ?? this.name,
    teacher: teacher ?? this.teacher,
    room: room ?? this.room,
    day: day ?? this.day,
    firstSection: firstSection ?? this.firstSection,
    lastSection: lastSection ?? this.lastSection,
    weeks: weeks ?? this.weeks,
    rawWeeks: rawWeeks ?? this.rawWeeks,
    rawText: rawText,
  );
}

class TimetableParseResult {
  const TimetableParseResult({
    required this.courses,
    this.skipped = 0,
    this.problem,
  });

  final List<ImportedCourse> courses;

  /// Blocks that looked like a course cell but lacked a usable weekday or
  /// section range (for example free-text notes between cells).
  final int skipped;

  /// User-facing explanation when nothing could be recognized.
  final String? problem;
}

/// Heuristic parser that turns OCR boxes from a timetable screenshot into
/// course candidates.
///
/// The layout it expects is the common weekly grid: a header row containing
/// 星期一…星期日 (or MON…SUN), optional period labels on the left axis, and
/// course cells under each weekday. Inside a cell, weeks (`1-16周`,
/// `2-16周(双)`), periods (`1-2节`, `第3节`), room and teacher are detected by
/// pattern and reading order; the user reviews and fixes the result before
/// importing.
class TimetableImageParser {
  const TimetableImageParser._();

  static final _weekdayZh = RegExp(r'(?:星期|周)\s*([一二三四五六日天])');
  static final _weekdayEn = RegExp(
    r'\b(MON|TUE|WED|THU|FRI|SAT|SUN)[A-Z]*\b',
    caseSensitive: false,
  );
  static const _zhDays = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '日': 7,
    '天': 7,
  };
  static const _enDays = {
    'MON': 1,
    'TUE': 2,
    'WED': 3,
    'THU': 4,
    'FRI': 5,
    'SAT': 6,
    'SUN': 7,
  };

  static final _anchorRange = RegExp(
    r'^第?\s*(\d{1,2})\s*[-~—–－～至]\s*(\d{1,2})\s*节?$',
  );
  static final _anchorSingle = RegExp(r'^第?\s*(\d{1,2})\s*节$');

  static final _weekPattern = RegExp(
    r'((?:\d{1,2}\s*[-~—–－～至]\s*\d{1,2}|\d{1,2})(?:\s*[,，、]\s*(?:\d{1,2}\s*[-~—–－～至]\s*\d{1,2}|\d{1,2}))*)\s*([单双])?\s*周\s*(?:[（(]\s*([单双])?\s*周?\s*[）)])?',
  );
  static final _sectionTextPattern = RegExp(
    r'(?:第?\s*\d{1,2}\s*[-~—–－～至]\s*\d{1,2}\s*节|第?\s*\d{1,2}\s*[,，、]\s*\d{1,2}\s*节|第?\s*\d{1,2}\s*节)',
  );
  static final _roomHint = RegExp(
    r'楼|室|馆|场|教室|机房|校区|号|栋|座|中心|[A-Za-z]\s*\d{2,4}|\d{1,2}\s*[-#]\s*\d{2,4}',
  );
  static final _teacherHint = RegExp(r'老师|教师|教授|讲师');
  static final _shortChinese = RegExp(r'^[\u4e00-\u9fa5·]{2,4}$');
  static final _latinName = RegExp(r'^[A-Za-z][A-Za-z.\s]{2,24}$');
  static final _noiseName = RegExp(r'^[\d\s,，.。:：;；\-—()（）\[\]【】]+$');
  static const _headerNoise = {
    '星期',
    '周次',
    '节次',
    '时间',
    '课程表',
    '课程',
    '上午',
    '下午',
    '晚上',
    '备注',
    '课表',
  };

  static int? _parseDay(String text) {
    final zh = _weekdayZh.firstMatch(text);
    if (zh != null) return _zhDays[zh.group(1)];
    final en = _weekdayEn.firstMatch(text);
    if (en != null) return _enDays[en.group(1)!.toUpperCase()];
    return null;
  }

  static double _median(List<double> values) {
    if (values.isEmpty) return 0.02;
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }

  static TimetableParseResult parse(List<OcrTextItem> items) {
    final all = [
      for (final item in items)
        if (item.text.trim().isNotEmpty && item.width > 0 && item.height > 0)
          item,
    ];
    if (all.isEmpty) {
      return const TimetableParseResult(
        courses: [],
        problem: '图片里没有识别到文字，请换一张更清晰的课表截图。',
      );
    }
    final medianH = _median([for (final item in all) item.height]);

    // 1. Weekday headers (pick the row with the most distinct weekdays).
    final byDay = <int, List<OcrTextItem>>{};
    for (final item in all) {
      final day = _parseDay(item.text);
      if (day != null) byDay.putIfAbsent(day, () => []).add(item);
    }
    if (byDay.length < 3) {
      return const TimetableParseResult(
        courses: [],
        problem: '没有识别到「星期一」至「星期日」表头。请使用包含完整表头的周课表截图，并适当裁剪。',
      );
    }
    final candidates = [
      for (final list in byDay.values) ...list,
    ]..sort((a, b) => a.centerY.compareTo(b.centerY));
    List<OcrTextItem> bestRow = const [];
    var bestDays = 0;
    var bestY = 0.0;
    for (final seed in candidates) {
      final row = <int, OcrTextItem>{};
      for (final other in candidates) {
        if ((other.centerY - seed.centerY).abs() > medianH * 1.2) continue;
        final day = _parseDay(other.text)!;
        final current = row[day];
        if (current == null ||
            (other.centerY - seed.centerY).abs() <
                (current.centerY - seed.centerY).abs()) {
          row[day] = other;
        }
      }
      final avgY =
          row.values.fold<double>(0, (sum, e) => sum + e.centerY) / row.length;
      if (row.length > bestDays ||
          (row.length == bestDays && (bestY == 0 || avgY < bestY))) {
        bestDays = row.length;
        bestRow = row.values.toList();
        bestY = avgY;
      }
    }
    if (bestRow.length < 3) {
      return const TimetableParseResult(
        courses: [],
        problem: '表头里的星期列不完整（至少需要连续 3 列），请换一张完整课表截图。',
      );
    }
    final headerBottom = bestRow
        .map((e) => e.bottom)
        .reduce((a, b) => a > b ? a : b);
    final headerIds = bestRow.map((e) => '${e.text}@${e.x},${e.y}').toSet();
    final columns = [
      for (final item in bestRow) (day: _parseDay(item.text)!, x: item.centerX),
    ]..sort((a, b) => a.x.compareTo(b.x));
    final gaps = <double>[
      for (var i = 1; i < columns.length; i++) columns[i].x - columns[i - 1].x,
    ];
    final spacing = gaps.isEmpty ? 0.14 : _median(gaps);
    final leftBound = columns.first.x - spacing * 0.72;
    final rightBound = columns.last.x + spacing * 0.72;

    // 2. Period labels on the left axis (used when a cell has no "x-y节").
    final anchors = <_Anchor>[];
    for (final item in all) {
      final text = item.text.trim();
      final range = _anchorRange.firstMatch(text);
      final single = range == null ? _anchorSingle.firstMatch(text) : null;
      if (range == null && single == null) continue;
      if (item.centerX > leftBound - spacing * 0.15) continue;
      if (item.centerY < headerBottom - medianH) continue;
      if (range != null) {
        var a = int.parse(range.group(1)!);
        var b = int.parse(range.group(2)!);
        if (a > b) {
          final t = a;
          a = b;
          b = t;
        }
        if (a > 0 && b <= 20) anchors.add(_Anchor(a, b, item.centerY));
      } else if (single != null) {
        final a = int.parse(single.group(1)!);
        if (a > 0 && a <= 20) anchors.add(_Anchor(a, a, item.centerY));
      }
    }

    // 3. Content items inside the grid, grouped by weekday column.
    final columnsByDay = <int, List<OcrTextItem>>{};
    for (final item in all) {
      if (headerIds.contains('${item.text}@${item.x},${item.y}')) continue;
      if (item.centerY <= headerBottom - medianH * 0.35) continue;
      // Left-axis period labels lie outside the grid, so an x check is enough;
      // course lines in the same row share their y and must stay in the cell.
      if (item.centerX < leftBound || item.centerX > rightBound) continue;
      var nearest = columns.first;
      var best = (item.centerX - nearest.x).abs();
      for (final column in columns.skip(1)) {
        final distance = (item.centerX - column.x).abs();
        if (distance < best) {
          best = distance;
          nearest = column;
        }
      }
      if (best > spacing * 0.8) continue;
      columnsByDay.putIfAbsent(nearest.day, () => []).add(item);
    }

    // 4. Cluster lines into cells and turn each cell into a course candidate.
    final courses = <ImportedCourse>[];
    final seen = <String>{};
    var skipped = 0;
    final gapLimit = medianH * 1.25;
    for (final entry in columnsByDay.entries) {
      final day = entry.key;
      final lines = entry.value
        ..sort((a, b) {
          final byY = a.centerY.compareTo(b.centerY);
          return byY != 0 ? byY : a.centerX.compareTo(b.centerX);
        });
      final blocks = <List<OcrTextItem>>[];
      var current = <OcrTextItem>[];
      var blockBottom = 0.0;
      for (final line in lines) {
        if (current.isEmpty) {
          current = [line];
          blockBottom = line.bottom;
          continue;
        }
        if (line.y - blockBottom > gapLimit) {
          blocks.add(current);
          current = [line];
          blockBottom = line.bottom;
        } else {
          current.add(line);
          if (line.bottom > blockBottom) blockBottom = line.bottom;
        }
      }
      if (current.isNotEmpty) blocks.add(current);

      for (final block in blocks) {
        final course = _buildBlock(block, day: day, anchors: anchors, medianH: medianH);
        if (course == null) {
          skipped++;
          continue;
        }
        final key = [
          course.name,
          course.day,
          course.firstSection,
          course.lastSection,
          course.weeks.join(','),
          course.room,
        ].join('|');
        if (seen.add(key)) {
          courses.add(course);
        } else {
          skipped++;
        }
      }
    }

    if (courses.isEmpty) {
      return TimetableParseResult(
        courses: const [],
        skipped: skipped,
        problem: skipped > 0
            ? '识别到 $skipped 段文字，但没能解析出课程节次/名称。请确认截图包含星期表头，且课程格里有「周次/节次」等信息，或改用更清晰的图片。'
            : '没有在表头下方找到课程内容，请裁剪掉无关区域后重试。',
      );
    }
    return TimetableParseResult(courses: courses, skipped: skipped);
  }

  static ImportedCourse? _buildBlock(
    List<OcrTextItem> block, {
    required int day,
    required List<_Anchor> anchors,
    required double medianH,
  }) {
    final rawText = block
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .join('\n');
    final combined = block
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .join(' ');
    if (combined.isEmpty) return null;

    final explicitDay = _parseDay(combined);
    final weeks = _extractWeeks(combined);
    var sections = _extractSections(combined);
    if (sections == null && anchors.isNotEmpty) {
      final centerY =
          block.fold<double>(0, (sum, e) => sum + e.centerY) / block.length;
      _Anchor? nearest;
      var best = double.infinity;
      for (final anchor in anchors) {
        final distance = (anchor.centerY - centerY).abs();
        if (distance < best) {
          best = distance;
          nearest = anchor;
        }
      }
      if (nearest != null && best <= medianH * 2.6) {
        sections = (first: nearest.first, last: nearest.last);
      }
    }
    if (sections == null) return null;

    // Remove week / period expressions and leftovers, keeping text order.
    final fields = <String>[];
    for (final item in block) {
      for (final piece in item.text.split(RegExp(r'\s{2,}|\n'))) {
        var line = piece.trim();
        if (line.isEmpty) continue;
        line = line.replaceAll(_weekPattern, ' ');
        line = line.replaceAll(_sectionTextPattern, ' ');
        line = line.replaceAll(RegExp(r'[（(]\s*(?:单|双)?\s*周?\s*[）)]'), ' ');
        line = line.replaceAll(RegExp(r'[\[【]\s*[\]】]'), ' ');
        line = line.replaceAll(RegExp(r'^[\s,，、;；:：\-—/|·.]+'), '');
        line = line.replaceAll(RegExp(r'[\s,，、;；:：\-—/|·.]+$'), '');
        line = line.replaceAll(
          RegExp(r'^(?:周次|节次|时间|地点|教师|老师|教室)\s*[:：]?\s*'),
          '',
        );
        line = line.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (line.length <= 1) continue;
        if (RegExp(r'^[（）()\[\]【】单双周节第,，、\s]+$').hasMatch(line)) {
          continue;
        }
        fields.add(line);
      }
    }

    var room = '';
    final remaining = <String>[];
    for (final field in fields) {
      if (room.isEmpty && _looksLikeRoom(field)) {
        room = field;
      } else {
        remaining.add(field);
      }
    }
    var teacher = '';
    var teacherIndex = -1;
    for (var i = 0; i < remaining.length; i++) {
      if (_teacherHint.hasMatch(remaining[i])) {
        teacherIndex = i;
        final stripped = remaining[i]
            .replaceAll(_teacherHint, '')
            .replaceAll(RegExp(r'^[\s:：,，]+|[\s:：,，]+$'), '')
            .trim();
        teacher = stripped.isEmpty ? remaining[i] : stripped;
        break;
      }
    }
    if (teacherIndex < 0 && remaining.length >= 2) {
      for (var i = remaining.length - 1; i >= 1; i--) {
        final field = remaining[i];
        if (_shortChinese.hasMatch(field) || _latinName.hasMatch(field)) {
          teacher = field;
          teacherIndex = i;
          break;
        }
      }
    }
    final names = <String>[];
    for (var i = 0; i < remaining.length; i++) {
      if (i != teacherIndex) names.add(remaining[i]);
    }
    if (names.isEmpty) return null;
    final name = names.first.trim();
    if (name.length < 2 ||
        name.length > 60 ||
        _noiseName.hasMatch(name) ||
        _headerNoise.contains(name)) {
      return null;
    }
    final first = sections.first;
    final last = sections.last;
    if (first < 1 || last > 20 || last < first) return null;
    return ImportedCourse(
      name: name,
      teacher: teacher,
      room: room,
      day: explicitDay ?? day,
      firstSection: first,
      lastSection: last,
      weeks: weeks.weeks,
      rawWeeks: weeks.raw,
      rawText: rawText,
    );
  }

  static bool _looksLikeRoom(String text) {
    if (text.length > 24) return false;
    if (RegExp(r'周|节').hasMatch(text)) return false;
    if (_roomHint.hasMatch(text)) return true;
    return RegExp(r'^[A-Za-z]{0,3}\s*\d{1,3}\s*[-#]?\s*\d{0,4}$').hasMatch(text);
  }

  static ({int first, int last})? _extractSections(String text) {
    final range = RegExp(
      r'(\d{1,2})\s*[-~—–－～至]\s*(\d{1,2})\s*节',
    ).firstMatch(text);
    if (range != null) {
      var a = int.parse(range.group(1)!);
      var b = int.parse(range.group(2)!);
      if (a > b) {
        final t = a;
        a = b;
        b = t;
      }
      return (first: a, last: b);
    }
    final pair = RegExp(
      r'(\d{1,2})\s*[,，、]\s*(\d{1,2})\s*节',
    ).firstMatch(text);
    if (pair != null) {
      final a = int.parse(pair.group(1)!);
      final b = int.parse(pair.group(2)!);
      return (first: a < b ? a : b, last: a < b ? b : a);
    }
    final single = RegExp(r'第?\s*(\d{1,2})\s*节').firstMatch(text);
    if (single != null) {
      final a = int.parse(single.group(1)!);
      return (first: a, last: a);
    }
    return null;
  }

  static ({List<int> weeks, String raw}) _extractWeeks(String text) {
    final weeks = <int>{};
    final raws = <String>[];
    for (final match in _weekPattern.allMatches(text)) {
      raws.add(match.group(0)!.replaceAll(RegExp(r'\s+'), '').trim());
      final parity = match.group(2) ?? match.group(3) ?? '';
      for (final token in match.group(1)!.split(RegExp(r'[,，、]'))) {
        final t = token.trim();
        final range = RegExp(
          r'^(\d{1,2})\s*[-~—–－～至]\s*(\d{1,2})$',
        ).firstMatch(t);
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
          final v = int.tryParse(t);
          if (v != null) values.add(v);
        }
        for (final v in values) {
          if (v < 1 || v > 30) continue;
          if (parity == '单' && v.isEven) continue;
          if (parity == '双' && v.isOdd) continue;
          weeks.add(v);
        }
      }
    }
    final list = weeks.toList()..sort();
    return (weeks: list, raw: raws.join(' '));
  }

  /// Parses a user-edited week expression such as `1-16周` or `1-8周,10-16周(双)`.
  static List<int> parseWeeksExpression(String text) {
    var input = text.trim();
    if (input.isEmpty) return const [];
    if (!input.contains('周')) input = '$input周';
    return _extractWeeks(input).weeks;
  }
}

class _Anchor {
  const _Anchor(this.first, this.last, this.centerY);

  final int first;
  final int last;
  final double centerY;
}
