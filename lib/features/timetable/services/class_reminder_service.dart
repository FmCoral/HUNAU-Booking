import 'dart:io';

import 'package:flutter/material.dart';
import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/services/local_notification_service.dart';
import '../utils/date_calculator.dart';
import 'timetable_storage.dart';

/// 本地通知：上课提醒。
///
/// 提前把未来两周的提醒交给系统闹钟（AlarmManager），到点由系统拉起通知，
/// 不需要 App 常驻后台，也不额外耗电。App 每次启动、课表同步、开关切换时
/// 重排一次，滚动覆盖往后两周的课程。
class ClassReminderService {
  ClassReminderService._();

  static const String enabledKey = 'notify_class_reminder';

  /// 提前量：固定 30 分钟，暂不支持自定义。
  static const int leadMinutes = 30;

  /// 向后预排的天数。
  static const int _scheduleDays = 14;

  static const String _payloadPrefix = 'class:';

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? false;
  }

  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, value);
    await syncClassReminders();
  }

  /// 按当前课表重排上课提醒；开关关闭时只清空已有提醒。
  ///
  /// 任何异常都内部消化，避免影响调用方（启动、课表同步）的主流程。
  static Future<void> syncClassReminders() async {
    if (!Platform.isAndroid) return;
    try {
      await LocalNotificationService.ensureInitialized();
      await _cancelPendingReminders();

      if (!await isEnabled()) return;

      final storage = TimetableStorage();
      final courses = await storage.readCourses();
      if (courses.isEmpty) return;
      final firstWeekMonday =
          await storage.readFirstWeekMonday() ??
              TimetableStorage.guessFirstWeekMonday();

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final mode = await _scheduleMode();
      var id = 1000;

      for (var offset = 0; offset < _scheduleDays; offset++) {
        final day = today.add(Duration(days: offset));
        final weekNumber =
            DateCalculator.getCurrentWeekNumber(firstWeekMonday, day);
        if (weekNumber <= 0) continue;

        for (final course in courses) {
          if (course.dayOfWeek != day.weekday) continue;
          final weeks = WeekParser.parseWeeks(course.weeks);
          if (weeks.isEmpty || !weeks.contains(weekNumber)) continue;

          final start =
              DateCalculator.getSectionTime(course.startPeriod)['start']!;
          final startAt = DateTime(
            day.year,
            day.month,
            day.day,
            start.hour,
            start.minute,
          );
          final notifyAt = startAt.subtract(
            const Duration(minutes: leadMinutes),
          );
          // 已经过点的提醒不再补发。
          if (!notifyAt.isAfter(now)) continue;

          await LocalNotificationService.plugin.zonedSchedule(
            id: id++,
            title: '上课提醒',
            body: _buildBody(course.name, course.classroom, start),
            scheduledDate: tz.TZDateTime(
              tz.local,
              notifyAt.year,
              notifyAt.month,
              notifyAt.day,
              notifyAt.hour,
              notifyAt.minute,
            ),
            notificationDetails: _details,
            androidScheduleMode: mode,
            payload: '$_payloadPrefix${course.id}',
          );
        }
      }
    } catch (_) {
      // 通知只是锦上添花，失败不打扰用户。
    }
  }

  /// 优先用精确闹钟，准点提醒；系统未放行时退化为非精确闹钟。
  static Future<AndroidScheduleMode> _scheduleMode() async {
    final android = LocalNotificationService.plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    final exact = await android?.canScheduleExactNotifications() ?? false;
    return exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  static String _buildBody(String name, String classroom, TimeOfDay start) {
    final hour = start.hour.toString().padLeft(2, '0');
    final minute = start.minute.toString().padLeft(2, '0');
    final place = classroom.trim();
    final suffix = place.isEmpty ? '' : ' · $place';
    return '$name $hour:$minute 开始$suffix';
  }

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      LocalNotificationService.classChannelId,
      LocalNotificationService.classChannelName,
      channelDescription: LocalNotificationService.classChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      ticker: '上课提醒',
    ),
  );

  /// 只清掉本服务排的提醒，别动其它业务的待发通知。
  static Future<void> _cancelPendingReminders() async {
    final pending = await LocalNotificationService.plugin
        .pendingNotificationRequests();
    for (final request in pending) {
      if ((request.payload ?? '').startsWith(_payloadPrefix)) {
        await LocalNotificationService.plugin.cancel(id: request.id);
      }
    }
  }
}
