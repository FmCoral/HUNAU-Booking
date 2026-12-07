import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/app_logger.dart';

/// 一条热水使用记录。
class WaterRecord {
  const WaterRecord({
    required this.poscode,
    required this.beginTime,
    required this.duration,
    required this.amount,
  });

  final String poscode;
  final String beginTime;
  final String duration;
  final String amount;

  factory WaterRecord.fromJson(Map<String, dynamic> json) {
    return WaterRecord(
      poscode: (json['poscode'] ?? '').toString(),
      beginTime: (json['begintimestr'] ?? '').toString(),
      duration: (json['sumtimestr'] ?? '').toString(),
      amount: (json['txamtstr'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'poscode': poscode,
    'begintimestr': beginTime,
    'sumtimestr': duration,
    'txamtstr': amount,
  };
}

/// 开阀结果：设备号与终端名称。
class WaterValveResult {
  const WaterValveResult({required this.poscode, required this.posname});

  final String poscode;
  final String posname;
}

/// 开阀失败类型。
enum WaterValveError {
  /// 设备正在被他人使用。
  busy,

  /// 设备掉线 / 学校侧采集服务异常。
  offline,

  /// 其他未知原因。
  unknown,
}

/// 开阀失败，携带分类后的原因，便于页面给出对应提示。
class WaterValveException implements Exception {
  WaterValveException({
    required this.type,
    required this.message,
    this.rawMessage = '',
    this.cmdrecno = '',
  });

  final WaterValveError type;

  /// 可直接展示给用户的中文说明。
  final String message;

  /// 后台原始提示，便于排查。
  final String rawMessage;

  final String cmdrecno;

  @override
  String toString() => message;
}

/// 宿舍热水服务。
///
/// 与智慧湘农「用水服务」H5 使用同一后台：共用校园卡的 fin-serv 会话，
/// 表单 POST 明文 `openid`，接口返回未加密 JSON。
class WaterService {
  WaterService._();

  static final WaterService instance = WaterService._();

  final _logger = AppLogger.instance;

  static const String _finServBase = 'https://fin-serv.hunau.edu.cn';
  static const String _openValvePath = '/boiling/termcodeOpenValve';
  static const String _endUsePath = '/boiling/endUse';
  static const String _recordsPath = '/bathroom/getUseWaterRecord';

  static const String _recordsStorageKey = 'cached_water_records';
  static const String _devicesStorageKey = 'water_history_devices';

  /// 记录只保留最近 30 天，避免长期累积占用内存与存储。
  static const int _retainDays = 30;

  List<WaterRecord> _recentOnly(List<WaterRecord> records) {
    final cutoff = DateTime.now().subtract(const Duration(days: _retainDays));
    return records.where((record) {
      final time = DateTime.tryParse(record.beginTime.replaceFirst(' ', 'T'));
      // 时间解析失败时保留，避免后台改格式导致记录整屏消失。
      if (time == null) return true;
      return !time.isBefore(cutoff);
    }).toList();
  }

  /// 上次成功拉取的用水记录，用于首帧直接展示。
  Future<List<WaterRecord>> loadCachedRecords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recordsStorageKey);
      if (raw == null || raw.isEmpty) return const [];
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return _recentOnly(
        data
            .whereType<Map>()
            .map(
              (item) => WaterRecord.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList(),
      );
    } catch (_) {
      return const [];
    }
  }

  /// 开阀成功过的设备号，最新在前。
  Future<List<String>> loadHistoryDevices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_devicesStorageKey);
      if (raw == null || raw.isEmpty) return const [];
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return data.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 记录一次成功的开阀设备号，返回更新后的列表。
  Future<List<String>> addHistoryDevice(String poscode) async {
    final list = await loadHistoryDevices();
    final next = [poscode, ...list.where((item) => item != poscode)];
    if (next.length > 8) next.removeRange(8, next.length);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_devicesStorageKey, jsonEncode(next));
    } catch (_) {
      // 缓存失败不影响开阀
    }
    return next;
  }

  Future<void> clearHistoryDevices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_devicesStorageKey);
    } catch (_) {
      // 忽略清理失败
    }
  }

  /// 输入 6 位设备号开阀。
  Future<WaterValveResult> start(String poscode) async {
    final data = await _postForm(_openValvePath, {
      'poscode': poscode,
    });
    final result = _resultData(data);
    final code = (result['returncode'] ?? '').toString();
    if (code != 'SUCCESS') {
      final message = (result['returnmsg'] ?? result['message'] ?? '')
          .toString();
      final cmdrecno = (result['cmdrecno'] ?? '').toString();
      _logger.w(
        'water open valve failed: cmdrecno=$cmdrecno message=$message '
        'result=$result',
      );
      final type = _classifyOpenFailure(cmdrecno, message);
      throw WaterValveException(
        type: type,
        message: _failureText(type, message),
        rawMessage: message,
        cmdrecno: cmdrecno,
      );
    }
    return WaterValveResult(
      poscode: (result['poscode'] ?? poscode).toString(),
      posname: (result['posname'] ?? '').toString(),
    );
  }

  /// 后台失败码：-1 = 采集服务未启动；9 = 设备正在被使用（此时 returnmsg 为空）。
  /// 其余按 returnmsg 文案兜底区分。
  WaterValveError _classifyOpenFailure(String cmdrecno, String message) {
    if (cmdrecno == '-1') return WaterValveError.offline;
    if (cmdrecno == '9') return WaterValveError.busy;

    if (message.contains('使用') ||
        message.contains('占用') ||
        message.contains('有人')) {
      return WaterValveError.busy;
    }

    const offlineHints = [
      '离线',
      '掉线',
      '不在线',
      '未启动',
      '采集',
      '故障',
      '超时',
      '连接',
      '无响应',
      '通讯',
    ];
    if (offlineHints.any(message.contains)) return WaterValveError.offline;

    return WaterValveError.unknown;
  }

  String _failureText(WaterValveError type, String message) {
    switch (type) {
      case WaterValveError.busy:
        return '该设备正在被使用，请稍后再试或换一台设备';
      case WaterValveError.offline:
        return '设备掉线或学校采集服务异常，与你的操作无关，请稍后重试';
      case WaterValveError.unknown:
        return message.isNotEmpty ? message : '开阀失败，请检查设备号后重试';
    }
  }

  /// 结束使用，后台按实际用量结算。
  Future<void> stop(String poscode) async {
    final data = await _postForm(_endUsePath, {
      'poscode': poscode,
    });
    final result = _resultData(data);
    final code = (result['returncode'] ?? '').toString();
    if (code != 'SUCCESS') {
      final message = (result['returnmsg'] ?? result['message'] ?? '')
          .toString();
      throw Exception(message.isNotEmpty ? message : '结束使用失败，请稍后重试');
    }
  }

  /// 用水记录，按后台返回顺序（最新在前），只保留最近 30 天；成功后覆盖本地缓存。
  Future<List<WaterRecord>> records() async {
    final data = await _postForm(
      _recordsPath,
      const {},
    );
    final result = _resultData(data);
    final list = result['data'];
    if (list is! List) return const [];

    final records = _recentOnly(
      list
          .whereType<Map>()
          .map((item) => WaterRecord.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    );
    await _cacheRecords(records);
    return records;
  }

  Future<void> _cacheRecords(List<WaterRecord> records) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _recordsStorageKey,
        jsonEncode(records.map((record) => record.toJson()).toList()),
      );
    } catch (_) {
      // 缓存失败不影响展示
    }
  }

  Future<dynamic> _postForm(
    String path,
    Map<String, String> payload, {
    bool isRetry = false,
  }) async {
    final delegate = CampusClient.api.electricitySessionDelegate;
    final openid = await delegate.ensureAuthenticated(force: isRetry);
    if (openid == null || openid.isEmpty) {
      throw Exception('校园卡授权失败，请重新登录后再试');
    }

    final uri = Uri.parse('$_finServBase$path');
    final response = await CampusClient.api.sessionDio.dio.postUri<Object?>(
      uri,
      data: {'openid': openid, ...payload},
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          'User-Agent': AppConstants.campusCardUA,
          'Accept': 'application/json, text/javascript, */*; q=0.01',
          'Accept-Language': 'zh-CN,zh;q=0.9',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': '$_finServBase/waterpage/waterHomePage?openid=$openid',
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    dynamic data = response.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {}
    }

    if (!isRetry && _looksExpired(data)) {
      await CampusClient.api.campusCard.clearSession();
      return _postForm(path, payload, isRetry: true);
    }
    return data;
  }

  bool _looksExpired(dynamic data) {
    final text = data?.toString() ?? '';
    return text.contains('openid无效') ||
        text.contains('页面丢失') ||
        text.contains('未登录') ||
        text.contains('会话过期') ||
        text.contains('资源受限');
  }

  /// 取 `resultData`；后台失败时抛出可直接展示的中文原因。
  Map<String, dynamic> _resultData(dynamic data) {
    if (data is! Map) {
      _logger.w('water: unexpected response $data');
      throw Exception('服务器返回格式异常，请稍后重试');
    }

    if (data['success'] == false || data['success'] == 'false') {
      final message = (data['message'] ?? data['msg'] ?? '').toString();
      throw Exception(message.isNotEmpty ? message : '请求失败，请稍后重试');
    }

    final result = data['resultData'];
    if (result is Map) return Map<String, dynamic>.from(result);
    if (result is String && result.isNotEmpty) {
      try {
        final parsed = jsonDecode(result);
        if (parsed is Map) return Map<String, dynamic>.from(parsed);
      } catch (_) {
        // 非 JSON 时走下面的兜底
      }
    }
    return Map<String, dynamic>.from(data);
  }
}
