import 'package:flutter/material.dart';

import '../../../core/auth_scope.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/route_utils.dart';
import '../../timetable/services/class_reminder_service.dart';
import '../../timetable/services/timetable_events.dart';
import '../../timetable/services/ydjwxt_service.dart';
import '../../laundry/laundry.dart';
import 'dorm_config_screen.dart';
import 'notification_settings_screen.dart';

/// 设置页：目前提供教务课表同步入口。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final YdjwxtService _service = YdjwxtService();

  bool _syncing = false;

  Future<void> _openNotificationSettings() async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(const NotificationSettingsScreen()),
    );
  }

  Future<void> _openDormConfig() async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(const DormConfigScreen()),
    );
  }

  Future<void> _openLaundryConfig() async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(const LaundryConfigScreen()),
    );
  }

  Future<void> _sync() async {
    if (_syncing) return;

    final messenger = ScaffoldMessenger.of(context);
    if (!AuthScope.of(context).isAuthenticated) {
      messenger.showSnackBar(const SnackBar(content: Text('请先登录')));
      return;
    }

    setState(() => _syncing = true);

    try {
      final result = await _service.syncTimetable(onProgress: (_) {});
      // 通知课表页重新读取本地文件。
      timetableRevision.value++;
      // 课表变了，课前提醒跟着重排。
      await ClassReminderService.syncClassReminders();
      messenger.showSnackBar(
        SnackBar(content: Text('同步成功，共 ${result.courseCount} 门课程')),
      );
    } catch (e) {
      final message = errorMessage(e);
      messenger.showSnackBar(SnackBar(content: Text('同步失败：$message')));
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('通用设置')),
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
            child: InkWell(
              onTap: _openNotificationSettings,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.notifications_none_rounded,
                        size: 22,
                        color: c.brandText,
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(
                        child: Text(
                          '应用通知',
                          style: AppText.body.copyWith(color: c.text),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 22,
                        color: c.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadius.cardAll,
              border: Border.all(color: c.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _syncing ? null : _sync,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.sync_rounded,
                        size: 22,
                        color: _syncing ? c.textMuted : c.brandText,
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(
                        child: Text(
                          '课表同步',
                          style: AppText.body.copyWith(color: c.text),
                        ),
                      ),
                      if (_syncing)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 22,
                          color: c.textMuted,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadius.cardAll,
              border: Border.all(color: c.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _openDormConfig,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.bolt_outlined,
                        size: 22,
                        color: Color(0xFFFF9800),
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(
                        child: Text(
                          '宿舍配置',
                          style: AppText.body.copyWith(color: c.text),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 22,
                        color: c.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadius.cardAll,
              border: Border.all(color: c.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _openLaundryConfig,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.local_laundry_service_outlined,
                        size: 22,
                        color: c.info,
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(
                        child: Text(
                          '胖乖配置',
                          style: AppText.body.copyWith(color: c.text),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 22,
                        color: c.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

