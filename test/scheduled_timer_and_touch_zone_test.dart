import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/discovery_recommendation_service_io.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/irregular_islands_painter.dart';
import 'package:xiangyue_music/widgets/scheduled_timer_sheet.dart';

void main() {
  SongInfo makeSong(String id, String title, String artist) {
    return SongInfo(
      id: id,
      title: title,
      artist: artist,
      quality: AudioQuality.sq,
      duration: const Duration(minutes: 3, seconds: 30),
      initialPosition: Duration.zero,
      lyrics: const [],
    );
  }

  group('定时任务中心、听歌算法真实报告与右下角红圈触摸区校验', () {
    test('右下角「我的」与「微笑符号」双圆形触摸热区严格零重叠且紧贴设计坐标', () {
      for (final mirrored in [false, true]) {
        final m = IslandLayoutMetrics(
          const Size(414, 760),
          isMirrored: mirrored,
        );
        final dist = (m.profileCenter - m.smileTouchCenter).distance;
        final sumR = m.profileButtonR + m.smileTouchRadius;
        expect(dist, greaterThan(sumR + 4.0));
        expect(m.smileTouchRadius, greaterThan(m.smileArcRadius));
      }
    });

    test('analyzeUserListeningAlgorithm 基于真实收藏/近期播放/黑名单输出准确权重与占比', () {
      final settings = PlayerSettings();
      settings.discoveryPreference.exploreBalance = 0.30;
      settings.discoveryPreference.recordCategoryEngagement('mood_healing', delta: 5.0);
      final favs = [
        makeSong('f1', '晴天 治愈', '周杰伦'),
        makeSong('f2', '七里香 情歌', '周杰伦'),
      ];
      final recents = [
        makeSong('r1', '夜曲', '林俊杰'),
      ];
      final report = DiscoveryRecommendationService.analyzeUserListeningAlgorithm(
        settings: settings,
        favorites: favs,
        recentlyPlayed: recents,
        currentSong: favs.first,
        now: DateTime(2026, 12, 30, 23, 15),
      );
      expect(report.learnedTrackCount, 3);
      expect(report.favoriteCount, 2);
      expect(report.recentCount, 1);
      expect(report.familiarPercent, 70);
      expect(report.explorePercent, 30);
      expect(report.timeSlotLabel, contains('深夜'));
      expect(report.topArtists.first.name, '周杰伦');
      expect(report.topArtists.first.score, greaterThan(report.topArtists[1].score));
      expect(report.topCategories, isNotEmpty);
      expect(report.topCategories.first.score, greaterThanOrEqualTo(5.0));
    });

    testWidgets('ScheduledTimerSheet 支持定时播放指定单曲与定时停止并关闭 App', (tester) async {
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      ScheduledPlayConfig? savedPlay;
      ScheduledStopConfig? savedStop;
      final songs = [
        makeSong('s1', '晴天', '周杰伦'),
        makeSong('s2', '稻香', '周杰伦'),
      ];
      final playlists = [
        CustomPlaylist(id: 'pl_1', name: '清晨歌单', tracks: [songs.first]),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: ctx,
                      isScrollControlled: true,
                      builder: (_) => ScheduledTimerSheet(
                        palette: MoodPalette.forMood(SongMood.healing),
                        customPlaylists: playlists,
                        availableSongs: songs,
                        favoriteCount: 2,
                        onApplyScheduledPlay: (c) => savedPlay = c,
                        onCancelScheduledPlay: () {},
                        onApplyScheduledStop: (c) => savedStop = c,
                        onCancelScheduledStop: () {},
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1. 测试定时播放：选择「指定单曲」并选中《稻香》
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scheduled_play_target_specificSong')));
      await tester.pumpAndSettle();
      final songFinder = find.byKey(const ValueKey('scheduled_play_song_s2'));
      await tester.ensureVisible(songFinder);
      await tester.pumpAndSettle();
      await tester.tap(songFinder);
      await tester.pumpAndSettle();
      final confirmPlay = find.byKey(const ValueKey('confirm_scheduled_play_btn'));
      await tester.ensureVisible(confirmPlay);
      await tester.pumpAndSettle();
      await tester.tap(confirmPlay);
      await tester.pumpAndSettle();

      expect(savedPlay, isNotNull);
      expect(savedPlay!.targetType, ScheduledPlayTargetType.specificSong);
      expect(savedPlay!.song?.id, 's2');

      // 2. 测试定时停播并关闭 App
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scheduled_timer_tab_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scheduled_stop_action_stopAndCloseApp')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scheduled_stop_min_45')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm_scheduled_stop_btn')));
      await tester.pumpAndSettle();

      expect(savedStop, isNotNull);
      expect(savedStop!.action, ScheduledStopAction.stopAndCloseApp);
      expect(savedStop!.stopAfterCurrentTrack, isFalse);
      expect(savedStop!.label, contains('45分钟后关闭App'));
    });
  });
}
