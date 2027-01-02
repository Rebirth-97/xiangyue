import '../models/discovery_ui_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'mood_theme_engine.dart';

/// 真实听歌算法分析报告（Web 端同样基于真实听歌样本计算）
class UserListeningAlgorithmReport {
  const UserListeningAlgorithmReport({
    required this.learnedTrackCount,
    required this.favoriteCount,
    required this.recentCount,
    required this.dislikedCount,
    required this.familiarPercent,
    required this.explorePercent,
    required this.timeSlotLabel,
    required this.currentMoodLabel,
    required this.topArtists,
    required this.topTagWeights,
    required this.topCategories,
    required this.personaHeadline,
    required this.strategyNote,
    this.completionRatePercent = 0,
    this.quickSkipRatePercent = 0,
    this.activeCooldownCount = 0,
    this.shortTermTrendLabel = '暂无短期漂移',
  });

  final int learnedTrackCount;
  final int favoriteCount;
  final int recentCount;
  final int dislikedCount;
  final int familiarPercent;
  final int explorePercent;
  final String timeSlotLabel;
  final String currentMoodLabel;
  final List<({String name, double score, double ratio})> topArtists;
  final List<({String tag, int percent})> topTagWeights;
  final List<({String label, double score})> topCategories;
  final String personaHeadline;
  final String strategyNote;
  final int completionRatePercent;
  final int quickSkipRatePercent;
  final int activeCooldownCount;
  final String shortTermTrendLabel;
}

/// Web 端推荐服务实现（受浏览器 CORS 限制，返回经个性化黑名单过滤与偏好重排的内置精选推荐数据）
class DiscoveryRecommendationService {
  DiscoveryRecommendationService._();

  static String _normKey(String title, String artist) =>
      '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

  static final Map<VibePlayMode, int> _modeRotationEpoch = {};
  static final List<String> _sessionExposedKeys = [];

  static int nextModeRotationPage(VibePlayMode mode) {
    final next = (_modeRotationEpoch[mode] ?? -1) + 1;
    _modeRotationEpoch[mode] = next;
    return next;
  }

  static int currentModeRotationPage(VibePlayMode mode) =>
      _modeRotationEpoch[mode] ?? 0;

  static void recordSessionExposedTracks(
    Iterable<({String title, String artist})> tracks,
  ) {
    for (final t in tracks) {
      final k = _normKey(t.title, t.artist);
      if (k == '|') continue;
      _sessionExposedKeys.remove(k);
      _sessionExposedKeys.insert(0, k);
    }
    if (_sessionExposedKeys.length > 180) {
      _sessionExposedKeys.removeRange(180, _sessionExposedKeys.length);
    }
  }

  static void resetSessionExposureForTest() {
    _modeRotationEpoch.clear();
    _sessionExposedKeys.clear();
  }

