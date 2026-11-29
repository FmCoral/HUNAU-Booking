/// 调起系统安装器失败。
///
/// [message] 可直接展示给用户。
class ApkInstallException implements Exception {
  const ApkInstallException(this.message, {this.needPermission = false});

  final String message;

  /// 是否因为未授权「安装未知应用」导致，UI 可引导用户去设置。
  final bool needPermission;

  @override
  String toString() => message;
}
