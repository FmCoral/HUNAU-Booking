import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 一台用过的洗衣机。
class LaundryMachine {
  const LaundryMachine({
    required this.goodsId,
    required this.nqt,
    required this.name,
    required this.orgName,
    required this.categoryCode,
    required this.categoryName,
    required this.lastUsedAt,
  });

  /// 设备编号，官方选时长页只认这个。
  final String goodsId;

  /// 机身二维码里的设备令牌，重新扫码校验时用。
  final String nqt;

  /// 设备名，例如「金岸1栋623」。
  final String name;

  /// 所属机构，例如「湖南农业大学院」。
  final String orgName;

  final String categoryCode;
  final String categoryName;

  /// 最近一次使用时间（毫秒时间戳）。
  final int lastUsedAt;

  LaundryMachine copyWith({
    String? name,
    String? orgName,
    String? categoryCode,
    String? categoryName,
    int? lastUsedAt,
  }) {
    return LaundryMachine(
      goodsId: goodsId,
      nqt: nqt,
      name: name ?? this.name,
      orgName: orgName ?? this.orgName,
      categoryCode: categoryCode ?? this.categoryCode,
      categoryName: categoryName ?? this.categoryName,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'goodsId': goodsId,
    'nqt': nqt,
    'name': name,
    'orgName': orgName,
    'categoryCode': categoryCode,
    'categoryName': categoryName,
    'lastUsedAt': lastUsedAt,
  };

  factory LaundryMachine.fromJson(Map<String, dynamic> json) {
    return LaundryMachine(
      goodsId: (json['goodsId'] ?? '').toString(),
      nqt: (json['nqt'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      orgName: (json['orgName'] ?? '').toString(),
      categoryCode: (json['categoryCode'] ?? '').toString(),
      categoryName: (json['categoryName'] ?? '').toString(),
      lastUsedAt: int.tryParse('${json['lastUsedAt']}') ?? 0,
    );
  }
}

/// 历史洗衣机的本地存档，按最近使用排序，最多保留 [maxCount] 台。
class LaundryHistory {
  LaundryHistory._();

  static const String _key = 'laundry.machines.v1';
  static const int maxCount = 10;

  static Future<List<LaundryMachine>> list() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const [];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final machines = <LaundryMachine>[];
      for (final item in decoded) {
        if (item is Map) {
          final machine = LaundryMachine.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (machine.goodsId.isNotEmpty) machines.add(machine);
        }
      }
      machines.sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));
      return machines;
    } catch (_) {
      return const [];
    }
  }

  /// 记录一次使用：同一台设备只保留一条，并刷新使用时间。
  static Future<void> remember(LaundryMachine machine) async {
    final machines = await list();
    final others = machines.where((m) => m.goodsId != machine.goodsId);
    final merged = [machine, ...others].take(maxCount).toList();
    await _save(merged);
  }

  static Future<void> remove(String goodsId) async {
    final machines = await list();
    await _save(machines.where((m) => m.goodsId != goodsId).toList());
  }

  /// 清空全部历史，退出账号时调用。
  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  static Future<void> _save(List<LaundryMachine> machines) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(machines.map((m) => m.toJson()).toList()),
    );
  }
}
