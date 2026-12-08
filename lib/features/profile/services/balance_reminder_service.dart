import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/services/local_notification_service.dart';

/// 本地通知：校园卡余额提醒。
///
/// App 每次亮屏（回到前台）时刷新一次余额，低于 [threshold] 元发一条通知，
/// 每 8 小时最多提醒一次。
class BalanceReminderService {
  BalanceReminderService._();

  static const String enabledKey = 'notify_balance_reminder';
  static const String _lastNotifiedKey = 'notify_balance_last_time';

  /// 提醒阈值（元）
  static const double threshold = 5;

  /// 两次提醒之间的最小间隔
  static const Duration interval = Duration(hours: 8);

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? false;
  }

  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, value);
  }

  /// 刷新余额并在低于阈值时发通知。
  ///
  /// 未登录、网络失败等异常一律忽略——余额提醒不能打扰正常使用。
  static Future<void> check() async {
    if (!Platform.isAndroid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(enabledKey) ?? false)) return;
      // 距上次提醒不足 8 小时，连查询都不必再发。
      final lastNotified = prefs.getInt(_lastNotifiedKey) ?? 0;
      final now = DateTime.now();
      if (now.millisecondsSinceEpoch - lastNotified <
          interval.inMilliseconds) {
        return;
      }

      final info = await CampusClient.api.campusCard.fetchRechargeInfo(
        forceRefresh: true,
      );
      final balance = double.tryParse(info.balance);
      if (balance == null || balance >= threshold) return;

      await LocalNotificationService.ensureInitialized();
      await LocalNotificationService.plugin.show(
        id: 2001,
        title: '余额提醒',
        body: '校园卡余额仅剩 ${info.balance} 元，低于 ${threshold.toInt()} 元，记得充值',
        notificationDetails: _details,
        payload: 'balance',
      );
      await prefs.setInt(
        _lastNotifiedKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      // 网络异常、会话失效时不提醒。
    }
  }

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      LocalNotificationService.balanceChannelId,
      LocalNotificationService.balanceChannelName,
      channelDescription: LocalNotificationService.balanceChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      ticker: '余额提醒',
    ),
  );
}
