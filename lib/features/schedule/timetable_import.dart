import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/schedule/timetable_image_parser.dart';
import '../../core/storage/settings_store.dart';
import '../../data/timetable_ocr.dart';
import 'schedule_tools.dart' show saveScheduleEdits;

/// Picks a timetable screenshot, recognizes it on-device and lets the user
/// review the parsed courses before importing them into the timetable.
/// Returns true when at least one course was imported.
Future<bool> importTimetableFromImage(BuildContext context) async {
  if (!TimetableOcr.isSupported) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('图片识别课表目前仅支持 iOS，其他平台请手动添加课程')),
    );
    return false;
  }
  final store = context.read<SettingsStore>();
  final slots = store.effectiveSlots;
  List<OcrTextItem>? items;
  try {
    items = await TimetableOcr.pickAndRecognize();
  } on TimetableOcrException catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    }
    return false;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('图片识别失败，请重试')));
    }
    return false;
  }
  if (items == null || !context.mounted) return false;
  final result = TimetableImageParser.parse(items, slots: slots);
  if (result.courses.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('未识别到课程'),
        content: Text(result.problem ?? '没有识别到可导入的课程，请换一张更清晰的课表截图。'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    return false;
  }
  final imported = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => TimetableImportPage(result: result, slots: slots),
    ),
  );
  return imported ?? false;
}

class TimetableImportPage extends StatefulWidget {
  const TimetableImportPage({
    super.key,
    required this.result,
    this.slots = const [],
  });

  final TimetableParseResult result;
  final List<ScheduleSlot> slots;

  @override
  State<TimetableImportPage> createState() => _TimetableImportPageState();
}

