import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/glass/glass_shader.dart';
import 'core/services/analytics_service.dart';
import 'features/timetable/services/class_reminder_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 玻璃折射 shader 先加载好，避免首帧退回模糊再切过去。
  await GlassShader.load();

  // 禁止横屏，仅允许竖屏
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // 让内容铺到系统栏下方。部分机型（红旗手势导航）手里，App 没占用的
  // 导航栏区域会被系统画成一条黑边；开了 edgeToEdge 再关掉对比度强制，
  // 导航栏就变透明、和页面连成一片。
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const BookApp());

  // 匿名活跃度打点：用户未关闭开关时，向 analysis.hunau.fmcoral.com 叮一下。
  unawaited(AnalyticsService.ping());

  // 把未来两周的上课提醒重新排给系统闹钟（开关关闭时只做清理）。
  unawaited(ClassReminderService.syncClassReminders());
}
