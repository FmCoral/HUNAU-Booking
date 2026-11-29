import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'apk_install_exception.dart';

/// 与 MainActivity 中的安装通道通信。
const MethodChannel _installerChannel =
    MethodChannel('com.fmcoral.booking/installer');

/// 清理历史下载的 APK，避免反复更新后堆积占空间。
Future<void> cleanOldApks({String? excludePath}) async {
  final dirs = <Directory>[];
  final extDir = await getExternalStorageDirectory();
  if (extDir != null) dirs.add(extDir);
  dirs.add(await getTemporaryDirectory());

  for (final dir in dirs) {
    if (!dir.existsSync()) continue;
    try {
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        if (!entity.path.toLowerCase().endsWith('.apk')) continue;
        if (excludePath != null && entity.path == excludePath) continue;
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }
}

/// 返回 APK 的保存路径。
Future<String> prepareApkFilePath(String fileName) async {
  final dir = await getExternalStorageDirectory();
  if (dir == null) {
    throw Exception('外部存储不可用');
  }
  return '${dir.path}/$fileName';
}

/// 系统是否允许本应用安装未知来源的 APK（Android 8.0+ 需单独授权）。
Future<bool> canRequestPackageInstalls() async {
  try {
    final allowed = await _installerChannel
        .invokeMethod<bool>('canRequestPackageInstalls');
    return allowed ?? true;
  } on MissingPluginException {
    return true;
  } on PlatformException {
    return true;
  }
}

/// 打开系统的「安装未知应用」授权页。
Future<void> openInstallPermissionSettings() async {
  try {
    await _installerChannel.invokeMethod<bool>('openInstallSettings');
  } on MissingPluginException {
    throw const ApkInstallException('当前平台不支持应用内安装');
  } on PlatformException catch (error) {
    throw ApkInstallException(error.message ?? '无法打开安装设置');
  }
}

/// 调起系统安装器安装 APK。
Future<void> installApkFile(String path) async {
  try {
    await _installerChannel.invokeMethod<bool>('installApk', {'path': path});
  } on MissingPluginException {
    throw const ApkInstallException('当前平台不支持应用内安装');
  } on PlatformException catch (error) {
    throw ApkInstallException(error.message ?? '调起安装失败');
  }
}
