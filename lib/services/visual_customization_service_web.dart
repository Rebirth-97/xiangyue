import 'package:material_ui/material_ui.dart';

class AppLauncherIconPreset {
  const AppLauncherIconPreset({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.bgColor,
    required this.accentColor,
    required this.previewAssetPath,
  });

  final String id;
  final String label;
  final String subtitle;
  final Color bgColor;
  final Color accentColor;
  final String previewAssetPath;
}

class LocalVisualFileEntry {
  const LocalVisualFileEntry({
    required this.name,
    required this.path,
    required this.sizeBytes,
  });

  final String name;
  final String path;
  final int sizeBytes;
}

class VisualCustomizationService {
  VisualCustomizationService._();

  static final ValueNotifier<String?> activeFontFamily = ValueNotifier<String?>(
    null,
  );

  static const List<String> supportedFontExtensions = <String>[
    '.ttf',
    '.otf',
    '.ttc',
  ];

  static const List<String> supportedImageExtensions = <String>[
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.bmp',
  ];

  static bool isFontFileName(String name) =>
      name.toLowerCase().endsWith('.ttf') ||
      name.toLowerCase().endsWith('.otf') ||
      name.toLowerCase().endsWith('.ttc');

  static bool isImageFileName(String name) =>
      name.toLowerCase().endsWith('.jpg') ||
      name.toLowerCase().endsWith('.jpeg') ||
      name.toLowerCase().endsWith('.png') ||
      name.toLowerCase().endsWith('.webp');

  static const List<AppLauncherIconPreset> appIconPresets =
      <AppLauncherIconPreset>[
        AppLauncherIconPreset(
          id: 'default',
          label: '星夜原版',
          subtitle: '深邃蓝黑经典徽标',
          bgColor: Color(0xFF0D0D1B),
          accentColor: Color(0xFF3BF58A),
          previewAssetPath: 'assets/images/app_icon_default.png',
        ),
        AppLauncherIconPreset(
          id: 'emerald',
          label: '翠绿音波',
          subtitle: '极简五段流体声波',
          bgColor: Color(0xFF0A4D3C),
          accentColor: Color(0xFF34D399),
          previewAssetPath: 'assets/images/app_icon_emerald.png',
        ),
        AppLauncherIconPreset(
          id: 'obsidian',
          label: '黑胶暗夜',
          subtitle: '哑光黑胶唱片唱臂',
          bgColor: Color(0xFF0B0E14),
          accentColor: Color(0xFF60A5FA),
          previewAssetPath: 'assets/images/app_icon_obsidian.png',
        ),
        AppLauncherIconPreset(
          id: 'sunset',
          label: '落日暖阳',
          subtitle: '暖橙日落播放光轮',
          bgColor: Color(0xFF7C2D12),
          accentColor: Color(0xFFFB923C),
          previewAssetPath: 'assets/images/app_icon_sunset.png',
        ),
        AppLauncherIconPreset(
          id: 'pure_white',
          label: '极简音符',
          subtitle: '清透瓷白双音符',
          bgColor: Color(0xFFF4F7FA),
          accentColor: Color(0xFF16A34A),
          previewAssetPath: 'assets/images/app_icon_pure_white.png',
        ),
      ];

  static Future<({bool ok, String message})> setAppLauncherIcon(
    String presetId,
  ) async => (ok: true, message: 'Web 端已保存图标偏好');

  static Future<({bool ok, String message})> pinCustomAppIconShortcut({
    required String imagePath,
    String label = '享乐',
  }) async => (ok: false, message: '创建桌面快捷方式仅支持 Android 手机端');

  static Future<({bool ok, String message})>
  openAppPermissionSettings() async =>
      (ok: false, message: '系统权限设置页仅支持 Android 手机端');

  static Future<bool> moveAppTaskToBack() async => false;

  static Future<({
    bool ok,
    bool cancelled,
    String? fileName,
    String? savedPath,
    String? error,
  })> pickVisualAssetWithSystemPicker({required String kind}) async => (
    ok: false,
    cancelled: true,
    fileName: null,
    savedPath: null,
    error: null,
  );

  static Future<List<LocalVisualFileEntry>> listFilesInDirectory(
    String dirPath, {
    required bool fontsOnly,
  }) async => const <LocalVisualFileEntry>[];

  static Future<({bool ok, String? family, String message})>
  applyGlobalFontFromFile(String? rawPath) async {
    activeFontFamily.value = null;
    return (ok: true, family: null, message: 'Web 默认字体');
  }
}
