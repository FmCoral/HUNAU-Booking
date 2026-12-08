import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_constants.dart';
import '../theme/app_tokens.dart';
import '../utils/route_utils.dart';
import '../widgets/update_screen.dart';
import 'update_installer.dart';

/// 版本检查结果。
class UpdateInfo {
  const UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseNotes,
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;

  bool get hasUpdate => _isNewerVersion(latestVersion, currentVersion);
}

/// 检查更新失败，message 可直接展示给用户。
class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);

  final String message;

  @override
  String toString() => message;
}

bool _isNewerVersion(String latest, String current) {
  final latestParts = latest.split('.').map(int.parse).toList();
  final currentParts = current.split('.').map(int.parse).toList();

  for (var i = 0; i < latestParts.length && i < currentParts.length; i++) {
    if (latestParts[i] > currentParts[i]) return true;
    if (latestParts[i] < currentParts[i]) return false;
  }
  return latestParts.length > currentParts.length;
}

/// 更新检查逻辑与牛×5 一致：
/// - 自动检查：发现新版本时底部 SnackBar 提示，点击「查看」进入更新页
/// - 手动检查（来自「关于」页）：先进入更新页，由页面自行请求并展示检查结果
class UpdateService {
  UpdateService._();

  /// 拉取 version.json；失败时抛出 [UpdateCheckException]。
  static Future<UpdateInfo> fetchUpdate() async {
    final packageInfo = await PackageInfo.fromPlatform();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    try {
      final response = await dio.get<Object?>(
        AppConstants.updateVersionUrl,
      );
      if (response.statusCode != 200) {
        throw const UpdateCheckException('服务器返回异常，请稍后重试');
      }

      final data = response.data;
      if (data is! Map) {
        throw const UpdateCheckException('版本信息格式异常，请稍后重试');
      }
      final latestVersion = '${data['version'] ?? ''}'.trim();
      final releaseNotes = '${data['notes'] ?? ''}'.trim();
      if (latestVersion.isEmpty) {
        throw const UpdateCheckException('版本信息格式异常，请稍后重试');
      }

      return UpdateInfo(
        currentVersion: packageInfo.version,
        latestVersion: latestVersion,
        releaseNotes: releaseNotes,
      );
    } on UpdateCheckException {
      rethrow;
    } on DioException catch (error) {
      throw UpdateCheckException(_networkMessage(error));
    } catch (_) {
      throw const UpdateCheckException('检查更新失败，请稍后重试');
    } finally {
      dio.close(force: true);
    }
  }

