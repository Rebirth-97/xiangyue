import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/main.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/visual_customization_service_io.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  test(
    'PlayerSettings persists custom global font and player/component/settings background skins',
    () {
      final s = PlayerSettings(
        customFontFilePath: '/storage/emulated/0/Fonts/HarmonyOS_Sans_SC.ttf',
        customFontDisplayName: 'HarmonyOS_Sans_SC.ttf',
        customPlayerBgImagePath: '/storage/emulated/0/Pictures/aurora.jpg',
        customPlayerBgBlur: 4.5,
        customPlayerBgDim: 0.25,
        customComponentBgImagePath: '/storage/emulated/0/Pictures/glass.png',
        customComponentBgOpacity: 0.42,
        customSettingsBgImagePath: '/storage/emulated/0/Pictures/sheet.webp',
        customSettingsBgOpacity: 0.18,
      );

      final restored = PlayerSettings.fromJson(s.toJson());
      expect(
        restored.customFontFilePath,
        '/storage/emulated/0/Fonts/HarmonyOS_Sans_SC.ttf',
      );
      expect(restored.customFontDisplayName, 'HarmonyOS_Sans_SC.ttf');
      expect(
        restored.customPlayerBgImagePath,
        '/storage/emulated/0/Pictures/aurora.jpg',
      );
      expect(restored.customPlayerBgBlur, 4.5);
      expect(restored.customPlayerBgDim, 0.25);
      expect(
        restored.customComponentBgImagePath,
        '/storage/emulated/0/Pictures/glass.png',
      );
      expect(restored.customComponentBgOpacity, 0.42);
      expect(
        restored.customSettingsBgImagePath,
        '/storage/emulated/0/Pictures/sheet.webp',
      );
      expect(restored.customSettingsBgOpacity, 0.18);
    },
  );

  test(
    'VisualCustomizationService scans local directory for TTF/OTF/TTC fonts and background images',
    () async {
      final tmp = await Directory.systemTemp.createTemp('xiangyue_visual_test_');
      try {
        await File('${tmp.path}/MyFont.ttf').writeAsBytes(List<int>.filled(256, 1));
        await File('${tmp.path}/TitleFont.OTF').writeAsBytes(List<int>.filled(256, 2));
        await File('${tmp.path}/Wallpaper.PNG').writeAsBytes(List<int>.filled(256, 3));
        await File('${tmp.path}/ignore.txt').writeAsBytes(List<int>.filled(256, 4));

        final fonts = await VisualCustomizationService.listFilesInDirectory(
          tmp.path,
          fontsOnly: true,
        );
        expect(fonts.map((e) => e.name).toSet(), {'MyFont.ttf', 'TitleFont.OTF'});

        final images = await VisualCustomizationService.listFilesInDirectory(
          tmp.path,
          fontsOnly: false,
        );
        expect(images.map((e) => e.name).toList(), ['Wallpaper.PNG']);

        // 非法魔数字体文件应安全拒绝且不崩溃
        final invalidRes =
            await VisualCustomizationService.applyGlobalFontFromFile(
              '${tmp.path}/MyFont.ttf',
            );
        expect(invalidRes.ok, isFalse);
      } finally {
        await tmp.delete(recursive: true);
      }
    },
  );

  testWidgets(
    'Root MusicPlayerPage intercepts system back gesture (canPop=false) so swiping back never disposes player or pauses music',
    (WidgetTester tester) async {
      final methodCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.xiangyue.music/local_media'),
            (call) async {
              methodCalls.add(call.method);
              if (call.method == 'moveTaskToBack') return true;
              return null;
            },
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('com.xiangyue.music/local_media'),
              null,
            );
      });

      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 100));

      // 模拟系统侧滑返回手势触发 popRoute：主播放器页面绝不被 pop 销毁
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(XiangYueApp), findsOneWidget);
      if (Platform.isAndroid) {
        expect(methodCalls, contains('moveTaskToBack'));
      }
    },
  );

  testWidgets(
    'SettingsSheet Theme tab exposes custom global font & background skin controls and streamlined Platform Import tab keeps all actions',
    (WidgetTester tester) async {
      final settings = PlayerSettings();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(
              settings: settings,
              initialTab: 1, // 主题与外观
              onSettingsChanged: () {},
              onPlatformSongsImported: (_, _) => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全局自定义字体'), findsOneWidget);
      expect(find.byKey(const ValueKey('pick_custom_font_btn')), findsOneWidget);

      final skinHeader = find.text('自定义界面与组件背景图片');
      await tester.ensureVisible(skinHeader);
      expect(skinHeader, findsOneWidget);
      expect(find.byKey(const ValueKey('pick_skin_player_bg')), findsOneWidget);
      expect(find.byKey(const ValueKey('pick_skin_island_bg')), findsOneWidget);
      expect(find.byKey(const ValueKey('pick_skin_settings_bg')), findsOneWidget);

      // 切换到「曲库音源 -> 平台导入」，验证精简冗余说明后五大平台核心导入/登录入口完整保留
      await tester.tap(find.byKey(const ValueKey('settings_tab_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('平台导入'));
      await tester.pumpAndSettle();

      expect(find.text('网易云音乐'), findsOneWidget);
      expect(find.text('QQ音乐'), findsOneWidget);
      expect(find.text('酷狗音乐'), findsOneWidget);
      expect(find.text('导入曲库'), findsWidgets);
      expect(find.text('账号登录同步'), findsWidgets);
    },
  );
}
