import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/storage/settings_store.dart';

/// Editable section timetable used for automatic clock-time inference and as
/// the row layout of the timetable grid.
///
/// Rows can be added, removed and reordered; section numbers are always
/// re-generated as a continuous sequence 1..N. Saving stores the rows as
/// [SchedulePreferences.customSlots] so every screen, import and export uses
/// the same values after a restart.
class SlotTimesPage extends StatefulWidget {
  const SlotTimesPage({super.key});

  @override
  State<SlotTimesPage> createState() => _SlotTimesPageState();
}

class _SlotDraft {
  _SlotDraft({required this.count, required this.time});

  int count;
  final TextEditingController time;
}

class _SlotTimesPageState extends State<SlotTimesPage> {
  final _form = GlobalKey<FormState>();
  late final SettingsStore _store;
  late List<_SlotDraft> _rows;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    final slots = _store.schedulePreferences.slotsFor(_store.originalSchedule);
    _rows = [
      for (final slot in slots)
        _SlotDraft(
          count: slot.sections.length.clamp(1, 4),
          time: TextEditingController(text: slot.timeRange.trim()),
        ),
    ];
    if (_rows.isEmpty) _fillDefaultRows();
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.time.dispose();
    }
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<List<int>> get _ranges {
    final result = <List<int>>[];
    var next = 1;
    for (final row in _rows) {
      result.add([for (var i = 0; i < row.count; i++) next + i]);
      next += row.count;
    }
    return result;
  }

  int get _totalSections => _rows.fold(0, (sum, row) => sum + row.count);

  String _rangeLabel(List<int> sections) => sections.length == 1
      ? '第 ${sections.first} 节'
      : '第 ${sections.first}-${sections.last} 节';

  Set<int> get _referencedSections => {
    for (final course in _store.schedule?.courses ?? const <Course>[])
      ...course.sections,
  };

  List<String> _coursesUsing(Set<int> sections) {
    if (sections.isEmpty) return const [];
    final names = <String>[];
    for (final course in _store.schedule?.courses ?? const <Course>[]) {
      if (course.sections.any(sections.contains) && !names.contains(course.name)) {
        names.add(course.name);
      }
    }
    return names;
  }

  String _names(List<String> names) => names.length <= 3
      ? names.join('、')
      : '${names.take(3).join('、')} 等 ${names.length} 门';

  Future<void> _blocked(String message) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('无法删除该节次'),
      scrollable: true,
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('知道了'),
        ),
      ],
    ),
  );

  Future<bool> _confirm(String title, String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  void _fillDefaultRows() {
    for (final row in _rows) {
      row.time.dispose();
    }
    _rows = [
      for (final slot in ScheduleSlot.defaults)
        _SlotDraft(
          count: slot.sections.length,
          time: TextEditingController(text: slot.timeRange),
        ),
    ];
  }

  void _restoreDefaults() {
    if (_saving) return;
    setState(_fillDefaultRows);
    _message('已恢复默认时间表（1-2 节至 11-12 节），点击保存后生效');
  }

  String _clock(int minutes) {
    final value = minutes.clamp(0, 23 * 60 + 59);
    return '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';
  }

  void _addRow() {
    if (_saving) return;
    if (_rows.length >= 32) {
      _message('最多支持 32 行节次');
      return;
    }
    final lastEnd = _rows.isEmpty
        ? null
        : lessonTime(_rows.last.time.text.trim())?.end;
    final start = lastEnd == null ? 8 * 60 + 35 : (lastEnd + 10).clamp(0, 22 * 60);
    final end = (start + 80).clamp(0, 23 * 60 + 30);
    setState(() {
      _rows.add(
        _SlotDraft(
          count: 2,
          time: TextEditingController(text: '${_clock(start)}-${_clock(end)}'),
        ),
      );
    });
  }

  void _changeCount(int index, int count) {
    if (_saving || count == _rows[index].count) return;
    if (count < _rows[index].count) {
      final ranges = _ranges;
      final removed = ranges[index].sublist(count).toSet();
      final remaining = _totalSections - (_rows[index].count - count);
      final lost = {
        for (final section in _referencedSections)
          if (removed.contains(section) || section > remaining) section,
      };
      final affected = _coursesUsing(lost);
      if (affected.isNotEmpty) {
        _blocked(
          '减少节数会移除第 ${removed.join('、')} 节，共有 ${affected.length} 门课程正在使用相关节次'
          '（${_names(affected)}）。\n请先在课表中删除或修改这些课程，再减少节数。',
        );
        return;
      }
    } else if (_referencedSections.isNotEmpty) {
      final tail = _ranges[index].last;
      final affected = _coursesUsing({for (final s in _referencedSections) if (s > tail) s});
      if (affected.isNotEmpty) {
        _message('新增节数会使后面的节次序号后移，${_names(affected)} 的节次时间将按新表显示');
      }
    }
    setState(() => _rows[index].count = count);
  }

  Future<void> _deleteRow(int index) async {
    if (_saving) return;
    if (_rows.length <= 1) {
      _message('至少保留 1 个节次');
      return;
    }
    final ranges = _ranges;
    final removed = ranges[index];
    final remaining = _totalSections - _rows[index].count;
    final lost = {
      for (final section in _referencedSections)
        if (removed.contains(section) || section > remaining) section,
    };
    final affected = _coursesUsing(lost);
    if (affected.isNotEmpty) {
      await _blocked(
        '第 ${removed.first}-${removed.last} 节被 ${affected.length} 门课程引用'
        '（${_names(affected)}），删除后这些课程将找不到对应节次。\n'
        '请先在课表中删除或修改这些课程，再回来删除该节次。',
      );
      return;
    }
    setState(() {
      final row = _rows.removeAt(index);
      row.time.dispose();
    });
  }

  Future<void> _move(int index, int delta) async {
    if (_saving) return;
    final target = index + delta;
    if (target < 0 || target >= _rows.length) return;
    if (_referencedSections.isNotEmpty) {
      final ok = await _confirm(
        '调整节次顺序',
        '调整顺序后，节次序号会重新连续编号，已有课程所在节次对应的时间将按新顺序变化。是否继续？',
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      final row = _rows.removeAt(index);
      _rows.insert(target, row);
    });
  }

  String? _validateTime(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return '请填写时间，如 08:35-09:55';
    if (lessonTime(text) == null) return '请填写有效时段，开始须早于结束，如 08:35-09:55';
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final times = [
      for (final row in _rows) row.time.text.replaceAll(RegExp(r'\s'), ''),
    ];
    final slots = SchedulePreferences.buildCustomSlots(
      [for (final row in _rows) row.count],
      times,
    );
    var previousEnd = -1;
    var previousLabel = '';
    for (final slot in slots) {
      final time = lessonTime(slot.timeRange);
      if (time == null) {
        _message('第 ${slot.label} 的时间格式无效，请按 08:35-09:55 填写');
        return;
      }
      if (previousEnd >= 0 && time.start < previousEnd) {
        _message('第 ${slot.label} 的开始时间早于上一行（$previousLabel）的结束时间，请调整');
        return;
      }
      previousEnd = time.end;
      previousLabel = slot.label;
    }
    if (!SchedulePreferences.validCustomSlots(slots)) {
      _message('节次时间表无效：请检查时间格式、节次数量与相邻节次是否重叠');
      return;
    }
    final previous = _store.schedulePreferences;
    setState(() => _saving = true);
    try {
      await _store.saveSchedulePreferences(
        SchedulePreferences(
          mode: BellMode.custom,
          profiles: previous.profiles,
          customSlots: slots,
          weekends: previous.weekends,
          room: previous.room,
          teacher: previous.teacher,
          note: previous.note,
          opacity: previous.opacity,
        ),
      );
      if (!mounted) return;
      _message('已保存节次时间表');
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        _message('保存失败，请重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ranges = _ranges;
    return Scaffold(
      appBar: AppBar(
        title: const Text('节次时间表'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _restoreDefaults,
            child: const Text('恢复默认'),
          ),
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Text(
                    '可新增、删除、上移下移节次行并修改时间；每行包含 1–4 个连续节次，节次序号按顺序自动连续编号。'
                    '保存后对课表、手动添加课程、图片识别导入、桌面组件和日历导出全局生效；'
                    '手动改过时间的课程保持不变。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                      child: Column(
                        children: [
                          for (var i = 0; i < _rows.length; i++)
                            _rowCard(context, i, ranges[i]),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('slot-add-row'),
                    onPressed: _saving ? null : _addRow,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('添加节次'),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '默认作息：1-2 节 08:35-09:55，3-4 节 10:10-11:30，5-6 节 12:35-13:55，'
                    '7-8 节 14:10-15:30，9-10 节 15:45-17:05，11-12 节 18:15-19:35。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rowCard(BuildContext context, int index, List<int> sections) {
    final theme = Theme.of(context);
    final row = _rows[index];
    return Padding(
      key: ObjectKey(row),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: ValueKey('slot-up-$index'),
                tooltip: '上移',
                visualDensity: VisualDensity.compact,
                onPressed: _saving || index == 0
                    ? null
                    : () => _move(index, -1),
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
              ),
              IconButton(
                key: ValueKey('slot-down-$index'),
                tooltip: '下移',
                visualDensity: VisualDensity.compact,
                onPressed: _saving || index == _rows.length - 1
                    ? null
                    : () => _move(index, 1),
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
              ),
            ],
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _rangeLabel(sections),
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    DropdownButton<int>(
                      value: row.count,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (var count = 1; count <= 4; count++)
                          DropdownMenuItem(
                            value: count,
                            child: Text('每行 $count 节'),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) {
                              if (value != null) _changeCount(index, value);
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                TextFormField(
                  key: ValueKey('slot-time-$index'),
                  controller: row.time,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    hintText: '08:35-09:55',
                    prefixIcon: Icon(Icons.schedule_rounded),
                    isDense: true,
                  ),
                  validator: _validateTime,
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            key: ValueKey('slot-delete-$index'),
            tooltip: '删除该行',
            onPressed: _saving ? null : () => _deleteRow(index),
            icon: Icon(
              Icons.delete_outline_rounded,
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ),
    );
  }
}
