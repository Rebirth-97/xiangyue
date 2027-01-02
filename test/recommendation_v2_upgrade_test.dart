import 'package:flutter_test/flutter_test.dart';
import 'package:xiangyue_music/models/discovery_ui_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/discovery_recommendation_service_io.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';

void main() {
  setUp(() {
    DiscoveryRecommendationService.resetSessionExposureForTest();
  });

  DiscoveryTrackPreview makePreview(String id, String title, String artist) {
    return DiscoveryTrackPreview(
      id: id,
      title: title,
      artist: artist,
      album: title,
      qualityBadge: 'SQ',
      durationLabel: '03:30',
      durationSeconds: 210,
      reasonTag: '严选',
    );
  }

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

  group('推荐引擎 V2 四项 P0+P1 升级验证', () {
    test('1) 发现广场 rankPreviewTracksByPreference 接入听完冷却期与跨入口会话曝光池', () {
      final settings = PlayerSettings();
      final pref = settings.discoveryPreference;
      final t0 = DateTime(2026, 12, 30, 12, 0);

      final cooledTrack = makePreview('p1', '刚听完的歌', '周杰伦');
      final exposedTrack = makePreview('p2', '侧滑刚露面的歌', '林俊杰');
      final freshTrack = makePreview('p3', '全新宝藏歌', '陶喆');

      pref.recordTrackPlayed(title: cooledTrack.title, artist: cooledTrack.artist, now: t0);
      DiscoveryRecommendationService.recordSessionExposedTracks([
        (title: exposedTrack.title, artist: exposedTrack.artist),
      ]);

      final ranked = DiscoveryRecommendationService.rankPreviewTracksByPreference(
        candidates: [cooledTrack, exposedTrack, freshTrack],
        settings: settings,
        now: t0.add(const Duration(hours: 2)),
      );
      expect(ranked.any((t) => t.id == 'p1'), isFalse);
      expect(ranked.first.id, 'p3');
      expect(ranked.last.id, 'p2');
    });

    test('2) 完播与 <20s 快切跳过指标准确统计并写入算法分析报告', () {
      final settings = PlayerSettings();
      final pref = settings.discoveryPreference;
      final t0 = DateTime(2026, 12, 30, 14, 0);

      pref.recordPositiveListen(artist: '周杰伦', mood: SongMood.healing.name, isCompletion: true, now: t0);
      pref.recordPositiveListen(artist: '周杰伦', mood: SongMood.healing.name, isCompletion: true, now: t0);
      pref.recordPositiveListen(artist: '林俊杰', mood: SongMood.romantic.name, isCompletion: true, now: t0);
      pref.recordQuickSkip(artist: '某电音', mood: SongMood.energetic.name, now: t0);

      expect(pref.totalCompletedCount, 3);
      expect(pref.totalQuickSkipCount, 1);
      expect(pref.completionRatePercent, 75);
      expect(pref.quickSkipRatePercent, 25);

      final restored = DiscoveryTastePreferenceConfig.fromJson(pref.toJson());
      expect(restored.completionRatePercent, 75);
      expect(restored.quickSkipRatePercent, 25);
      expect(restored.recentBehaviorEvents.length, 4);

      final report = DiscoveryRecommendationService.analyzeUserListeningAlgorithm(
        settings: settings,
        now: t0.add(const Duration(minutes: 10)),
      );
      expect(report.completionRatePercent, 75);
      expect(report.quickSkipRatePercent, 25);
      expect(report.shortTermTrendLabel, contains('周杰伦'));
    });

    test('3) 三时间窗口(短期24h/中期7d/长期90d)动态兴趣权重随时间正确衰减且不越界', () {
      final pref = DiscoveryTastePreferenceConfig();
      final now = DateTime(2026, 12, 30, 20, 0);

      // 短期（2 小时前）连听「短期新宠」
      pref.recordPositiveListen(artist: '短期新宠', mood: 'healing', now: now.subtract(const Duration(hours: 2)));
      // 中期（3 天前）听过「中期歌手」
      pref.recordPositiveListen(artist: '中期歌手', mood: 'healing', now: now.subtract(const Duration(days: 3)));
      // 长期（30 天前）听过「长期歌手」
      pref.recordPositiveListen(artist: '长期歌手', mood: 'healing', now: now.subtract(const Duration(days: 30)));
      // 超过 90 天（120 天前）应彻底过期为 0
      pref.recordPositiveListen(artist: '过期歌手', mood: 'healing', now: now.subtract(const Duration(days: 120)));

      final sShort = pref.dynamicWindowAffinity(artist: '短期新宠', now: now);
      final sMid = pref.dynamicWindowAffinity(artist: '中期歌手', now: now);
      final sLong = pref.dynamicWindowAffinity(artist: '长期歌手', now: now);
      final sExpired = pref.dynamicWindowAffinity(artist: '过期歌手', now: now);

      expect(sShort, greaterThan(sMid));
      expect(sMid, greaterThan(sLong));
      expect(sLong, greaterThan(0.0));
      expect(sExpired, 0.0);
    });

    test('4) 队列情绪平滑过渡惩罚避免静谧/伤感紧接高能燃曲', () {
      expect(
        DiscoveryRecommendationService.moodTransitionPenalty(SongMood.ethereal, SongMood.energetic),
        greaterThanOrEqualTo(18.0),
      );
      expect(
        DiscoveryRecommendationService.moodTransitionPenalty(SongMood.melancholic, SongMood.healing),
        0.0,
      );
      expect(
        DiscoveryRecommendationService.moodTransitionPenalty(SongMood.healing, SongMood.healing),
        lessThan(0.0),
      );

      final settings = PlayerSettings();
      final s1 = makeSong('m1', '夜雨失眠孤单', '歌手A'); // melancholic
      final s2 = makeSong('m2', '电音狂欢燃炸派对', '歌手B'); // energetic
      final s3 = makeSong('m3', '微风治愈晚安', '歌手C'); // healing

      final ranked = DiscoveryRecommendationService.rankSongsByUserPreference(
        candidates: [s1, s2, s3],
        settings: settings,
      );
      expect(ranked.length, 3);
      // s1(melancholic) 排第一后，紧邻的第二首应优先选择平滑过渡的 s3(healing) 而非突兀的 s2(energetic)
      expect(ranked[0].id, 'm1');
      expect(ranked[1].id, 'm3');
      expect(ranked[2].id, 'm2');
    });
  });
}
