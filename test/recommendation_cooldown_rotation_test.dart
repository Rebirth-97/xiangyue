import 'package:flutter_test/flutter_test.dart';
import 'package:xiangyue_music/models/discovery_ui_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/discovery_recommendation_service_io.dart';

void main() {
  setUp(() {
    DiscoveryRecommendationService.resetSessionExposureForTest();
  });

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

  group('模式切换防重复轮换与单曲听完冷却期算法测试', () {
    test('单曲听完后在冷却期内严格不复推，超过冷却时长后自动恢复推荐，且完整持久化', () {
      final settings = PlayerSettings();
      final pref = settings.discoveryPreference;
      expect(pref.trackCooldownHours, 24);

      final t0 = DateTime(2026, 12, 30, 10, 0);
      final songA = makeSong('a', '晴天', '周杰伦');
      final songB = makeSong('b', '七里香', '周杰伦');
      final songC = makeSong('c', '夜曲', '周杰伦');

      // 记录 songA 在 t0 听完
      pref.recordTrackPlayed(title: songA.title, artist: songA.artist, now: t0);
      expect(pref.isTrackInCooldown(title: songA.title, artist: songA.artist, now: t0.add(const Duration(hours: 6))), isTrue);
      expect(pref.activeCooldownCount(now: t0.add(const Duration(hours: 6))), 1);

      // 6 小时后推荐：songA 处于 24h 冷却期内，应被过滤，只推荐 songB / songC
      final rankedDuringCooldown = DiscoveryRecommendationService.rankSongsByUserPreference(
        candidates: [songA, songB, songC],
        settings: settings,
        now: t0.add(const Duration(hours: 6)),
      );
      expect(rankedDuringCooldown.any((s) => s.id == 'a'), isFalse);
      expect(rankedDuringCooldown.length, 2);

      // 25 小时后超过冷却期：songA 自动恢复参与推荐
      final rankedAfterCooldown = DiscoveryRecommendationService.rankSongsByUserPreference(
        candidates: [songA, songB, songC],
        settings: settings,
        now: t0.add(const Duration(hours: 25)),
      );
      expect(rankedAfterCooldown.any((s) => s.id == 'a'), isTrue);

      // 缩短冷却期为 2 小时并校验 JSON 往返持久化
      pref.trackCooldownHours = 2;
      final restored = DiscoveryTastePreferenceConfig.fromJson(pref.toJson());
      expect(restored.trackCooldownHours, 2);
      expect(
        restored.isTrackInCooldown(
          title: songA.title,
          artist: songA.artist,
          now: t0.add(const Duration(hours: 1)),
        ),
        isTrue,
      );
      expect(
        restored.isTrackInCooldown(
          title: songA.title,
          artist: songA.artist,
          now: t0.add(const Duration(hours: 3)),
        ),
        isFalse,
      );
    });

    test('所有候选均在冷却期时按最早听过顺序温和兜底，绝不返回空列表', () {
      final settings = PlayerSettings();
      final pref = settings.discoveryPreference;
      final t0 = DateTime(2026, 12, 30, 10, 0);
      final s1 = makeSong('1', '最早听的歌', '歌手A');
      final s2 = makeSong('2', '刚刚听的歌', '歌手B');

      pref.recordTrackPlayed(title: s1.title, artist: s1.artist, now: t0);
      pref.recordTrackPlayed(title: s2.title, artist: s2.artist, now: t0.add(const Duration(hours: 2)));

      final ranked = DiscoveryRecommendationService.rankSongsByUserPreference(
        candidates: [s2, s1],
        settings: settings,
        now: t0.add(const Duration(hours: 3)),
      );
      expect(ranked.length, 2);
      expect(ranked.first.id, '1');
    });

    test('熟悉 -> 探索 -> 再切回熟悉：模式独立轮换游标推进 + 跨模式曝光池去重，切回来不再是同一套', () async {
      final settings = PlayerSettings();
      final rotFam1 = DiscoveryRecommendationService.nextModeRotationPage(VibePlayMode.familiar);
      final famFeed1 = await DiscoveryRecommendationService.fetchImmersionFeed(
        mode: VibePlayMode.familiar,
        settings: settings,
        rotationEpoch: rotFam1,
      );
      expect(famFeed1, isNotEmpty);

      // 模拟切去探索模式
      DiscoveryRecommendationService.recordSessionExposedTracks(
        famFeed1.take(2).map((t) => (title: t.title, artist: t.artist)),
      );
      final rotExp = DiscoveryRecommendationService.nextModeRotationPage(VibePlayMode.explore);
      await DiscoveryRecommendationService.fetchImmersionFeed(
        mode: VibePlayMode.explore,
        settings: settings,
        rotationEpoch: rotExp,
      );

      // 再切回熟悉模式：轮换游标递增，首曲与第一次熟悉模式不同
      final rotFam2 = DiscoveryRecommendationService.nextModeRotationPage(VibePlayMode.familiar);
      expect(rotFam2, greaterThan(rotFam1));
      final famFeed2 = await DiscoveryRecommendationService.fetchImmersionFeed(
        mode: VibePlayMode.familiar,
        settings: settings,
        rotationEpoch: rotFam2,
      );
      expect(famFeed2, isNotEmpty);
      expect(famFeed2.first.id, isNot(famFeed1.first.id));

      // 跨模式曝光惩罚测试：已在会话曝光池中的歌曲排名靠后，未曝光新歌优先排在前面
      final sExposed = makeSong('e1', '刚曝光的歌', '周杰伦');
      final sFresh = makeSong('f1', '全新未曝光', '周杰伦');
      DiscoveryRecommendationService.recordSessionExposedTracks([
        (title: sExposed.title, artist: sExposed.artist),
      ]);
      final ranked = DiscoveryRecommendationService.rankSongsByUserPreference(
        candidates: [sExposed, sFresh],
        settings: settings,
        applySessionExposurePenalty: true,
      );
      expect(ranked.first.id, 'f1');
    });
  });
}
