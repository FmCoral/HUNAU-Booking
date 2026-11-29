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

/// 打开系统的「安装未知应用」授权页。
Future<void> openInstallPermissionSettings() async {
  try {
    final opened = await _installerChannel.invokeMethod<bool>('openInstallSettings');
    if (opened == false) {
      throw const ApkInstallException('无法打开安装设置，请到系统设置中允许 Book 安装应用');
    }
  } on MissingPluginException {
    throw const ApkInstallException('当前平台不支持应用内安装');
  } on PlatformException catch (error) {
    throw ApkInstallException(error.message ?? '无法打开安装设置');
  }
}

/// 调起系统安装器安装 APK。
///
/// 先尝试安装，失败后由调用方按 [ApkInstallException.needPermission] 决定是否引导授权；
/// 不再在安装前拦截，避免部分定制系统把授权状态误报为未授权导致完全跳不过去。
Future<void> installApkFile(String path) async {
  try {
    final installed =
        await _installerChannel.invokeMethod<bool>('installApk', {'path': path});
    if (installed == false) {
      throw const ApkInstallException('调起安装失败');
    }
  } on MissingPluginException {
    throw const ApkInstallException('当前平台不支持应用内安装');
  } on PlatformException catch (error) {
    throw ApkInstallException(
      error.message ?? '调起安装失败',
      needPermission: error.code == 'need_permission',
    );
  }
}