class _TimetableImportPageState extends State<TimetableImportPage> {
  late final List<ImportedCourse> _courses;
  late final List<bool> _selected;
  late final List<ScheduleSlot> _slots;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final store = context.read<SettingsStore>();
    _slots = widget.slots.isEmpty ? store.effectiveSlots : widget.slots;
    _courses = [for (final course in widget.result.courses) _prepared(course)];
    _selected = List<bool>.filled(_courses.length, true, growable: true);
  }

  String _rangeFor(List<int> sections) {
    final range = ScheduleSlot.rangeFor(_slots, sections);
    if (range.isNotEmpty) return range;
    final fallback = ScheduleSlot.defaultRangeFor(sections);
    return fallback.isNotEmpty
        ? fallback
        : ScheduleSlot.defaults.first.timeRange;
  }

  ImportedCourse _prepared(ImportedCourse source) {
    final course = source.copyWith(reviewFields: {...source.reviewFields});
    final range = _rangeFor(course.sections);
    final needsTime =
        course.timeRange.trim().isEmpty ||
        lessonTime(course.timeRange) == null ||
        course.timeAutoFilled;
    if (!needsTime) return course;
    course.reviewFields.remove(ImportedCourse.fieldTime);
    return course.copyWith(timeRange: range, timeAutoFilled: true);
  }

  int get _selectedCount => _selected.where((value) => value).length;

  int get _questionableCount =>
      _courses.where((course) => course.hasLowConfidence).length;

  int get _groupCount => _courses.where((course) => course.isGroup).length;

  int get _autoTimeCount => _courses.where((course) => course.timeAutoFilled).length;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit(int index) async {
    final edited = await showDialog<ImportedCourse>(
      context: context,
      builder: (_) => _CourseDraftDialog(
        course: _courses[index],
        slots: _slots,
      ),
    );
    if (edited != null && mounted) {
      setState(() => _courses[index] = edited);
    }
  }

  void _delete(int index) {
    if (_saving) return;
    final name = _courses[index].name;
    setState(() {
      _courses.removeAt(index);
      _selected.removeAt(index);
    });
    _snack('已从识别结果中删除「$name」');
  }

  String _noteFor(ImportedCourse draft) {
    final group = RegExp(
      r'Group\s*([0-9]+)',
      caseSensitive: false,
    ).firstMatch(draft.name);
    if (group != null) return '分组课，Group${group.group(1)}';
    if (draft.weeksType == 'odd') return '仅单周';
    if (draft.weeksType == 'even') return '仅双周';
    return '';
  }

  Future<void> _import() async {
    if (_saving) return;
    final chosen = [
      for (var i = 0; i < _courses.length; i++)
        if (_selected[i]) _courses[i],
    ];
    if (chosen.isEmpty) {
      _snack('请至少勾选一门课程');
      return;
    }
    final store = context.read<SettingsStore>();
    var edits = store.edits;
    for (final draft in chosen) {
      final name = draft.name.trim();
      if (name.isEmpty) {
        _snack('课程名称不能为空，请点按课程修改');
        return;
      }
      final sections = draft.sections;
      final computed = _rangeFor(sections);
      var time = draft.timeRange.trim();
      if (draft.timeAutoFilled || time.isEmpty || lessonTime(time) == null) {
        time = computed;
      }
      if (lessonTime(time) == null) {
        time = computed;
      }
      final label = draft.periodLabel;
      edits = edits.add(
        Course(
          name: name,
          teacher: draft.teacher.trim(),
          room: draft.room.trim(),
          day: draft.day,
          sections: sections,
          weeks: draft.weeks,
          rawWeeks: draft.rawWeeks,
          rawPeriod: label,
          timeRange: time,
          timeLabel: label,
          note: _noteFor(draft),
        ),
      );
    }
    setState(() => _saving = true);
    final semester = widget.result.semester;
    final ok = await saveScheduleEdits(
      context,
      edits,
      semesterId: semester.termId.isEmpty ? null : semester.termId,
      semesterStart: semester.startDate,
      semesterEnd: semester.endDate,
      semesterTotalWeeks: semester.totalWeeks > 0 ? semester.totalWeeks : null,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _saving = false);
    }
  }

  String _weeksText(ImportedCourse course) {
    if (course.weeks.isEmpty) {
      return course.rawWeeks.isEmpty
          ? '未识别周次（默认每周）'
          : '${course.rawWeeks}（未能解析，默认每周）';
    }
    final raw = course.rawWeeks.isNotEmpty
        ? course.rawWeeks
        : _compressWeeks(course.weeks);
    return '$raw · 共 ${course.weeks.length} 周';
  }

  String _compressWeeks(List<int> weeks) {
    final sorted = [...weeks]..sort();
    final runs = <List<int>>[];
    for (final week in sorted) {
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

  String _date(DateTime? date) => date == null
      ? ''
      : '${date.year}.${date.month.toString().padLeft(2, '0')}.'
            '${date.day.toString().padLeft(2, '0')}';

  String? _semesterSummary() {
    final semester = widget.result.semester;
    if (semester.isEmpty) return null;
    final parts = <String>[];
    if (semester.name.isNotEmpty) parts.add(semester.name);
    if (semester.startDate != null && semester.endDate != null) {
      parts.add('${_date(semester.startDate)}–${_date(semester.endDate)}');
    } else if (semester.startDate != null) {
      parts.add('${_date(semester.startDate)} 开学');
    }
    if (semester.totalWeeks > 0) parts.add('共 ${semester.totalWeeks} 周');
    return parts.join(' · ');
  }

  Widget _badge(
    String text, {
    required IconData icon,
    Color? foreground,
    Color? background,
  }) {
    final colors = Theme.of(context).colorScheme;
    final fg = foreground ?? colors.onSecondaryContainer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background ?? colors.secondaryContainer,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldLine(
    BuildContext context, {
    required String label,
    required String value,
    required bool flagged,
    IconData icon = Icons.chevron_right_rounded,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              flagged ? Icons.error_outline_rounded : icon,
              size: 15,
              color: flagged ? colors.error : colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              '$label$value',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: flagged ? colors.error : colors.onSurfaceVariant,
                fontWeight: flagged ? FontWeight.w700 : null,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(int index) {
    final course = _courses[index];
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final flagged = course.reviewFields;
    final low = course.hasLowConfidence;
    final titleFlagged = flagged.contains(ImportedCourse.fieldName);
    final periodFlagged =
        flagged.contains(ImportedCourse.fieldDay) ||
        flagged.contains(ImportedCourse.fieldSections);
    final timeFlagged = flagged.contains(ImportedCourse.fieldTime);
    final weeksFlagged = flagged.contains(ImportedCourse.fieldWeeks);
    final roomFlagged = flagged.contains(ImportedCourse.fieldRoom);
    final teacherFlagged = flagged.contains(ImportedCourse.fieldTeacher);
    final period =
        '${ScheduleData.weekdayNames[course.day - 1]} · ${course.periodLabel}';
    return Card(
      key: ValueKey('import-course-$index'),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: low
            ? BorderSide(color: colors.error.withValues(alpha: .65), width: 1.2)
            : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _saving
            ? null
            : () => setState(() => _selected[index] = !_selected[index]),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 2, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                semanticLabel: '选择 ${course.name}',
                value: _selected[index],
                onChanged: _saving
                    ? null
                    : (value) =>
                          setState(() => _selected[index] = value ?? false),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (titleFlagged)
                          Padding(
                            padding: const EdgeInsets.only(top: 3, right: 5),
                            child: Icon(
                              Icons.error_outline_rounded,
                              size: 18,
                              color: colors.error,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            course.name,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: titleFlagged ? colors.error : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (course.isGroup || course.timeAutoFilled || low) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (course.isGroup)
                            _badge(
                              '这是分组课，请选择你所在的组',
                              icon: Icons.groups_2_outlined,
                              foreground: colors.onTertiaryContainer,
                              background: colors.tertiaryContainer,
                            ),
                          if (course.timeAutoFilled)
                            _badge(
                              '已自动填充时间',
                              icon: Icons.schedule_rounded,
                            ),
                          if (low)
                            _badge(
                              '需人工确认：${flagged.join('、')}',
                              icon: Icons.warning_amber_rounded,
                              foreground: colors.onErrorContainer,
                              background: colors.errorContainer,
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    _fieldLine(
                      context,
                      label: '',
                      value: period,
                      flagged: periodFlagged,
                      icon: Icons.calendar_today_outlined,
                    ),
                    _fieldLine(
                      context,
                      label: '时间 ',
                      value: course.timeRange,
                      flagged: timeFlagged,
                      icon: Icons.schedule_outlined,
                    ),
                    _fieldLine(
                      context,
                      label: '',
                      value: _weeksText(course),
                      flagged: weeksFlagged,
                      icon: Icons.date_range_outlined,
                    ),
                    _fieldLine(
                      context,
                      label: '',
                      value: course.room.isEmpty ? '地点未识别，请点铅笔补充' : course.room,
                      flagged: roomFlagged || course.room.isEmpty,
                      icon: Icons.location_on_outlined,
                    ),
                    _fieldLine(
                      context,
                      label: '',
                      value: course.teacher.isEmpty
                          ? '教师未识别，请点铅笔补充'
                          : course.teacher,
                      flagged: teacherFlagged || course.teacher.isEmpty,
                      icon: Icons.person_outline_rounded,
                    ),
                    if (course.hours.isNotEmpty ||
                        course.credits.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          [
                            if (course.hours.isNotEmpty)
                              '总学时 ${course.hours}',
                            if (course.credits.isNotEmpty)
                              '学分 ${course.credits}',
                          ].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('import-edit-$index'),
                    tooltip: '修改课程信息',
                    onPressed: _saving ? null : () => _edit(index),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  IconButton(
                    key: ValueKey('import-delete-$index'),
                    tooltip: '从识别结果中删除',
                    onPressed: _saving ? null : () => _delete(index),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: colors.error,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final skipped = widget.result.skipped;
    final semester = _semesterSummary();
    final questionable = _questionableCount;
    final groups = _groupCount;
    final autoTime = _autoTimeCount;
    return Scaffold(
      appBar: AppBar(
        title: const Text('识别结果'),
        actions: [
          TextButton(
            onPressed: _saving || _selectedCount == 0 ? null : _import,
            child: Text(_saving ? '导入中…' : '导入 ($_selectedCount)'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (semester != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.calendar_month_rounded,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        semester,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              '共识别到 ${_courses.length} 门课程${skipped > 0 ? '（另有 $skipped 段文字未解析）' : ''}。'
              '请核对下面的信息，点按课程可勾选/取消，点右侧铅笔可修改名称、星期、节次、周次、时间、教室和教师。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            if (questionable > 0 || groups > 0 || autoTime > 0) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (questionable > 0)
                    _badge(
                      '有 $questionable 门课程含低置信度字段，已用红色标出，请人工核对',
                      icon: Icons.warning_amber_rounded,
                      foreground: theme.colorScheme.onErrorContainer,
                      background: theme.colorScheme.errorContainer,
                    ),
                  if (groups > 0)
                    _badge(
                      '有 $groups 门分组课，请选择你所在的组，取消勾选其他组',
                      icon: Icons.groups_2_outlined,
                      foreground: theme.colorScheme.onTertiaryContainer,
                      background: theme.colorScheme.tertiaryContainer,
                    ),
                  if (autoTime > 0)
                    _badge(
                      '有 $autoTime 门课程已自动填充时间，可点铅笔修改',
                      icon: Icons.schedule_rounded,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (_courses.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Text(
                    '已删除全部识别结果，请返回重新选择图片。',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              )
            else
              for (var i = 0; i < _courses.length; i++) _card(i),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: FilledButton.icon(
            onPressed: _saving || _selectedCount == 0 ? null : _import,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_done_rounded),
            label: Text(_saving ? '正在导入…' : '导入所选 $_selectedCount 门课程'),
          ),
        ),
      ),
    );
  }
}

class _CourseDraftDialog extends StatefulWidget {
  const _CourseDraftDialog({required this.course, required this.slots});

  final ImportedCourse course;
  final List<ScheduleSlot> slots;

  @override
  State<_CourseDraftDialog> createState() => _CourseDraftDialogState();
}

class _CourseDraftDialogState extends State<_CourseDraftDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _teacher;
  late final TextEditingController _room;
  late final TextEditingController _weeks;
  late final TextEditingController _time;
  late int _day;
  late int _first;
  late int _last;
  late bool _autoTime;
  String? _weekError;
  String? _timeError;

  @override
  void initState() {
    super.initState();
    final c = widget.course;
    _name = TextEditingController(text: c.name);
    _teacher = TextEditingController(text: c.teacher);
    _room = TextEditingController(text: c.room);
    _weeks = TextEditingController(text: c.rawWeeks);
    _time = TextEditingController(text: c.timeRange);
    _day = c.day.clamp(1, 7);
    _first = c.firstSection;
    _last = c.lastSection;
    _autoTime = c.timeAutoFilled;
  }

  @override
  void dispose() {
    _name.dispose();
    _teacher.dispose();
    _room.dispose();
    _weeks.dispose();
    _time.dispose();
    super.dispose();
  }

  String _rangeFor(int first, int last) {
    final sections = [for (var i = first; i <= last; i++) i];
    final range = ScheduleSlot.rangeFor(widget.slots, sections);
    if (range.isNotEmpty) return range;
    final fallback = ScheduleSlot.defaultRangeFor(sections);
    return fallback.isNotEmpty
        ? fallback
        : ScheduleSlot.defaults.first.timeRange;
  }

  void _sectionsChanged() {
    if (_autoTime || _time.text.trim().isEmpty) {
      _time.text = _rangeFor(_first, _last);
      _autoTime = true;
    }
    _timeError = null;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final rawWeeks = _weeks.text.trim();
    final weeks = TimetableImageParser.parseWeeksExpression(rawWeeks);
    if (rawWeeks.isNotEmpty && weeks.isEmpty) {
      setState(() => _weekError = '周次格式无法识别，例如：3-18周 或 4-18周(双) 或 3-8周,15-16周');
      return;
    }
    setState(() => _weekError = null);
    final computed = _rangeFor(_first, _last);
    final entered = _time.text.replaceAll(RegExp(r'\s'), '');
    final String time;
    final bool auto;
    if (entered.isEmpty) {
      time = computed;
      auto = true;
    } else {
      if (lessonTime(entered) == null) {
        setState(() => _timeError = '请填写有效时段，如 08:35-09:55，或留空自动填充');
        return;
      }
      time = entered;
      auto = entered == computed;
    }
    setState(() => _timeError = null);
    final old = widget.course;
    final name = _name.text.trim();
    final teacher = _teacher.text.trim();
    final room = _room.text.trim();
    final review = {...old.reviewFields};
    if (name != old.name) review.remove(ImportedCourse.fieldName);
    if (teacher != old.teacher) review.remove(ImportedCourse.fieldTeacher);
    if (room != old.room) review.remove(ImportedCourse.fieldRoom);
    if (_day != old.day) review.remove(ImportedCourse.fieldDay);
    if (_first != old.firstSection || _last != old.lastSection) {
      review.remove(ImportedCourse.fieldSections);
    }
    if (rawWeeks != old.rawWeeks) review.remove(ImportedCourse.fieldWeeks);
    if (time != old.timeRange || auto != old.timeAutoFilled) {
      review.remove(ImportedCourse.fieldTime);
    }
    if (auto) review.remove(ImportedCourse.fieldTime);
    final group = RegExp(
      r'Group\s*([0-9]+)',
      caseSensitive: false,
    ).firstMatch(name);
    final weeksType = _weeksType(weeks);
    final note = group != null
        ? '分组课，Group${group.group(1)}'
        : weeksType == 'odd'
        ? '仅单周'
        : weeksType == 'even'
        ? '仅双周'
        : '';
    Navigator.pop(
      context,
      old.copyWith(
        name: name,
        teacher: teacher,
        room: room,
        day: _day,
        firstSection: _first,
        lastSection: _last,
        weeks: weeks,
        rawWeeks: rawWeeks,
        note: note,
        timeRange: time,
        timeAutoFilled: auto,
        isGroup: group != null,
        reviewFields: review,
      ),
    );
  }

  String _weeksType(List<int> weeks) {
    if (weeks.isEmpty) return 'unknown';
    final sorted = [...weeks]..sort();
    if (sorted.last - sorted.first + 1 == sorted.length) return 'all';
    if (sorted.every((week) => week.isOdd)) return 'odd';
    if (sorted.every((week) => week.isEven)) return 'even';
    return 'custom';
  }

  InputDecoration _decoration(
    String label, {
    String? errorText,
    String? reviewKey,
  }) {
    final needsCheck =
        reviewKey != null && widget.course.reviewFields.contains(reviewKey);
    return InputDecoration(
      labelText: needsCheck ? '$label（请确认）' : label,
      errorText: errorText,
      errorMaxLines: 3,
      isDense: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxSection = _last > 14 ? _last : 14;
    return AlertDialog(
      title: const Text('修改课程'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.course.hasLowConfidence)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '标有「请确认」的字段识别置信度较低，请核对后保存。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            TextFormField(
              controller: _name,
              decoration: _decoration(
                '课程名称',
                reviewKey: ImportedCourse.fieldName,
              ),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? '请填写课程名称' : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _teacher,
              decoration: _decoration(
                '教师（可留空）',
                reviewKey: ImportedCourse.fieldTeacher,
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _room,
              decoration: _decoration(
                '教室（可留空）',
                reviewKey: ImportedCourse.fieldRoom,
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _day,
              decoration: _decoration(
                '星期',
                reviewKey: ImportedCourse.fieldDay,
              ),
              items: [
                for (var i = 1; i <= 7; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(ScheduleData.weekdayNames[i - 1]),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _day = value);
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    key: ValueKey(('import-first', _first, _last)),
                    initialValue: _first,
                    decoration: _decoration(
                      '开始节次',
                      reviewKey: ImportedCourse.fieldSections,
                    ),
                    items: [
                      for (var i = 1; i <= maxSection; i++)
                        DropdownMenuItem(value: i, child: Text('第 $i 节')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _first = value;
                        if (_last < _first) _last = _first;
                        _sectionsChanged();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    key: ValueKey(('import-last', _first, _last)),
                    initialValue: _last,
                    decoration: _decoration(
                      '结束节次',
                      reviewKey: ImportedCourse.fieldSections,
                    ),
                    items: [
                      for (var i = 1; i <= maxSection; i++)
                        DropdownMenuItem(value: i, child: Text('第 $i 节')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _last = value;
                        if (_first > _last) _first = _last;
                        _sectionsChanged();
                      });
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _weeks,
              decoration: InputDecoration(
                labelText:
                    '周次（可留空表示每周）'
                    '${widget.course.reviewFields.contains(ImportedCourse.fieldWeeks) ? '（请确认）' : ''}',
                hintText: '如 3-18周 或 4-18周(双) 或 3-8周,15-16周',
                errorText: _weekError,
                errorMaxLines: 3,
              ),
              onChanged: (_) {
                if (_weekError != null) setState(() => _weekError = null);
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _time,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText:
                    '上课时间（留空按节次自动填充）'
                    '${widget.course.reviewFields.contains(ImportedCourse.fieldTime) ? '（请确认）' : ''}',
                hintText: '08:35-09:55',
                errorText: _timeError,
                errorMaxLines: 3,
              ),
              onChanged: (_) {
                _autoTime = false;
                if (_timeError != null) setState(() => _timeError = null);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存修改')),
      ],
    );
  }
}
