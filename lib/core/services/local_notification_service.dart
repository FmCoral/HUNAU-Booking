import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// 本地通知的公共底座：时区、插件实例与通知渠道。
///
/// 上课提醒、余额提醒共用同一个插件实例，只初始化一次。
class LocalNotificationService {
  LocalNotificationService._();

  static const String classChannelId = 'class_reminder';
  static const String classChannelName = '上课提醒';
  static const String classChannelDescription = '上课前 30 分钟提醒';

  static const String balanceChannelId = 'balance_reminder';
  static const String balanceChannelName = '余额提醒';
  static const String balanceChannelDescription = '校园卡余额低于 5 元时提醒';

  static final FlutterLocalNotificationsPlugin plugin =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;

  static Future<void> ensureInitialized() async {
    if (_initialized || !Platform.isAndroid) return;
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));

    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
      ),
    );
    final android = plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        classChannelId,
        classChannelName,
        description: classChannelDescription,
        importance: Importance.high,
      ),
    );
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        balanceChannelId,
        balanceChannelName,
        description: balanceChannelDescription,
        importance: Importance.high,
      ),
    );
    _initialized = true;
  }

  /// 申请通知权限；已授权且系统未关闭通知时返回 true。
  ///
  /// Android 13 起才会弹系统授权弹窗，更低版本直接返回系统开关状态。
  static Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return false;
    await ensureInitialized();

    final android = plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return false;

    final granted = await android.requestNotificationsPermission();
    if (granted == false) return false;
    return await android.areNotificationsEnabled() ?? true;
  }
}
