import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/usage_tracker.dart';

Future<void> _changeUsage(
  ScaffoldMessengerState messenger,
  UsageTracker tracker,
  bool enable,
) async {
  try {
    await tracker.setEnabled(enable);
  } catch (_) {
    if (!messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(enable ? '开启失败，请重试' : '本次已停止统计，关闭设置或记录清理未能保存'),
        persist: false,
        action: enable
            ? null
            : SnackBarAction(
                label: '重试',
                onPressed: () {
                  if (!tracker.enabled) {
                    unawaited(_changeUsage(messenger, tracker, false));
                  }
                },
              ),
      ),
    );
  }
}

void showUsageNotice(ScaffoldMessengerState messenger, UsageTracker tracker) {
  if (!tracker.needsNotice) return;
  messenger.showSnackBar(
    SnackBar(
      content: const Text('使用统计已默认开启，仅发送日期、每日随机标识和前台时长。可随时在设置中关闭。'),
      duration: const Duration(seconds: 10),
      persist: false,
      onVisible: () => unawaited(tracker.markNoticeShown()),
      action: SnackBarAction(
        label: '关闭统计',
        onPressed: () => unawaited(_changeUsage(messenger, tracker, false)),
      ),
    ),
  );
}

class UsagePreferences extends StatefulWidget {
  const UsagePreferences({super.key});

  @override
  State<UsagePreferences> createState() => _UsagePreferencesState();
}

class _UsagePreferencesState extends State<UsagePreferences> {
  bool _busy = false;

  Future<void> _change(UsageTracker tracker, bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _changeUsage(ScaffoldMessenger.of(context), tracker, enable);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracker = context.watch<UsageTracker?>();
    if (tracker == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: const Text('参与使用统计'),
          subtitle: Text(
            !tracker.available
                ? '此版本未启用统计服务，不收集数据'
                : tracker.enabled
                ? switch (tracker.todayConfirmed) {
                    true => '服务器已确认今日活跃，使用时长会继续更新',
                    false => '今日活跃尚未确认，稍后会自动重试',
                    null => '正在等待服务器确认今日活跃',
                  }
                : '已关闭，除非手动开启，否则不会恢复统计',
          ),
          value: tracker.enabled,
          onChanged: _busy || !tracker.available
              ? null
              : (value) => _change(tracker, value),
        ),
        if (tracker.available)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(
              '使用统计默认开启，用于了解每日活跃安装数和平均使用时长。仅向 newclass 官网的 EdgeOne 云函数发送北京时间日期、每日随机标识和当天累计前台秒数。不会发送学号、账号、设备编号、课表或宿舍资料。网络服务商处理请求时可见 IP 地址。\n'
              '离线时最多补传前两天的记录。关闭后立即停止统计并清空待发记录，已汇总的数据会保留。关闭不影响任何功能。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
