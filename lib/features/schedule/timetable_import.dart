import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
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
  final result = TimetableImageParser.parse(items);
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
    MaterialPageRoute(builder: (_) => TimetableImportPage(result: result)),
  );
  return imported ?? false;
}

class TimetableImportPage extends StatefulWidget {
  const TimetableImportPage({super.key, required this.result});

  final TimetableParseResult result;

  @override
  State<TimetableImportPage> createState() => _TimetableImportPageState();
}

class _TimetableImportPageState extends State<TimetableImportPage> {
  late final List<ImportedCourse> _courses;
  late final List<bool> _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _courses = [...widget.result.courses];
    _selected = List<bool>.filled(_courses.length, true);
  }

  int get _selectedCount => _selected.where((value) => value).length;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit(int index) async {
    final edited = await showDialog<ImportedCourse>(
      context: context,
      builder: (_) => _CourseDraftDialog(course: _courses[index]),
    );
    if (edited != null && mounted) {
      setState(() => _courses[index] = edited);
    }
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
    final slots = store.schedule?.slots ?? const <ScheduleSlot>[];
    final known = slots.isEmpty ? ScheduleSlot.fallback : slots;
    var edits = store.edits;
    for (final draft in chosen) {
      final name = draft.name.trim();
      if (name.isEmpty) {
        _snack('课程名称不能为空，请点按课程修改');
        return;
      }
      final sections = draft.sections;
      final range = ScheduleSlot.rangeFor(known, sections);
      final label = draft.firstSection == draft.lastSection
          ? '第${draft.firstSection}节'
          : '第${draft.firstSection}-${draft.lastSection}节';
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
          timeRange: range,
          timeLabel: label,
        ),
      );
    }
    setState(() => _saving = true);
    final ok = await saveScheduleEdits(context, edits);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _saving = false);
    }
  }

  Widget _card(int index) {
    final course = _courses[index];
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final weeksLabel = course.weeks.isEmpty
        ? '周次未识别（默认每周）'
        : course.weeks.length == 1
        ? '第 ${course.weeks.first} 周'
        : '第 ${course.weeks.first}-${course.weeks.last} 周 · 共 ${course.weeks.length} 周';
    final period = course.firstSection == course.lastSection
        ? '第 ${course.firstSection} 节'
        : '第 ${course.firstSection}-${course.lastSection} 节';
    return Card(
      key: ValueKey('import-course-$index'),
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _saving
            ? null
            : () => setState(() => _selected[index] = !_selected[index]),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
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
                    const SizedBox(height: 8),
                    Text(
                      course.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${ScheduleData.weekdayNames[course.day - 1]} · $period',
                      style: theme.textTheme.bodyMedium,
                    ),
                    Text(
                      weeksLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (course.room.isNotEmpty || course.teacher.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (course.room.isNotEmpty) course.room,
                          if (course.teacher.isNotEmpty) course.teacher,
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: '修改课程信息',
                onPressed: _saving ? null : () => _edit(index),
                icon: const Icon(Icons.edit_outlined),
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
            Text(
              '共识别到 ${_courses.length} 门课程${skipped > 0 ? '（另有 $skipped 段文字未解析）' : ''}。'
              '请核对下面的信息，点按课程可勾选/取消，点右侧铅笔可修改名称、星期、节次、周次、教室和教师。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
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
  const _CourseDraftDialog({required this.course});

  final ImportedCourse course;

  @override
  State<_CourseDraftDialog> createState() => _CourseDraftDialogState();
}

class _CourseDraftDialogState extends State<_CourseDraftDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _teacher;
  late final TextEditingController _room;
  late final TextEditingController _weeks;
  late int _day;
  late int _first;
  late int _last;
  String? _weekError;

  @override
  void initState() {
    super.initState();
    final c = widget.course;
    _name = TextEditingController(text: c.name);
    _teacher = TextEditingController(text: c.teacher);
    _room = TextEditingController(text: c.room);
    _weeks = TextEditingController(text: c.rawWeeks);
    _day = c.day.clamp(1, 7);
    _first = c.firstSection;
    _last = c.lastSection;
  }

  @override
  void dispose() {
    _name.dispose();
    _teacher.dispose();
    _room.dispose();
    _weeks.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final rawWeeks = _weeks.text.trim();
    final weeks = TimetableImageParser.parseWeeksExpression(rawWeeks);
    if (rawWeeks.isNotEmpty && weeks.isEmpty) {
      setState(() => _weekError = '周次格式无法识别，例如：1-16周 或 1-8周,10-16周(双)');
      return;
    }
    setState(() => _weekError = null);
    Navigator.pop(
      context,
      widget.course.copyWith(
        name: _name.text.trim(),
        teacher: _teacher.text.trim(),
        room: _room.text.trim(),
        day: _day,
        firstSection: _first,
        lastSection: _last,
        weeks: weeks,
        rawWeeks: rawWeeks,
      ),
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
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: '课程名称'),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? '请填写课程名称' : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _teacher,
              decoration: const InputDecoration(labelText: '教师（可留空）'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _room,
              decoration: const InputDecoration(labelText: '教室（可留空）'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              initialValue: _day,
              decoration: const InputDecoration(labelText: '星期'),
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
                    key: ValueKey(('import-first', _first, _last)),
                    initialValue: _first,
                    decoration: const InputDecoration(labelText: '开始节次'),
                    items: [
                      for (var i = 1; i <= maxSection; i++)
                        DropdownMenuItem(value: i, child: Text('第 $i 节')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _first = value;
                        if (_last < _first) _last = _first;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: ValueKey(('import-last', _first, _last)),
                    initialValue: _last,
                    decoration: const InputDecoration(labelText: '结束节次'),
                    items: [
                      for (var i = 1; i <= maxSection; i++)
                        DropdownMenuItem(value: i, child: Text('第 $i 节')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _last = value;
                        if (_first > _last) _first = _last;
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
                labelText: '周次（可留空表示每周）',
                hintText: '如 1-16周 或 1-8周,10-16周(双)',
                errorText: _weekError,
              ),
              onChanged: (_) {
                if (_weekError != null) setState(() => _weekError = null);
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
