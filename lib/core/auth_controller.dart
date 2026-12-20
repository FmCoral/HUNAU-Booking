import 'dart:async';

import 'package:chilleast_core/chilleast_core.dart'
    show CampusException, NetworkFailureException;
import 'package:flutter/foundation.dart';

import '../features/auth/models/auth_profile.dart';
import '../features/auth/services/auth_backend.dart';
import '../features/auth/services/native_login.dart';
import '../features/timetable/services/timetable_storage.dart';
import 'campus/campus_client.dart';
import 'exceptions/app_exceptions.dart';
import 'services/auth_store.dart';

/// 登录态管理：本地保存凭据与资料，重启后先渲染资料再静默重登。
class AuthController extends ChangeNotifier {
  AuthController({bool? web}) : _web = web ?? kIsWeb;

  final bool _web;
  final BffAuthService _bff = BffAuthService();
  final NativeLoginService _native = NativeLoginService();
  final AuthStore _store = AuthStore();

  AuthProfile? _user;
  bool _isRestoring = true;
  bool _isAuthenticating = false;
  bool _sessionWarning = false;
  bool _sessionReady = false;
  String? _errorMessage;

  AuthProfile? get user => _user;
  bool get isAuthenticated => _user != null;
  bool get isRestoring => _isRestoring;
  bool get isAuthenticating => _isAuthenticating;
  String? get errorMessage => _errorMessage;

  /// 校园会话是否已建立（静默重登完成）。
  ///
  /// 冷启动时本地虽有登录凭据，但 Cookie 要等重登写完才能请求业务接口，
  /// 启动预热数据必须等这里为 true。
  bool get sessionReady => _sessionReady;

  /// 启动静默重登被服务端拒绝：登录态可能已失效，界面上提示用户重新登录。
  bool get sessionWarning => _sessionWarning;

  /// Web 恢复 BFF 会话；原生端读本地快照，先用缓存资料渲染，再静默重登刷新。
  Future<void> restoreSession() async {
    if (_web) {
      _user = await _bff.restore();
      _isRestoring = false;
      _sessionReady = true;
      notifyListeners();
      return;
    }

    final saved = await _store.load();
    if (saved != null) {
      _user = saved.profile;
    }
    _isRestoring = false;
    notifyListeners();

    if (saved != null && saved.hasPassword) {
      unawaited(_silentLogin(saved));
    }
  }

  /// 启动静默重登：失败只保留本地登录态，不把用户踢回登录页。
  Future<void> _silentLogin(SavedAuth saved) async {
    try {
      final profile = await _native.login(saved.username, saved.password);
      _user = profile;
      _errorMessage = null;
      _sessionWarning = false;
      _sessionReady = true;
      notifyListeners();
      await _store.saveProfile(profile);
    } on NetworkFailureException {
      // 离线或服务端不可用：保持已登录状态，不打扰用户。
    } catch (_) {
      // 服务端拒绝（密码变更、账号受限等）：保留本地资料，但提示重新登录。
      _sessionWarning = true;
      notifyListeners();
    }
  }

  Future<void> login(String username, String password) async {
    if (_isAuthenticating) return;
    _isAuthenticating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final profile = _web
          ? await _bff.login(username, password)
          : await _native.login(username, password);
      _user = profile;
      _sessionWarning = false;
      _sessionReady = true;
      if (!_web) {
        await _store.saveCredentials(username: username, password: password);
        // 显式登录视为账号切换：清掉上一个账号的余额与宿舍缓存，
        // 并让仍在飞行中的旧请求结果失效。
        await CampusClient.api.campusCard.clearSession();
        await CampusClient.api.electricity.clearAllSavedRooms();
        electricityRevision.value++;
      }
      await _store.saveProfile(profile);
    } on CampusException catch (error) {
      _errorMessage = error.message;
    } on AppException catch (error) {
      _errorMessage = error.message;
    } catch (_) {
      _errorMessage = '登录失败，请稍后重试';
    } finally {
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    if (_web) {
      await _bff.logout();
    } else {
      await CampusClient.api.logout(clearCredentials: true);
    }
    await _store.clear();
    // 清掉与账号绑定的本地数据，避免切换账号后看到上一个人的课表。
    await TimetableStorage().clear();
    await CampusClient.api.campusCard.clearSession();
    await CampusClient.api.electricity.clearAllSavedRooms();
    electricityRevision.value++;
    _user = null;
    _errorMessage = null;
    _sessionWarning = false;
    _sessionReady = false;
    notifyListeners();
  }
}
