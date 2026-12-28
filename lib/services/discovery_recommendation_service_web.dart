import '../models/discovery_ui_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// Web 端推荐服务实现（受浏览器 CORS 限制，返回内置精选推荐数据）
class DiscoveryRecommendationService {
  DiscoveryRecommendationService._();

  static Future<PlatformDiscoveryBundle> fetchBundle({
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    bool forceRefresh = false,
  }) async {
    return DiscoveryUiRepository.bundleFor(platform);
  }

  static Future<List<VibeFlowTrackItem>> fetchImmersionFeed({
    required VibePlayMode mode,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    int page = 0,
    int pageSize = 40,
    List<String> excludeKeys = const [],
  }) async {
    return DiscoveryUiRepository.vibeFlowTracks;
  }

  static Future<List<SongInfo>> fetchCategoryTracks({
    required MusicCategoryTile tile,
    required AudioQuality defaultQuality,
    int page = 0,
    int pageSize = 120,
    List<String> excludeKeys = const [],
  }) async {
    final fallbackBundle = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.xiangyue);
    return fallbackBundle.dailyRecommend.tracks
        .map((t) => t.toSongInfo(defaultQuality))
        .toList(growable: false);
  }

  static Future<List<DiscoveryTrackPreview>> fetchGuessYouLikeTracks({
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    int page = 0,
    int pageSize = 30,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    List<String> excludeKeys = const [],
  }) async {
    final fallbackBundle = DiscoveryUiRepository.bundleFor(platform);
    final out = <DiscoveryTrackPreview>[
      ...fallbackBundle.dailyRecommend.tracks,
      for (final b in fallbackBundle.guessYouLike.batches) ...b,
    ];
    return out.take(pageSize).toList(growable: false);
  }
}
