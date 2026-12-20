import 'package:flutter/material.dart';

import '../../../core/services/local_notification_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../timetable/services/class_reminder_service.dart';
import '../services/balance_reminder_service.dart';
import '../services/water_reminder_service.dart';

/// 应用通知：本地通知开关，默认全部关闭。
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  bool _classReminder = false;
  bool _balanceReminder = false;
  bool _waterReminder = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final classEnabled = await ClassReminderService.isEnabled();
    final balanceEnabled = await BalanceReminderService.isEnabled();
    final waterEnabled = await WaterReminderService.isEnabled();
    if (!mounted) return;
    setState(() {
      _classReminder = classEnabled;
      _balanceReminder = balanceEnabled;
      _waterReminder = waterEnabled;
    });
  }

  Future<void> _toggleClassReminder(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    if (value && !await _ensurePermission(messenger)) return;

    try {
      await ClassReminderService.setEnabled(value);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('设置失败，请稍后重试')));
      return;
    }
    if (!mounted) return;
    setState(() => _classReminder = value);
  }

  Future<void> _toggleBalanceReminder(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    if (value && !await _ensurePermission(messenger)) return;

    try {
      await BalanceReminderService.setEnabled(value);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('设置失败，请稍后重试')));
      return;
    }
    if (!mounted) return;
    setState(() => _balanceReminder = value);

    // 刚打开就查一次，余额已经不足时立刻给提示。
    if (value) await BalanceReminderService.check();
  }

  /// 用水提醒不发通知，只是开阀前查余额，不需要通知权限。
  Future<void> _toggleWaterReminder(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await WaterReminderService.setEnabled(value);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('设置失败，请稍后重试')));
      return;
    }
    if (!mounted) return;
    setState(() => _waterReminder = value);
  }

  Future<bool> _ensurePermission(ScaffoldMessengerState messenger) async {
    try {
      if (await LocalNotificationService.requestPermission()) return true;
      messenger.showSnackBar(
        const SnackBar(content: Text('通知权限未开启，请在系统设置中允许 Book 发送通知')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('通知初始化失败，请重试')),
      );
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('应用通知')),
      body: ListView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.page,
          vertical: AppSpacing.lg,
        ),
        children: [
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadius.cardAll,
              border: Border.all(color: c.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _NotificationSwitchRow(
                  icon: Icons.schedule_rounded,
                  title: '上课提醒',
                  subtitle: '上课前 30 分钟提醒',
                  value: _classReminder,
                  onChanged: _toggleClassReminder,
                ),
                Divider(height: 1, thickness: 1, color: c.border),
                _NotificationSwitchRow(
                  icon: Icons.account_balance_wallet_outlined,
                  title: '余额提醒',
                  subtitle: '账户余额低于 5 元时提示，每 8 小时最多一次',
                  value: _balanceReminder,
                  onChanged: _toggleBalanceReminder,
                ),
                Divider(height: 1, thickness: 1, color: c.border),
                _NotificationSwitchRow(
                  icon: Icons.water_drop_outlined,
                  title: '用水提醒',
                  subtitle: '开始用水前检查余额，低于 3 元时提醒充值',
                  value: _waterReminder,
                  onChanged: _toggleWaterReminder,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 通知开关行：左侧图标 + 标题/说明，右侧开关。
class _NotificationSwitchRow extends StatelessWidget {
  const _NotificationSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return InkWell(
      onTap: () => onChanged(!value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: c.brandText),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.body.copyWith(color: c.text)),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppText.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: value,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
