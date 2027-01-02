import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/discovery_ui_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/immersion_side_drawer.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  group('侧滑律动空间不再弹窗提示优化 & 主题页自定义本 App 图标', () {
    test('PlayerSettings 持久化 sideDrawerPlayPromptEnabled 与自定义图标字段', () {
      final s = PlayerSettings(
        sideDrawerPlayPromptEnabled: false,
        appIconPresetId: 'emerald',
        customAppIconImagePath: '/storage/emulated/0/Pictures/my_icon.png',
        customAppIconLabel: '我的享乐',
      );
      final restored = PlayerSettings.fromJson(s.toJson());
      expect(restored.sideDrawerPlayPromptEnabled, isFalse);
      expect(restored.appIconPresetId, 'emerald');
      expect(
        restored.customAppIconImagePath,
        '/storage/emulated/0/Pictures/my_icon.png',
      );
      expect(restored.customAppIconLabel, '我的享乐');
    });

    testWidgets('首次展开律动空间（非律动空间歌曲）弹窗含「不再弹窗提示」，勾选并点暂不后持久化关闭且不抢播', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = PlayerSettings();
      int playQueueCalls = 0;
      int prefChangedCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: ImmersionSideDrawer(
              isFromRight: false,
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              isPlayingFromSideDrawer: false,
              hasExternalActivePlayback: true,
              initialMode: VibePlayMode.familiar,
              initialTracks: DiscoveryUiRepository.vibeFlowTracks
                  .take(4)
                  .toList(),
              isPlaying: true,
              onClose: () {},
              onPlayQueue: (_, _, _, _) => playQueueCalls++,
              onPreferenceChanged: () => prefChangedCalls++,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('播放律动空间歌曲？'), findsOneWidget);
      final checkbox = find.byKey(
        const ValueKey('side_drawer_dont_prompt_again_checkbox'),
      );
      expect(checkbox, findsOneWidget);

      await tester.tap(checkbox);
      await tester.pump();
      // 勾选「不再弹窗提示」后无需等待关闭弹窗，应立即生效并触发立即落盘回调
      expect(settings.sideDrawerPlayPromptEnabled, isFalse);
      expect(prefChangedCalls, greaterThanOrEqualTo(1));

      await tester.tap(find.text('暂不'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(settings.sideDrawerPlayPromptEnabled, isFalse);
      expect(prefChangedCalls, greaterThanOrEqualTo(1));
      expect(playQueueCalls, 0);
    });

    testWidgets('开启不再弹窗提示后：律动空间歌曲暂停时自动续播、正在播放不做动作；非律动空间歌曲不弹窗且手动点播时同步歌单', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = PlayerSettings(sideDrawerPlayPromptEnabled: false);
      final initialTracks = DiscoveryUiRepository.vibeFlowTracks
          .take(4)
          .toList();

      // 场景 A：律动空间歌曲暂停中 -> 自动恢复播放，不弹窗
      int resumeCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: ImmersionSideDrawer(
              key: const ValueKey('drawer_paused_vibe'),
              isFromRight: false,
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              isPlayingFromSideDrawer: true,
              hasExternalActivePlayback: false,
              initialMode: VibePlayMode.familiar,
              initialTracks: initialTracks,
              isPlaying: false,
              onResumeCurrentSong: () => resumeCalls++,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('播放律动空间歌曲？'), findsNothing);
      expect(resumeCalls, 1);

      // 场景 B：律动空间歌曲正在播放 -> 不做动作，不弹窗
      int resumeCallsWhilePlaying = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: ImmersionSideDrawer(
              key: const ValueKey('drawer_playing_vibe'),
              isFromRight: false,
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              isPlayingFromSideDrawer: true,
              hasExternalActivePlayback: false,
              initialMode: VibePlayMode.familiar,
              initialTracks: initialTracks,
              isPlaying: true,
              onResumeCurrentSong: () => resumeCallsWhilePlaying++,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('播放律动空间歌曲？'), findsNothing);
      expect(resumeCallsWhilePlaying, 0);

      // 场景 C：非律动空间歌曲 -> 不弹窗、不自动抢播，用户手动点击播放后同步整个律动空间歌单到播放列表
      List<SongInfo>? syncedQueue;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: ImmersionSideDrawer(
              key: const ValueKey('drawer_external_song'),
              isFromRight: false,
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              isPlayingFromSideDrawer: false,
              hasExternalActivePlayback: true,
              initialMode: VibePlayMode.familiar,
              initialTracks: initialTracks,
              isPlaying: true,
              onClose: () {},
              onPlayQueue: (songs, _, _, _) => syncedQueue = songs,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('播放律动空间歌曲？'), findsNothing);
      expect(syncedQueue, isNull);

      final playBtn = find.byIcon(Icons.play_arrow_rounded).first;
      await tester.ensureVisible(playBtn);
      await tester.tap(playBtn);
      await tester.pump();
      expect(syncedQueue, isNotNull);
      expect(syncedQueue!.length, initialTracks.length);
    });

    testWidgets('设置主题页展示自定义应用图标卡片与律动空间弹窗开关，支持切换预设与重新开启开关', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = PlayerSettings(sideDrawerPlayPromptEnabled: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: SettingsSheet(
              settings: settings,
              initialTab: 1,
              onSettingsChanged: () {},
              onPlatformSongsImported: (_, _) => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 定位自定义应用图标卡片并切换内置图标
      final iconCard = find.byKey(
        const ValueKey('settings_custom_app_icon_card'),
      );
      await tester.ensureVisible(iconCard);
      expect(iconCard, findsOneWidget);

      final emeraldPreset = find.byKey(
        const ValueKey('app_icon_preset_emerald'),
      );
      await tester.ensureVisible(emeraldPreset);
      await tester.tap(emeraldPreset);
      await tester.pumpAndSettle();
      expect(settings.appIconPresetId, 'emerald');

      // 校验相册创建桌面快捷方式文案、缩略图容器、自定义名称输入框与权限设置按钮
      expect(find.text('相册图片创建桌面快捷方式'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app_icon_custom_thumbnail')),
        findsOneWidget,
      );
      final labelInput = find.byKey(
        const ValueKey('app_icon_custom_label_input'),
      );
      await tester.ensureVisible(labelInput);
      expect(labelInput, findsOneWidget);
      await tester.enterText(labelInput, '听歌小屋');
      await tester.pump();
      expect(settings.customAppIconLabel, '听歌小屋');

      final permBtn = find.byKey(const ValueKey('app_icon_open_permission_btn'));
      await tester.ensureVisible(permBtn);
      expect(permBtn, findsOneWidget);

      // 定位并重新开启「展开律动空间时弹窗询问切换播放」开关
      final promptSwitchTitle = find.text('展开律动空间时弹窗询问切换播放');
      await tester.ensureVisible(promptSwitchTitle);
      expect(promptSwitchTitle, findsOneWidget);
      final promptSwitch = find.descendant(
        of: find.ancestor(
          of: promptSwitchTitle,
          matching: find.byType(SwitchListTile),
        ),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(promptSwitch);
      await tester.tap(promptSwitch);
      await tester.pumpAndSettle();
      expect(settings.sideDrawerPlayPromptEnabled, isTrue);
    });
  });
}