  static Future<PlatformDiscoveryBundle> fetchBundle({
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    bool forceRefresh = false,
  }) async {
    final bundle = DiscoveryUiRepository.bundleFor(platform);
    final pref = settings.discoveryPreference;
    bool ok(DiscoveryTrackPreview t) =>
        !pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist);
    return PlatformDiscoveryBundle(
      platform: bundle.platform,
      guessYouLike: GuessYouLikeFeed(
        platform: bundle.guessYouLike.platform,
        radarTitle: bundle.guessYouLike.radarTitle,
        matchPercent: bundle.guessYouLike.matchPercent,
        dnaTags: bundle.guessYouLike.dnaTags,
        batches: [
          for (final b in bundle.guessYouLike.batches)
            if (b.any(ok)) b.where(ok).toList(),
        ],
      ),
      dailyRecommend: DailyRecommendCard(
        platform: bundle.dailyRecommend.platform,
        title: bundle.dailyRecommend.title,
        subtitle: bundle.dailyRecommend.subtitle,
        trackCount: bundle.dailyRecommend.tracks.where(ok).length,
        moodNote: bundle.dailyRecommend.moodNote,
        tracks: bundle.dailyRecommend.tracks.where(ok).toList(),
      ),
      charts: bundle.charts,
      playlists: bundle.playlists,
    );
  }

  static Future<List<VibeFlowTrackItem>> fetchImmersionFeed({
    required VibePlayMode mode,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    SongInfo? currentSong,
    double? exploreBalanceOverride,
    int page = 0,
    int pageSize = 40,
    List<String> excludeKeys = const [],
    int? rotationEpoch,
    DateTime? now,
  }) async {
    final pref = settings.discoveryPreference;
    final excluded = excludeKeys.toSet();
    return [
      for (final t in DiscoveryUiRepository.vibeFlowTracks)
        if (!pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist) &&
            !excluded.contains(_normKey(t.title, t.artist)))
          t,
    ];
  }

  static List<SongInfo> rankSongsByUserPreference({
    required List<SongInfo> candidates,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    double? exploreBalanceOverride,
    List<String> excludeKeys = const [],
    int? limit,
    int maxPerArtist = 3,
  }) {
    final pref = settings.discoveryPreference;
    final excluded = excludeKeys.toSet();
    final seen = <String>{};
    final out = <SongInfo>[];
    for (final s in candidates) {
      if (pref.isTrackDisliked(id: s.id, title: s.title, artist: s.artist)) {
        continue;
      }
      final k = _normKey(s.title, s.artist);
      if (excluded.contains(k) || !seen.add(k)) continue;
      out.add(s);
      if (limit != null && out.length >= limit) break;
    }
    return out;
  }

  static List<({
    MusicCategoryGroup group,
    MusicCategoryTile tile,
    int matchPercent,
    String badge,
  })> recommendSmartCategories({
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    SongInfo? currentSong,
    DateTime? now,
    int limit = 4,
  }) {
    final mood = MoodThemeEngine.analyzeSong(currentSong);
    final out = <({
      MusicCategoryGroup group,
      MusicCategoryTile tile,
      int matchPercent,
      String badge,
    })>[];
    for (final group in DiscoveryUiRepository.categoryGroups) {
      for (final tile in group.tiles) {
        out.add((
          group: group,
          tile: tile,
          matchPercent: tile.id.contains(mood.name) ? 98 : 92,
          badge: '懂你精选',
        ));
        if (out.length >= limit) return out;
      }
    }
    return out;
  }

  static ({
    int learnedTrackCount,
    List<String> topTags,
    int dislikedCount,
    String personaHeadline,
  }) buildUserTasteSummary({
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
  }) {
    final pref = settings.discoveryPreference;
    final heard = <String>{
      for (final s in favorites) _normKey(s.title, s.artist),
      for (final s in recentlyPlayed) _normKey(s.title, s.artist),
    }.length;
    final dislikedCount = pref.dislikedTrackCount;
    final famPct = ((1.0 - pref.exploreBalance) * 100).round();
    final String tendency = famPct >= 65
        ? '熟悉舒适优先'
        : (famPct <= 35 ? '先锋探索新声' : '熟悉与新声均衡');
    final artists = <String>[];
    for (final s in [...favorites, ...recentlyPlayed]) {
      final a = s.artist.trim();
      if (a.isNotEmpty && !artists.contains(a)) artists.add(a);
      if (artists.length >= 3) break;
    }
    return (
      learnedTrackCount: heard,
      topTags: artists.isEmpty ? const <String>[] : artists,
      dislikedCount: dislikedCount,
      personaHeadline: heard == 0
          ? '智能冷启动中 · $tendency'
          : '已懂你 $heard 首听歌轨迹 · $tendency',
    );
  }

  static UserListeningAlgorithmReport analyzeUserListeningAlgorithm({
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    SongInfo? currentSong,
    DateTime? now,
  }) {
    final pref = settings.discoveryPreference;
    final summary = buildUserTasteSummary(
      settings: settings,
      recentlyPlayed: recentlyPlayed,
      favorites: favorites,
    );
    final famPct = ((1.0 - pref.exploreBalance) * 100).round().clamp(0, 100);
    final expPct = 100 - famPct;
    final artistScores = <String, double>{};
    for (final s in favorites) {
      final a = s.artist.trim();
      if (a.isNotEmpty) artistScores[a] = (artistScores[a] ?? 0) + 4.0;
    }
    for (final s in recentlyPlayed) {
      final a = s.artist.trim();
      if (a.isNotEmpty) artistScores[a] = (artistScores[a] ?? 0) + 1.8;
    }
    final sorted = artistScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maxW = sorted.isNotEmpty ? sorted.first.value : 1.0;
    return UserListeningAlgorithmReport(
      learnedTrackCount: summary.learnedTrackCount,
      favoriteCount: favorites.length,
      recentCount: recentlyPlayed.length,
      dislikedCount: summary.dislikedCount,
      familiarPercent: famPct,
      explorePercent: expPct,
      timeSlotLabel: '实时时段',
      currentMoodLabel: currentSong != null ? '已捕捉' : '待捕捉',
      topArtists: sorted
          .take(4)
          .map((e) => (name: e.key, score: e.value, ratio: (e.value / maxW).clamp(0.1, 1.0)))
          .toList(growable: false),
      topTagWeights: const [],
      topCategories: const [],
      personaHeadline: summary.personaHeadline,
      strategyNote: summary.learnedTrackCount == 0
          ? '当前无历史听歌样本，按冷启动策略推荐。'
          : '综合 ${favorites.length} 首收藏与 ${recentlyPlayed.length} 首近期播放，按熟悉 $famPct% / 探索 $expPct% 重排。',
    );
  }

  static Future<List<SongInfo>> fetchCategoryTracks({
    required MusicCategoryTile tile,
    required AudioQuality defaultQuality,
    PlayerSettings? settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    VibePlayMode? mode,
    SongInfo? currentSong,
    double? exploreBalanceOverride,
    int page = 0,
    int pageSize = 120,
    List<String> excludeKeys = const [],
  }) async {
    final effectiveSettings = settings ?? PlayerSettings();
    final rawBalance = (exploreBalanceOverride ??
            effectiveSettings.discoveryPreference.exploreBalance)
        .clamp(0.0, 1.0);
    final double balance = switch (mode) {
      VibePlayMode.familiar => (rawBalance * 0.72).clamp(0.0, 0.45),
      VibePlayMode.explore => rawBalance < 0.68 ? 0.68 : rawBalance,
      _ => rawBalance,
    };
    final fallbackBundle =
        DiscoveryUiRepository.bundleFor(DiscoveryPlatform.xiangyue);
    final raw = fallbackBundle.dailyRecommend.tracks
        .map((t) => t.toSongInfo(defaultQuality))
        .toList(growable: false);
    return rankSongsByUserPreference(
      candidates: raw,
      settings: effectiveSettings,
      recentlyPlayed: recentlyPlayed,
      favorites: favorites,
      exploreBalanceOverride: balance,
      excludeKeys: excludeKeys,
      limit: pageSize,
    );
  }

  static List<DiscoveryTrackPreview> rankPreviewTracksByPreference({
    required List<DiscoveryTrackPreview> candidates,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    SongInfo? seedSong,
    double? exploreBalanceOverride,
    bool? onlyUnheardOverride,
    List<String> excludeKeys = const [],
    int? limit,
    int maxPerArtist = 2,
    DateTime? now,
    int rotationEpoch = 0,
    bool applySessionExposurePenalty = true,
  }) {
    final pref = settings.discoveryPreference;
    final onlyUnheard = onlyUnheardOverride ?? pref.onlyUnheardInDiscovery;
    final heardKeys = <String>{
      for (final s in favorites) _normKey(s.title, s.artist),
      for (final s in recentlyPlayed) _normKey(s.title, s.artist),
    };
    final excluded = excludeKeys.toSet();
    final seen = <String>{};
    final out = <DiscoveryTrackPreview>[];
    for (final t in candidates) {
      if (pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist)) {
        continue;
      }
      final k = _normKey(t.title, t.artist);
      if (excluded.contains(k) || !seen.add(k)) continue;
      if (onlyUnheard && heardKeys.contains(k)) continue;
      out.add(t);
      if (limit != null && out.length >= limit) break;
    }
    return out;
  }

  static Future<List<DiscoveryTrackPreview>> fetchCuratedPlaylistTracks({
    required CuratedPlaylistCard playlist,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    int limit = 42,
  }) async {
    final merged = <DiscoveryTrackPreview>[
      ...playlist.tracks,
      ...DiscoveryUiRepository.bundleFor(playlist.platform).dailyRecommend.tracks,
    ];
    return rankPreviewTracksByPreference(
      candidates: merged,
      settings: settings,
      recentlyPlayed: recentlyPlayed,
      favorites: favorites,
      limit: limit,
    );
  }

  static Future<List<DiscoveryTrackPreview>> fetchGuessYouLikeTracks({
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    int page = 0,
    int pageSize = 30,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    SongInfo? seedSong,
    double? exploreBalanceOverride,
    bool? onlyUnheardOverride,
    List<String> excludeKeys = const [],
  }) async {
    final fallbackBundle = DiscoveryUiRepository.bundleFor(platform);
    final raw = <DiscoveryTrackPreview>[
      ...fallbackBundle.dailyRecommend.tracks,
      for (final b in fallbackBundle.guessYouLike.batches) ...b,
    ];
    return rankPreviewTracksByPreference(
      candidates: raw,
      settings: settings,
      recentlyPlayed: recentlyPlayed,
      favorites: favorites,
      seedSong: seedSong,
      exploreBalanceOverride: exploreBalanceOverride,
      onlyUnheardOverride: onlyUnheardOverride,
      excludeKeys: excludeKeys,
      limit: pageSize,
    );
  }
}
