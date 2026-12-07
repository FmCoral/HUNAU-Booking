import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 匿名活跃度统计服务
///
/// 隐私规范（Zero-PII）：
/// - 每次启动时向 analysis.hunau.fmcoral.com 发送一次匿名心跳，无需用户配置。
/// - 仅上报本地随机生成的 UUID、应用版本号、运行平台与设备型号，不含姓名、学号等个人信息。
/// - 上报带 `app: book` 字段，与同一后台的牛×5 数据区分开。
/// - 该 UUID 仅保存在设备本地，不参与任何云端同步或备份导出。
class AnalyticsService {
  AnalyticsService._();

  static const String _pingUrl = 'https://analysis.hunau.fmcoral.com/api/v1/ping';
  static const String _appTag = 'book';
  static const String uuidKey = 'local_anonymous_uuid';

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      sendTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
    ),
  );

  /// 生成标准 RFC 4122 v4 UUID（纯随机数，不依赖任何硬件标识）
  static String generateUuid() {
    final random = Random.secure();
    final values = List<int>.generate(16, (_) => random.nextInt(256));
    values[6] = (values[6] & 0x0f) | 0x40; // version 4
    values[8] = (values[8] & 0x3f) | 0x80; // variant RFC 4122
    final hex = values.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  /// 获取或生成本地匿名设备 UUID
  static Future<String> getOrCreateUuid() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uuid = prefs.getString(uuidKey);
      if (uuid != null && uuid.trim().isNotEmpty) {
        return uuid.trim();
      }
      final created = generateUuid();
      await prefs.setString(uuidKey, created);
      return created;
    } catch (_) {
      return generateUuid();
    }
  }

  /// 读取设备型号，用于排查机型相关的兼容性问题。
  ///
  /// 只取 Android 的 `Build.MANUFACTURER` / `Build.MODEL`（如 `Xiaomi Redmi K30 5G`），
  /// 不读取 IMEI、序列号等任何硬件标识。
  static Future<String> _deviceModel() async {
    try {
      if (kIsWeb) return 'web';
      if (!Platform.isAndroid) return Platform.operatingSystem;
      final info = await DeviceInfoPlugin().androidInfo;
      final brand = info.manufacturer.trim();
      final model = info.model.trim();
      if (brand.isEmpty) return model;
      // 部分厂商的 MODEL 已自带品牌前缀，避免出现 "Xiaomi Xiaomi ..."。
      return model.toLowerCase().startsWith(brand.toLowerCase())
          ? model
          : '$brand $model';
    } catch (_) {
      return 'unknown';
    }
  }

  /// 启动时「叮一下」发送匿名活跃心跳
  static Future<void> ping() async {
    try {
      final uuid = await getOrCreateUuid();
      final packageInfo = await PackageInfo.fromPlatform();
      final model = await _deviceModel();

      await _dio.post(
        _pingUrl,
        data: {
          'uuid': uuid,
          'app': _appTag,
          'version': packageInfo.version,
          'platform': kIsWeb ? 'web' : Platform.operatingSystem,
          'model': model,
        },
      );
    } catch (_) {
      // 静默处理，网络故障或服务端异常绝不影响应用主流程
    }
  }
}
