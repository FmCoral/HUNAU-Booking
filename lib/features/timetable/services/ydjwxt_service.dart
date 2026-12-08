import 'dart:async';

import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter/widgets.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/utils/app_logger.dart';
import 'timetable_storage.dart';

/// 移动教务系统课表同步：网络抓取与解析委托给 [CampusClient.api.timetable]，
/// 本层只负责单飞互斥与本地原子备份/回滚。
class YdjwxtService {
  final _logger = AppLogger.instance;

  /// 单飞互斥：同一时间仅允许一个在途同步，并发调用直接复用该 Future
  static Future<TimetableSyncResult>? _syncInProgress;

  Future<TimetableSyncResult> syncTimetable({
    required Function(String progress) onProgress,
    DateTime? firstWeekMonday,
    BuildContext? context,
  }) async {
    if (_syncInProgress != null) {
      _logger.i('⏳ Timetable sync already in progress, joining...');
      onProgress('课表同步已在进行中...');
      return await _syncInProgress!;
    }

    final future = _doSyncTimetable(
      onProgress: onProgress,
      firstWeekMonday: firstWeekMonday,
    );
    _syncInProgress = future;

    try {
      return await future;
    } finally {
      _syncInProgress = null;
    }
  }

  Future<TimetableSyncResult> _doSyncTimetable({
    required Function(String progress) onProgress,
    DateTime? firstWeekMonday,
  }) async {
    final storage = TimetableStorage();

    TimetableBackup? backup;
    try {
      backup = await TimetableBackup.capture();
    } catch (e) {
      _logger.w('⚠️ Failed to backup local timetable: $e');
    }

    try {
      _logger.i('🚀 Starting timetable sync (YDJWXT via chilleast_core)...');
      final result = await CampusClient.api.timetable.fetchSemesterTimetable(
        firstWeekMonday: firstWeekMonday,
        onProgress: onProgress,
      );

      final calculatedFirstWeekMonday = result.firstWeekMonday ??
          firstWeekMonday ??
          await storage.readFirstWeekMonday() ??
          TimetableStorage.guessFirstWeekMonday();

      onProgress('正在保存到本地...');
      await storage.saveCourses(result.courses);
      await storage.saveFirstWeekMonday(calculatedFirstWeekMonday);

      if (backup != null) {
        await backup.cleanup();
      }

      final msg = '同步成功，共 ${result.courses.length} 门课程';
      onProgress(msg);
      _logger.i('🎉 YDJWXT sync completed (${result.courses.length} courses).');

      return TimetableSyncResult(
        success: true,
        courseCount: result.courses.length,
        message: msg,
      );
    } catch (e) {
      _logger.e('❌ YDJWXT sync failed: $e');
      if (backup != null) await backup.restore();
      rethrow;
    }
  }
}