  /// 启动后自动检查：仅在发现新版本时弹窗提示，失败静默。
  static Future<void> checkUpdate(BuildContext context) async {
    try {
      final info = await fetchUpdate();
      if (!info.hasUpdate || !context.mounted) return;

      // 已有其它弹窗（如公告）在前台时不叠加，本次跳过
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;

      final notes = _formatReleaseNotes(info.releaseNotes);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('发现新版本 v${info.latestVersion}'),
          content: notes.isEmpty
              ? null
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '更新内容',
                          style: AppText.bodyDense.copyWith(
                            color: dialogContext.colors.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          notes,
                          style: AppText.bodyDense.copyWith(
                            color: dialogContext.colors.textMuted,
                            height: 1.7,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('以后再说'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                Navigator.push(
                  context,
                  createSlideUpRoute(
                    UpdateScreen(
                      version: info.latestVersion,
                      releaseNotes: info.releaseNotes,
                      downloadUrl: AppConstants.updateDownloadUrl,
                    ),
                  ),
                );
              },
              child: const Text('查看'),
            ),
          ],
        ),
      );
    } catch (_) {
      // 自动检查失败不打扰用户。
    }
  }

  /// 把 notes 里以 `- ` 开头的条目转成「• 」并去掉 Markdown 标题符号，
  /// 让纯文本弹窗里也能正常阅读。
  static String _formatReleaseNotes(String raw) {
    return raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => line.replaceFirst(RegExp(r'^#{1,6}\s+'), ''))
        .map((line) => line.startsWith('- ') ? '• ${line.substring(2)}' : line)
        .join('\n');
  }

  static String _networkMessage(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '连接服务器超时，请检查网络后重试';
      case DioExceptionType.connectionError:
        return '无法连接服务器，请检查网络后重试';
      case DioExceptionType.badResponse:
        return '服务器返回异常（${error.response?.statusCode ?? '未知'}）';
      default:
        return '检查更新失败，请检查网络后重试';
    }
  }

  /// 应用内下载 APK 并调起系统安装器；Web 端回退到浏览器下载。
  static Future<void> startDownload(
    BuildContext context,
    String downloadUrl,
    String version,
  ) async {
    if (kIsWeb) {
      final uri = Uri.parse(downloadUrl);
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('无法打开 $uri')),
        );
      }
      return;
    }

    await cleanOldApks();

    if (!context.mounted) return;

    final String savePath;
    try {
      savePath = await prepareApkFilePath('app_v$version.apk');
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('下载失败: $e')),
      );
      return;
    }

    if (!context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _DownloadProgressDialog(
        url: downloadUrl,
        savePath: savePath,
        onCompleted: (path) async {
          if (dialogContext.mounted) Navigator.pop(dialogContext);
          await _launchInstaller(context, messenger, path);
        },
      ),
    );
  }

  /// 下载完成后直接尝试调起系统安装器，失败再按原因处理。
  ///
  /// 不预先拦截授权状态：部分定制系统（如 MIUI）会把
  /// `canRequestPackageInstalls()` 误报为 false，提前拦截会导致完全跳不过去。
  static Future<void> _launchInstaller(
    BuildContext context,
    ScaffoldMessengerState messenger,
    String path,
  ) async {
    try {
      await installApkFile(path);
    } on ApkInstallException catch (error) {
      if (error.needPermission) {
        if (!context.mounted) return;
        await _showInstallPermissionDialog(context, messenger);
      } else {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('调起安装失败: $error')));
    }
  }

  static Future<void> _showInstallPermissionDialog(
    BuildContext context,
    ScaffoldMessengerState messenger,
  ) async {
    final goSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('需要允许安装应用'),
        content: const Text(
          '系统当前不允许 Book 安装应用。请在设置中开启「允许安装未知应用」，回到本页后再点一次「立即更新」。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
    if (goSettings != true) return;
    try {
      await openInstallPermissionSettings();
    } on ApkInstallException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }
}

/// 下载进度弹窗：显示百分比与已下载/总大小，可取消。
class _DownloadProgressDialog extends StatefulWidget {
  const _DownloadProgressDialog({
    required this.url,
    required this.savePath,
    required this.onCompleted,
  });

  final String url;
  final String savePath;
  final Future<void> Function(String path) onCompleted;

  @override
  State<_DownloadProgressDialog> createState() =>
      _DownloadProgressDialogState();
}

class _DownloadProgressDialogState extends State<_DownloadProgressDialog> {
  final Dio _dio = Dio();
  CancelToken? _token;
  double _progress = 0;
  int _received = 0;
  int _total = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _download();
  }

  @override
  void dispose() {
    _token?.cancel();
    _dio.close(force: true);
    super.dispose();
  }

  Future<void> _download() async {
    _token = CancelToken();
    try {
      await _dio.download(
        widget.url,
        widget.savePath,
        cancelToken: _token,
        onReceiveProgress: (count, total) {
          if (!mounted) return;
          setState(() {
            _received = count;
            _total = total > 0 ? total : 0;
            _progress = total > 0 ? count / total : 0;
          });
        },
      );
      if (!mounted) return;
      await widget.onCompleted(widget.savePath);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is DioException && CancelToken.isCancel(e)
            ? '已取消下载'
            : e.toString();
      });
    }
  }

  String _formatSize(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var size = bytes.toDouble();
    var index = 0;
    while (size >= 1024 && index < units.length - 1) {
      size /= 1024;
      index++;
    }
    return '${size.toStringAsFixed(index == 0 ? 0 : 1)} ${units[index]}';
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;

    return AlertDialog(
      title: Text(error == null ? '正在下载更新' : '下载失败'),
      content: error != null
          ? Text(error)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: _total > 0 ? _progress : null,
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('${(_progress * 100).toStringAsFixed(0)}%'),
                    Text(
                      _total > 0
                          ? '${_formatSize(_received)} / ${_formatSize(_total)}'
                          : _formatSize(_received),
                    ),
                  ],
                ),
              ],
            ),
      actions: [
        TextButton(
          onPressed: () {
            _token?.cancel();
            Navigator.pop(context);
          },
          child: Text(error == null ? '取消' : '关闭'),
        ),
      ],
    );
  }
}
