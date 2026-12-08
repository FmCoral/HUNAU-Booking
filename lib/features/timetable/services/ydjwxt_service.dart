import 'dart:async';

import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter/widgets.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/utils/app_logger.dart';
import 'timetable_storage.dart';

/// 移动教务系统课表同步：单周抓取与解析复用 [CampusClient.api.timetable]，
/// 本层负责限流并发、失败重试、Token 过期刷新与本地原子备份/回滚。
class YdjwxtService {
  final _logger = AppLogger.instance;

  /// 学期最大周数（接口按周返回，无整学期接口）
  static const int _maxWeeks = 20;

  /// 单周请求的最大并发数，避免一次性 20 个请求打爆学校网关
  static const int _maxConcurrentFetches = 4;

  /// 单个请求的最大尝试次数
  static const int _maxFetchAttempts = 3;

  /// 单飞互斥：同一时间仅允许一个在途同步，并发调用直接复用该 Future
  static Future<TimetableSyncResult>? _syncInProgress;

  /// 全自动同步课表。
  ///
  /// 同步是原子的：开始前把本地课表备份为 .bak，任何一步失败都会回滚，
  /// 保证旧课表不受损。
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

      // 1. 确保会话就绪
      onProgress('正在进行身份验证...');
      await CampusClient.ensureReady();

      // 2. 预检：确定第一周周一（预检的第 1 周结果直接复用）
      DateTime? calculatedFirstWeekMonday = firstWeekMonday;
      Map<String, dynamic>? firstWeekRaw;

      if (calculatedFirstWeekMonday == null) {
        onProgress('正在校准学期时间...');
        firstWeekRaw = await _fetchRawWeekJson(1);
        calculatedFirstWeekMonday = YdjwxtJsonParser.extractFirstWeekMonday(
          firstWeekRaw,
          onError: (e) =>
              _logger.w('⚠️ extractFirstWeekMonday failed: $e'),
        );
        _logger.i('📅 Calculated firstWeekMonday: $calculatedFirstWeekMonday');
      }

      calculatedFirstWeekMonday ??= await storage.readFirstWeekMonday();
      calculatedFirstWeekMonday ??= TimetableStorage.guessFirstWeekMonday();

      // 3. 限流并发获取全部周数据
      onProgress('正在同步全学期课表...');
      final results = await _fetchAllWeeks(firstWeekRaw: firstWeekRaw);

      // 4. 解析与合并
      onProgress('正在整理课程数据...');
      final allWeeksData = <List<CourseModel>>[];
      for (final rawJson in results) {
        allWeeksData.add(
          YdjwxtJsonParser.parseWeekJson(
            rawJson,
            onError: (e) => _logger.w('⚠️ parseWeekJson failed: $e'),
          ),
        );
      }
      final mergedCourses = YdjwxtJsonParser.mergeWeeks(allWeeksData);
      _logger.i('✨ Total unique courses merged: ${mergedCourses.length}');

      if (mergedCourses.isEmpty) {
        throw const CampusException('未能获取到有效的课程数据，请确认本学期是否有课。');
      }

      // 5. 保存结果
      onProgress('正在保存到本地...');
      await storage.saveCourses(mergedCourses);
      await storage.saveFirstWeekMonday(calculatedFirstWeekMonday);

      if (backup != null) {
        await backup.cleanup();
      }

      final msg = '同步成功，共 ${mergedCourses.length} 门课程';
      onProgress(msg);
      _logger.i('🎉 YDJWXT sync completed (${mergedCourses.length} courses).');

      return TimetableSyncResult(
        success: true,
        courseCount: mergedCourses.length,
        message: msg,
      );
    } catch (e) {
      _logger.e('❌ YDJWXT sync failed: $e');
      if (backup != null) await backup.restore();
      rethrow;
    }
  }

  /// 限流并发获取 1~20 周数据；预检已取到的第 1 周直接复用。
  Future<List<Map<String, dynamic>>> _fetchAllWeeks({
    Map<String, dynamic>? firstWeekRaw,
  }) async {
    final results = List<Map<String, dynamic>?>.filled(_maxWeeks, null);
    if (firstWeekRaw != null) results[0] = firstWeekRaw;

    final pendingWeeks = [
      for (var week = 1; week <= _maxWeeks; week++)
        if (results[week - 1] == null) week,
    ];
    var nextIndex = 0;

    Future<void> worker() async {
      while (nextIndex < pendingWeeks.length) {
        final index = nextIndex++;
        // 请求间轻微错峰，避免多个 worker 同时打到学校网关
        if (index > 0) {
          await Future.delayed(const Duration(milliseconds: 80));
        }
        final week = pendingWeeks[index];
        results[week - 1] = await _fetchRawWeekJson(week);
      }
    }

    final workerCount = pendingWeeks.length < _maxConcurrentFetches
        ? pendingWeeks.length
        : _maxConcurrentFetches;
    await Future.wait(List.generate(workerCount, (_) => worker()));

    return [for (final json in results) json!];
  }

  /// 获取单周课表原始 JSON。
  ///
  /// 对网络异常、超时和 5xx 做指数退避重试；401 时强制刷新 Token 后重试。
  Future<Map<String, dynamic>> _fetchRawWeekJson(int week) async {
    for (var attempt = 1; attempt <= _maxFetchAttempts; attempt++) {
      try {
        return await CampusClient.api.timetable.fetchRawWeekJson(week);
      } on NetworkFailureException catch (e) {
        final status = _httpStatusOf(e);

        if (status == 401 && attempt < _maxFetchAttempts) {
          _logger.w('🔑 Token expired while fetching week $week, refreshing...');
          await CampusClient.api.sessionManager
              .getYdjwxtToken(forceRefresh: true);
          continue;
        }

        final retryable = status == null || status >= 500;
        if (!retryable || attempt == _maxFetchAttempts) rethrow;
        _logger.w('Fetch week $week failed (attempt $attempt): ${e.message}');
        await Future.delayed(Duration(milliseconds: 200 * attempt));
      }
    }

    throw NetworkFailureException(
      'Failed to fetch week $week after $_maxFetchAttempts attempts',
    );
  }

  /// 从 [NetworkFailureException] 中还原 HTTP 状态码。
  ///
  /// 网关有的分支把状态码放在 `code` 里，有的只拼在 message 中，两种都要认。
  int? _httpStatusOf(NetworkFailureException e) {
    final fromCode = int.tryParse(e.code ?? '');
    if (fromCode != null) return fromCode;
    final match = RegExp(r'HTTP (\d{3})').firstMatch(e.message);
    return match == null ? null : int.parse(match.group(1)!);
  }
}
