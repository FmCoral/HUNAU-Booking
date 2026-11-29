/// 调起系统安装器失败。
///
/// [message] 可直接展示给用户。
class ApkInstallException implements Exception {
  const ApkInstallException(this.message);

  final String message;

  @override
  String toString() => message;
}
