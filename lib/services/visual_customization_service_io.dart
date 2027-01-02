import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 内置可热切换的桌面应用图标预设元数据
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

/// 本地文件条目（用于浏览本机文件夹中的 .ttf/.otf/.ttc 字体或 .jpg/.png/.webp 图片）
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

/// 《享乐》全局字体与自定义视觉资源动态加载服务：
/// - 支持从手机任意本地文件夹扫描或通过系统文件选择器导入 `.ttf` / `.otf` / `.ttc` 字体，基于 `FontLoader` 0 重启即时热切换全局字体；
/// - 支持从本地文件夹或系统图库导入界面背景壁纸与组件（操控岛 / 陪伴角色区 / 设置面板）背景图片；
/// - 驱动根 `MaterialApp` 与所有独立 `Theme` 弹窗统一响应全局字体变更。
class VisualCustomizationService {
  VisualCustomizationService._();

  static const MethodChannel _localMediaChannel = MethodChannel(
    'com.xiangyue.music/local_media',
  );

  /// 当前已激活的全局 `fontFamily`（`null` 表示跟随系统默认字体）
  static final ValueNotifier<String?> activeFontFamily = ValueNotifier<String?>(
    null,
  );

  static final Map<String, String> _loadedPathToFamily = <String, String>{};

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

  static bool isFontFileName(String name) {
    final lower = name.trim().toLowerCase();
    return supportedFontExtensions.any(lower.endsWith);
  }

  static bool isImageFileName(String name) {
    final lower = name.trim().toLowerCase();
    return supportedImageExtensions.any(lower.endsWith);
  }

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

