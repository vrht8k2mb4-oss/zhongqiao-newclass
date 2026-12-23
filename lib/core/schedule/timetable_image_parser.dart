import 'dart:math' as math;

import '../../data/timetable_ocr.dart';
import '../models/schedule_data.dart';

/// Semester metadata recovered from the title and the note under the grid.
class ImportedSemester {
  const ImportedSemester({
    this.name = '',
    this.startDate,
    this.endDate,
    this.totalWeeks = 0,
  });

  final String name;
  final DateTime? startDate;
  final DateTime? endDate;
  final int totalWeeks;

  bool get isEmpty =>
      name.isEmpty && startDate == null && endDate == null && totalWeeks <= 0;

  /// The term id used by [ScheduleData.semester], e.g. `2026-2027-1`.
  String get termId {
    final match = RegExp(
      r'^(\d{4})-(\d{4})年第([12])学期$',
    ).firstMatch(name);
    if (match == null) return '';
    return '${match.group(1)}-${match.group(2)}-${match.group(3)}';
  }
}

/// A course parsed from a timetable screenshot, ready for the import preview.
///
/// The field warning keys are the Chinese labels shown in the preview so a
/// low-confidence field can be highlighted without maintaining a second map.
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
    this.hours = '',
    this.credits = '',
    this.note = '',
    this.timeRange = '',
    this.timeAutoFilled = false,
    this.isGroup = false,
    Set<String>? reviewFields,
  }) : reviewFields = reviewFields ?? <String>{};

  static const fieldName = '课程名称';
  static const fieldTeacher = '教师';
  static const fieldRoom = '地点';
  static const fieldDay = '星期';
  static const fieldSections = '节次';
  static const fieldWeeks = '周次';
  static const fieldTime = '时间';

  static const reviewableFields = [
    fieldName,
    fieldDay,
    fieldSections,
    fieldWeeks,
    fieldTime,
    fieldRoom,
    fieldTeacher,
  ];

  String name;
  String teacher;
  String room;
  int day;
  int firstSection;
  int lastSection;
  List<int> weeks;
  String rawWeeks;
  String rawText;
  String hours;
  String credits;
  String note;
  String timeRange;
  bool timeAutoFilled;
  bool isGroup;
  final Set<String> reviewFields;

  List<int> get sections => [
    for (var i = firstSection; i <= lastSection; i++) i,
  ];

  String get periodLabel =>
      firstSection == lastSection
      ? '第$firstSection节'
      : '第$firstSection-$lastSection节';

  String get weeksType {
    if (weeks.isEmpty) return 'unknown';
    final sorted = [...weeks]..sort();
    final allConsecutive = sorted.last - sorted.first + 1 == sorted.length;
    if (allConsecutive) return 'all';
    if (sorted.every((week) => week.isOdd)) return 'odd';
    if (sorted.every((week) => week.isEven)) return 'even';
    return 'custom';
  }

  bool get hasLowConfidence => reviewFields.isNotEmpty;

  ImportedCourse copyWith({
    String? name,
    String? teacher,
    String? room,
    int? day,
    int? firstSection,
    int? lastSection,
    List<int>? weeks,
    String? rawWeeks,
    String? hours,
    String? credits,
    String? note,
    String? timeRange,
    bool? timeAutoFilled,
    bool? isGroup,
    Set<String>? reviewFields,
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
    hours: hours ?? this.hours,
    credits: credits ?? this.credits,
    note: note ?? this.note,
    timeRange: timeRange ?? this.timeRange,
    timeAutoFilled: timeAutoFilled ?? this.timeAutoFilled,
    isGroup: isGroup ?? this.isGroup,
    reviewFields: reviewFields ?? this.reviewFields,
  );
}

class TimetableParseResult {
  const TimetableParseResult({
    required this.courses,
    this.skipped = 0,
    this.problem,
    this.semester = const ImportedSemester(),
  });

  final List<ImportedCourse> courses;

  /// Blocks that looked like a course cell but lacked a usable weekday or
  /// section range (for example free-text notes between cells).
  final int skipped;

  /// User-facing explanation when nothing could be recognized.
  final String? problem;

  final ImportedSemester semester;
}

/// Parses the text lines and bounding boxes returned by on-device Vision OCR.
///
/// The parser first infers the weekly grid from the weekday header intervals
/// and the section labels on the left, then assigns every OCR line by its
/// centre to a cell. A cell may contain several stacked course records; records
/// are anchored by their `(n-n节)` + `…周` expression and fields are classified
/// by shape rather than by a fixed index. Single-period siblings such as
/// `(3-3节)` and `(4-4节)` are merged back into one course, while records with
/// a different name, teacher or week set remain separate.
class TimetableImageParser {
  const TimetableImageParser._();

  static const reviewConfidence = 0.55;
  static const _defaultTimeFallback = '08:35-09:55';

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

  static final _sectionPattern = RegExp(
    r'[（(]?\s*第?\s*(\d{1,2})\s*(?:[-~—–－～至]\s*(\d{1,2})|\s*[,，、]\s*(\d{1,2}))?\s*节\s*[）)]?',
  );

  static final _weekPattern = RegExp(
    r'((?:\d{1,2}\s*[-~—–－～至]\s*\d{1,2}|\d{1,2})(?:\s*[,，、]\s*(?:\d{1,2}\s*[-~—–－～至]\s*\d{1,2}|\d{1,2}))*)\s*([单双])?\s*周\s*(?:[（(]\s*([单双])?\s*周?\s*[）)])?',
  );

  static final _weekSequence = RegExp(
    '(?:${_weekPattern.pattern})(?:\\s*[,，、]\\s*(?:${_weekPattern.pattern}))*',
  );

  static final _timePattern = RegExp(
    r'([01]?\d|2[0-3])\s*[:：]\s*([0-5]\d)\s*[-~—–－～至]\s*([01]?\d|2[0-3])\s*[:：]\s*([0-5]\d)',
  );

