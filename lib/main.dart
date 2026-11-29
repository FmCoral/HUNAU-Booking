import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/glass/glass_shader.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 玻璃折射 shader 先加载好，避免首帧退回模糊再切过去。
  await GlassShader.load();

  // 禁止横屏，仅允许竖屏
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const BookApp());
}