  /// 热切换 Android 桌面主图标（基于 Manifest activity-alias）
  static Future<({bool ok, String message})> setAppLauncherIcon(
    String presetId,
  ) async {
    if (!Platform.isAndroid) {
      return (ok: true, message: '已保存图标偏好（桌面热切换仅在 Android 端生效）');
    }
    try {
      final raw = await _localMediaChannel.invokeMethod<String>(
        'setAppLauncherIcon',
        <String, dynamic>{'presetId': presetId},
      );
      if (raw == null || raw.isEmpty) {
        return (ok: false, message: '切换图标未返回结果');
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        message: (map['message'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, message: '切换桌面图标失败：$e');
    }
  }

  /// 使用本地相册图片在 Android 桌面创建自定义快捷方式
  static Future<({bool ok, String message})> pinCustomAppIconShortcut({
    required String imagePath,
    String label = '享乐',
  }) async {
    if (!Platform.isAndroid) {
      return (ok: false, message: '创建桌面快捷方式仅在 Android 手机端支持');
    }
    try {
      final raw = await _localMediaChannel.invokeMethod<String>(
        'pinCustomAppIconShortcut',
        <String, dynamic>{'imagePath': imagePath.trim(), 'label': label.trim()},
      );
      if (raw == null || raw.isEmpty) {
        return (ok: false, message: '创建桌面快捷方式未返回结果');
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        message: (map['message'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, message: '创建桌面快捷方式失败：$e');
    }
  }

  /// 跳转至 Android 系统应用权限设置页（便于手动开启「桌面快捷方式」权限）
  static Future<({bool ok, String message})> openAppPermissionSettings() async {
    if (!Platform.isAndroid) {
      return (ok: false, message: '系统权限设置页仅在 Android 手机端支持');
    }
    try {
      final raw = await _localMediaChannel.invokeMethod<String>(
        'openAppPermissionSettings',
      );
      if (raw == null || raw.isEmpty) {
        return (ok: true, message: '已尝试打开系统权限设置页');
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        message: (map['message'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, message: '无法打开系统权限设置页：$e');
    }
  }

  /// 将主界面任务平滑退回 Android 桌面后台，绝不销毁 Activity / AudioPlayer
  static Future<bool> moveAppTaskToBack() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _localMediaChannel.invokeMethod<bool>('moveTaskToBack');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 调用 Android 系统文件选择器（SAF）选取字体或背景图并复制到应用私有持久化目录（无视 Android 11-16 分区存储限制）
  static Future<({
    bool ok,
    bool cancelled,
    String? fileName,
    String? savedPath,
    String? error,
  })> pickVisualAssetWithSystemPicker({required String kind}) async {
    if (!Platform.isAndroid) {
      return (
        ok: false,
        cancelled: false,
        fileName: null,
        savedPath: null,
        error: '系统选择器仅在 Android 端可用，请直接在下方浏览本地文件夹点选',
      );
    }
    try {
      final raw = await _localMediaChannel.invokeMethod<String>(
        'pickLocalVisualAsset',
        <String, dynamic>{'kind': kind},
      );
      if (raw == null || raw.isEmpty) {
        return (
          ok: false,
          cancelled: true,
          fileName: null,
          savedPath: null,
          error: null,
        );
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        cancelled: map['cancelled'] == true,
        fileName: map['fileName']?.toString(),
        savedPath: map['savedPath']?.toString(),
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (
        ok: false,
        cancelled: false,
        fileName: null,
        savedPath: null,
        error: '$e',
      );
    }
  }

  /// 扫描本地指定文件夹内的全部字体文件（`.ttf` / `.otf` / `.ttc`）或图片文件
  static Future<List<LocalVisualFileEntry>> listFilesInDirectory(
    String dirPath, {
    required bool fontsOnly,
  }) async {
    final trimmed = dirPath.trim();
    if (trimmed.isEmpty) return const <LocalVisualFileEntry>[];
    final dir = Directory(trimmed);
    if (!await dir.exists()) return const <LocalVisualFileEntry>[];
    final found = <({LocalVisualFileEntry entry, DateTime modified})>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final normPath = entity.path.replaceAll('\\', '/');
        final name = normPath.split('/').last;
        if (name.startsWith('.')) continue;
        final match = fontsOnly ? isFontFileName(name) : isImageFileName(name);
        if (!match) continue;
        try {
          final st = await entity.stat();
          if (st.size < 64) continue;
          found.add((
            entry: LocalVisualFileEntry(
              name: name,
              path: normPath,
              sizeBytes: st.size,
            ),
            modified: st.modified,
          ));
        } catch (_) {}
      }
    } catch (_) {}
    found.sort((a, b) => b.modified.compareTo(a.modified));
    return found.map((e) => e.entry).toList(growable: false);
  }

  /// 动态加载本地字体文件并注册为全局 `fontFamily`（空路径则立刻恢复系统默认字体）
  static Future<({bool ok, String? family, String message})>
  applyGlobalFontFromFile(String? rawPath) async {
    final path = (rawPath ?? '').trim();
    if (path.isEmpty) {
      activeFontFamily.value = null;
      return (ok: true, family: null, message: '已恢复系统默认字体');
    }

    final cachedFamily = _loadedPathToFamily[path];
    if (cachedFamily != null) {
      activeFontFamily.value = cachedFamily;
      return (ok: true, family: cachedFamily, message: '已切换全局字体');
    }

    try {
      final file = File(path);
      if (!await file.exists()) {
        activeFontFamily.value = null;
        return (ok: false, family: null, message: '字体文件不存在：$path');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length < 128) {
        return (ok: false, family: null, message: '字体文件过小或已损坏');
      }
      // 校验常见 TrueType / OpenType / TTC 魔数 (0x00010000, 'OTTO', 'true', 'ttcf')
      final b0 = bytes[0], b1 = bytes[1], b2 = bytes[2], b3 = bytes[3];
      final isTtf = b0 == 0x00 && b1 == 0x01 && b2 == 0x00 && b3 == 0x00;
      final tag = String.fromCharCodes(<int>[b0, b1, b2, b3]);
      final isValidFont =
          isTtf || tag == 'OTTO' || tag == 'true' || tag == 'ttcf';
      if (!isValidFont) {
        return (
          ok: false,
          family: null,
          message: '不是有效的 TTF / OTF / TTC 字体文件',
        );
      }

      final st = await file.stat();
      final familyName =
          'XiangYueCustomFont_${path.hashCode.toUnsigned(32)}_${st.size}';
      final loader = FontLoader(familyName);
      loader.addFont(
        Future<ByteData>.value(
          ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes),
        ),
      );
      await loader.load();
      _loadedPathToFamily[path] = familyName;
      activeFontFamily.value = familyName;
      return (ok: true, family: familyName, message: '已全局启用自定义字体');
    } catch (e) {
      return (ok: false, family: null, message: '加载字体失败：$e');
    }
  }
}