  static final _roomHint = RegExp(
    r'楼|室|馆|场|教室|机房|校区|本部|学院|中心|号|栋|座|区|'
    r'[A-Za-z]?\s*\d{1,3}\s*[-–—#]\s*[A-Za-z]?\s*\d{1,4}',
  );
  static final _roomCode = RegExp(
    r'^[A-Za-z]?\s*\d{1,3}\s*[-–—#]\s*[A-Za-z]?\s*\d{1,4}$',
  );
  static final _numeric = RegExp(r'^\d{1,3}(?:\.\d{1,2})?$');
  static final _pureNoise = RegExp(r'^[\d\s,，.。:：;；\-—()（）\[\]【】/|]+$');

  static String _normalizeText(String input) {
    final out = StringBuffer();
    for (final rune in input.runes) {
      if (rune >= 0xFF10 && rune <= 0xFF19) {
        out.writeCharCode(rune - 0xFF10 + 0x30);
      } else if (rune >= 0xFF21 && rune <= 0xFF3A) {
        out.writeCharCode(rune - 0xFF21 + 0x41);
      } else if (rune >= 0xFF41 && rune <= 0xFF5A) {
        out.writeCharCode(rune - 0xFF41 + 0x61);
      } else if (rune >= 0x2160 && rune <= 0x216B) {
        out.write(const ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII',
          'IX', 'X', 'XI', 'XII'][rune - 0x2160]);
      } else {
        switch (rune) {
          case 0x3000:
            out.write(' ');
          case 0xFF0F:
          case 0xFF3C:
            out.write('/');
          case 0xFF0C:
            out.write(',');
          case 0xFF1A:
            out.write(':');
          case 0xFF08:
          case 0x3010:
            out.write('(');
          case 0xFF09:
          case 0x3011:
            out.write(')');
          case 0xFF0D:
            out.write('-');
          case 0xFF5E:
            out.write('~');
          case 0x3001:
            out.write(',');
          default:
            out.writeCharCode(rune);
        }
      }
    }
    return out.toString();
  }

  /// Normalisation used only for grouping/deduplication, never for display.
  static String _matchKey(String text) {
    final value = _normalizeText(text)
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('：', ':')
        .replaceAll('，', ',')
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll(RegExp(r'[：:、,，;；/\-—–~～]'), '')
        .toUpperCase();
    return value;
  }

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

  static String? _parseTimeRange(String text) {
    final match = _timePattern.firstMatch(text);
    if (match == null) return null;
    String two(String value) => value.padLeft(2, '0');
    return '${two(match.group(1)!)}:${match.group(2)}-'
        '${two(match.group(3)!)}:${match.group(4)}';
  }

  static TimetableParseResult parse(
    List<OcrTextItem> items, {
    List<ScheduleSlot> slots = const [],
  }) {
    final all = [
      for (final item in items)
        if (item.text.trim().isNotEmpty && item.width > 0 && item.height > 0)
          OcrTextItem(
            text: _normalizeText(item.text).trim(),
            x: item.x,
            y: item.y,
            width: item.width,
            height: item.height,
            confidence: item.confidence,
          ),
    ];
    if (all.isEmpty) {
      return const TimetableParseResult(
        courses: [],
        problem: '图片里没有识别到文字，请换一张更清晰的课表截图。',
      );
    }
    final medianH = _median([for (final item in all) item.height]);
    final semester = _extractSemester(
      ([...all]..sort((a, b) {
            final y = a.centerY.compareTo(b.centerY);
            return y != 0 ? y : a.centerX.compareTo(b.centerX);
          }))
          .map((item) => item.text)
          .join('\n'),
    );

    // 1. Weekday header row. Pick the row with the most distinct weekdays.
    final bestHeader = _findHeaderRow(all, medianH);
    if (bestHeader == null) {
      return TimetableParseResult(
        courses: const [],
        semester: semester,
        problem: '没有识别到「星期一」至「星期日」表头。请使用包含完整表头的周课表截图，并适当裁剪。',
      );
    }
    if (bestHeader.length < 3) {
      return TimetableParseResult(
        courses: const [],
        semester: semester,
        problem: '表头里的星期列不完整（至少需要连续 3 列），请换一张完整课表截图。',
      );
    }
    final headerSet = Set<OcrTextItem>.identity()..addAll(bestHeader);
    final headerBottom = bestHeader
        .map((item) => item.bottom)
        .reduce(math.max);
    final columns = [
      for (final item in bestHeader)
        (day: _parseDay(item.text)!, item: item),
    ]..sort((a, b) => a.item.centerX.compareTo(b.item.centerX));
    final gaps = <double>[
      for (var i = 1; i < columns.length; i++)
        columns[i].item.centerX - columns[i - 1].item.centerX,
    ];
    final spacing = gaps.isEmpty ? 0.14 : _median(gaps);
    final gridLeft = math.max(0.0, columns.first.item.x - spacing * 0.18);
    final gridRight = math.min(
      1.0,
      columns.last.item.right + spacing * 0.18,
    );
    final bounds = <double>[gridLeft];
    for (var i = 1; i < columns.length; i++) {
      final previous = columns[i - 1].item;
      final next = columns[i].item;
      final boundary = next.x > previous.right
          ? (previous.right + next.x) / 2
          : (previous.centerX + next.centerX) / 2;
      bounds.add(boundary);
    }
    bounds.add(gridRight);

    int? columnFor(double x) {
      if (x < bounds.first || x > bounds.last) return null;
      for (var i = 0; i < columns.length; i++) {
        if (x < bounds[i + 1]) return i;
      }
      return columns.length - 1;
    }

    // 2. Section rows from the left axis (`1/2`, `3/4`, `第1-2节`, …).
    final anchors = _findAnchors(
      all,
      headerSet: headerSet,
      gridLeft: gridLeft,
      headerBottom: headerBottom,
      medianH: medianH,
    );
    final bands = _buildBands(anchors, headerBottom);

    // 3. Assign every content line to a weekday column and a section row.
    final cells = <(int day, int row), List<OcrTextItem>>{};
    for (final item in all) {
      if (headerSet.contains(item)) continue;
      if (item.centerY <= headerBottom + medianH * 0.05) continue;
      if (item.centerX < gridLeft || item.centerX > gridRight) continue;
      final column = columnFor(item.centerX);
      if (column == null) continue;
      final detailColumn = columns[column];
      final day = detailColumn.day;
      if (day < 1 || day > 7) continue;
      int row = 0;
      if (bands.isNotEmpty) {
        final found = _bandFor(bands, item.centerY);
        if (found == null) continue;
        row = found;
      }
      cells.putIfAbsent((day, row), () => []).add(item);
    }
    if (cells.isEmpty) {
      return TimetableParseResult(
        courses: const [],
        semester: semester,
        problem: '表头下方没有找到课程内容，请确认截图包含完整课表并裁剪掉无关区域后重试。',
      );
    }

    final table = ScheduleSlot.withDefaults(slots);
    final rawRecords = <_RawRecord>[];
    var skipped = 0;
    var order = 0;
    final cellKeys = cells.keys.toList()
      ..sort((a, b) {
        final y = a.$2.compareTo(b.$2);
        return y != 0 ? y : a.$1.compareTo(b.$1);
      });
    for (final key in cellKeys) {
      final cellItems = cells[key]!
        ..sort((a, b) {
          final y = a.centerY.compareTo(b.centerY);
          return y != 0 ? y : a.centerX.compareTo(b.centerX);
        });
      final rowAnchor = key.$2 < anchors.length ? anchors[key.$2] : null;
      final parsed = _parseCell(
        cellItems,
        day: key.$1,
        rowKey: key.$2,
        rowAnchor: rowAnchor,
        table: table,
        startOrder: order,
      );
      skipped += parsed.skipped;
      rawRecords.addAll(parsed.records);
      order += parsed.records.length + parsed.skipped;
    }

    final courses = _mergeRecords(rawRecords);
    if (courses.isEmpty) {
      return TimetableParseResult(
        courses: const [],
        skipped: skipped,
        semester: semester,
        problem: skipped > 0
            ? '识别到 $skipped 段文字，但没能解析出课程节次或名称。请确认截图包含星期表头和「(n-n节)周次」字段，或使用更清晰的图片。'
            : '没有在表头下方找到可导入的课程，请换一张更清晰的课表截图。',
      );
    }
    final totalWeeks = semester.totalWeeks > 0
        ? semester.totalWeeks
        : math.max(
            1,
            rawRecords.fold<int>(
              0,
              (max, record) => math.max(
                max,
                record.weeks.isEmpty ? 1 : record.weeks.reduce(math.max),
              ),
            ),
          );
    final resultSemester = ImportedSemester(
      name: semester.name,
      startDate: semester.startDate,
      endDate: semester.endDate,
      totalWeeks: totalWeeks,
    );
    return TimetableParseResult(
      courses: courses,
      skipped: skipped,
      semester: resultSemester,
    );
  }

  static List<OcrTextItem>? _findHeaderRow(
    List<OcrTextItem> all,
    double medianH,
  ) {
    final candidates = [
      for (final item in all)
        if (_parseDay(item.text) != null) item,
    ];
    if (candidates.isEmpty) return null;
    final tolerance = math.max(medianH * 1.35, 0.01);
    List<OcrTextItem> best = const [];
    var bestDays = 0;
    var bestY = double.infinity;
    for (final seed in candidates) {
      final row = <int, OcrTextItem>{};
      for (final other in candidates) {
        if ((other.centerY - seed.centerY).abs() > tolerance) continue;
        final day = _parseDay(other.text)!;
        final current = row[day];
        if (current == null ||
            (other.centerY - seed.centerY).abs() <
                (current.centerY - seed.centerY).abs()) {
          row[day] = other;
        }
      }
      final rowY =
          row.values.fold<double>(0, (sum, item) => sum + item.centerY) /
          row.length;
      if (row.length > bestDays ||
          (row.length == bestDays && row.length >= 3 && rowY < bestY)) {
        bestDays = row.length;
        best = row.values.toList()..sort((a, b) => a.centerX.compareTo(b.centerX));
        bestY = rowY;
      }
    }
    return best.length >= 3 ? best : null;
  }

  static List<_Anchor> _findAnchors(
    List<OcrTextItem> all, {
    required Set<OcrTextItem> headerSet,
    required double gridLeft,
    required double headerBottom,
    required double medianH,
  }) {
    final left = [
      for (final item in all)
        if (!headerSet.contains(item) &&
            item.centerX < gridLeft &&
            item.centerY > headerBottom - medianH * 1.2)
          item,
    ]..sort((a, b) => a.centerY.compareTo(b.centerY));
    final tolerance = math.max(medianH * 1.25, 0.012);
    final clusters = <List<OcrTextItem>>[];
    for (final item in left) {
      if (clusters.isEmpty) {
        clusters.add([item]);
        continue;
      }
      final current = clusters.last;
      final average =
          current.fold<double>(0, (sum, e) => sum + e.centerY) /
          current.length;
      if ((item.centerY - average).abs() <= tolerance) {
        current.add(item);
      } else {
        clusters.add([item]);
      }
    }
    final anchors = <_Anchor>[];
    for (final cluster in clusters) {
      cluster.sort((a, b) => a.centerX.compareTo(b.centerX));
      final text = cluster.map((item) => item.text).join(' ');
      final time = _parseTimeRange(text);
      final parsed = _parseRowAnchor(text);
      if (parsed == null) continue;
      final center =
          cluster.fold<double>(0, (sum, item) => sum + item.centerY) /
          cluster.length;
      if (anchors.any(
        (anchor) =>
            anchor.first == parsed.first &&
            anchor.last == parsed.last &&
            (anchor.centerY - center).abs() <= tolerance,
      )) {
        continue;
      }
      anchors.add(
        _Anchor(parsed.first, parsed.last, center, timeRange: time ?? ''),
      );
    }
    anchors.sort((a, b) => a.centerY.compareTo(b.centerY));
    // Standalone clock text next to a row label belongs to the closest row.
    for (final item in left) {
      final time = _parseTimeRange(item.text);
      if (time == null || anchors.isEmpty) continue;
      _Anchor? nearest;
      var distance = double.infinity;
      for (final anchor in anchors) {
        final d = (anchor.centerY - item.centerY).abs();
        if (d < distance) {
          distance = d;
          nearest = anchor;
        }
      }
      if (nearest != null &&
          distance <= tolerance * 2.2 &&
          nearest.timeRange.isEmpty) {
        nearest.timeRange = time;
      }
    }
    return anchors;
  }

  static ({int first, int last})? _parseRowAnchor(String text) {
    final clean = text
        .replaceAll(_timePattern, ' ')
        .replaceAll(RegExp(r'上午|下午|晚上|早晨|中午|傍晚'), ' ')
        .replaceAll(RegExp(r'[()（）\[\]【】]'), ' ')
        .trim();
    if (clean.isEmpty) return null;
    final pair = RegExp(
      r'(\d{1,2})\s*(?:[/／、,，|｜]|[-~—–－～至]|\s+)\s*(\d{1,2})',
    ).firstMatch(clean);
    if (pair != null) {
      var a = int.parse(pair.group(1)!);
      var b = int.parse(pair.group(2)!);
      if (a > b) {
        final t = a;
        a = b;
        b = t;
      }
      if (a >= 1 && b <= 24) return (first: a, last: b);
    }
    final single = RegExp(r'第?\s*(\d{1,2})\s*节?').firstMatch(clean);
    if (single != null) {
      final digits = clean.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.isNotEmpty && digits == single.group(1)) {
        final value = int.parse(digits);
        if (value >= 1 && value <= 24) return (first: value, last: value);
      }
    }
    return null;
  }

  static List<_RowBand> _buildBands(List<_Anchor> anchors, double headerBottom) {
    if (anchors.isEmpty) return const [];
    final bands = <_RowBand>[];
    for (var i = 0; i < anchors.length; i++) {
      final anchor = anchors[i];
      final top = i == 0
          ? headerBottom
          : (anchors[i - 1].centerY + anchor.centerY) / 2;
      final gap = i == anchors.length - 1
          ? (i == 0
                ? math.max(anchor.centerY - headerBottom, 0.05)
                : anchor.centerY - anchors[i - 1].centerY)
          : anchors[i + 1].centerY - anchor.centerY;
      final bottom = i == anchors.length - 1
          ? math.min(1.0, anchor.centerY + gap * 0.58)
          : (anchor.centerY + anchors[i + 1].centerY) / 2;
      bands.add(_RowBand(top: top, bottom: bottom));
    }
    return bands;
  }

  static int? _bandFor(List<_RowBand> bands, double y) {
    for (var i = 0; i < bands.length; i++) {
      if (y >= bands[i].top && y <= bands[i].bottom) return i;
    }
    return null;
  }

  static _CellResult _parseCell(
    List<OcrTextItem> items, {
    required int day,
    required int rowKey,
    required _Anchor? rowAnchor,
    required List<ScheduleSlot> table,
    required int startOrder,
  }) {
    final rawText = items.map((item) => item.text).join('\n');
    final cellTime = _parseTimeRange(rawText);
    final explicitTime = cellTime ?? rowAnchor?.timeRange;
    final tokens = _tokenize(items);
    final coreIndexes = [
      for (var i = 0; i < tokens.length; i++)
        if (tokens[i].isCore) i,
    ];
    if (coreIndexes.isEmpty) {
      return const _CellResult(records: [], skipped: 1);
    }
    final names = <String>[];
    final nameConfidence = <double>[];
    final preTails = <List<_Token>>[];
    for (var k = 0; k < coreIndexes.length; k++) {
      final index = coreIndexes[k];
      final core = tokens[index];
      final previous = k == 0 ? -1 : coreIndexes[k - 1];
      final between = [
        for (var i = previous + 1; i < index; i++)
          if (!tokens[i].isCore) tokens[i],
      ];
      List<_Token> candidates;
      if (k == 0) {
        candidates = between;
        preTails.add(const []);
      } else {
        var lastNumeric = -1;
        for (var i = 0; i < between.length; i++) {
          if (_looksNumericField(between[i].text)) lastNumeric = i;
        }
        if (lastNumeric >= 0) {
          candidates = between.sublist(lastNumeric + 1);
          preTails.add(between.sublist(0, lastNumeric + 1));
        } else if (between.isNotEmpty) {
          candidates = [between.last];
          preTails.add(between.sublist(0, between.length - 1));
        } else {
          candidates = const [];
          preTails.add(const []);
        }
      }
      var nameText = [
        ...candidates.map((token) => token.text),
        if (core.prefix.isNotEmpty) core.prefix,
      ].join(' ');
      nameText = _cleanName(nameText);
      names.add(nameText);
      final allNameTokens = [
        ...candidates.map((token) => token.confidence),
        if (core.prefix.isNotEmpty) core.confidence,
      ];
      nameConfidence.add(
        allNameTokens.isEmpty
            ? 0
            : allNameTokens.reduce(math.min),
      );
    }

    final records = <_RawRecord>[];
    var skipped = 0;
    for (var k = 0; k < coreIndexes.length; k++) {
      final index = coreIndexes[k];
      final core = tokens[index];
      final name = names[k];
      if (name.isEmpty || _pureNoise.hasMatch(name)) {
        skipped++;
        continue;
      }
      final sections =
          core.sections ??
          (rowAnchor == null
              ? null
              : (first: rowAnchor.first, last: rowAnchor.last));
      if (sections == null || sections.first < 1 || sections.last > 24) {
        skipped++;
        continue;
      }
      final first = math.min(sections.first, sections.last);
      final last = math.max(sections.first, sections.last);
      final rangeSections = [for (var s = first; s <= last; s++) s];
      final tailTokens = k == coreIndexes.length - 1
          ? [
              for (var i = index + 1; i < tokens.length; i++)
                if (!tokens[i].isCore) tokens[i],
            ]
          : preTails[k + 1];
      final tail = _parseTail(tailTokens);
      var time = explicitTime;
      var timeAutoFilled = false;
      if (time == null || time.isEmpty) {
        time = ScheduleSlot.rangeFor(table, rangeSections);
        if (time.isEmpty) {
          time = ScheduleSlot.defaultRangeFor(rangeSections);
        }
        if (time.isEmpty) time = _defaultTimeFallback;
        timeAutoFilled = true;
      }
      final review = <String>{};
      if (name.length < 2 || nameConfidence[k] < reviewConfidence) {
        review.add(ImportedCourse.fieldName);
      }
      if (core.sections == null || core.confidence < reviewConfidence) {
        review.add(ImportedCourse.fieldSections);
      }
      if (core.weeks.isEmpty || core.weekConfidence < reviewConfidence) {
        review.add(ImportedCourse.fieldWeeks);
      }
      if (tail.teacher.isEmpty || tail.teacherConfidence < reviewConfidence) {
        review.add(ImportedCourse.fieldTeacher);
      }
      if (tail.room.isEmpty || tail.roomConfidence < reviewConfidence) {
        review.add(ImportedCourse.fieldRoom);
      }
      if (time.isEmpty || !_hasValidClock(time)) {
        review.add(ImportedCourse.fieldTime);
      }
      records.add(
        _RawRecord(
          name: name,
          teacher: tail.teacher,
          room: tail.room,
          day: day,
          rowKey: rowKey,
          firstSection: first,
          lastSection: last,
          weeks: core.weeks,
          rawWeeks: core.rawWeeks,
          rawText: rawText,
          hours: tail.hours,
          credits: tail.credits,
          timeRange: time,
          timeAutoFilled: timeAutoFilled,
          reviewFields: review,
          order: startOrder + k,
        ),
      );
    }
    return _CellResult(records: records, skipped: skipped);
  }

  static bool _hasValidClock(String value) {
    final match = RegExp(
      r'^([01]\d|2[0-3]):([0-5]\d)-([01]\d|2[0-3]):([0-5]\d)$',
    ).firstMatch(value);
    if (match == null) return false;
    int minutes(int h, int m) => h * 60 + m;
    return minutes(
          int.parse(match.group(3)!),
          int.parse(match.group(4)!),
        ) >
        minutes(int.parse(match.group(1)!), int.parse(match.group(2)!));
  }

  static bool _looksNumericField(String text) {
    final clean = text
        .replaceAll(RegExp(r'^(?:总学时|学时|学分)\s*[:：]?\s*'), '')
        .trim();
    return _numeric.hasMatch(clean);
  }

  static List<_Token> _tokenize(List<OcrTextItem> items) {
    final pieces = <_Piece>[];
    for (final item in items) {
      for (final part in item.text.split(RegExp(r'[\n/／｜|]+'))) {
        var text = part
            .replaceAll(_timePattern, ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (text.isEmpty) continue;
        pieces.add(_Piece(text, item.confidence));
      }
    }
    // Re-attach parentheses or separators that OCR split into their own line.
    final merged = <_Piece>[];
    for (final piece in pieces) {
      final onlyMarks = RegExp(r'^[\s()（）\[\]【】,，、;；/|]+$').hasMatch(piece.text);
      if (onlyMarks && merged.isNotEmpty) {
        if (RegExp(r'^[\s,，、;；/|]+$').hasMatch(piece.text)) {
          merged.last = _Piece(
            '${merged.last.text}${piece.text}',
            math.min(merged.last.confidence, piece.confidence),
          );
        } else if (RegExp(r'^[\s)）\]】]+$').hasMatch(piece.text)) {
          merged.last = _Piece(
            '${merged.last.text}${piece.text}',
            math.min(merged.last.confidence, piece.confidence),
          );
        } else {
          merged.add(piece);
        }
      } else {
        merged.add(piece);
      }
    }
    // `(3-3节)` on one OCR line and `4-18周(双)` on the next are one record.
    final prepared = <_Piece>[];
    for (var i = 0; i < merged.length; i++) {
      var piece = merged[i];
      if (!_weekPattern.hasMatch(piece.text) &&
          _sectionPattern.hasMatch(piece.text) &&
          i + 1 < merged.length &&
          _weekPattern.hasMatch(merged[i + 1].text)) {
        final next = merged[++i];
        piece = _Piece(
          '${piece.text} ${next.text}',
          math.min(piece.confidence, next.confidence),
        );
      }
      while (i + 1 < merged.length &&
          RegExp(
            r'^[（(]\s*(?:单|双)?\s*周?\s*[）)]$',
          ).hasMatch(merged[i + 1].text) &&
          _weekPattern.hasMatch(piece.text)) {
        final next = merged[++i];
        piece = _Piece(
          '${piece.text}${next.text}',
          math.min(piece.confidence, next.confidence),
        );
      }
      prepared.add(piece);
    }

    final tokens = <_Token>[];
    for (final piece in prepared) {
      final text = piece.text.trim();
      if (text.isEmpty) continue;
      final section = _sectionPattern.firstMatch(text);
      final weekMatches = _weekSequence.allMatches(text).toList();
      RegExpMatch? week;
      if (weekMatches.isNotEmpty) {
        for (final candidate in weekMatches) {
          if (section == null || candidate.start >= section.end) {
            final gap = section == null
                ? ''
                : text.substring(section.end, candidate.start);
            if (section == null ||
                RegExp(r'^[\s/／()（）\-—]*$').hasMatch(gap)) {
              week = candidate;
              break;
            }
          }
        }
      }
      if (week != null) {
        final coreStart = section != null && section.start <= week.start
            ? section.start
            : week.start;
        final prefix = _cleanName(text.substring(0, coreStart));
        final trailing = text.substring(week.end).trim();
        if (prefix.isNotEmpty) {
          tokens.add(
            _Token.field(prefix, piece.confidence),
          );
        }
        final parsed = section == null || section.start > week.start
            ? null
            : _sectionFromMatch(section);
        tokens.add(
          _Token.core(
            sections: parsed,
            weeksText: text.substring(week.start, week.end),
            rawWeeks: text.substring(week.start, week.end),
            confidence: piece.confidence,
            prefix: '',
          ),
        );
        if (trailing.isNotEmpty) {
          tokens.add(_Token.field(trailing, piece.confidence));
        }
        continue;
      }
      if (section != null) {
        final onlySection =
            RegExp(
              r'^[\s/／()（）第节\d,，、~—–－～至\-]+$',
            ).hasMatch(text);
        if (onlySection) {
          final prefix = _cleanName(text.substring(0, section.start));
          if (prefix.isNotEmpty) {
            tokens.add(_Token.field(prefix, piece.confidence));
          }
          tokens.add(
            _Token.core(
              sections: _sectionFromMatch(section),
              weeksText: '',
              rawWeeks: '',
              confidence: piece.confidence,
              prefix: '',
            ),
          );
          final trailing = text.substring(section.end).trim();
          if (trailing.isNotEmpty) {
            tokens.add(_Token.field(trailing, piece.confidence));
          }
          continue;
        }
      }
      tokens.add(_Token.field(text, piece.confidence));
    }
    return tokens;
  }

  static ({int first, int last})? _sectionFromMatch(RegExpMatch match) {
    final a = int.tryParse(match.group(1) ?? '');
    if (a == null) return null;
    final b = int.tryParse(match.group(2) ?? match.group(3) ?? '') ?? a;
    return (first: a, last: b);
  }

  static String _cleanName(String raw) {
    var text = raw.trim();
    text = text.replaceAll(RegExp(r'^[\s/／|｜·,，;；:：\-—]+'), '');
    text = text.replaceAll(RegExp(r'[\s/／|｜·,，;；:：\-—]+$'), '');
    text = text.replaceAll(RegExp(r'^(?:课程名称|课程)\s*[:：]\s*'), '');
    text = text.replaceAll(RegExp(r'^(?:教师|老师|地点|教室|周次|节次|时间)\s*[:：]\s*'), '');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static _TailInfo _parseTail(List<_Token> fields) {
    final atoms = <_TailAtom>[];
    for (final field in fields) {
      final text = field.text.trim();
      if (text.isEmpty) continue;
      for (final piece in text.split(RegExp(r'[;；|｜]+'))) {
        _expandTailText(piece.trim(), field.confidence, atoms);
      }
    }
    var room = '';
    final roomParts = <String>[];
    var teacher = '';
    final teacherParts = <String>[];
    final numbers = <String>[];
    var roomConfidence = 1.0;
    var teacherConfidence = 1.0;
    var index = 0;
    while (index < atoms.length && _looksLikeRoom(atoms[index].text)) {
      roomParts.add(atoms[index].text);
      roomConfidence = math.min(roomConfidence, atoms[index].confidence);
      index++;
    }
    for (; index < atoms.length; index++) {
      final atom = atoms[index];
      final clean = atom.text
          .replaceAll(RegExp(r'^(?:总学时|学时|学分)\s*[:：]?\s*'), '')
          .trim();
      if (_numeric.hasMatch(clean)) {
        numbers.add(clean);
      } else if (!_pureNoise.hasMatch(atom.text)) {
        final stripped = atom.text
            .replaceAll(RegExp(r'^(?:教师|老师|总学时|学时|学分)\s*[:：]?\s*'), '')
            .trim();
        if (stripped.isNotEmpty) {
          teacherParts.add(stripped);
          teacherConfidence = math.min(
            teacherConfidence,
            atom.confidence,
          );
        }
      }
    }
    if (roomParts.isNotEmpty) room = _joinRoom(roomParts);
    if (teacherParts.isNotEmpty) teacher = _joinTeacher(teacherParts);
    var hours = '';
    var credits = '';
    if (numbers.length >= 2) {
      hours = numbers[numbers.length - 2];
      credits = numbers.last;
    } else if (numbers.length == 1) {
      final value = numbers.single;
      if (value.contains('.') || (double.tryParse(value) ?? 99) <= 10) {
        credits = value;
      } else {
        hours = value;
      }
    }
    return _TailInfo(
      room: room,
      teacher: teacher,
      hours: hours,
      credits: credits,
      roomConfidence: room.isEmpty ? 0 : roomConfidence,
      teacherConfidence: teacher.isEmpty ? 0 : teacherConfidence,
    );
  }

  static String _joinRoom(List<String> parts) {
    final out = <String>[];
    for (final part in parts) {
      if (out.isEmpty) {
        out.add(part);
        continue;
      }
      final last = out.last;
      final needsSpace =
          RegExp(r'[A-Za-z0-9]$').hasMatch(last) ||
          RegExp(r'^[A-Za-z0-9]').hasMatch(part);
      out.add('${out.removeLast()}${needsSpace ? ' ' : ''}$part');
    }
    return out.join();
  }

  static String _joinTeacher(List<String> parts) {
    if (parts.length == 1) return parts.first;
    final chinese = parts.every(
      (part) => RegExp(r'^[\u4e00-\u9fff·]+$').hasMatch(part),
    );
    return parts.join(chinese ? '' : ' ');
  }

  static void _expandTailText(
    String text,
    double confidence,
    List<_TailAtom> out,
  ) {
    var remaining = text
        .replaceAll(_timePattern, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (remaining.isEmpty) return;
    // Strip labels while remembering obvious credit/hour fields.
    final label = RegExp(
      r'^(总学时|学时|学分|教师|老师|地点|教室|备注|校区)\s*[:：]?\s*',
    ).firstMatch(remaining);
    if (label != null) {
      final kind = label.group(1)!;
      final rest = remaining.substring(label.end).trim();
      if (kind == '学分') {
        if (rest.isNotEmpty) out.add(_TailAtom(_numeric.firstMatch(rest)?.group(0) ?? rest, confidence));
        return;
      }
      if (kind == '总学时' || kind == '学时') {
        if (rest.isNotEmpty) out.add(_TailAtom(_numeric.firstMatch(rest)?.group(0) ?? rest, confidence));
        return;
      }
      if (kind == '教师' || kind == '老师') {
        if (rest.isNotEmpty) out.add(_TailAtom(rest, confidence));
        return;
      }
      remaining = rest;
      if (remaining.isEmpty) return;
    }
    final numbers = <String>[];
    while (true) {
      final trailing = RegExp(
        r'\s+(\d{1,3}(?:\.\d{1,2})?)\s*$',
      ).firstMatch(remaining);
      if (trailing == null) break;
      numbers.insert(0, trailing.group(1)!);
      remaining = remaining.substring(0, trailing.start).trim();
    }
    if (remaining.isNotEmpty) {
      final split = _splitRoomTeacher(remaining);
      for (final part in split) {
        if (part.isNotEmpty) out.add(_TailAtom(part, confidence));
      }
    }
    for (final number in numbers) {
      out.add(_TailAtom(number, confidence));
    }
  }

  static List<String> _splitRoomTeacher(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final words = trimmed.split(RegExp(r'\s+'));
    if (words.length == 1) return [trimmed];
    var count = 0;
    while (count < words.length && _looksLikeRoom(words[count])) {
      count++;
    }
    if (count == 0) return [trimmed];
    final room = words.sublist(0, count).join(' ');
    final teacher = words.sublist(count).join(' ');
    return [room, if (teacher.isNotEmpty) teacher];
  }

  static bool _looksLikeRoom(String text) {
    final value = text.trim();
    if (value.isEmpty || value.length > 40) return false;
    if (value.contains('周') || value.contains('节')) return false;
    if (_timePattern.hasMatch(value)) return false;
    if (_roomCode.hasMatch(value)) return true;
    return _roomHint.hasMatch(value);
  }

  static List<ImportedCourse> _mergeRecords(List<_RawRecord> raw) {
    final groups = <String, List<_RawRecord>>{};
    final firstOrder = <String, int>{};
    for (final record in raw) {
      final key = [
        record.day,
        record.rowKey,
        _matchKey(record.name),
        record.weeks.join(','),
        _matchKey(record.teacher),
        _matchKey(record.room),
      ].join('|');
      groups.putIfAbsent(key, () => []).add(record);
      firstOrder.putIfAbsent(key, () => record.order);
    }
    final courses = <ImportedCourse>[];
    final orderedKeys = groups.keys.toList()
      ..sort((a, b) {
        final ga = groups[a]!;
        final gb = groups[b]!;
        final sectionA = ga.map((r) => r.firstSection).reduce(math.min);
        final sectionB = gb.map((r) => r.firstSection).reduce(math.min);
        final sectionOrder = sectionA.compareTo(sectionB);
        if (sectionOrder != 0) return sectionOrder;
        final dayOrder = ga.first.day.compareTo(gb.first.day);
        if (dayOrder != 0) return dayOrder;
        return (firstOrder[a] ?? 0).compareTo(firstOrder[b] ?? 0);
      });
    for (final key in orderedKeys) {
      final group = groups[key]!;
      final sectionSet = <int>{};
      for (final record in group) {
        for (var s = record.firstSection; s <= record.lastSection; s++) {
          sectionSet.add(s);
        }
      }
      final sections = sectionSet.toList()..sort();
      final runs = <List<int>>[];
      for (final section in sections) {
        if (runs.isEmpty || section != runs.last.last + 1) {
          runs.add([section]);
        } else {
          runs.last.add(section);
        }
      }
      final base = group.first;
      final mergedReview = <String>{
        for (final record in group) ...record.reviewFields,
      };
      for (final run in runs) {
        final first = run.first;
        final last = run.last;
        final rawWeeks = [
          for (final record in group)
            if (record.rawWeeks.isNotEmpty) record.rawWeeks,
        ].firstOrNull ?? base.rawWeeks;
        final weeks = {
          for (final record in group)
            if (record.weeks.isNotEmpty) ...record.weeks,
        }.toList()..sort();
        final teacher = [
          for (final record in group)
            if (record.teacher.isNotEmpty) record.teacher,
        ].firstOrNull ?? base.teacher;
        final room = [
          for (final record in group)
            if (record.room.isNotEmpty) record.room,
        ].firstOrNull ?? base.room;
        final hours = [
          for (final record in group)
            if (record.hours.isNotEmpty) record.hours,
        ].firstOrNull ?? base.hours;
        final credits = [
          for (final record in group)
            if (record.credits.isNotEmpty) record.credits,
        ].firstOrNull ?? base.credits;
        final range = [for (var s = first; s <= last; s++) s];
        final time = [
          for (final record in group)
            if (record.timeRange.isNotEmpty) record.timeRange,
        ].firstOrNull ?? base.timeRange;
        final auto = group.every((record) => record.timeAutoFilled);
        final name = base.name;
        final groupMatch = RegExp(
          r'Group\s*([0-9]+)',
          caseSensitive: false,
        ).firstMatch(name);
        final isGroup = groupMatch != null;
        final course = ImportedCourse(
          name: name,
          teacher: teacher,
          room: room,
          day: base.day,
          firstSection: first,
          lastSection: last,
          weeks: weeks,
          rawWeeks: rawWeeks,
          rawText: [
            for (final record in group)
              if (record.rawText.isNotEmpty) record.rawText,
          ].join('\n'),
          hours: hours,
          credits: credits,
          timeRange: time.isEmpty
              ? ScheduleSlot.defaultRangeFor(range)
              : time,
          timeAutoFilled: auto,
          isGroup: isGroup,
          reviewFields: mergedReview,
        );
        if (isGroup) {
          course.note = '分组课，Group${groupMatch.group(1)}';
        } else if (course.weeksType == 'odd') {
          course.note = '仅单周';
        } else if (course.weeksType == 'even') {
          course.note = '仅双周';
        }
        courses.add(course);
      }
    }
    courses.sort((a, b) {
      final section = a.firstSection.compareTo(b.firstSection);
      if (section != 0) return section;
      return a.day.compareTo(b.day);
    });
    return courses;
  }

  static ImportedSemester _extractSemester(String raw) {
    final text = _normalizeText(raw);
    var name = '';
    final nameMatch = RegExp(
      r'(\d{4})\s*[-—–~至]\s*(\d{4})\s*年?\s*第?\s*([12一二])\s*学期',
    ).firstMatch(text);
    if (nameMatch != null) {
      final term = switch (nameMatch.group(3)!) {
        '一' => 1,
        '二' => 2,
        _ => int.parse(nameMatch.group(3)!),
      };
      name = '${nameMatch.group(1)}-${nameMatch.group(2)}年第$term学期';
    }
    DateTime? parseDate(String value) {
      final match = RegExp(
        r'(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})',
      ).firstMatch(value);
      if (match == null) return null;
      final year = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      final day = int.parse(match.group(3)!);
      if (month < 1 || month > 12 || day < 1 || day > 31) return null;
      final date = DateTime(year, month, day);
      return date.month == month && date.day == day ? date : null;
    }

    DateTime? start;
    DateTime? end;
    final startMatch = RegExp(
      r'(\d{4}\s*[-/.年]\s*\d{1,2}\s*[-/.月]\s*\d{1,2})\s*日?\s*(?:正式上课|开始上课|开学|起)',
    ).firstMatch(text);
    if (startMatch != null) start = parseDate(startMatch.group(1)!);
    final endMatch = RegExp(
      r'(?:至|到)\s*(\d{4}\s*[-/.年]\s*\d{1,2}\s*[-/.月]\s*\d{1,2})\s*日?\s*(?:结束|止)',
    ).firstMatch(text);
    if (endMatch != null) end = parseDate(endMatch.group(1)!);
    if (start == null || end == null) {
      final pair = RegExp(
        r'(\d{4}\s*[-/.年]\s*\d{1,2}\s*[-/.月]\s*\d{1,2})\s*日?\s*(?:至|到|—|–|~)\s*(\d{4}\s*[-/.年]\s*\d{1,2}\s*[-/.月]\s*\d{1,2})',
      ).firstMatch(text);
      if (pair != null) {
        start ??= parseDate(pair.group(1)!);
        end ??= parseDate(pair.group(2)!);
      }
    }
    var totalWeeks = 0;
    final weeksMatch = RegExp(
      r'(?:共|合计|总计|全学期)\s*(\d{1,2})\s*周',
    ).firstMatch(text);
    if (weeksMatch != null) totalWeeks = int.parse(weeksMatch.group(1)!);
    if (totalWeeks == 0 && start != null && end != null && end.isAfter(start)) {
      totalWeeks = ((end.difference(start).inDays + 1) / 7).ceil();
    }
    return ImportedSemester(
      name: name,
      startDate: start,
      endDate: end,
      totalWeeks: totalWeeks,
    );
  }

  /// Parses a user-edited week expression such as `3-18周`,
  /// `4-18周(双)` or `3-8周,15-16周`.
  static List<int> parseWeeksExpression(String text) {
    var input = _normalizeText(text.trim());
    if (input.isEmpty) return const [];
    if (!input.contains('周')) input = '$input周';
    return _extractWeeks(input).weeks;
  }

  static ({List<int> weeks, String raw}) _extractWeeks(String text) {
    final weeks = <int>{};
    final raws = <String>[];
    for (final match in _weekPattern.allMatches(text)) {
      final raw = match
          .group(0)!
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll('（', '(')
          .replaceAll('）', ')');
      if (raw.isNotEmpty) raws.add(raw);
      final parity = match.group(2) ?? match.group(3) ?? '';
      for (final token in match.group(1)!.split(RegExp(r'[,，、]'))) {
        final trimmed = token.trim();
        final range = RegExp(
          r'^(\d{1,2})\s*[-~—–－～至]\s*(\d{1,2})$',
        ).firstMatch(trimmed);
        final values = <int>[];
        if (range != null) {
          var a = int.parse(range.group(1)!);
          var b = int.parse(range.group(2)!);
          if (a > b) {
            final t = a;
            a = b;
            b = t;
          }
          if (b - a > 60) continue;
          for (var value = a; value <= b; value++) {
            values.add(value);
          }
        } else {
          final value = int.tryParse(trimmed);
          if (value != null) values.add(value);
        }
        for (final value in values) {
          if (value < 1 || value > 40) continue;
          if (parity == '单' && value.isEven) continue;
          if (parity == '双' && value.isOdd) continue;
          weeks.add(value);
        }
      }
    }
    final list = weeks.toList()..sort();
    return (weeks: list, raw: raws.join(','));
  }
}

class _Anchor {
  _Anchor(this.first, this.last, this.centerY, {this.timeRange = ''});

  final int first;
  final int last;
  final double centerY;
  String timeRange;
}

class _RowBand {
  const _RowBand({required this.top, required this.bottom});
  final double top;
  final double bottom;
}

class _CellResult {
  const _CellResult({required this.records, required this.skipped});
  final List<_RawRecord> records;
  final int skipped;
}

class _RawRecord {
  const _RawRecord({
    required this.name,
    required this.teacher,
    required this.room,
    required this.day,
    required this.rowKey,
    required this.firstSection,
    required this.lastSection,
    required this.weeks,
    required this.rawWeeks,
    required this.rawText,
    required this.hours,
    required this.credits,
    required this.timeRange,
    required this.timeAutoFilled,
    required this.reviewFields,
    required this.order,
  });

  final String name;
  final String teacher;
  final String room;
  final int day;
  final int rowKey;
  final int firstSection;
  final int lastSection;
  final List<int> weeks;
  final String rawWeeks;
  final String rawText;
  final String hours;
  final String credits;
  final String timeRange;
  final bool timeAutoFilled;
  final Set<String> reviewFields;
  final int order;
}

class _TailInfo {
  const _TailInfo({
    required this.room,
    required this.teacher,
    required this.hours,
    required this.credits,
    required this.roomConfidence,
    required this.teacherConfidence,
  });

  final String room;
  final String teacher;
  final String hours;
  final String credits;
  final double roomConfidence;
  final double teacherConfidence;
}

class _Piece {
  const _Piece(this.text, this.confidence);
  final String text;
  final double confidence;
}

class _Token {
  _Token.field(this.text, this.confidence)
    : isCore = false,
      sections = null,
      weeks = const [],
      rawWeeks = '',
      prefix = '',
      weekConfidence = confidence;

  _Token.core({
    required this.sections,
    required String weeksText,
    required String rawWeeks,
    required this.confidence,
    required this.prefix,
  }) : isCore = true,
       text = weeksText,
       weeks = TimetableImageParser._extractWeeks(weeksText).weeks,
       rawWeeks = TimetableImageParser._extractWeeks(weeksText).raw,
       weekConfidence = confidence;

  final bool isCore;
  final String text;
  final double confidence;
  final ({int first, int last})? sections;
  final List<int> weeks;
  final String rawWeeks;
  final double weekConfidence;
  final String prefix;
}

class _TailAtom {
  const _TailAtom(this.text, this.confidence);
  final String text;
  final double confidence;
}
