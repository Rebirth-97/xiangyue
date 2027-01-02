import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/services/song_recognition_service_io.dart';
import 'package:xiangyue_music/widgets/song_recognition_sheet.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SongRecognitionService.instance.clearHistory();
    SongRecognitionService.instance.state.value =
        const SongRecognitionSnapshot();
  });

  group('听歌识曲与本机悬浮识别测试', () {
    test('RecognizedSongItem 序列化、实时进度估算与识曲历史去重持久化正常', () async {
      final startMs = DateTime(2026, 12, 30, 14, 0, 0).millisecondsSinceEpoch;
      final item1 = RecognizedSongItem(
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        mode: 'internal',
        recognizedAtMs: startMs + 4000,
        offsetSec: 65.0,
        captureStartMs: startMs,
      );
      final restored = RecognizedSongItem.fromJson(item1.toJson());
      expect(restored.title, '晴天');
      expect(restored.artist, '周杰伦');
      expect(restored.album, '叶惠美');
      expect(restored.searchKeyword, '晴天 周杰伦');
      expect(restored.hasValidOffset, isTrue);

      // 采样起点 65s + 经过 7s = 72s (01:12)
      final est = restored.estimateCurrentPosition(
        now: DateTime.fromMillisecondsSinceEpoch(startMs + 7000),
      );
      expect(est, const Duration(seconds: 72));
      expect(
        restored.formatEstimatedPosition(
          now: DateTime.fromMillisecondsSinceEpoch(startMs + 7000),
        ),
        '01:12',
      );

      await SongRecognitionService.instance.recordHistoryItem(item1);
      await SongRecognitionService.instance.recordHistoryItem(
        const RecognizedSongItem(
          title: '七里香',
          artist: '周杰伦',
          mode: 'mic',
          recognizedAtMs: 1700000001000,
        ),
      );
      await SongRecognitionService.instance.recordHistoryItem(item1);

      expect(SongRecognitionService.instance.history.value.length, 2);
      expect(SongRecognitionService.instance.history.value.first.title, '晴天');

      const movieSong = RecognizedSongItem(
        title: '光年之外 (电影《太空旅客》主题曲)',
        artist: '邓紫棋 / G.E.M. feat. Someone',
        recognizedAtMs: 1700000002000,
      );
      expect(
        movieSong.candidateSearchKeywords,
        containsAll(['光年之外 邓紫棋', '光年之外']),
      );
    });

    testWidgets('SongRecognitionSheet 完整渲染双模式切换、悬浮开关、同步进度播放与搜音源', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      RecognizedSongItem? playedItem;
      bool? playedWithSync;
      String? searchedKw;
      String? preStartedMode;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongRecognitionSheet(
              palette: MoodPalette.forMood(SongMood.healing),
              onPlayRecognizedItem: (i, {bool syncProgress = false}) {
                playedItem = i;
                playedWithSync = syncProgress;
              },
              onSearchRecognizedKeyword: (k) => searchedKw = k,
              onBeforeStartRecognition: (m) async {
                preStartedMode = m;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('song_rec_mode_mic')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song_recognition_trigger_btn')));
      await tester.pumpAndSettle();
      expect(preStartedMode, 'mic');

      expect(find.byKey(const ValueKey('song_recognition_sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('song_rec_mode_internal')), findsOneWidget);
      expect(find.byKey(const ValueKey('song_rec_mode_mic')), findsOneWidget);
      expect(find.byKey(const ValueKey('floating_recognizer_switch')), findsOneWidget);

      final matched = RecognizedSongItem(
        title: '戒不掉',
        artist: '欧阳耀莹',
        album: '戒不掉',
        mode: 'internal',
        recognizedAtMs: DateTime.now().millisecondsSinceEpoch,
        offsetSec: 84.0,
        captureStartMs: DateTime.now().millisecondsSinceEpoch - 5000,
      );
      SongRecognitionService.instance.state.value = SongRecognitionSnapshot(
        status: SongRecognitionStatus.matched,
        mode: 'internal',
        floatingVisible: true,
        lastMatch: matched,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('song_recognition_match_card')), findsOneWidget);
      expect(find.text('戒不掉'), findsOneWidget);
      expect(find.byKey(const ValueKey('song_rec_sync_play_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('song_rec_sync_play_btn')));
      await tester.pumpAndSettle();
      expect(playedItem?.title, '戒不掉');
      expect(playedWithSync, isTrue);
      expect(searchedKw, isNull);
    });
  });
}
