import 'package:chilleast_core/chilleast_core.dart';

import '../services/auth_store.dart';

/// 基于 [AuthStore] 的 [CredentialStore] 适配器，保留既有本地凭据格式。
class AuthStoreCredentialStore implements CredentialStore {
  AuthStoreCredentialStore({AuthStore? authStore})
      : _authStore = authStore ?? AuthStore();

  final AuthStore _authStore;

  @override
  Future<CampusCredentials?> readCredentials() async {
    final saved = await _authStore.load();
    if (saved == null || !saved.hasPassword) return null;
    return CampusCredentials(
      username: saved.username,
      password: saved.password,
    );
  }

  @override
  Future<void> saveCredentials(CampusCredentials credentials) async {
    await _authStore.saveCredentials(
      username: credentials.username,
      password: credentials.password,
    );
  }

  @override
  Future<void> clearCredentials() async {
    await _authStore.clear();
  }
}
