import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/pages/music_player_page.dart';
import 'package:xiangyue_music/services/app_log_service.dart';
import 'package:xiangyue_music/services/app_storage_service.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/immersion_side_drawer.dart';

void main() {
  group('Persistence race guard, slider sync & OPPO logcat denoising', () {
    testWidgets(
      'ImmersionSideDrawer syncs exploreBalance in didUpdateWidget and commits once on drag end',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1242, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final initialSettings = PlayerSettings();
        initialSettings.discoveryPreference.exploreBalance = 0.42;

        int persistCalls = 0;

        Widget buildDrawer(PlayerSettings s) {
          return MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: Scaffold(
              body: ImmersionSideDrawer(
                isFromRight: false,
                palette: MoodPalette.forMood(SongMood.healing),
                settings: s,
                recentlyPlayed: const [],
                favorites: const [],
                currentSong: null,
                isPlaying: false,
                currentPosition: Duration.zero,
                totalDuration: Duration.zero,
                onClose: () {},
                onTogglePlayPause: () {},
                onSeekFraction: (_) {},
                onPreferenceChanged: () => persistCalls++,
              ),
            ),
          );
        }

        await tester.pumpWidget(buildDrawer(initialSettings));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 切到「分类 · 模式探索」标签查看滑条
        await tester.tap(find.byKey(const ValueKey('side_drawer_tab_1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final sliderFinder = find.byKey(const ValueKey('explore_balance_slider'));
        await tester.ensureVisible(sliderFinder);
        Slider slider = tester.widget(sliderFinder);
        expect(slider.value, closeTo(0.42, 0.001));

        // 模拟冷启动异步恢复或外部页面更新 settings 后重建：didUpdateWidget 必须同步 _exploreBalance
        final restoredSettings = PlayerSettings();
        restoredSettings.discoveryPreference.exploreBalance = 0.81;
        await tester.pumpWidget(buildDrawer(restoredSettings));
        await tester.pump();

        slider = tester.widget(sliderFinder);
        expect(slider.value, closeTo(0.81, 0.001));

        // 拖动滑条：仅在松手 onChangeEnd 触发一次持久化回调（避免 120Hz 逐帧落盘拥堵）
        persistCalls = 0;
        await tester.drag(sliderFinder, const Offset(-140, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(persistCalls, 1);
        expect(restoredSettings.discoveryPreference.exploreBalance, lessThan(0.75));
      },
    );

    testWidgets(
      'MusicPlayerPage preserves persisted exploreBalance across cold start and flushes on pause',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1242, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 先写入一份历史持久化配置（熟悉偏好 22% / 探索新声 78%）
        final seed = PlayerSettings();
        seed.discoveryPreference.exploreBalance = 0.78;
        seed.discoveryPreference.lastVibeModeId = 'explore';
        await AppStorageService.save(
          settings: seed,
          playlist: const [],
          recentlyPlayed: const [],
          favoriteSongIds: const {},
          loopMode: PlayLoopMode.listLoop,
          songIndex: 0,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: const MusicPlayerPage(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // 模拟应用切到后台触发 didChangeAppLifecycleState(paused)
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 冷启动门控必须确保磁盘里的 0.78 绝不被默认 0.42 覆写
        final loaded = await AppStorageService.load();
        expect(loaded, isNotNull);
        expect(loaded!.settings.discoveryPreference.exploreBalance, closeTo(0.78, 0.001));
        expect(loaded.settings.discoveryPreference.lastVibeModeId, 'explore');
      },
    );

    test('AppLogService.filterNoisyLogcat filters OPPO/ColorOS spam while keeping ExoPlayer errors', () {
      const sample = '''
12-31 21:21:44.707 E/DynamicFramerate [DynamicFrameRateManagerImpl]( 3266): frameRate 120
12-31 21:21:44.802 D/PipelineWatcher( 3266): pipelineFull: too many frames in pipeline (6)
12-31 21:21:45.372 I/PowerHalMgrImpl( 3266): hdl:775706, pid:3266
12-31 21:21:45.499 D/OplusViewDragTouchViewHelper( 3266): dispatchTouchView action = 1
12-31 21:21:45.500 I/ScrollIdentify( 3266): on fling
12-31 21:21:48.702 D/AidlBufferPool( 3266): bufferpool2 total buffers
12-31 21:21:48.800 E/ExoPlayerImplInternal( 3266): Playback error: Source error
12-31 21:21:48.810 I/AudioPlayer( 3266): retrying backup source
''';
      final cleaned = AppLogService.filterNoisyLogcat(sample);
      expect(cleaned, isNot(contains('DynamicFramerate')));
      expect(cleaned, isNot(contains('PipelineWatcher')));
      expect(cleaned, isNot(contains('PowerHalMgrImpl')));
      expect(cleaned, isNot(contains('OplusViewDragTouchViewHelper')));
      expect(cleaned, isNot(contains('ScrollIdentify')));
      expect(cleaned, isNot(contains('AidlBufferPool')));
      expect(cleaned, contains('ExoPlayerImplInternal'));
      expect(cleaned, contains('AudioPlayer'));
    });
  });
}
