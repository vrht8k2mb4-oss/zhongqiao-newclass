import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/storage/settings_store.dart';

/// Editable section timetable used for automatic clock-time inference.
///
/// Saving switches the bell schedule to the custom profile so the same values
/// drive course details, widgets, calendar exports and later imports.
class SlotTimesPage extends StatefulWidget {
  const SlotTimesPage({super.key});

  @override
  State<SlotTimesPage> createState() => _SlotTimesPageState();
}

class _SlotTimesPageState extends State<SlotTimesPage> {
  final _form = GlobalKey<FormState>();
  late final SettingsStore _store;
  late final List<ScheduleSlot> _slots;
  late final List<TextEditingController> _controllers;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    final current = _store.schedulePreferences.slotsFor(_store.originalSchedule);
    _slots = ScheduleSlot.withDefaults(current);
    _controllers = [
      for (final slot in _slots)
        TextEditingController(text: slot.timeRange.trim()),
    ];
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  String _label(ScheduleSlot slot) {
    if (slot.sections.isEmpty) return slot.label;
    final sorted = [...slot.sections]..sort();
    return sorted.join('-');
  }

  void _restoreDefaults() {
    for (var i = 0; i < _slots.length; i++) {
      final fallback = ScheduleSlot.defaultRangeFor(_slots[i].sections);
      if (fallback.isNotEmpty) _controllers[i].text = fallback;
    }
    setState(() {});
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final times = <String, String>{};
    for (var i = 0; i < _slots.length; i++) {
      final key = _slots[i].sections.join(',');
      times[key] = _controllers[i].text.replaceAll(RegExp(r'\s'), '');
    }
    // Keep validation order aligned with the displayed section rows.
    if (!SchedulePreferences.ordered(
      [for (final slot in _slots) times[slot.sections.join(',')] ?? ''],
    )) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('请按节次先后填写，时间不能重叠或早于上一节')),
        );
      return;
    }
    final previous = _store.schedulePreferences;
    setState(() => _saving = true);
    try {
      await _store.saveSchedulePreferences(
        SchedulePreferences(
          mode: BellMode.custom,
          profiles: {
            ...previous.profiles,
            BellMode.custom: times,
          },
          weekends: previous.weekends,
          room: previous.room,
          teacher: previous.teacher,
          note: previous.note,
          opacity: previous.opacity,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已保存节次时间表')));
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                    '导入图片课表、左侧节次或手动添加课程时，会按这里的节次时间自动补齐具体上课时间。'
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
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                      child: Column(
                        children: [
                          for (var i = 0; i < _slots.length; i++) ...[
                            if (i > 0) const SizedBox(height: 12),
                            TextFormField(
                              key: ValueKey('slot-time-${_slots[i].sections.join('-')}'),
                              controller: _controllers[i],
                              keyboardType: TextInputType.datetime,
                              decoration: InputDecoration(
                                labelText: '第 ${_label(_slots[i])} 节',
                                hintText: '08:35-09:55',
                                prefixIcon: const Icon(Icons.schedule_rounded),
                              ),
                              validator: (value) {
                                final text = value?.trim() ?? '';
                                if (text.isEmpty) return '请填写时间，如 08:35-09:55';
                                if (lessonTime(text) == null) {
                                  return '请填写有效时段，如 08:35-09:55';
                                }
                                return null;
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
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
}
