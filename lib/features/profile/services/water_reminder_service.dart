import 'package:shared_preferences/shared_preferences.dart';

/// 用水提醒：开启后点击「开始使用」前检查校园卡余额。
class WaterReminderService {
  WaterReminderService._();

  static const String enabledKey = 'notify_water_reminder';

  /// 余额提醒阈值（元）
  static const double threshold = 3;

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    // 默认开启：只在开阀前查一次余额，不弹系统通知，不会打扰用户。
    return prefs.getBool(enabledKey) ?? true;
  }

  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, value);
  }
}
