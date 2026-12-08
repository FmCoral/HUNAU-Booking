import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/app_logger.dart';
import '../models/announcement.dart';

/// 软件公告服务：读取 R2 上的 announcements.json，按当前版本过滤。
class AnnouncementService {
  AnnouncementService._();

  static final AnnouncementService instance = AnnouncementService._();

  final _logger = AppLogger.instance;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
    ),
  );

  Future<List<Announcement>> fetch() async {
    String currentVersion = '';
    try {
      currentVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}

    final response = await _dio.get<Object?>(
      AppConstants.announcementsUrl,
      queryParameters: {'_t': DateTime.now().millisecondsSinceEpoch},
      options: Options(
        headers: {'Cache-Control': 'no-cache'},
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    if (response.statusCode == 404) return const [];
    if (response.statusCode != 200) {
      throw Exception('公告加载失败 (${response.statusCode})');
    }

    final data = response.data;
    final list = data is Map ? data['items'] : null;
    if (list is! List) return const [];

    final items = list
        .whereType<Map>()
        .map((e) => Announcement.fromJson(Map<String, dynamic>.from(e)))
        .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
        .where((item) => item.matchesVersion(currentVersion))
        .toList();

    items.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.publishedAt.compareTo(a.publishedAt);
    });

    _logger.i('Loaded ${items.length} announcements for v$currentVersion');
    return items;
  }

  static const String _dismissedKey = 'announcement_dismissed_ids';
  static const String _lastShownKey = 'announcement_last_shown';

  /// 启动时弹出一条公告：版本定向、每天最多一次、可「不再提示」。
  ///
  /// 失败静默，绝不影响启动流程。
  Future<void> checkAndShow(BuildContext context) async {
    try {
      final items = await fetch();
      if (items.isEmpty || !context.mounted) return;

      final prefs = await SharedPreferences.getInstance();
      final dismissed = prefs.getStringList(_dismissedKey) ?? const <String>[];
      final today = _todayKey();
      final lastShown = prefs.getString(_lastShownKey);

      Announcement? picked;
      for (final item in items) {
        if (dismissed.contains(item.id)) continue;
        if (lastShown == '${item.id}|$today') continue;
        picked = item;
        break;
      }
      if (picked == null || !context.mounted) return;
      final notice = picked;

      final linkUrl = notice.linkUrl;
      final hasLink = linkUrl != null && linkUrl.isNotEmpty;

      // true = 主按钮（查看/知道了），false = 不再提示
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Text(notice.title),
          content: notice.content.isEmpty
              ? null
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: SingleChildScrollView(child: Text(notice.content)),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('不再提示'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(hasLink ? '查看' : '知道了'),
            ),
          ],
        ),
      );

      await prefs.setString(_lastShownKey, '${notice.id}|$today');
      if (confirmed == false) {
        final ids = [...dismissed, notice.id];
        if (ids.length > 50) ids.removeRange(0, ids.length - 50);
        await prefs.setStringList(_dismissedKey, ids);
      } else if (confirmed == true && hasLink) {
        await launchUrl(
          Uri.parse(linkUrl),
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (e) {
      _logger.w('Announcement popup skipped: $e');
    }
  }

  String _todayKey() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}';
  }
}
