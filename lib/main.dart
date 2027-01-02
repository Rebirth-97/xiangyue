import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'pages/music_player_page.dart';
import 'services/app_log_service.dart';
import 'services/visual_customization_service_web.dart'
    if (dart.library.io) 'services/visual_customization_service_io.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogService.installGlobalHooks();
  // 全局强制锁定竖屏（即便用户开启了系统自动旋转也始终保持竖屏）
  await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
    DeviceOrientation.portraitUp,
  ]);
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
  const XiangYueApp({super.key, this.enableAutoOnboarding});

  final bool? enableAutoOnboarding;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: VisualCustomizationService.activeFontFamily,
      builder: (context, customFontFamily, _) {
        return MaterialApp(
          title: '享乐',
          debugShowCheckedModeBanner: false,
          // 仅订阅 textScaler，避免输入法弹出时 viewInsets 每帧变化导致整个 App 根节点逐帧重建
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 0.85,
            maxScaleFactor: 1.12,
            child: child ?? const SizedBox.shrink(),
          ),
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: const Color(0xFFEAF2F8),
            fontFamily: customFontFamily,
            useMaterial3: true,
          ),
          home: MusicPlayerPage(enableAutoOnboarding: enableAutoOnboarding),
        );
      },
    );
  }
}
