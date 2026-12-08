import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter/foundation.dart';

import '../utils/app_logger.dart';
import 'auth_store_credential_store.dart';
import 'shared_prefs_key_value_store.dart';

/// 宿舍配置/充值变更通知：保存、清除或充值后自增，供「我」页刷新余额。
final ValueNotifier<int> electricityRevision = ValueNotifier<int>(0);

/// 应用级 [CampusApi] 组合根：所有校园网 / 教务 / 一卡通 / 电费 / 热水请求
/// 共用同一套 [CampusSessionManager] 与 [CampusCookieJar]。
class CampusClient {
  CampusClient._();

  static final CampusApi api = CampusApi(
    keyValueStore: const SharedPrefsKeyValueStore(),
    credentialStore: AuthStoreCredentialStore(),
    authGateway: HunauAuthGateway(),
    logger: _logToAppLogger,
  );

  /// 确保底层会话（CookieJar 恢复或 Singleflight 登录）已就绪。
  static Future<void> ensureReady() => api.ensureAuthenticated();

  static void _logToAppLogger(CampusLogLevel level, String message) {
    final logger = AppLogger.instance;
    switch (level) {
      case CampusLogLevel.debug:
        logger.d('[chilleast_core] $message');
      case CampusLogLevel.info:
        logger.i('[chilleast_core] $message');
      case CampusLogLevel.warning:
        logger.w('[chilleast_core] $message');
      case CampusLogLevel.error:
        logger.e('[chilleast_core] $message');
    }
  }
}
