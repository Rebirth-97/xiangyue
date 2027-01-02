import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/discovery_ui_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/discovery_recommendation_service_web.dart'
    if (dart.library.io) '../services/discovery_recommendation_service_io.dart';
import '../services/mood_theme_engine.dart';
import 'app_themes.dart';

/// 双击底部异型岛「播放列表」按钮弹出的《享乐 · 发现推荐》跨平台推荐广场。
///
/// - 已接入网易云、QQ音乐、酷狗、汽水、酷我 5 平台真实推荐与榜单接口，以及享乐多平台融合重排引擎；
/// - 点击任意曲目或歌单直接联动主播放器高品质播放（平台原链优先，不可用时自动调用自定义音源无损播放）。
class RecommendationHubSheet extends StatefulWidget {
  const RecommendationHubSheet({
    super.key,
    required this.palette,
    required this.settings,
    this.initialPlatform = DiscoveryPlatform.xiangyue,
    this.playbackStateListenable,
    this.recentlyPlayed = const [],
    this.favorites = const [],
    this.currentSong,
    this.onTogglePlayPause,
    this.onPlaySong,
    this.onPlayTrackList,
    this.onPlayQueue,
    this.onEnqueueNextSong,
    this.onToggleFavoriteSong,
    this.isSongFavorited,
    this.onDislikeSong,
    this.onUndoDislikeSong,
    this.onPreferenceChanged,
    this.onSavePlaylistToLibrary,
    this.isPlaylistSavedInLibrary,
    this.onPreviewNotice,
  });

  final MoodPalette palette;
  final PlayerSettings settings;
  final DiscoveryPlatform initialPlatform;
  final ValueListenable<DiscoveryPlaybackSnapshot>? playbackStateListenable;
  final List<SongInfo> recentlyPlayed;
  final List<SongInfo> favorites;
  final SongInfo? currentSong;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<SongInfo>? onPlaySong;
  final ValueChanged<List<SongInfo>>? onPlayTrackList;
  final void Function(
    List<SongInfo> songs,
    int initialIndex,
    String queueTitle,
    DiscoveryPlatform platform,
  )? onPlayQueue;
  final ValueChanged<SongInfo>? onEnqueueNextSong;
  final ValueChanged<SongInfo>? onToggleFavoriteSong;
  final bool Function(String songId, String title, String artist)?
      isSongFavorited;
  final ValueChanged<SongInfo>? onDislikeSong;
  final ValueChanged<SongInfo>? onUndoDislikeSong;
  final VoidCallback? onPreferenceChanged;
  final bool Function(
    String playlistId,
    String title,
    String subtitle,
    List<SongInfo> songs,
  )? onSavePlaylistToLibrary;
  final bool Function(String playlistId, String title)? isPlaylistSavedInLibrary;
  final ValueChanged<String>? onPreviewNotice;

  @override
  State<RecommendationHubSheet> createState() => _RecommendationHubSheetState();
}

enum _HubSectionTab {
  all('全部推荐'),
  guess('猜你喜欢'),
  daily('每日推荐'),
  charts('排行榜'),
  playlists('甄选歌单');

  const _HubSectionTab(this.label);
  final String label;
}

class _RecommendationHubSheetState extends State<RecommendationHubSheet> {
  static const Color _bgSurface = Color(0xFFF3F7FB);
  static const Color _cardBg = Colors.white;
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  late DiscoveryPlatform _platform;
  final ScrollController _platformScrollController = ScrollController();
  late final ScrollController _mainScrollController;
  DiscoveryPlaybackSnapshot _playback = const DiscoveryPlaybackSnapshot();
  _HubSectionTab _sectionTab = _HubSectionTab.all;
  String _selectedPlaylistCategory = '全部';
  final Map<DiscoveryPlatform, int> _guessBatchByPlatform = {};
  final Set<String> _likedTrackIds = {};
  final Set<String> _collectedIds = {};
  double _refreshSpinTurns = 0.0;

  /// 内嵌歌单/榜单/日推详情预览状态（非空时切换为详情子视图）
  _DetailPreviewPayload? _detailPayload;
  bool _isExpandingDetailPlaylist = false;
  String? _inlineBanner;
  final Map<DiscoveryPlatform, PlatformDiscoveryBundle> _liveBundles = {};
  bool _isLoadingLive = false;

  // 与侧滑栏《享乐 · 律动空间》双向同步的个性化口味控制台状态
  double _exploreBalance = 0.42;
  bool _onlyUnheard = false;
  bool _useCurrentSongAsSeed = false;
  DiscoveryTrackPreview? _lastDislikedPreview;

  PlatformDiscoveryBundle get _bundle =>
      _liveBundles[_platform] ?? DiscoveryUiRepository.bundleFor(_platform);

  @override
  void initState() {
    super.initState();
    _platform = widget.initialPlatform;
    final pref = widget.settings.discoveryPreference;
    _exploreBalance = pref.exploreBalance.clamp(0.0, 1.0);
    _onlyUnheard = pref.onlyUnheardInDiscovery;
    // 初始化收藏红心映射，确保原本已在收藏夹的歌曲打开即亮红心
    for (final s in widget.favorites) {
      _likedTrackIds.add(s.id);
    }
    _mainScrollController = ScrollController()..addListener(_onMainScrollForGuess);
    _playback = widget.playbackStateListenable?.value ?? const DiscoveryPlaybackSnapshot();
    widget.playbackStateListenable?.addListener(_onPlaybackStateChanged);
    _loadPlatformBundle(_platform, forceRefresh: false);
    if (_platform != DiscoveryPlatform.xiangyue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_platformScrollController.hasClients) return;
        if (_platformScrollController.positions.length != 1) return;
        final idx = DiscoveryPlatform.values.indexOf(_platform);
        if (idx > 1) {
          final target = (idx * 78.0).clamp(
            0.0,
            _platformScrollController.position.maxScrollExtent,
          );
          _platformScrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant RecommendationHubSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPlatform != oldWidget.initialPlatform &&
        widget.initialPlatform != _platform) {
      _platform = widget.initialPlatform;
      _detailPayload = null;
      _loadPlatformBundle(_platform, forceRefresh: false);
    }
  }

  void _onPlaybackStateChanged() {
    if (!mounted) return;
    final next = widget.playbackStateListenable?.value;
    if (next != null && next != _playback) {
      setState(() => _playback = next);
    }
  }

