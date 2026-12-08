import 'package:chilleast_core/chilleast_core.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/services/avatar_service.dart';
import '../models/auth_profile.dart';

/// Android / iOS / Desktop：通过 [CampusClient.api] 发起纯 HTTP 登录。
class NativeLoginService {
  Future<AuthProfile> login(String username, String password) async {
    final result = await CampusClient.api.sessionManager.loginWithCredentials(
      username,
      password,
    );
    final identity = result.identity;
    final uid = _findChaoxingUid(result.cookieJar);
    // 头像地址未登录会 302，先带 Cookie 下载到本地再展示。
    final avatarPath =
        uid == null ? null : await AvatarService.instance.fetchToFile(uid);
    return AuthProfile(
      username: (identity?.username.isNotEmpty ?? false)
          ? identity!.username
          : username,
      realName: identity?.realName,
      uid: uid,
      avatarUrl: avatarPath,
    );
  }

  /// 从登录过程中拿到的超星 Cookie 里取 UID，用于拼接头像地址。
  String? _findChaoxingUid(CampusCookieJar cookieJar) {
    String? fallback;
    for (final cookie in cookieJar.allCookies) {
      final host = cookie.domain;
      if (!host.endsWith('chaoxing.com')) continue;
      if (cookie.name != 'UID' && cookie.name != '_uid') continue;
      final value = cookie.value.trim();
      if (value.isEmpty) continue;
      if (host.startsWith('passport2.')) return value;
      fallback ??= value;
    }
    return fallback;
  }
}
