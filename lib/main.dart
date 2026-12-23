import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'pages/music_player_page.dart';
import 'services/app_log_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogService.installGlobalHooks();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const XiangYueApp());
}

class XiangYueApp extends StatelessWidget {
  const XiangYueApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '享乐',
      debugShowCheckedModeBanner: false,
      // 仅订阅 textScaler，避免输入法弹出时 viewInsets 每帧变化导致整个 App 根节点逐帧重建（输入法上顶动画卡顿根因）
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 0.85,
        maxScaleFactor: 1.12,
        child: child ?? const SizedBox.shrink(),
      ),
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFFEAF2F8),
        useMaterial3: true,
      ),
      home: const MusicPlayerPage(),
    );
  }
}