  bool _guessRefreshLoading = false;
  bool _loadingMoreGuess = false;
  final Map<DiscoveryPlatform, List<DiscoveryTrackPreview>> _guessOverrideBatches = {};
  final Map<DiscoveryPlatform, List<DiscoveryTrackPreview>> _guessExtraTracks = {};
  final Map<DiscoveryPlatform, int> _guessPageCounter = {};

  @override
  void dispose() {
    widget.playbackStateListenable?.removeListener(_onPlaybackStateChanged);
    _platformScrollController.dispose();
    _mainScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPlatformBundle(
    DiscoveryPlatform target, {
    required bool forceRefresh,
  }) async {
    if (mounted) setState(() => _isLoadingLive = true);
    final bundle = await DiscoveryRecommendationService.fetchBundle(
      platform: target,
      settings: widget.settings,
      recentlyPlayed: widget.recentlyPlayed,
      favorites: widget.favorites,
      forceRefresh: forceRefresh,
    );
    if (!mounted) return;
    setState(() {
      _liveBundles[target] = bundle;
      _isLoadingLive = false;
    });
  }

  void _notifyPreview(String msg, {bool clearUndo = true}) {
    HapticFeedback.selectionClick();
    setState(() {
      if (clearUndo) _lastDislikedPreview = null;
      _inlineBanner = msg;
    });
    widget.onPreviewNotice?.call(msg);
  }

  bool _isTrackLiked(DiscoveryTrackPreview track) {
    if (widget.isSongFavorited != null) {
      return widget.isSongFavorited!(track.id, track.title, track.artist);
    }
    if (_likedTrackIds.contains(track.id)) return true;
    final tLower = track.title.trim().toLowerCase();
    final aLower = track.artist.trim().toLowerCase();
    return widget.favorites.any(
      (s) =>
          s.id == track.id ||
          (s.title.trim().toLowerCase() == tLower &&
              s.artist.trim().toLowerCase() == aLower),
    );
  }

  bool _isPlatformAccountConnected(DiscoveryPlatform p) {
    if (p == DiscoveryPlatform.xiangyue) {
      return widget.settings.platforms.any(
        (plat) => plat.isConnected || plat.hasLoginSession,
      );
    }
    for (final plat in widget.settings.platforms) {
      if (plat.id == p.id && (plat.isConnected || plat.hasLoginSession)) {
        return true;
      }
    }
    return false;
  }

  /// 在发现推荐广场左滑或点击不推丢弃单曲：永久写入全站黑名单，列表平滑上移补位并支持撤销
  void _dislikeTrackInHub(DiscoveryTrackPreview track) {
    HapticFeedback.mediumImpact();
    final pref = widget.settings.discoveryPreference;
    pref.recordDislikedTrack(
      id: track.id,
      title: track.title,
      artist: track.artist,
    );
    final song = track.toSongInfo(widget.settings.audio.defaultQuality);
    widget.onDislikeSong?.call(song);
    widget.onPreferenceChanged?.call();

    String keyOf(DiscoveryTrackPreview t) =>
        '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}';
    final targetKey = keyOf(track);

    setState(() {
      _lastDislikedPreview = track;
      _inlineBanner = '已屏蔽「${track.title}」· 全站不再推荐';
      // 同步清理当前猜你喜欢缓存与详情页预览列表，使下方歌曲立即上移补位
      if (_guessOverrideBatches.containsKey(_platform)) {
        _guessOverrideBatches[_platform] = _guessOverrideBatches[_platform]!
            .where((t) => t.id != track.id && keyOf(t) != targetKey)
            .toList();
      }
      if (_guessExtraTracks.containsKey(_platform)) {
        _guessExtraTracks[_platform] = _guessExtraTracks[_platform]!
            .where((t) => t.id != track.id && keyOf(t) != targetKey)
            .toList();
      }
      if (_detailPayload != null) {
        final filteredDetail = _detailPayload!.tracks
            .where((t) => t.id != track.id && keyOf(t) != targetKey)
            .toList();
        _detailPayload = _DetailPreviewPayload(
          id: _detailPayload!.id,
          title: _detailPayload!.title,
          subtitle: _detailPayload!.subtitle,
          badge: _detailPayload!.badge,
          gradientColors: _detailPayload!.gradientColors,
          tracks: filteredDetail,
          sourcePlaylist: _detailPayload!.sourcePlaylist,
        );
      }
    });

    if (_currentGuessTracks(_bundle.guessYouLike).length <= 3) {
      _loadMoreGuessTracks(preserveUndoBanner: true);
    }
  }

  void _undoLastDislikeInHub() {
    final track = _lastDislikedPreview;
    if (track == null) return;
    HapticFeedback.lightImpact();
    widget.settings.discoveryPreference.undoDislikedTrack(
      id: track.id,
      title: track.title,
      artist: track.artist,
    );
    final song = track.toSongInfo(widget.settings.audio.defaultQuality);
    widget.onUndoDislikeSong?.call(song);
    widget.onPreferenceChanged?.call();

    setState(() {
      if (_detailPayload != null &&
          !_detailPayload!.tracks.any((t) => t.id == track.id)) {
        _detailPayload = _DetailPreviewPayload(
          id: _detailPayload!.id,
          title: _detailPayload!.title,
          subtitle: _detailPayload!.subtitle,
          badge: _detailPayload!.badge,
          gradientColors: _detailPayload!.gradientColors,
          tracks: [track, ..._detailPayload!.tracks],
          sourcePlaylist: _detailPayload!.sourcePlaylist,
        );
      } else if (_guessOverrideBatches.containsKey(_platform)) {
        _guessOverrideBatches[_platform] = [
          track,
          ..._guessOverrideBatches[_platform]!,
        ];
      }
      _lastDislikedPreview = null;
      _inlineBanner = '已恢复「${track.title}」推荐';
    });
  }

  void _playDiscoveryTrack(
    DiscoveryTrackPreview track, {
    List<DiscoveryTrackPreview>? contextTracks,
    String? queueTitle,
  }) {
    HapticFeedback.lightImpact();
    final q = widget.settings.audio.defaultQuality;
    final list = (contextTracks != null && contextTracks.isNotEmpty)
        ? contextTracks.map((t) => t.toSongInfo(q)).toList(growable: false)
        : [track.toSongInfo(q)];
    final idx = list.indexWhere((s) => s.id == track.id);
    final title = queueTitle ?? '${_platform.shortLabel} · 推荐歌单';
    if (widget.onPlayQueue != null) {
      widget.onPlayQueue!(list, idx >= 0 ? idx : 0, title, _platform);
      setState(() => _inlineBanner = '正在播放「${track.title}」· 已加入临时播放列表 (${list.length} 首)');
    } else if (widget.onPlaySong != null) {
      widget.onPlaySong!(track.toSongInfo(q));
      setState(() => _inlineBanner = '正在播放「${track.title} - ${track.artist}」');
    } else {
      _notifyPreview('播放「${track.title} - ${track.artist}」');
    }
  }

  void _playDiscoveryList(String title, List<DiscoveryTrackPreview> tracks) {
    if (tracks.isEmpty) return;
    HapticFeedback.mediumImpact();
    final songs = tracks
        .map((t) => t.toSongInfo(widget.settings.audio.defaultQuality))
        .toList(growable: false);
    if (widget.onPlayQueue != null) {
      widget.onPlayQueue!(songs, 0, title, _platform);
      setState(() => _inlineBanner = '已载入临时播放列表「$title」（共 ${songs.length} 首）');
    } else if (widget.onPlayTrackList != null) {
      widget.onPlayTrackList!(songs);
      setState(() => _inlineBanner = '已开始播放「$title」（共 ${songs.length} 首）');
    } else {
      _playDiscoveryTrack(tracks.first);
    }
  }

  void _switchPlatform(DiscoveryPlatform next) {
    if (next == _platform) return;
    HapticFeedback.selectionClick();
    final exposedNow = _currentGuessTracks(_bundle.guessYouLike);
    if (exposedNow.isNotEmpty) {
      DiscoveryRecommendationService.recordSessionExposedTracks(
        exposedNow.take(15).map((t) => (title: t.title, artist: t.artist)),
      );
    }
    widget.settings.discoveryPreference.lastDiscoveryPlatformId = next.id;
    widget.onPreferenceChanged?.call();
    setState(() {
      _platform = next;
      _selectedPlaylistCategory = '全部';
      _detailPayload = null;
      _inlineBanner = null;
      _lastDislikedPreview = null;
    });
    _loadPlatformBundle(next, forceRefresh: false);
  }

  List<DiscoveryTrackPreview> _currentGuessTracks(GuessYouLikeFeed feed) {
    final pref = widget.settings.discoveryPreference;
    final rawPool = <DiscoveryTrackPreview>[];
    if (feed.batches.isNotEmpty) {
      final batchIndex =
          (_guessBatchByPlatform[_platform] ?? 0) % feed.batches.length;
      final base = _guessOverrideBatches[_platform] ?? feed.batches[batchIndex];
      final extra =
          _guessExtraTracks[_platform] ?? const <DiscoveryTrackPreview>[];
      rawPool.addAll(base);
      rawPool.addAll(extra);
    } else if (_guessOverrideBatches[_platform] != null) {
      rawPool.addAll(_guessOverrideBatches[_platform]!);
    }
    if (rawPool.isEmpty) return const <DiscoveryTrackPreview>[];

    // 实时按黑名单、仅看未听新歌、当前歌曲同频种子与熟悉/探索天平重排
    final filtered = [
      for (final t in rawPool)
        if (!pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist)) t,
    ];
    if (filtered.isEmpty) return const <DiscoveryTrackPreview>[];
    return DiscoveryRecommendationService.rankPreviewTracksByPreference(
      candidates: filtered,
      settings: widget.settings,
      recentlyPlayed: widget.recentlyPlayed,
      favorites: widget.favorites,
      seedSong: _useCurrentSongAsSeed ? widget.currentSong : null,
      exploreBalanceOverride: _exploreBalance,
      onlyUnheardOverride: _onlyUnheard,
      maxPerArtist: 2,
    );
  }

