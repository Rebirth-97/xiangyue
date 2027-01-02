import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/main.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/app_storage_service.dart';
import 'package:xiangyue_music/widgets/fullscreen_lyrics_page.dart';

void main() {
  testWidgets(
    'Double-tapping player lyrics area opens FullScreenLyricsPage without breaking single-tap ignore',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final song = SongInfo(
        id: 'lyric_dt_1',
        title: '晴天',
        artist: '周杰伦',
        quality: AudioQuality.sq,
        duration: const Duration(minutes: 4, seconds: 29),
        initialPosition: Duration.zero,
        lyrics: const [
          LyricLine(timestamp: Duration(seconds: 0), text: '故事的小黄花'),
          LyricLine(timestamp: Duration(seconds: 12), text: '从出生那年就飘着'),
          LyricLine(timestamp: Duration(seconds: 24), text: '童年的荡秋千'),
        ],
      );
      await AppStorageService.save(
        settings: PlayerSettings(),
        playlist: [song],
        recentlyPlayed: const [],
        favoriteSongIds: const {},
        loopMode: PlayLoopMode.listLoop,
        songIndex: 0,
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(const XiangYueApp(enableAutoOnboarding: false));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      final lyricsFinder = find.byKey(
        const ValueKey('lyrics_long_press_detector'),
      );
      expect(lyricsFinder, findsOneWidget);

      // 1. 单击歌词区域不应打开全屏歌词页
      await tester.tap(lyricsFinder);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(FullScreenLyricsPage), findsNothing);

      // 2. 双击歌词区域应立即打开全屏沉浸歌词页
      await tester.tap(lyricsFinder);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(lyricsFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(FullScreenLyricsPage), findsOneWidget);

      final fsTapArea = find.byKey(const ValueKey('fullscreen_lyrics_tap_area'));
      final controlsBarFinder = find.byKey(const ValueKey('fs_controls_bar'));
      expect(
        tester.widget<AnimatedOpacity>(controlsBarFinder).opacity,
        1.0,
      );

      // 3. 在全屏歌词中单击一次应隐藏底部功能按钮 UI
      await tester.tap(fsTapArea);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester.widget<AnimatedOpacity>(controlsBarFinder).opacity,
        0.0,
      );
      expect(find.byType(FullScreenLyricsPage), findsOneWidget);

      // 4. 再单击一次应恢复显示底部功能按钮 UI
      await tester.tap(fsTapArea);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester.widget<AnimatedOpacity>(controlsBarFinder).opacity,
        1.0,
      );

      // 5. 再双击全屏歌词界面应返回播放界面
      await tester.tap(fsTapArea);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(fsTapArea);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(FullScreenLyricsPage), findsNothing);
      expect(lyricsFinder, findsOneWidget);
    },
  );
}