  void _onMainScrollForGuess() {
    if (_sectionTab != _HubSectionTab.guess || _loadingMoreGuess) return;
    if (!_mainScrollController.hasClients) return;
    final pos = _mainScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      _loadMoreGuessTracks();
    }
  }

  Future<void> _cycleGuessBatch() async {
    if (_guessRefreshLoading) return;
    HapticFeedback.lightImpact();
    setState(() {
      _guessRefreshLoading = true;
      _refreshSpinTurns += 1.0;
    });
    try {
      final cur = _currentGuessTracks(_bundle.guessYouLike);
      if (cur.isNotEmpty) {
        DiscoveryRecommendationService.recordSessionExposedTracks(
          cur.take(20).map((t) => (title: t.title, artist: t.artist)),
        );
      }
      final excludeKeys = [
        for (final t in cur) '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
      ];
      final nextPage = (_guessPageCounter[_platform] ?? 1) + 1;
      final fresh = await DiscoveryRecommendationService.fetchGuessYouLikeTracks(
        platform: _platform,
        settings: widget.settings,
        page: nextPage,
        pageSize: 30,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
        seedSong: _useCurrentSongAsSeed ? widget.currentSong : null,
        exploreBalanceOverride: _exploreBalance,
        onlyUnheardOverride: _onlyUnheard,
        excludeKeys: excludeKeys,
      );
      if (!mounted) return;
      final batches = _bundle.guessYouLike.batches;
      setState(() {
        _guessPageCounter[_platform] = nextPage + 1;
        _guessExtraTracks[_platform] = const <DiscoveryTrackPreview>[];
        if (fresh.isNotEmpty) {
          _guessOverrideBatches[_platform] = fresh;
        }
        if (batches.isNotEmpty) {
          _guessBatchByPlatform[_platform] =
              ((_guessBatchByPlatform[_platform] ?? 0) + 1) % batches.length;
        }
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _guessRefreshLoading = false);
    }
  }

  Future<void> _loadMoreGuessTracks({bool preserveUndoBanner = false}) async {
    if (_loadingMoreGuess) return;
    setState(() => _loadingMoreGuess = true);
    try {
      final cur = _currentGuessTracks(_bundle.guessYouLike);
      final excludeKeys = [
        for (final t in cur) '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
      ];
      final nextPage = _guessPageCounter[_platform] ?? 1;
      final more = await DiscoveryRecommendationService.fetchGuessYouLikeTracks(
        platform: _platform,
        settings: widget.settings,
        page: nextPage,
        pageSize: 30,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
        seedSong: _useCurrentSongAsSeed ? widget.currentSong : null,
        exploreBalanceOverride: _exploreBalance,
        onlyUnheardOverride: _onlyUnheard,
        excludeKeys: excludeKeys,
      );
      if (!mounted) return;
      if (more.isNotEmpty) {
        final feed = _bundle.guessYouLike;
        final batchIndex = (_guessBatchByPlatform[_platform] ?? 0) %
            (feed.batches.isEmpty ? 1 : feed.batches.length);
        final base = _guessOverrideBatches[_platform] ??
            (feed.batches.isEmpty ? const <DiscoveryTrackPreview>[] : feed.batches[batchIndex]);
        final baseKeys = {
          for (final t in base) '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
        };
        final prevExtra = _guessExtraTracks[_platform] ?? const <DiscoveryTrackPreview>[];
        final seen = <String>{};
        final nextExtra = <DiscoveryTrackPreview>[];
        for (final t in [...prevExtra, ...more]) {
          final k = '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}';
          if (baseKeys.contains(k) || !seen.add(k)) continue;
          nextExtra.add(t);
        }
        setState(() {
          _guessExtraTracks[_platform] = nextExtra;
          _guessPageCounter[_platform] = nextPage + 1;
        });
        if (!preserveUndoBanner || _lastDislikedPreview == null) {
          _notifyPreview(
            '「猜你喜欢」已追加至 ${base.length + nextExtra.length} 首，下滑到底可继续无限扩充',
          );
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingMoreGuess = false);
    }
  }

  Future<void> _openDetail(_DetailPreviewPayload payload) async {
    HapticFeedback.selectionClick();
    final pref = widget.settings.discoveryPreference;
    final cleanTracks = [
      for (final t in payload.tracks)
        if (!pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist)) t,
    ];
    final initialPayload = _DetailPreviewPayload(
      id: payload.id,
      title: payload.title,
      subtitle: payload.subtitle,
      badge: payload.badge,
      gradientColors: payload.gradientColors,
      tracks: cleanTracks,
      sourcePlaylist: payload.sourcePlaylist,
    );
    setState(() {
      _detailPayload = initialPayload;
      _isExpandingDetailPlaylist =
          payload.sourcePlaylist != null && cleanTracks.length < 15;
    });

    // 若为甄选推荐歌单且内置示例曲目不足 15 首，自动结合口味画像扩充完整高品质歌单
    if (payload.sourcePlaylist != null && cleanTracks.length < 15) {
      final expanded =
          await DiscoveryRecommendationService.fetchCuratedPlaylistTracks(
            playlist: payload.sourcePlaylist!,
            settings: widget.settings,
            recentlyPlayed: widget.recentlyPlayed,
            favorites: widget.favorites,
            limit: 40,
          );
      if (!mounted || _detailPayload?.id != payload.id) return;
      setState(() {
        _isExpandingDetailPlaylist = false;
        if (expanded.length > cleanTracks.length) {
          _detailPayload = _DetailPreviewPayload(
            id: payload.id,
            title: payload.title,
            subtitle:
                '${payload.sourcePlaylist!.subtitle} · 智能严选 ${expanded.length} 首',
            badge: payload.badge,
            gradientColors: payload.gradientColors,
            tracks: expanded,
            sourcePlaylist: payload.sourcePlaylist,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final sheetHeight = (screenSize.height * 0.90).clamp(440.0, 900.0);
    final brandColor = widget.settings.globalFixedThemeEnabled
        ? widget.settings.themePreset.accentColor
        : _platform.brandColor;

    return Theme(
      data: kLightDialogTheme.copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: brandColor,
          brightness: Brightness.light,
        ),
      ),
      child: Container(
        key: const ValueKey('recommendation_hub_sheet'),
        height: sheetHeight,
        decoration: const BoxDecoration(
          color: _bgSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4.5,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD9E6),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              _buildHeader(brandColor),
              if (_detailPayload == null) ...[
                _buildPlatformSwitcher(brandColor),
                const SizedBox(height: 8),
                _buildSectionTabBar(brandColor),
              ],
              if (_inlineBanner != null) _buildInlineBanner(brandColor),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _detailPayload != null
                      ? _buildDetailPreview(_detailPayload!, brandColor)
                      : _buildMainFeed(brandColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(Color brandColor) {
    final inDetail = _detailPayload != null;
    final bool isNarrow = MediaQuery.sizeOf(context).width < 360;
    final headerBtnStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size(34, 34),
      padding: EdgeInsets.zero,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isNarrow ? 12 : 18,
        10,
        isNarrow ? 6 : 10,
        8,
      ),
      child: Row(
        children: [
          if (inDetail)
            IconButton(
              style: headerBtnStyle,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              tooltip: '返回推荐广场',
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() => _detailPayload = null);
              },
              icon: const Icon(Icons.arrow_back_ios_new_rounded, color: _inkPrimary, size: 18),
            )
          else
            AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              width: isNarrow ? 34 : 38,
              height: isNarrow ? 34 : 38,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: _platform.accentGradient,
                ),
                borderRadius: BorderRadius.circular(13),
                boxShadow: [
                  BoxShadow(
                    color: brandColor.withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 20),
            ),
          SizedBox(width: isNarrow ? 8 : 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        inDetail ? _detailPayload!.title : '享乐 · 发现推荐',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _inkPrimary,
                          fontSize: isNarrow ? 15.5 : 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (!inDetail) ...[
                      SizedBox(width: isNarrow ? 5 : 7),
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isNarrow ? 6 : 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: brandColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: brandColor.withValues(alpha: 0.35)),
                        ),
                        child: Text(
                          _isLoadingLive ? '同步中' : '实时推荐',
                          style: TextStyle(
                            color: brandColor,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  inDetail
                      ? _detailPayload!.subtitle
                      : '${_platform.label} · ${_platform.tagline}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (!inDetail)
            IconButton(
              style: headerBtnStyle,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              tooltip: '刷新当前平台推荐',
              onPressed: _isLoadingLive
                  ? null
                  : () => _loadPlatformBundle(_platform, forceRefresh: true),
              icon: Icon(
                _isLoadingLive ? Icons.sync_rounded : Icons.refresh_rounded,
                color: brandColor,
                size: 20,
              ),
            ),
          IconButton(
            style: headerBtnStyle,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: _inkSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildPlatformSwitcher(Color brandColor) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        controller: _platformScrollController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: DiscoveryPlatform.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final p = DiscoveryPlatform.values[index];
          final active = p == _platform;
          return GestureDetector(
            key: ValueKey('rec_platform_${p.id}'),
            onTap: () => _switchPlatform(p),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                gradient: active
                    ? LinearGradient(colors: p.accentGradient)
                    : null,
                color: active ? null : _cardBg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active ? Colors.transparent : _borderSoft,
                ),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: p.brandColor.withValues(alpha: 0.28),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active ? Colors.white : p.brandColor,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    p.shortLabel,
                    style: TextStyle(
                      color: active ? Colors.white : _inkPrimary,
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                  if (_isPlatformAccountConnected(p)) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.verified_rounded,
                      size: 12,
                      color: active
                          ? Colors.white.withValues(alpha: 0.92)
                          : p.brandColor,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSectionTabBar(Color brandColor) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _HubSectionTab.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final tab = _HubSectionTab.values[i];
          final active = tab == _sectionTab;
          return GestureDetector(
            key: ValueKey('rec_section_${tab.name}'),
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _sectionTab = tab);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: active ? brandColor.withValues(alpha: 0.14) : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: active ? brandColor.withValues(alpha: 0.35) : Colors.transparent,
                ),
              ),
              child: Text(
                tab.label,
                style: TextStyle(
                  color: active ? brandColor : _inkSecondary,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildInlineBanner(Color brandColor) {
    final canUndo = _lastDislikedPreview != null;
    final bannerColor = canUndo ? const Color(0xFFE11D48) : brandColor;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: bannerColor.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: bannerColor.withValues(alpha: 0.26)),
        ),
        child: Row(
          children: [
            Icon(
              canUndo ? Icons.heart_broken_rounded : Icons.info_outline_rounded,
              size: 15,
              color: bannerColor,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                _inlineBanner ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _inkPrimary.withValues(alpha: 0.90),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (canUndo) ...[
              const SizedBox(width: 6),
              GestureDetector(
                key: const ValueKey('hub_undo_dislike_btn'),
                onTap: _undoLastDislikeInHub,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: bannerColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    '撤销',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            GestureDetector(
              onTap: () => setState(() {
                _inlineBanner = null;
                _lastDislikedPreview = null;
              }),
              child: const Icon(Icons.close_rounded, size: 15, color: _inkSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMainFeed(Color brandColor) {
    final bundle = _bundle;
    final showDaily = _sectionTab == _HubSectionTab.all || _sectionTab == _HubSectionTab.daily;
    final showGuess = _sectionTab == _HubSectionTab.all || _sectionTab == _HubSectionTab.guess;
    final showCharts = _sectionTab == _HubSectionTab.all || _sectionTab == _HubSectionTab.charts;
    final showPlaylists =
        _sectionTab == _HubSectionTab.all || _sectionTab == _HubSectionTab.playlists;

    final double feedHorizontalPadding =
        MediaQuery.sizeOf(context).width < 360 ? 10 : 16;

    return ListView(
      key: ValueKey('rec_feed_${_platform.id}_${_sectionTab.name}'),
      controller: _mainScrollController,
      padding: EdgeInsets.fromLTRB(
        feedHorizontalPadding,
        12,
        feedHorizontalPadding,
        28,
      ),
      physics: const BouncingScrollPhysics(),
      children: [
        if (showDaily) ...[
          _buildDailyRecommendCard(bundle.dailyRecommend, brandColor),
          const SizedBox(height: 14),
        ],
        if (showGuess) ...[
          _buildGuessYouLikeCard(bundle.guessYouLike, brandColor),
          const SizedBox(height: 16),
        ],
        if (showCharts) ...[
          _buildSectionHeader(
            title: '${_platform.shortLabel} · 权威排行榜',
            subtitle: '切换上方平台可浏览对应官方榜单',
            accent: brandColor,
          ),
          const SizedBox(height: 10),
          _buildChartsSection(bundle.charts),
          const SizedBox(height: 18),
        ],
        if (showPlaylists) ...[
          _buildSectionHeader(
            title: '${_platform.shortLabel} · 甄选推荐歌单',
            subtitle: '按听歌场景与无损音质精选',
            accent: brandColor,
          ),
          const SizedBox(height: 8),
          _buildPlaylistCategoryChips(brandColor),
          const SizedBox(height: 10),
          _buildPlaylistGrid(bundle.playlists, brandColor),
        ],
      ],
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required String subtitle,
    required Color accent,
  }) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            color: accent,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: _inkPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(color: _inkSecondary, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDailyRecommendCard(DailyRecommendCard daily, Color brandColor) {
    final now = DateTime.now();
    const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
    final monthStr = months[(now.month - 1).clamp(0, 11)];
    final dayStr = now.day.toString().padLeft(2, '0');

    return GestureDetector(
      onTap: () => _openDetail(
        _DetailPreviewPayload(
          id: 'daily_${daily.platform.id}',
          title: daily.title,
          subtitle: '${daily.subtitle} · ${daily.moodNote}',
          badge: '${daily.platform.shortLabel} 每日推荐',
          gradientColors: daily.platform.accentGradient,
          tracks: daily.tracks,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              daily.platform.accentGradient.first,
              daily.platform.accentGradient.last,
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: brandColor.withValues(alpha: 0.25),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            // 今日日历徽章
            Container(
              width: 66,
              height: 74,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    monthStr,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                  Text(
                    dayStr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      height: 1.05,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '每日推荐 · ${daily.trackCount} 首',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    daily.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    daily.moodNote,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.90),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Builder(
              builder: (context) {
                final isDailyQueueActive = _playback.activeQueueTitle == daily.title ||
                    (_playback.activeQueueTitle.contains(daily.platform.shortLabel) &&
                        _playback.activeQueueTitle.contains('每日') &&
                        daily.tracks.any(_playback.matchesTrack));
                final isDailyPlaying = isDailyQueueActive && _playback.isPlaying;
                return GestureDetector(
                  onTap: () {
                    if (isDailyQueueActive && widget.onTogglePlayPause != null) {
                      HapticFeedback.lightImpact();
                      widget.onTogglePlayPause!();
                    } else {
                      _playDiscoveryList(daily.title, daily.tracks);
                    }
                  },
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Icon(
                      isDailyPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: brandColor,
                      size: 28,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuessYouLikeCard(GuessYouLikeFeed feed, Color brandColor) {
    final tracks = _currentGuessTracks(feed);
    final bool isNarrow = MediaQuery.sizeOf(context).width < 360;

    return Container(
      padding: EdgeInsets.all(isNarrow ? 10 : 14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _borderSoft),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1E3A5F).withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: brandColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '猜你喜欢${tracks.length}首',
                  style: TextStyle(
                    color: brandColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  feed.radarTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _inkPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: _guessRefreshLoading ? null : _cycleGuessBatch,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedRotation(
                        turns: _refreshSpinTurns,
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeOutCubic,
                        child: Icon(Icons.refresh_rounded, size: 15, color: brandColor),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _guessRefreshLoading ? '刷新中…' : '换一批',
                        style: TextStyle(
                          color: brandColor,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: feed.dnaTags
                .map(
                  (tag) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F6FB),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '# $tag',
                      style: const TextStyle(
                        color: _inkSecondary,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 8),
          _buildSmartPreferenceBar(brandColor),
          const SizedBox(height: 10),
          ...tracks.map(
            (t) => _buildTrackRow(
              t,
              brandColor,
              contextTracks: tracks,
              queueTitle: '${feed.radarTitle}猜你喜欢',
              allowSwipeDislike: true,
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _loadingMoreGuess ? null : _loadMoreGuessTracks,
              icon: Icon(
                _loadingMoreGuess ? Icons.sync_rounded : Icons.all_inclusive_rounded,
                size: 16,
                color: brandColor,
              ),
              label: Text(
                _loadingMoreGuess ? '正在加载同风格好歌…' : '继续加载更多（无限流 · 无上限）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: brandColor,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '左滑单曲不再推荐并自动上移补位 · 与律动空间双向同步口味记忆',
            style: TextStyle(color: _inkSecondary, fontSize: 10.5),
          ),
        ],
      ),
    );
  }

  /// 与侧滑栏《享乐 · 律动空间》双向同步的智能口味天平 + 未听新歌过滤 + 当前播放单曲同频延伸
  Widget _buildSmartPreferenceBar(Color brandColor) {
    final familiarPct = ((1.0 - _exploreBalance) * 100).round();
    final explorePct = 100 - familiarPct;
    final pref = widget.settings.discoveryPreference;
    final dislikedCount = pref.dislikedTrackCount;
    final curSong = widget.currentSong;

    return Container(
      key: const ValueKey('hub_smart_taste_bar'),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF6FAFD),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: _borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 14, color: brandColor),
              const SizedBox(width: 5),
              Text(
                '熟悉偏好 $familiarPct%',
                style: const TextStyle(
                  color: _inkPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: brandColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '双向记忆',
                  style: TextStyle(
                    color: brandColor,
                    fontSize: 9.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '探索新声 $explorePct%',
                style: TextStyle(
                  color: brandColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: brandColor,
              inactiveTrackColor: brandColor.withValues(alpha: 0.18),
              thumbColor: brandColor,
              trackHeight: 3.0,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.0),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 11.0),
            ),
            child: Slider(
              key: const ValueKey('hub_explore_balance_slider'),
              value: _exploreBalance,
              onChanged: (v) {
                setState(() => _exploreBalance = v);
                widget.settings.discoveryPreference.exploreBalance = v;
                widget.onPreferenceChanged?.call();
              },
              onChangeEnd: (v) {
                final fam = ((1.0 - v) * 100).round();
                _notifyPreview('已同步口味记忆：熟悉 $fam% / 探索 ${100 - fam}%');
              },
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              GestureDetector(
                key: const ValueKey('hub_only_unheard_chip'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  final next = !_onlyUnheard;
                  setState(() => _onlyUnheard = next);
                  widget.settings.discoveryPreference.onlyUnheardInDiscovery =
                      next;
                  widget.onPreferenceChanged?.call();
                  _notifyPreview(
                    next ? '已开启「仅看未听新歌」· 自动隐藏已收藏与常听熟曲' : '已恢复展示熟悉与新声完整混合池',
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: _onlyUnheard ? brandColor : Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _onlyUnheard ? brandColor : _borderSoft,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _onlyUnheard
                            ? Icons.explore_rounded
                            : Icons.explore_outlined,
                        size: 12,
                        color: _onlyUnheard ? Colors.white : _inkSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '仅看未听新歌',
                        style: TextStyle(
                          color: _onlyUnheard ? Colors.white : _inkPrimary,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (curSong != null)
                GestureDetector(
                  key: const ValueKey('hub_seed_song_chip'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    final next = !_useCurrentSongAsSeed;
                    setState(() => _useCurrentSongAsSeed = next);
                    if (next) {
                      _notifyPreview('正在围绕当前播放《${curSong.title}》延伸同频推荐');
                      _cycleGuessBatch();
                    } else {
                      _notifyPreview('已切回全量个人听歌画像推荐');
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _useCurrentSongAsSeed ? brandColor : Colors.white,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _useCurrentSongAsSeed ? brandColor : _borderSoft,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.hub_rounded,
                          size: 12,
                          color: _useCurrentSongAsSeed ? Colors.white : brandColor,
                        ),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 148),
                          child: Text(
                            '按《${curSong.title}》同频延伸',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _useCurrentSongAsSeed
                                  ? Colors.white
                                  : _inkPrimary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (dislikedCount > 0)
                GestureDetector(
                  key: const ValueKey('hub_clear_disliked_chip'),
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    pref.dislikedSongIds.clear();
                    pref.dislikedTrackKeys.clear();
                    pref.dislikedArtistCounts.clear();
                    widget.onPreferenceChanged?.call();
                    setState(() => _lastDislikedPreview = null);
                    _notifyPreview('已清空 $dislikedCount 首不感兴趣屏蔽记录');
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF1F2),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFFFECDD3)),
                    ),
                    child: Text(
                      '已屏蔽 $dislikedCount 首 · 重置',
                      style: const TextStyle(
                        color: Color(0xFFE11D48),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrackRow(
    DiscoveryTrackPreview track,
    Color brandColor, {
    List<DiscoveryTrackPreview>? contextTracks,
    String? queueTitle,
    bool allowSwipeDislike = false,
  }) {
    final liked = _isTrackLiked(track);
    final isCurrentTrack = _playback.matchesTrack(track);
    final isThisPlaying = isCurrentTrack && _playback.isPlaying;
    final bool isNarrow = MediaQuery.sizeOf(context).width < 360;
    final double iconSize = isNarrow ? 34 : 40;
    final double actionBtnWidth = isNarrow ? 28 : 30;
    final actionBtnStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: Size(actionBtnWidth, 32),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
    );
    final rowBody = InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        if (isCurrentTrack && widget.onTogglePlayPause != null) {
          HapticFeedback.lightImpact();
          widget.onTogglePlayPause!();
        } else {
          _playDiscoveryTrack(
            track,
            contextTracks: contextTracks,
            queueTitle: queueTitle,
          );
        }
      },
      child: Container(
        decoration: isCurrentTrack
            ? BoxDecoration(
                color: brandColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
              )
            : null,
        padding: EdgeInsets.symmetric(
          vertical: 7,
          horizontal: isNarrow ? 2 : 4,
        ),
        child: Row(
          children: [
            Container(
              width: iconSize,
              height: iconSize,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isCurrentTrack
                      ? [brandColor, brandColor.withValues(alpha: 0.78)]
                      : [
                          brandColor.withValues(alpha: 0.16),
                          brandColor.withValues(alpha: 0.06),
                        ],
                ),
                borderRadius: BorderRadius.circular(isNarrow ? 10 : 12),
              ),
              child: Icon(
                isThisPlaying
                    ? Icons.graphic_eq_rounded
                    : (isCurrentTrack ? Icons.pause_rounded : Icons.music_note_rounded),
                color: isCurrentTrack ? Colors.white : brandColor,
                size: isNarrow ? 18 : 20,
              ),
            ),
            SizedBox(width: isNarrow ? 8 : 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (isCurrentTrack) ...[
                        Icon(
                          isThisPlaying
                              ? Icons.equalizer_rounded
                              : Icons.pause_circle_outline_rounded,
                          color: brandColor,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          track.title,
                          key: ValueKey('hub_track_title_${track.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isCurrentTrack ? brandColor : _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: isCurrentTrack ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: brandColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          track.qualityBadge,
                          style: TextStyle(
                            color: brandColor,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '${track.artist} · ${track.reasonTag}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _inkSecondary, fontSize: 11),
                        ),
                      ),
                      if (track.durationLabel.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          track.durationLabel,
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            if (widget.onEnqueueNextSong != null)
              IconButton(
                key: ValueKey('hub_enqueue_next_${track.id}'),
                style: actionBtnStyle,
                tooltip: '下一首播放',
                constraints: BoxConstraints(
                  minWidth: actionBtnWidth,
                  minHeight: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: () {
                  HapticFeedback.lightImpact();
                  final song =
                      track.toSongInfo(widget.settings.audio.defaultQuality);
                  widget.onEnqueueNextSong!(song);
                  _notifyPreview('已加入下一首播放：「${track.title}」');
                },
                icon: const Icon(
                  Icons.playlist_play_rounded,
                  color: _inkSecondary,
                  size: 19,
                ),
              ),
            IconButton(
              style: actionBtnStyle,
              constraints: BoxConstraints(
                minWidth: actionBtnWidth,
                minHeight: 32,
              ),
              padding: EdgeInsets.zero,
              onPressed: () {
                HapticFeedback.lightImpact();
                setState(() {
                  if (liked) {
                    _likedTrackIds.remove(track.id);
                  } else {
                    _likedTrackIds.add(track.id);
                  }
                });
                widget.onToggleFavoriteSong
                    ?.call(track.toSongInfo(widget.settings.audio.defaultQuality));
              },
              icon: Icon(
                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: liked ? const Color(0xFFFF4D6D) : _inkSecondary,
                size: 17.5,
              ),
            ),
            if (allowSwipeDislike)
              IconButton(
                key: ValueKey('hub_dislike_btn_${track.id}'),
                style: actionBtnStyle,
                tooltip: '不感兴趣（不再推荐）',
                constraints: BoxConstraints(
                  minWidth: actionBtnWidth,
                  minHeight: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => _dislikeTrackInHub(track),
                icon: Icon(
                  Icons.heart_broken_outlined,
                  color: _inkSecondary.withValues(alpha: 0.72),
                  size: 16,
                ),
              ),
          ],
        ),
      ),
    );

    if (!allowSwipeDislike) return rowBody;

    return Dismissible(
      key: ValueKey('hub_track_dismiss_${track.id}'),
      direction: DismissDirection.endToStart,
      movementDuration: const Duration(milliseconds: 220),
      resizeDuration: const Duration(milliseconds: 220),
      onDismissed: (_) => _dislikeTrackInHub(track),
      background: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.centerRight,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFF758F), Color(0xFFE11D48)],
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.heart_broken_rounded, color: Colors.white, size: 16),
            SizedBox(width: 5),
            Text(
              '丢掉 · 下次不再推荐',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      child: rowBody,
    );
  }

  Widget _buildChartsSection(List<PlatformChartItem> charts) {
    return SizedBox(
      height: 174,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: charts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final chart = charts[index];
          return GestureDetector(
            onTap: () => _openDetail(
              _DetailPreviewPayload(
                id: chart.id,
                title: chart.name,
                subtitle: '${chart.platform.label} · ${chart.updateFrequency} · ${chart.playCountLabel} 播放',
                badge: '官方排行榜',
                gradientColors: chart.gradientColors,
                tracks: chart.topTracks,
              ),
            ),
            child: Container(
              width: 248,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _borderSoft),
                boxShadow: [
                  BoxShadow(
                    color: chart.gradientColors.first.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: chart.gradientColors),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          chart.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        chart.updateFrequency,
                        style: const TextStyle(color: _inkSecondary, fontSize: 10.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...chart.topTracks.take(3).toList().asMap().entries.map((entry) {
                    final rank = entry.key + 1;
                    final t = entry.value;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 18,
                            child: Text(
                              '$rank',
                              style: TextStyle(
                                color: rank == 1
                                    ? chart.gradientColors.first
                                    : _inkSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              '${t.title} - ${t.artist}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _inkPrimary,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (t.trendLabel != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: chart.gradientColors.first.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                t.trendLabel!,
                                style: TextStyle(
                                  color: chart.gradientColors.first,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                  const Spacer(),
                  Row(
                    children: [
                      const Icon(Icons.headphones_rounded, size: 12, color: _inkSecondary),
                      const SizedBox(width: 4),
                      Text(
                        chart.playCountLabel,
                        style: const TextStyle(color: _inkSecondary, fontSize: 10.5),
                      ),
                      const Spacer(),
                      Text(
                        '查看完整榜单 ›',
                        style: TextStyle(
                          color: chart.gradientColors.first,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlaylistCategoryChips(Color brandColor) {
    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: DiscoveryUiRepository.playlistCategories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final cat = DiscoveryUiRepository.playlistCategories[i];
          final active = cat == _selectedPlaylistCategory;
          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _selectedPlaylistCategory = cat);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: active ? brandColor : _cardBg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: active ? brandColor : _borderSoft),
              ),
              child: Text(
                cat,
                style: TextStyle(
                  color: active ? Colors.white : _inkSecondary,
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlaylistGrid(List<CuratedPlaylistCard> allPlaylists, Color brandColor) {
    final filtered = _selectedPlaylistCategory == '全部'
        ? allPlaylists
        : allPlaylists.where((p) => p.category == _selectedPlaylistCategory).toList();
    final list = filtered.isEmpty ? allPlaylists : filtered;

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: list.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.86,
      ),
      itemBuilder: (context, i) {
        final pl = list[i];
        return GestureDetector(
          key: ValueKey('rec_playlist_card_${pl.id}'),
          onTap: () => _openDetail(
            _DetailPreviewPayload(
              id: pl.id,
              title: pl.title,
              subtitle: '${pl.subtitle} · 共 ${pl.trackCount} 首',
              badge: '${pl.platform.shortLabel} · ${pl.category}',
              gradientColors: pl.gradientColors,
              tracks: pl.tracks,
              sourcePlaylist: pl,
            ),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _borderSoft),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF1E3A5F).withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: pl.gradientColors,
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // 封面背景图（优先使用歌单内曲目真实封面，否则使用内置氛围底图叠加主题渐变）
                          Builder(
                            builder: (context) {
                              String? coverUrl;
                              for (final t in pl.tracks) {
                                final u = t.coverUri?.trim();
                                if (u != null && u.startsWith('http')) {
                                  coverUrl = u;
                                  break;
                                }
                              }
                              if (coverUrl != null) {
                                return Image.network(
                                  coverUrl,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Image.asset(
                                    'assets/images/sky_bg.png',
                                    fit: BoxFit.cover,
                                    color: pl.gradientColors.first.withValues(alpha: 0.45),
                                    colorBlendMode: BlendMode.softLight,
                                  ),
                                );
                              }
                              return Image.asset(
                                'assets/images/sky_bg.png',
                                fit: BoxFit.cover,
                                color: pl.gradientColors.first.withValues(alpha: 0.48),
                                colorBlendMode: BlendMode.softLight,
                              );
                            },
                          ),
                          // 渐变遮罩，确保角标与文字清晰可读
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  pl.gradientColors.first.withValues(alpha: 0.35),
                                  Colors.black.withValues(alpha: 0.48),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Stack(
                              children: [
                                Positioned(
                                  right: -12,
                                  bottom: -12,
                                  child: Icon(
                                    pl.icon,
                                    size: 72,
                                    color: Colors.white.withValues(alpha: 0.16),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.topRight,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.32),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 11),
                                        Text(
                                          pl.playCountLabel,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.bottomLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.28),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${pl.trackCount} 首',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.bottomRight,
                                  child: GestureDetector(
                                    key: ValueKey('hub_quick_play_pl_${pl.id}'),
                                    onTap: () async {
                                      HapticFeedback.mediumImpact();
                                      final expanded =
                                          await DiscoveryRecommendationService
                                              .fetchCuratedPlaylistTracks(
                                                playlist: pl,
                                                settings: widget.settings,
                                                recentlyPlayed:
                                                    widget.recentlyPlayed,
                                                favorites: widget.favorites,
                                                limit: 40,
                                              );
                                      if (!mounted) return;
                                      _playDiscoveryList(
                                        pl.title,
                                        expanded.isNotEmpty
                                            ? expanded
                                            : pl.tracks,
                                      );
                                    },
                                    child: Container(
                                      width: 30,
                                      height: 30,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.play_arrow_rounded,
                                        color: pl.gradientColors.first,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pl.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        pl.category,
                        style: TextStyle(
                          color: brandColor,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailPreview(_DetailPreviewPayload payload, Color brandColor) {
    final collected = widget.isPlaylistSavedInLibrary != null
        ? widget.isPlaylistSavedInLibrary!(payload.id, payload.title)
        : _collectedIds.contains(payload.id);
    return ListView(
      key: ValueKey('rec_detail_${payload.id}'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      physics: const BouncingScrollPhysics(),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: payload.gradientColors,
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  payload.badge,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                payload.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                payload.subtitle,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.88),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: payload.gradientColors.first,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      onPressed: () => _playDiscoveryList(payload.title, payload.tracks),
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text(
                        '播放全部',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonalIcon(
                    key: const ValueKey('hub_save_playlist_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.22),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      if (widget.onSavePlaylistToLibrary != null) {
                        final songs = payload.tracks
                            .map(
                              (t) => t.toSongInfo(
                                widget.settings.audio.defaultQuality,
                              ),
                            )
                            .toList(growable: false);
                        final nowSaved = widget.onSavePlaylistToLibrary!(
                          payload.id,
                          payload.title,
                          payload.subtitle,
                          songs,
                        );
                        setState(() {
                          if (nowSaved) {
                            _collectedIds.add(payload.id);
                            _inlineBanner =
                                '已保存歌单「${payload.title}」（${songs.length} 首）至我的歌单';
                          } else {
                            _collectedIds.remove(payload.id);
                            _inlineBanner = '已从我的歌单移除「${payload.title}」';
                          }
                        });
                      } else {
                        setState(() {
                          if (collected) {
                            _collectedIds.remove(payload.id);
                          } else {
                            _collectedIds.add(payload.id);
                          }
                        });
                      }
                    },
                    icon: Icon(
                      collected ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
                      size: 18,
                    ),
                    label: Text(collected ? '已入库歌单' : '收藏歌单'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _borderSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _isExpandingDetailPlaylist
                            ? '正在按你的口味扩充高品质曲目…'
                            : '精选曲目列表（共 ${payload.tracks.length} 首 · 左滑单曲可屏蔽）',
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (_isExpandingDetailPlaylist)
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: brandColor,
                        ),
                      ),
                  ],
                ),
              ),
              ...payload.tracks.map(
                (t) => _buildTrackRow(
                  t,
                  brandColor,
                  contextTracks: payload.tracks,
                  queueTitle: payload.title,
                  allowSwipeDislike: true,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DetailPreviewPayload {
  const _DetailPreviewPayload({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.gradientColors,
    required this.tracks,
    this.sourcePlaylist,
  });

  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final List<Color> gradientColors;
  final List<DiscoveryTrackPreview> tracks;
  final CuratedPlaylistCard? sourcePlaylist;
}
