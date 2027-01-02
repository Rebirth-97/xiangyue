import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../core/spotlight/spotlight_config.dart';
import '../core/spotlight/targets/target_registry.dart';
import '../features/onboarding/guides/immersion_drawer_guide.dart';
import '../models/discovery_ui_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/discovery_recommendation_service_web.dart'
    if (dart.library.io) '../services/discovery_recommendation_service_io.dart';
import '../services/mood_theme_engine.dart';

/// IP 角色同侧自动联动的《享乐 · 律动空间》沉浸侧滑界面。
///
/// - 按住底部 IP 角色头部向屏幕中间滑动即可跟手展开（左 IP 向右滑出左抽屉，右 IP 向左滑出右抽屉）；
/// - 内部提供「享乐沉浸流（6 大模式 2×3 等宽排布 + 上下滑切歌实播）」与「分类 · 模式探索（睡眠定时渐弱停播 + 多维分类）」。
class ImmersionSideDrawer extends StatefulWidget {
  const ImmersionSideDrawer({
    super.key,
    required this.isFromRight,
    required this.palette,
    required this.settings,
    required this.onClose,
    this.isPlayingFromSideDrawer = false,
    this.hasExternalActivePlayback = false,
    this.initialMode = VibePlayMode.familiar,
    this.initialTracks,
    this.initialCategoryGroup,
    this.initialCategoryTile,
    this.onVibeFeedChanged,
    this.onCategorySubsetChanged,
    this.onResumeCurrentSong,
    this.recentlyPlayed = const [],
    this.favorites = const [],
    this.currentSong,
    this.isPlaying = false,
    this.currentPosition = Duration.zero,
    this.totalDuration = Duration.zero,
    this.activeSleepTimerLabel = '关闭',
    this.activeScheduledTimerSummary,
    this.onOpenScheduledTimerCenter,
    this.onOpenSongRecognition,
    this.onTogglePlayPause,
    this.onSeekFraction,
    this.onPlayQueue,
    this.onPlaySong,
    this.onToggleFavoriteSong,
    this.onCollectSong,
    this.isSongCollected,
    this.onSelectSleepTimer,
    this.onPreviewNotice,
    this.onAppendQueueSongs,
    this.onSelectSpatialEqPreset,
    this.onDislikeSong,
    this.onUndoDislikeSong,
    this.onPreferenceChanged,
  });

  /// `false` = IP 在左，从左滑出；`true` = IP 在右，从右滑出
  final bool isFromRight;
  final MoodPalette palette;
  final PlayerSettings settings;
  final VoidCallback onClose;
  final bool isPlayingFromSideDrawer;
  final bool hasExternalActivePlayback;
  final VibePlayMode initialMode;
  final List<VibeFlowTrackItem>? initialTracks;
  final MusicCategoryGroup? initialCategoryGroup;
  final MusicCategoryTile? initialCategoryTile;
  final void Function(VibePlayMode mode, List<VibeFlowTrackItem> tracks)? onVibeFeedChanged;
  final void Function(MusicCategoryGroup? group, MusicCategoryTile? tile)? onCategorySubsetChanged;
  final VoidCallback? onResumeCurrentSong;
  final List<SongInfo> recentlyPlayed;
  final List<SongInfo> favorites;
  final SongInfo? currentSong;
  final bool isPlaying;
  final Duration currentPosition;
  final Duration totalDuration;
  final String activeSleepTimerLabel;
  final String? activeScheduledTimerSummary;
  final VoidCallback? onOpenScheduledTimerCenter;
  final VoidCallback? onOpenSongRecognition;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<double>? onSeekFraction;
  final void Function(
    List<SongInfo> songs,
    int initialIndex,
    String queueTitle,
    String modeBadgeLabel,
  )? onPlayQueue;
  final ValueChanged<SongInfo>? onPlaySong;
  final ValueChanged<SongInfo>? onToggleFavoriteSong;
  final Future<bool> Function(SongInfo song)? onCollectSong;
  final bool Function(String songId)? isSongCollected;
  final ValueChanged<String>? onSelectSleepTimer;
  final ValueChanged<String>? onPreviewNotice;
  final void Function(List<SongInfo> moreSongs)? onAppendQueueSongs;
  final ValueChanged<String>? onSelectSpatialEqPreset;
  final ValueChanged<SongInfo>? onDislikeSong;
  final ValueChanged<SongInfo>? onUndoDislikeSong;
  final VoidCallback? onPreferenceChanged;

  @override
  State<ImmersionSideDrawer> createState() => _ImmersionSideDrawerState();
}

class _ImmersionSideDrawerState extends State<ImmersionSideDrawer>
    with TickerProviderStateMixin {
  late final PageController _vibePageController;
  late final AnimationController _vinylController;
  late final AnimationController _cardHorizontalAnimController;
  late final AnimationController _bottomShiftUpController;

  /// 0 = 享乐沉浸流；1 = 分类 · 模式探索
  int _activeTab = 0;
  VibePlayMode _selectedMode = VibePlayMode.familiar;
  bool _isPreviewPlaying = true;
  int _currentVibeIndex = 0;
  double _exploreBalance = 0.42; // 0 = 极度熟悉，1 = 极度探索
  bool _isDraggingExploreSlider = false;
  String _selectedEqPreset = DiscoveryUiRepository.spatialEqPresets.first;
  late String _selectedSleepTimer;
  final Set<String> _likedVibeIds = {};
  final Set<String> _savedVibeIds = {};
  final Set<String> _selectedCategoryIds = {'mood_healing', 'audio_hires'};
  bool _showHotCommentBubble = false;
  String? _statusHint;
  String? _loadingCategoryId;
  bool _isSyncingPageProgrammatically = false;
  String? _switchingToTrackId;
  bool _hasPromptedPlayOnOpen = false;
  List<VibeFlowTrackItem> _liveTracks = DiscoveryUiRepository.vibeFlowTracks;
  bool _isLoadingMoreVibe = false;
  int _vibeFeedPage = 0;
  int _vibeFeedLoadSeq = 0;
  MusicCategoryTile? _activeCategoryTile;
  MusicCategoryGroup? _activeCategoryGroup;
  int _categoryPage = 0;
  final GlobalKey _guideSegmentSwitchKey = GlobalKey();
  final GlobalKey _guideModeGridKey = GlobalKey();
  final GlobalKey _guideVibeDeckKey = GlobalKey();
  final GlobalKey _guideVibeDiscKey = GlobalKey();
  bool _loadingMoreCategory = false;
  final List<SongInfo> _categoryLoadedSongs = [];

  // 沉浸流卡片左滑丢弃（不喜欢）+ 底部卡片自动向上补位状态
  double _cardDragDx = 0.0;
  double _discDragStartGlobalX = 0.0;
  double _discDragStartCardDx = 0.0;
  double _cardAnimStartDx = 0.0;
  double _cardAnimTargetDx = 0.0;
  double _rightDrawerCloseDragAccum = 0.0;
  bool _hasTriggeredDislikeThresholdHaptic = false;
  bool _isDismissingCard = false;
  String? _shiftingUpTrackId;
  double _shiftUpFromOffset = 108.0;
  VibeFlowTrackItem? _lastDislikedItem;
  int _lastDislikedIndex = 0;

  // 缓存「分类 · 模式探索」视图的算法分析与推荐结果，避免主播放器 250ms 进度刷新导致滚屏掉帧
  String _cachedExploreSig = '';
  ({
    int learnedTrackCount,
    List<String> topTags,
    int dislikedCount,
    String personaHeadline,
  })? _cachedTasteSummary;
  UserListeningAlgorithmReport? _cachedAlgoReport;
  List<({
    MusicCategoryGroup group,
    MusicCategoryTile tile,
    int matchPercent,
    String badge,
  })> _cachedSmartRecs = const [];

  static const int _autoLoadMoreRemainingThreshold = 8;

  List<VibeFlowTrackItem> get _tracks => _liveTracks;

  int _findMatchingTrackIndex(List<VibeFlowTrackItem> list, SongInfo? song) {
    if (song == null) return -1;
    final byId = list.indexWhere((t) => t.id == song.id);
    if (byId >= 0) return byId;
    final tNorm = song.title.trim().toLowerCase();
    final aNorm = song.artist.trim().toLowerCase();
    return list.indexWhere(
      (t) =>
          t.title.trim().toLowerCase() == tNorm &&
          t.artist.trim().toLowerCase() == aNorm,
    );
  }

  String get _currentFeedScopeLabel => _activeCategoryTile != null
      ? '${_selectedMode.label} · ${_activeCategoryTile!.label}'
      : _selectedMode.label;

  String get _currentQueueTitle => _activeCategoryTile != null
      ? '享乐沉浸 · ${_selectedMode.label} · ${_activeCategoryTile!.label}'
      : '享乐沉浸 · ${_selectedMode.label}';

  String get _currentBadgeLabel => _activeCategoryTile != null
      ? '${_selectedMode.label} · ${_activeCategoryTile!.label}'
      : '享乐沉浸 · ${_selectedMode.label}';

  VibeFlowTrackItem _vibeItemFromSong(
    SongInfo song,
    VibePlayMode mode, {
    MusicCategoryTile? categoryTile,
  }) {
    final qLabel = song.quality.badgeLabel;
    final scopeLabel = categoryTile != null
        ? '${mode.label} · ${categoryTile.label}'
        : '${mode.label} · 当前曲目';
    return VibeFlowTrackItem(
      id: song.id,
      title: song.title,
      artist: song.artist,
      qualityLabel: qLabel,
      bpmLabel: scopeLabel,
      tags: categoryTile != null
          ? [mode.label, categoryTile.label, qLabel]
          : [mode.label, qLabel],
      lyricPrimary: song.lyrics.isNotEmpty ? song.lyrics.first.text : '${song.title} · ${song.artist}',
      lyricSecondary: song.lyrics.length > 1 ? song.lyrics[1].text : '沉浸律动 · 无缝续播',
      hotComment: categoryTile != null
          ? '${mode.label} × ${categoryTile.label} · 沉浸流同步推荐'
          : '正在播放当前侧滑模式曲目',
      hotCommentAuthor: '享乐律动空间',
      likeCount: 1280,
      commentCount: 256,
      bgGradient: const [Color(0xFF0E2A38), Color(0xFF14424E), Color(0xFF0A1926)],
      vinylAccent: mode.accentColor,
      mode: mode,
      trackPreview: DiscoveryTrackPreview(
        id: song.id,
        title: song.title,
        artist: song.artist,
        album: song.title,
        qualityBadge: qLabel,
        durationLabel: MockMusicData.formatDuration(song.duration),
        durationSeconds: song.duration.inSeconds,
        reasonTag: categoryTile != null
            ? '${mode.label} · ${categoryTile.label}'
            : mode.label,
        onlineSource: song.onlineSource,
        onlineMeta: song.onlineMeta,
        coverUri: song.coverUri,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _registerImmersionGuideTargets();
    _selectedSleepTimer = widget.activeSleepTimerLabel;
    final pref = widget.settings.discoveryPreference;
    _exploreBalance = pref.exploreBalance.clamp(0.0, 1.0);
    final mappedSpatial = widget.settings.audio.fx.correspondingSpatialPresetName;
    if (mappedSpatial.isNotEmpty) {
      _selectedEqPreset = mappedSpatial;
    } else if (widget.settings.audio.fx.enabled) {
      _selectedEqPreset = '';
    } else if (DiscoveryUiRepository.spatialEqPresets.contains(pref.lastSpatialEqPreset)) {
      _selectedEqPreset = pref.lastSpatialEqPreset;
    }
    if (widget.initialCategoryTile != null) {
      _activeCategoryGroup = widget.initialCategoryGroup;
      _activeCategoryTile = widget.initialCategoryTile;
      _selectedCategoryIds
        ..clear()
        ..add(widget.initialCategoryTile!.id);
    } else if (pref.recentCategoryIds.isNotEmpty) {
      _selectedCategoryIds
        ..clear()
        ..add(pref.recentCategoryIds.first);
    }
    _selectedMode = widget.isPlayingFromSideDrawer
        ? widget.initialMode
        : (widget.initialTracks != null && widget.initialTracks!.isNotEmpty
            ? widget.initialMode
            : VibePlayMode.fromId(pref.lastVibeModeId));

    _liveTracks = [
      for (final t in DiscoveryUiRepository.vibeFlowTracks)
        if (!pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist)) t,
    ];
    final cachedFiltered = widget.initialTracks == null
        ? const <VibeFlowTrackItem>[]
        : [
            for (final t in widget.initialTracks!)
              if (!pref.isTrackDisliked(id: t.id, title: t.title, artist: t.artist))
                t,
          ];
    final hasCachedTracks = cachedFiltered.isNotEmpty;
    if (hasCachedTracks) {
      _liveTracks = cachedFiltered;
    }
    if (widget.isPlayingFromSideDrawer && widget.currentSong != null) {
      final idx = _findMatchingTrackIndex(_liveTracks, widget.currentSong);
      if (idx >= 0) {
        _currentVibeIndex = idx;
      }
    }
    _vibePageController = PageController(initialPage: _currentVibeIndex);
    _vinylController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
    _cardHorizontalAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 175),
    )..addListener(() {
        if (!mounted) return;
        final t = Curves.easeOutCubic.transform(_cardHorizontalAnimController.value);
        setState(() {
          _cardDragDx = _cardAnimStartDx + (_cardAnimTargetDx - _cardAnimStartDx) * t;
        });
      });
    _bottomShiftUpController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: 1.0,
    );
    if (widget.isPlaying) {
      _vinylController.repeat();
    }
    if (widget.isPlayingFromSideDrawer) {
      // 当前播放/暂停的是侧滑栏里的歌曲：绝不弹窗，自动定位到当前歌曲卡片；
      // 若处于暂停状态则自动恢复播放
      if (!widget.isPlaying) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !widget.isPlaying) {
            widget.onResumeCurrentSong?.call();
          }
        });
      }
      if (!hasCachedTracks) {
        _loadImmersionFeed(_selectedMode, autoPlayFirst: false, preserveCurrentTrack: true);
      }
    } else if (widget.hasExternalActivePlayback) {
      // 当前播放列表有非侧滑栏歌曲（无论暂停还是播放）：不自动抢播
      // 若设置中开启了弹窗提示，则首次弹窗询问；若已勾选「不再弹窗提示」，则静默展开，等待用户手动点击播放并同步至播放界面列表
      if (!hasCachedTracks) {
        _loadImmersionFeed(_selectedMode, autoPlayFirst: false);
      }
      if (widget.settings.sideDrawerPlayPromptEnabled) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          Future<void>.delayed(const Duration(milliseconds: 280), () {
            if (mounted &&
                !_hasPromptedPlayOnOpen &&
                widget.settings.sideDrawerPlayPromptEnabled) {
              _hasPromptedPlayOnOpen = true;
              _promptPlayCurrentMode();
            }
          });
        });
      }
    } else {
      // 空列表且没有任何播放歌曲：直接自动播放侧滑栏默认模式，不弹窗
      _loadImmersionFeed(_selectedMode, autoPlayFirst: true);
    }
  }

  Future<void> _promptPlayCurrentMode() async {
    if (!mounted || !widget.settings.sideDrawerPlayPromptEnabled) return;
    bool dontPromptAgain = false;
    void applyDontPrompt(bool value) {
      dontPromptAgain = value;
      // 勾选即刻写入配置并触发立即落盘，避免侧滑卸载抽屉或 700ms 内退后台导致勾选丢失
      widget.settings.sideDrawerPlayPromptEnabled = !value;
      widget.onPreferenceChanged?.call();
    }
    final shouldPlay = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF122236),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: widget.palette.accentLightColor.withValues(alpha: 0.35),
            ),
          ),
          title: const Text(
            '播放律动空间歌曲？',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前播放界面已有非律动空间歌曲，是否切换播放「${_selectedMode.label}」并将该歌单同步至播放列表？',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const ValueKey('side_drawer_dont_prompt_again_row'),
                borderRadius: BorderRadius.circular(10),
                onTap: () =>
                    setDialogState(() => applyDontPrompt(!dontPromptAgain)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: Checkbox(
                          key: const ValueKey(
                            'side_drawer_dont_prompt_again_checkbox',
                          ),
                          value: dontPromptAgain,
                          activeColor: widget.palette.accentLightColor,
                          checkColor: const Color(0xFF0A1422),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.55),
                          ),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onChanged: (v) => setDialogState(
                            () => applyDontPrompt(v == true),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '不再弹窗提示（可在「设置 → 主题」中重新开启）',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(
                '暂不',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.72)),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: widget.palette.accentLightColor,
                foregroundColor: const Color(0xFF0A1422),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text(
                '立即播放',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
    if (dontPromptAgain && widget.settings.sideDrawerPlayPromptEnabled) {
      widget.settings.sideDrawerPlayPromptEnabled = false;
      widget.onPreferenceChanged?.call();
    }
    if (shouldPlay == true && mounted) {
      _playVibeIndex(_currentVibeIndex);
    }
  }

  @override
  void didUpdateWidget(covariant ImmersionSideDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        if (!_vinylController.isAnimating) _vinylController.repeat();
      } else {
        _vinylController.stop();
      }
    }
    final mappedSpatial = widget.settings.audio.fx.correspondingSpatialPresetName;
    final desiredEqPreset = mappedSpatial.isNotEmpty
        ? mappedSpatial
        : (widget.settings.audio.fx.enabled ? '' : '纯净直通');
    if (_selectedEqPreset != desiredEqPreset) {
      _selectedEqPreset = desiredEqPreset;
    }
    final latestBalance = widget.settings.discoveryPreference.exploreBalance
        .clamp(0.0, 1.0);
    if (!_isDraggingExploreSlider &&
        (_exploreBalance - latestBalance).abs() > 0.001) {
      _exploreBalance = latestBalance;
    }
    // 若主界面切歌且新歌曲在当前沉浸流中，自动同步页码（加锁防止二次触发 onPageChanged 播歌）
    final curId = widget.currentSong?.id;
    if (_switchingToTrackId != null &&
        curId == _switchingToTrackId &&
        widget.currentPosition <= const Duration(seconds: 2)) {
      _switchingToTrackId = null;
    }
    if (curId != null && curId != oldWidget.currentSong?.id) {
      final idx = _findMatchingTrackIndex(_tracks, widget.currentSong);
      if (idx >= 0 && idx != _currentVibeIndex) {
        _isSyncingPageProgrammatically = true;
        _currentVibeIndex = idx;
        if (_vibePageController.hasClients) {
          _vibePageController.jumpToPage(idx);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isSyncingPageProgrammatically = false;
        });
      }
      if (idx >= 0 &&
          _tracks.length - 1 - idx <= _autoLoadMoreRemainingThreshold) {
        _loadMoreImmersionFeed();
      }
    }
  }

  Future<void> _loadImmersionFeed(
    VibePlayMode mode, {
    required bool autoPlayFirst,
    bool preserveCurrentTrack = false,
    int? rotationEpoch,
  }) async {
    final loadSeq = ++_vibeFeedLoadSeq;
    final list = await DiscoveryRecommendationService.fetchImmersionFeed(
      mode: mode,
      settings: widget.settings,
      recentlyPlayed: widget.recentlyPlayed,
      favorites: widget.favorites,
      currentSong: widget.currentSong,
      exploreBalanceOverride: _exploreBalance,
      page: 0,
      pageSize: 40,
      rotationEpoch: rotationEpoch,
    );
    if (!mounted || loadSeq != _vibeFeedLoadSeq || mode != _selectedMode || list.isEmpty) {
      return;
    }
    var resolvedList = list;
    int targetIdx = 0;
    if (preserveCurrentTrack && widget.currentSong != null) {
      final matched = _findMatchingTrackIndex(resolvedList, widget.currentSong);
      if (matched >= 0) {
        targetIdx = matched;
      } else {
        resolvedList = [
          _vibeItemFromSong(widget.currentSong!, mode),
          ...resolvedList,
        ];
        targetIdx = 0;
      }
    }
    widget.onVibeFeedChanged?.call(mode, resolvedList);
    _isSyncingPageProgrammatically = true;
    setState(() {
      _liveTracks = resolvedList;
      _currentVibeIndex = targetIdx;
    });
    if (_vibePageController.hasClients) {
      _vibePageController.jumpToPage(targetIdx);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isSyncingPageProgrammatically = false;
    });
    if (autoPlayFirst) {
      _playVibeIndex(0);
    }
  }

  Future<void> _loadMoreImmersionFeed() async {
    if (_activeCategoryTile != null && _activeCategoryGroup != null) {
      await _loadMoreCategoryTracks();
      return;
    }
    if (_isLoadingMoreVibe || _tracks.isEmpty) return;
    _isLoadingMoreVibe = true;
    final mode = _selectedMode;
    final nextPage = _vibeFeedPage + 1;
    try {
      final excludeKeys = [
        for (final t in _tracks)
          '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
      ];
      final more = await DiscoveryRecommendationService.fetchImmersionFeed(
        mode: mode,
        settings: widget.settings,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
        currentSong: widget.currentSong,
        exploreBalanceOverride: _exploreBalance,
        page: nextPage,
        pageSize: 30,
        excludeKeys: excludeKeys,
      );
      if (!mounted || mode != _selectedMode) return;
      final existingIds = {for (final t in _tracks) t.id};
      final existingKeys = {
        for (final t in _tracks)
          '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
      };
      final fresh = <VibeFlowTrackItem>[
        for (final t in more)
          if (existingIds.add(t.id) &&
              existingKeys.add('${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}'))
            t,
      ];
      setState(() {
        if (fresh.isNotEmpty) {
          _liveTracks = [..._tracks, ...fresh];
        }
        _vibeFeedPage = nextPage;
      });
      if (fresh.isNotEmpty) {
        widget.onVibeFeedChanged?.call(mode, _liveTracks);
        if (widget.isPlayingFromSideDrawer) {
          final q = widget.settings.audio.defaultQuality;
          final freshSongs =
              fresh.map((t) => t.toSongInfo(q)).toList(growable: false);
          widget.onAppendQueueSongs?.call(freshSongs);
        }
      }
    } catch (_) {
    } finally {
      _isLoadingMoreVibe = false;
    }
  }

  void _registerImmersionGuideTargets() {
    final registry = GuideTargetRegistry.instance;
    registry.register(
      id: ImmersionDrawerGuideTargets.segmentSwitch,
      key: _guideSegmentSwitchKey,
      route: ImmersionDrawerGuideTargets.route,
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 20.0,
      priority: 95,
    );
    registry.register(
      id: ImmersionDrawerGuideTargets.modeGrid,
      key: _guideModeGridKey,
      route: ImmersionDrawerGuideTargets.route,
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 16.0,
      priority: 85,
    );
    registry.register(
      id: ImmersionDrawerGuideTargets.vibeDeck,
      key: _guideVibeDiscKey,
      route: ImmersionDrawerGuideTargets.route,
      shape: SpotlightShape.circle,
      padding: 8.0,
      priority: 75,
      fallbackRectResolver: (_) {
        final ctx = _guideVibeDeckKey.currentContext;
        if (ctx == null || !ctx.mounted) return null;
        final box = ctx.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) return null;
        final topLeft = box.localToGlobal(Offset.zero);
        return Rect.fromCenter(
          center: topLeft + Offset(box.size.width * 0.5, box.size.height * 0.37),
          width: 158,
          height: 158,
        );
      },
    );
  }

  void _unregisterImmersionGuideTargets() {
    final registry = GuideTargetRegistry.instance;
    registry.unregister(
      ImmersionDrawerGuideTargets.segmentSwitch,
      onlyIfKeyMatches: _guideSegmentSwitchKey,
    );
    registry.unregister(
      ImmersionDrawerGuideTargets.modeGrid,
      onlyIfKeyMatches: _guideModeGridKey,
    );
    registry.unregister(
      ImmersionDrawerGuideTargets.vibeDeck,
      onlyIfKeyMatches: _guideVibeDiscKey,
    );
  }

  @override
  void dispose() {
    _unregisterImmersionGuideTargets();
    _cardHorizontalAnimController.dispose();
    _bottomShiftUpController.dispose();
    _vibePageController.dispose();
    _vinylController.dispose();
    super.dispose();
  }

  void _emitHint(String msg, {bool clearUndo = true}) {
    HapticFeedback.selectionClick();
    setState(() {
      if (clearUndo) _lastDislikedItem = null;
      _statusHint = msg;
    });
    widget.onPreviewNotice?.call(msg);
  }

  void _selectMode(VibePlayMode mode) {
    HapticFeedback.selectionClick();
    // 切换模式前把当前模式已经露面的前几首歌记入会话曝光池，避免来回切换反复撞歌
    if (_tracks.isNotEmpty) {
      DiscoveryRecommendationService.recordSessionExposedTracks(
        _tracks.take(15).map((t) => (title: t.title, artist: t.artist)),
      );
    }
    final nextRot = DiscoveryRecommendationService.nextModeRotationPage(mode);
    _vibeFeedPage = 0;
    widget.settings.discoveryPreference.lastVibeModeId = mode.id;
    widget.onPreferenceChanged?.call();
    final activeTile = _activeCategoryTile;
    final activeGroup = _activeCategoryGroup;
    setState(() {
      _selectedMode = mode;
      _lastDislikedItem = null;
      _statusHint = activeTile != null
          ? '已切换「${mode.label} · ${activeTile.label}」· 正在同步沉浸流'
          : '已切换「${mode.label}」· 已为你换新一批精选曲目';
    });
    if (activeTile != null && activeGroup != null) {
      _playCategoryTile(
        activeGroup,
        activeTile,
        modeOverride: mode,
      );
    } else {
      _loadImmersionFeed(mode, autoPlayFirst: true, rotationEpoch: nextRot);
    }
  }

  void _clearCategorySubset({bool reloadFeed = true}) {
    if (_activeCategoryTile == null && _activeCategoryGroup == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _activeCategoryTile = null;
      _activeCategoryGroup = null;
      _categoryLoadedSongs.clear();
      _categoryPage = 0;
      _vibeFeedPage = 0;
      _lastDislikedItem = null;
    });
    widget.onCategorySubsetChanged?.call(null, null);
    _emitHint('已退出分类子集，恢复「${_selectedMode.label}」全曲风推荐');
    if (reloadFeed) {
      _loadImmersionFeed(
        _selectedMode,
        autoPlayFirst: false,
        preserveCurrentTrack: true,
      );
    }
  }

  void _playVibeIndex(int index, {bool keepStatusHint = false}) {
    if (_tracks.isEmpty) return;
    final safeIdx = index.clamp(0, _tracks.length - 1);
    _switchingToTrackId = _tracks[safeIdx].id;
    final q = widget.settings.audio.defaultQuality;
    final songs = _tracks.map((t) => t.toSongInfo(q)).toList(growable: false);
    final queueTitle = _currentQueueTitle;
    final badge = _currentBadgeLabel;
    if (widget.onPlayQueue != null) {
      widget.onPlayQueue!(songs, safeIdx, queueTitle, badge);
      setState(() {
        _isPreviewPlaying = true;
        if (!keepStatusHint) {
          _statusHint = '正在播放「${songs[safeIdx].title}」';
        }
      });
    } else {
      _playVibeItem(_tracks[safeIdx], keepStatusHint: keepStatusHint);
    }
  }

  bool _isSameTrackAsCurrent(VibeFlowTrackItem item) {
    final cur = widget.currentSong;
    if (cur == null) return false;
    if (cur.id == item.id) return true;
    return cur.title.trim().toLowerCase() == item.title.trim().toLowerCase() &&
        cur.artist.trim().toLowerCase() == item.artist.trim().toLowerCase();
  }

  void _playVibeItem(VibeFlowTrackItem item, {bool keepStatusHint = false}) {
    final idx = _tracks.indexWhere((t) => t.id == item.id);
    if (_isSameTrackAsCurrent(item) && widget.onTogglePlayPause != null) {
      HapticFeedback.lightImpact();
      widget.onTogglePlayPause!();
      return;
    }
    if (idx >= 0 && widget.onPlayQueue != null) {
      _playVibeIndex(idx, keepStatusHint: keepStatusHint);
      return;
    }
    HapticFeedback.lightImpact();
    final song = item.toSongInfo(widget.settings.audio.defaultQuality);
    if (widget.onPlaySong != null) {
      widget.onPlaySong!(song);
      setState(() {
        _isPreviewPlaying = true;
        _vinylController.repeat();
        if (!keepStatusHint) {
          _statusHint = '正在播放「${song.title} - ${song.artist}」';
        }
      });
    } else {
      _togglePreviewPlay();
    }
  }

  void _animateCardSnapBack() {
    if ((_cardDragDx).abs() < 0.5) {
      setState(() => _cardDragDx = 0.0);
      return;
    }
    _cardAnimStartDx = _cardDragDx;
    _cardAnimTargetDx = 0.0;
    _cardHorizontalAnimController.duration = const Duration(milliseconds: 180);
    _cardHorizontalAnimController.forward(from: 0.0);
  }

  /// 左滑丢掉当前沉浸流音乐卡片：永久拉黑不再推荐，并让底部下一张卡片自动往上推升补位
  Future<void> _dismissVibeCardAsDisliked(int idx) async {
    if (_isDismissingCard || idx < 0 || idx >= _tracks.length) return;
    _isDismissingCard = true;
    HapticFeedback.mediumImpact();

    // 1. 顶层卡片沿左侧飞出丢弃
    _cardAnimStartDx = _cardDragDx;
    _cardAnimTargetDx = -430.0;
    _cardHorizontalAnimController.duration = const Duration(milliseconds: 165);
    await _cardHorizontalAnimController.forward(from: 0.0);
    if (!mounted || idx >= _tracks.length) {
      _isDismissingCard = false;
      return;
    }

    // 2. 记录永久不喜欢黑名单 + 歌手负反馈降权 + 持久化
    final removed = _tracks[idx];
    final dislikedSong = removed.toSongInfo(widget.settings.audio.defaultQuality);
    widget.settings.discoveryPreference.recordDislikedTrack(
      id: removed.id,
      title: removed.title,
      artist: removed.artist,
    );
    widget.onDislikeSong?.call(dislikedSong);
    widget.onPreferenceChanged?.call();

    final wasCurrentPlayingSong = widget.currentSong?.id == removed.id;
    final updated = List<VibeFlowTrackItem>.from(_tracks)..removeAt(idx);
    final hasBottomCardShiftingUp = idx < updated.length;
    final nextIdx = updated.isEmpty ? 0 : idx.clamp(0, updated.length - 1);
    final nextTrackId = updated.isNotEmpty ? updated[nextIdx].id : null;

    _isSyncingPageProgrammatically = true;
    setState(() {
      _cardDragDx = 0.0;
      _lastDislikedItem = removed;
      _lastDislikedIndex = idx;
      _liveTracks = updated;
      _currentVibeIndex = nextIdx;
      _showHotCommentBubble = false;
      _shiftingUpTrackId = nextTrackId;
      _shiftUpFromOffset = hasBottomCardShiftingUp ? 116.0 : 54.0;
      _statusHint = '已丢掉「${removed.title}」· 下次不再推荐';
      _isDismissingCard = false;
    });

    if (_vibePageController.hasClients && updated.isNotEmpty) {
      _vibePageController.jumpToPage(nextIdx);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isSyncingPageProgrammatically = false;
    });

    // 3. 底部下一张卡片从下方丝滑向上推升移动补位
    if (nextTrackId != null) {
      _bottomShiftUpController.forward(from: 0.0);
    }

    widget.onVibeFeedChanged?.call(_selectedMode, _liveTracks);

    // 4. 若当前正在播放侧滑模式（或刚丢掉的就是正在播放的曲目），无缝切播补位上来的新卡片
    if (updated.isNotEmpty &&
        (widget.isPlayingFromSideDrawer ||
            wasCurrentPlayingSong ||
            !widget.hasExternalActivePlayback)) {
      _playVibeIndex(nextIdx, keepStatusHint: true);
    }

    // 5. 剩余候选较少（≤ 8 首）时后台自动补货
    if (updated.isEmpty ||
        updated.length - 1 - nextIdx <= _autoLoadMoreRemainingThreshold) {
      _loadMoreImmersionFeed();
    }
  }

  /// 一键撤销刚刚误滑丢弃的卡片，恢复推荐并插回原位
  void _undoLastDislikedVibeCard() {
    final item = _lastDislikedItem;
    if (item == null) return;
    HapticFeedback.lightImpact();
    widget.settings.discoveryPreference.undoDislikedTrack(
      id: item.id,
      title: item.title,
      artist: item.artist,
    );
    final restoredSong = item.toSongInfo(widget.settings.audio.defaultQuality);
    widget.onUndoDislikeSong?.call(restoredSong);
    widget.onPreferenceChanged?.call();

    final insertIdx = _lastDislikedIndex.clamp(0, _tracks.length);
    final updated = List<VibeFlowTrackItem>.from(_tracks)..insert(insertIdx, item);
    _isSyncingPageProgrammatically = true;
    setState(() {
      _liveTracks = updated;
      _currentVibeIndex = insertIdx;
      _lastDislikedItem = null;
      _shiftingUpTrackId = item.id;
      _shiftUpFromOffset = -42.0;
      _statusHint = '已恢复「${item.title}」推荐';
    });
    if (_vibePageController.hasClients) {
      _vibePageController.jumpToPage(insertIdx);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isSyncingPageProgrammatically = false;
    });
    _bottomShiftUpController.forward(from: 0.0);
    widget.onVibeFeedChanged?.call(_selectedMode, _liveTracks);
    if (widget.isPlayingFromSideDrawer || !widget.hasExternalActivePlayback) {
      _playVibeIndex(insertIdx, keepStatusHint: true);
    }
  }

  /// 当熟悉/探索偏好滑条调整结束时，实时对当前沉浸流未播候选与分类列表进行偏好重排并立即落盘
  void _onExploreBalanceChangeCommitted(double value) {
    _isDraggingExploreSlider = false;
    final familiarPct = ((1.0 - value) * 100).round();
    final explorePct = 100 - familiarPct;
    widget.settings.discoveryPreference.exploreBalance = value;
    widget.onPreferenceChanged?.call();
    _emitHint('已保存记忆：熟悉偏好 $familiarPct% · 探索新声 $explorePct%');

    // 若分类子集已激活，按最新滑杆比例即时重排分类队列并 1:1 同步到沉浸流卡片（保留当前播放曲目不跳变）
    if (_activeCategoryTile != null && _categoryLoadedSongs.length > 2) {
      final curId = widget.currentSong?.id;
      final pinned = curId == null
          ? const <SongInfo>[]
          : _categoryLoadedSongs.where((s) => s.id == curId).toList();
      final rest = _categoryLoadedSongs
          .where((s) => curId == null || s.id != curId)
          .toList();
      final reranked = DiscoveryRecommendationService.rankSongsByUserPreference(
        candidates: rest,
        settings: widget.settings,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
        exploreBalanceOverride: value,
      );
      final updatedSongs = <SongInfo>[...pinned, ...reranked];
      final syncedVibeItems = [
        for (final s in updatedSongs)
          _vibeItemFromSong(s, _selectedMode, categoryTile: _activeCategoryTile),
      ];
      _isSyncingPageProgrammatically = true;
      setState(() {
        _categoryLoadedSongs
          ..clear()
          ..addAll(updatedSongs);
        _liveTracks = syncedVibeItems;
        _currentVibeIndex = 0;
      });
      if (_vibePageController.hasClients) {
        _vibePageController.jumpToPage(0);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _isSyncingPageProgrammatically = false;
      });
      widget.onVibeFeedChanged?.call(_selectedMode, syncedVibeItems);
      return;
    }

    // 未激活分类子集时，后台按新偏好比例刷新纯模式沉浸流（保留当前定位卡片不跳变）
    _loadImmersionFeed(
      _selectedMode,
      autoPlayFirst: false,
      preserveCurrentTrack: true,
    );
  }

  Future<void> _playCategoryTile(
    MusicCategoryGroup group,
    MusicCategoryTile tile, {
    VibePlayMode? modeOverride,
  }) async {
    final targetMode = modeOverride ?? _selectedMode;
    final loadSeq = ++_vibeFeedLoadSeq;
    HapticFeedback.lightImpact();
    widget.settings.discoveryPreference.recordCategoryEngagement(tile.id);
    widget.onPreferenceChanged?.call();
    setState(() {
      _selectedCategoryIds
        ..clear()
        ..add(tile.id);
      _loadingCategoryId = tile.id;
      _lastDislikedItem = null;
      _statusHint = '正在按「${targetMode.label}」加载「${tile.label}」歌单...';
    });
    final tracks = await DiscoveryRecommendationService.fetchCategoryTracks(
      tile: tile,
      defaultQuality: widget.settings.audio.defaultQuality,
      settings: widget.settings,
      recentlyPlayed: widget.recentlyPlayed,
      favorites: widget.favorites,
      mode: targetMode,
      currentSong: widget.currentSong,
      exploreBalanceOverride: _exploreBalance,
      page: 0,
      pageSize: 150,
    );
    if (!mounted || loadSeq != _vibeFeedLoadSeq) return;
    if (tracks.isEmpty) {
      setState(() => _loadingCategoryId = null);
      _emitHint('暂未找到「${tile.label}」相关歌曲');
      return;
    }
    final syncedVibeItems = [
      for (final s in tracks)
        _vibeItemFromSong(s, targetMode, categoryTile: tile),
    ];
    _isSyncingPageProgrammatically = true;
    setState(() {
      _loadingCategoryId = null;
      _activeCategoryTile = tile;
      _activeCategoryGroup = group;
      _categoryPage = 0;
      _vibeFeedPage = 0;
      _categoryLoadedSongs
        ..clear()
        ..addAll(tracks);
      _liveTracks = syncedVibeItems;
      _currentVibeIndex = 0;
    });
    if (_vibePageController.hasClients) {
      _vibePageController.jumpToPage(0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isSyncingPageProgrammatically = false;
    });
    widget.onCategorySubsetChanged?.call(group, tile);
    widget.onVibeFeedChanged?.call(targetMode, syncedVibeItems);

    final queueTitle = '享乐沉浸 · ${targetMode.label} · ${tile.label}';
    final badge = '${targetMode.label} · ${tile.label}';
    if (widget.onPlayQueue != null) {
      widget.onPlayQueue!(tracks, 0, queueTitle, badge);
      setState(() {
        _isPreviewPlaying = true;
        _statusHint =
            '已同步「${targetMode.label} · ${tile.label}」至沉浸流（共 ${tracks.length} 首）';
      });
    } else if (widget.onPlaySong != null) {
      widget.onPlaySong!(tracks.first);
    }
  }

  Future<void> _loadMoreCategoryTracks() async {
    final tile = _activeCategoryTile;
    final group = _activeCategoryGroup;
    if (tile == null || group == null || _loadingMoreCategory) return;
    setState(() {
      _loadingMoreCategory = true;
      _isLoadingMoreVibe = true;
    });
    final nextPage = _categoryPage + 1;
    final targetMode = _selectedMode;
    try {
      final excludeKeys = [
        for (final s in _categoryLoadedSongs)
          '${s.title.trim().toLowerCase()}|${s.artist.trim().toLowerCase()}',
      ];
      final more = await DiscoveryRecommendationService.fetchCategoryTracks(
        tile: tile,
        defaultQuality: widget.settings.audio.defaultQuality,
        settings: widget.settings,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
        mode: targetMode,
        currentSong: widget.currentSong,
        exploreBalanceOverride: _exploreBalance,
        page: nextPage,
        pageSize: 120,
        excludeKeys: excludeKeys,
      );
      if (!mounted || _activeCategoryTile?.id != tile.id || targetMode != _selectedMode) {
        return;
      }
      if (more.isNotEmpty) {
        final existingIds = {for (final s in _categoryLoadedSongs) s.id};
        final fresh = [for (final s in more) if (existingIds.add(s.id)) s];
        if (fresh.isNotEmpty) {
          final freshVibeItems = [
            for (final s in fresh)
              _vibeItemFromSong(s, targetMode, categoryTile: tile),
          ];
          setState(() {
            _categoryLoadedSongs.addAll(fresh);
            _liveTracks = [..._tracks, ...freshVibeItems];
            _categoryPage = nextPage;
            _vibeFeedPage = nextPage;
          });
          widget.onVibeFeedChanged?.call(targetMode, _liveTracks);
          widget.onAppendQueueSongs?.call(fresh);
          _emitHint('已为「${targetMode.label} · ${tile.label}」追加 ${fresh.length} 首曲目，当前累计 ${_tracks.length} 首');
        }
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _loadingMoreCategory = false;
          _isLoadingMoreVibe = false;
        });
      }
    }
  }

  void _togglePreviewPlay() {
    HapticFeedback.lightImpact();
    setState(() {
      _isPreviewPlaying = !_isPreviewPlaying;
      if (_isPreviewPlaying) {
        _vinylController.repeat();
      } else {
        _vinylController.stop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final drawerWidth = screen.width < 400
        ? screen.width * 0.90
        : math.min(screen.width * 0.86, 412.0);
    final borderRadius = widget.isFromRight
        ? const BorderRadius.horizontal(left: Radius.circular(28))
        : const BorderRadius.horizontal(right: Radius.circular(28));

    final palette = widget.palette;
    final bgTop = Color.lerp(palette.mainGrooveGradient.first, palette.characterZoneGradient.first, 0.35)!;
    final bgMid = Color.lerp(palette.mainGrooveGradient[1], palette.characterZoneGradient[1], 0.30)!;
    final bgBot = palette.mainGrooveGradient.last;

    return Material(
      color: Colors.transparent,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
        key: const ValueKey('immersion_side_drawer'),
        width: drawerWidth,
        height: screen.height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              bgTop.withValues(alpha: 0.96),
              bgMid.withValues(alpha: 0.96),
              bgBot.withValues(alpha: 0.97),
            ],
          ),
          borderRadius: borderRadius,
          border: Border.all(
            color: palette.accentLightColor.withValues(alpha: 0.34),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 28,
              offset: Offset(widget.isFromRight ? -6 : 6, 0),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: borderRadius,
          child: SafeArea(
            child: Column(
              children: [
                _buildTopBar(),
                _buildSegmentedSwitch(),
                if (_statusHint != null) _buildHintStrip(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _activeTab == 0
                        ? _buildSodaVibeView()
                        : _buildExploreCategoriesView(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final dirText = widget.isFromRight ? 'IP 右伴 · 右侧滑出' : 'IP 左伴 · 左侧滑出';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  widget.palette.accentColor,
                  widget.palette.accentLightColor,
                ],
              ),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(Icons.bubble_chart_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Flexible(
                      child: Text(
                        '享乐 · 律动空间',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: widget.palette.accentColor.withValues(alpha: 0.24),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: widget.palette.accentLightColor.withValues(alpha: 0.60),
                        ),
                      ),
                      child: Text(
                        widget.palette.mood.label,
                        style: TextStyle(
                          color: widget.palette.accentLightColor,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  dirText,
                  key: const ValueKey('side_drawer_direction_label'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('side_drawer_close_btn'),
            tooltip: '收起侧滑面板',
            onPressed: widget.onClose,
            icon: Icon(
              widget.isFromRight
                  ? Icons.keyboard_double_arrow_right_rounded
                  : Icons.keyboard_double_arrow_left_rounded,
              color: Colors.white70,
              size: 24,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedSwitch() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Container(
        key: _guideSegmentSwitchKey,
        height: 38,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          children: [
            _buildSegmentItem(index: 0, label: '享乐沉浸流', icon: Icons.play_circle_outline_rounded),
            _buildSegmentItem(index: 1, label: '分类 · 模式探索', icon: Icons.grid_view_rounded),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentItem({
    required int index,
    required String label,
    required IconData icon,
  }) {
    final active = _activeTab == index;
    return Expanded(
      child: GestureDetector(
        key: ValueKey('side_drawer_tab_$index'),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _activeTab = index);
          if (index == 0 && widget.currentSong != null) {
            final idx = _findMatchingTrackIndex(_tracks, widget.currentSong);
            if (idx >= 0) {
              _currentVibeIndex = idx;
              _isSyncingPageProgrammatically = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _vibePageController.hasClients) {
                  _vibePageController.jumpToPage(idx);
                }
                _isSyncingPageProgrammatically = false;
              });
            }
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: active ? widget.palette.accentLightColor : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: active ? const Color(0xFF0A1422) : Colors.white70,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: active ? const Color(0xFF0A1422) : Colors.white70,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHintStrip() {
    final canUndo = _lastDislikedItem != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: canUndo
              ? const Color(0xFFFF4D6D).withValues(alpha: 0.16)
              : _selectedMode.accentColor.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: canUndo
                ? const Color(0xFFFF4D6D).withValues(alpha: 0.42)
                : _selectedMode.accentColor.withValues(alpha: 0.32),
          ),
        ),
        child: Row(
          children: [
            Icon(
              canUndo ? Icons.heart_broken_rounded : Icons.auto_awesome_rounded,
              size: 13,
              color: canUndo ? const Color(0xFFFF758F) : _selectedMode.accentColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _statusHint ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
            if (canUndo) ...[
              const SizedBox(width: 6),
              GestureDetector(
                key: const ValueKey('vibe_undo_dislike_btn'),
                onTap: _undoLastDislikedVibeCard,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.30)),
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
              const SizedBox(width: 6),
            ],
            GestureDetector(
              onTap: () => setState(() {
                _statusHint = null;
                _lastDislikedItem = null;
              }),
              child: const Icon(Icons.close_rounded, size: 14, color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }

  /// 视图 A：享乐沉浸流（顶部 6 大模式严格两行三列等宽排布，总宽度与下方卡片实际 UI 宽度一致）
  Widget _buildSodaVibeView() {
    return Column(
      key: const ValueKey('side_drawer_soda_view'),
      children: [
        // 顶部 6 大享乐模式：2 行 × 3 列等宽网格，左右边距与下方沉浸卡片完全一致（14px）
        Padding(
          key: _guideModeGridKey,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: LayoutBuilder(
            builder: (context, box) {
              const double gap = 8.0;
              final double itemWidth = (box.maxWidth - gap * 2) / 3.0;
              final modes = VibePlayMode.values;
              Widget buildRow(int start) {
                return Row(
                  children: List.generate(3, (col) {
                    final m = modes[start + col];
                    final active = m == _selectedMode;
                    return Padding(
                      padding: EdgeInsets.only(right: col < 2 ? gap : 0),
                      child: GestureDetector(
                        key: ValueKey('vibe_mode_grid_${m.id}'),
                        onTap: () => _selectMode(m),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: itemWidth,
                          height: 34,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: active
                                ? widget.palette.accentColor.withValues(alpha: 0.30)
                                : Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: active
                                  ? widget.palette.accentLightColor
                                  : Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                m.icon,
                                size: 13,
                                color: active ? widget.palette.accentLightColor : Colors.white70,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  m.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: active ? Colors.white : Colors.white70,
                                    fontSize: 11,
                                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                );
              }

              return Column(
                key: const ValueKey('vibe_mode_2x3_grid'),
                children: [
                  buildRow(0),
                  const SizedBox(height: gap),
                  buildRow(3),
                ],
              );
            },
          ),
        ),
        if (_activeCategoryTile != null) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Container(
              key: const ValueKey('vibe_active_category_subset_chip'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: widget.palette.accentColor.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: widget.palette.accentLightColor.withValues(alpha: 0.50),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _activeCategoryTile!.icon,
                    size: 12.5,
                    color: widget.palette.accentLightColor,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '当前子集：${_activeCategoryGroup?.title ?? '分类'} · ${_activeCategoryTile!.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    key: const ValueKey('vibe_clear_category_subset_btn'),
                    onTap: () => _clearCategorySubset(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.close_rounded,
                            size: 11,
                            color: Colors.white70,
                          ),
                          SizedBox(width: 2),
                          Text(
                            '清除',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _isLoadingMoreVibe ? Icons.sync_rounded : Icons.all_inclusive_rounded,
                size: 12,
                color: Colors.white54,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  _isLoadingMoreVibe
                      ? '正在加载更多「$_currentFeedScopeLabel」好歌…'
                      : '$_currentFeedScopeLabel · 已载入 ${_tracks.length} 首 · 上下滑 · 左滑光盘不推',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 10.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        // 主体竖向 PageView（上下滑切歌；按住卡片往左滑丢掉不喜欢，底部卡片自动向上移动补位）
        Expanded(
          child: Padding(
            key: _guideVibeDeckKey,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: ClipRect(
              child: _tracks.isEmpty
                  ? _buildEmptyVibeDeckState()
                  : PageView.builder(
                      controller: _vibePageController,
                      scrollDirection: Axis.vertical,
                      physics: const BouncingScrollPhysics(),
                      itemCount: _tracks.length,
                      onPageChanged: (idx) {
                        HapticFeedback.selectionClick();
                        final prevIdx = _currentVibeIndex;
                        if (!_isSyncingPageProgrammatically &&
                            idx > prevIdx &&
                            prevIdx >= 0 &&
                            prevIdx < _tracks.length) {
                          final prevTrack = _tracks[prevIdx];
                          if (_isSameTrackAsCurrent(prevTrack) &&
                              widget.settings.discoveryPreference
                                  .shouldBlacklistQuickSkipFor(
                                position: widget.currentPosition,
                                totalDuration: widget.totalDuration,
                                requireMinPlaySeconds: false,
                              )) {
                            final prevMood = MoodThemeEngine.analyzeSong(
                              prevTrack.toSongInfo(
                                widget.settings.audio.defaultQuality,
                              ),
                            ).name;
                            widget.settings.discoveryPreference.recordQuickSkip(
                              artist: prevTrack.artist,
                              mood: prevMood,
                              trackId: prevTrack.id,
                              title: prevTrack.title,
                              blacklistTrack: true,
                            );
                            widget.onPreferenceChanged?.call();
                          }
                        }
                        setState(() {
                          _currentVibeIndex = idx;
                          _cardDragDx = 0.0;
                          _showHotCommentBubble = false;
                        });
                        if (!_isSyncingPageProgrammatically) {
                          _playVibeIndex(idx);
                        }
                        if (_tracks.length - 1 - idx <=
                            _autoLoadMoreRemainingThreshold) {
                          _loadMoreImmersionFeed();
                        }
                      },
                      itemBuilder: (context, idx) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: _buildSwipeableVibeCardSlot(idx),
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyVibeDeckState() {
    final pref = widget.settings.discoveryPreference;
    final dislikedTotal = pref.dislikedTrackCount;
    return Container(
      key: const ValueKey('vibe_empty_deck_card'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: widget.palette.accentLightColor.withValues(alpha: 0.30),
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.auto_awesome_motion_rounded,
            size: 40,
            color: widget.palette.accentLightColor,
          ),
          const SizedBox(height: 12),
          const Text(
            '当前批次歌曲已全部筛选完毕',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '已为你永久记住 $dislikedTotal 首不喜欢的歌曲，后续推荐将自动避开。',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.68),
              fontSize: 12,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    _loadImmersionFeed(_selectedMode, autoPlayFirst: true),
                style: FilledButton.styleFrom(
                  backgroundColor: widget.palette.accentLightColor,
                  foregroundColor: const Color(0xFF0A1422),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text(
                  '重新智能选曲',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              if (dislikedTotal > 0)
                OutlinedButton.icon(
                  onPressed: _clearAllDislikedMemory,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  icon: const Icon(Icons.restore_rounded, size: 15),
                  label: const Text('清空屏蔽记录', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 支持按住往左滑丢弃（不喜欢）+ 底部下一张卡片自动向上移动补位的沉浸卡片容器
  Widget _buildSwipeableVibeCardSlot(int idx) {
    final item = _tracks[idx];
    final isActiveSlot = idx == _currentVibeIndex;
    final dragDx = isActiveSlot ? _cardDragDx : 0.0;
    final leftProgress = (-dragDx / 110.0).clamp(0.0, 1.0);
    final reachedDislikeThreshold = dragDx <= -82.0;
    final nextItem = (isActiveSlot && dragDx < -2.0 && idx + 1 < _tracks.length)
        ? _tracks[idx + 1]
        : null;

    Widget activeCard = _buildVibeCard(
      item,
      idx,
      leftSwipeProgress: leftProgress,
      reachedDislikeThreshold: reachedDislikeThreshold,
    );

    // 底部卡片补位上移过渡动画：刚刚接替被丢弃卡片的新卡片从底部平滑往上推升归位
    if (isActiveSlot && _shiftingUpTrackId == item.id) {
      activeCard = AnimatedBuilder(
        animation: _bottomShiftUpController,
        builder: (context, child) {
          final curve = Curves.easeOutCubic.transform(
            _bottomShiftUpController.value,
          );
          final dy = _shiftUpFromOffset * (1.0 - curve);
          final scale = 0.94 + 0.06 * curve;
          return Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              child: child,
            ),
          );
        },
        child: activeCard,
      );
    }

    // 跟手左滑平移 + 逆时针自然微倾 + 渐隐
    // 注意：必须始终保持 Opacity -> Transform.translate -> Transform.rotate 树结构恒定，
    // 绝不可用 `if (dragDx != 0.0)` 动态插拔父节点，否则首次拖动从 0.0 变为非 0.0 时
    // 会重建子树导致内部光盘 GestureDetector 被卸载、手势中断卡住！
    final angle = dragDx == 0.0 ? 0.0 : (dragDx / 340.0) * 0.14;
    final opacity = dragDx == 0.0
        ? 1.0
        : (1.0 - (-dragDx / 390.0)).clamp(0.12, 1.0);
    activeCard = Opacity(
      opacity: opacity,
      child: Transform.translate(
        offset: dragDx == 0.0 ? Offset.zero : Offset(dragDx, -leftProgress * 6.0),
        child: Transform.rotate(
          angle: angle,
          child: activeCard,
        ),
      ),
    );

    return SizedBox.expand(
      key: ValueKey('vibe_swipe_card_${item.id}'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 当顶层卡片往左滑开时，底部下一张卡片实时从下方露头抬升，预备向上补位
          if (nextItem != null)
            IgnorePointer(
              child: Opacity(
                opacity: (0.42 + leftProgress * 0.52).clamp(0.0, 0.96),
                child: Transform.translate(
                  offset: Offset(0, 68.0 * (1.0 - leftProgress * 0.58)),
                  child: Transform.scale(
                    scale: 0.92 + 0.05 * leftProgress,
                    child: _buildBottomStandbyPreviewCard(nextItem),
                  ),
                ),
              ),
            ),
          activeCard,
        ],
      ),
    );
  }

  /// 左滑过程中在底层露头预备上移补位的下一张卡片轻量预览（不含交互按钮，避免重复文本 Key 干扰）
  Widget _buildBottomStandbyPreviewCard(VibeFlowTrackItem nextItem) {
    final palette = widget.palette;
    final g0 = nextItem.bgGradient.isNotEmpty
        ? nextItem.bgGradient.first
        : palette.characterZoneGradient.first;
    final g1 = nextItem.bgGradient.length > 1
        ? nextItem.bgGradient[1]
        : palette.mainGrooveGradient[1];
    final g2 = nextItem.bgGradient.length > 2
        ? nextItem.bgGradient.last
        : palette.mainGrooveGradient.last;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [g0, g1, g2],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: palette.accentLightColor.withValues(alpha: 0.25),
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.arrow_upward_rounded,
                size: 13,
                color: palette.accentLightColor,
              ),
              const SizedBox(width: 4),
              Text(
                '下一首即将上移补位',
                style: TextStyle(
                  color: palette.accentLightColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const Spacer(),
          Center(
            child: Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(
                  colors: [
                    nextItem.vinylAccent.withValues(alpha: 0.75),
                    const Color(0xFF0E1726),
                    nextItem.vinylAccent.withValues(alpha: 0.40),
                    const Color(0xFF0E1726),
                    nextItem.vinylAccent.withValues(alpha: 0.75),
                  ],
                ),
              ),
            ),
          ),
          const Spacer(),
          Text(
            nextItem.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            nextItem.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }

  void _clearAllDislikedMemory() {
    HapticFeedback.mediumImpact();
    final pref = widget.settings.discoveryPreference;
    final count = pref.dislikedTrackCount;
    pref.dislikedSongIds.clear();
    pref.dislikedTrackKeys.clear();
    pref.dislikedArtistCounts.clear();
    widget.onPreferenceChanged?.call();
    setState(() => _lastDislikedItem = null);
    _emitHint('已清空 $count 首屏蔽记录，重新放开推荐候选');
    _loadImmersionFeed(_selectedMode, autoPlayFirst: _tracks.isEmpty);
  }

  Widget _buildVibeCard(
    VibeFlowTrackItem item,
    int idx, {
    double leftSwipeProgress = 0.0,
    bool reachedDislikeThreshold = false,
  }) {
    final liked = widget.onToggleFavoriteSong != null
        ? widget.favorites.any((s) => s.id == item.id)
        : _likedVibeIds.contains(item.id);
    final saved = _savedVibeIds.contains(item.id);
    final displayLikes = item.likeCount + (liked ? 1 : 0);
    final palette = widget.palette;
    final accent = palette.accentLightColor;
    final isCurrentTrack =
        widget.currentSong?.id == item.id &&
        idx == _currentVibeIndex &&
        (_switchingToTrackId == null || _switchingToTrackId == item.id);
    final isSwitchingFresh = _switchingToTrackId == item.id &&
        widget.currentPosition > const Duration(seconds: 2);
    final isThisPlaying = isCurrentTrack ? widget.isPlaying : false;
    final totalMs = (isCurrentTrack && !isSwitchingFresh)
        ? widget.totalDuration.inMilliseconds
        : 0;
    final posMs = (isCurrentTrack && !isSwitchingFresh)
        ? widget.currentPosition.inMilliseconds
        : 0;
    final double progressVal =
        (totalMs > 0) ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;
    final String timeText = (isCurrentTrack && !isSwitchingFresh && totalMs > 0)
        ? '${MockMusicData.formatDuration(widget.currentPosition)} / ${MockMusicData.formatDuration(widget.totalDuration)}'
        : '00:00 / ${item.trackPreview?.durationLabel ?? '03:45'}';

    final fixedTheme = widget.settings.globalFixedThemeEnabled;
    final g0 = fixedTheme
        ? palette.characterZoneGradient.first
        : (item.bgGradient.isNotEmpty
            ? item.bgGradient.first
            : palette.characterZoneGradient.first);
    final g1 = fixedTheme
        ? palette.characterZoneGradient[1]
        : (item.bgGradient.length > 1
            ? item.bgGradient[1]
            : palette.characterZoneGradient[1]);
    final g2 = fixedTheme
        ? palette.mainGrooveGradient.last
        : (item.bgGradient.length > 2
            ? item.bgGradient.last
            : palette.mainGrooveGradient.last);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: fixedTheme
              ? [g0, g1, g2]
              : [
                  Color.lerp(g0, palette.characterZoneGradient.first, 0.28)!,
                  Color.lerp(g1, palette.mainGrooveGradient[1], 0.32)!,
                  Color.lerp(g2, palette.mainGrooveGradient.last, 0.35)!,
                ],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.34)),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Stack(
        children: [
          // 顶部信息条：音质 + BPM + 上下滑提示
          Positioned(
            top: 14,
            left: 14,
            right: 14,
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: item.vinylAccent.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: item.vinylAccent.withValues(alpha: 0.55)),
                  ),
                  child: Text(
                    item.qualityLabel,
                    style: TextStyle(
                      color: item.vinylAccent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    item.bpmLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 11),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${idx + 1}/${_tracks.length} · 左滑光盘不推',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.56), fontSize: 10.5),
                ),
              ],
            ),
          ),

          // 左滑跟手「不再推荐」动态反馈蒙层与提示胶囊
          if (leftSwipeProgress > 0.04)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: LinearGradient(
                      begin: Alignment.centerRight,
                      end: Alignment.centerLeft,
                      colors: [
                        const Color(0xFFFF4D6D)
                            .withValues(alpha: (leftSwipeProgress * 0.42).clamp(0.0, 0.45)),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: Align(
                    alignment: const Alignment(0.72, -0.32),
                    child: Opacity(
                      opacity: (leftSwipeProgress * 1.35).clamp(0.0, 1.0),
                      child: Transform.scale(
                        scale: reachedDislikeThreshold ? 1.05 : 0.94,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: reachedDislikeThreshold
                                ? const Color(0xFFFF3B5C)
                                : const Color(0xFF2B1220).withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(
                                alpha: reachedDislikeThreshold ? 0.85 : 0.35,
                              ),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFFF3B5C).withValues(alpha: 0.38),
                                blurRadius: 16,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.heart_broken_rounded,
                                color: Colors.white,
                                size: 15,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                reachedDislikeThreshold
                                    ? '松手丢掉 · 下次不推'
                                    : '继续左滑 · 不喜欢',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // 中央旋转黑胶极光盘：
          // 1) 单击触发主播放器真实播放/暂停；
          // 2) 仅在此圆形光盘区域内向左滑动触发「丢掉不再推荐」，卡片其余区域保留向左侧滑收回整个侧滑栏
          Align(
            alignment: const Alignment(0, -0.26),
            child: ClipOval(
              key: idx == _currentVibeIndex ? _guideVibeDiscKey : null,
              child: GestureDetector(
                key: ValueKey('vibe_swipe_disc_${item.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _playVibeItem(item),
                onHorizontalDragStart: (details) {
                  if (_isDismissingCard || idx != _currentVibeIndex) return;
                  _cardHorizontalAnimController.stop();
                  _discDragStartGlobalX = details.globalPosition.dx;
                  _discDragStartCardDx = _cardDragDx;
                  _rightDrawerCloseDragAccum = 0.0;
                  _hasTriggeredDislikeThresholdHaptic = false;
                },
                onHorizontalDragUpdate: (details) {
                  if (_isDismissingCard || idx != _currentVibeIndex) return;
                  final totalDeltaX = details.globalPosition.dx - _discDragStartGlobalX;
                  if (widget.isFromRight && _discDragStartCardDx >= -2.0 && totalDeltaX > 0) {
                    _rightDrawerCloseDragAccum = totalDeltaX;
                    if (_rightDrawerCloseDragAccum >= 18.0) {
                      _rightDrawerCloseDragAccum = 0.0;
                      setState(() => _cardDragDx = 0.0);
                      widget.onClose();
                      return;
                    }
                  }
                  final nextDx = (_discDragStartCardDx + totalDeltaX).clamp(-430.0, 14.0);
                  if (nextDx <= -82.0 && !_hasTriggeredDislikeThresholdHaptic) {
                    _hasTriggeredDislikeThresholdHaptic = true;
                    HapticFeedback.mediumImpact();
                  } else if (nextDx > -72.0 && _hasTriggeredDislikeThresholdHaptic) {
                    _hasTriggeredDislikeThresholdHaptic = false;
                  }
                  setState(() => _cardDragDx = nextDx);
                },
                onHorizontalDragEnd: (details) {
                  if (_isDismissingCard || idx != _currentVibeIndex) return;
                  final vx = details.primaryVelocity ?? 0.0;
                  final shouldDislike =
                      _cardDragDx <= -82.0 || (_cardDragDx <= -28.0 && vx <= -380.0);
                  if (shouldDislike) {
                    _dismissVibeCardAsDisliked(idx);
                  } else {
                    _animateCardSnapBack();
                  }
                },
                onHorizontalDragCancel: () {
                  if (_isDismissingCard || idx != _currentVibeIndex) return;
                  _animateCardSnapBack();
                },
                child: AnimatedBuilder(
                animation: _vinylController,
                builder: (context, child) => Transform.rotate(
                  angle: _vinylController.value * math.pi * 2,
                  child: child,
                ),
                child: Container(
                  width: 158,
                  height: 158,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: SweepGradient(
                      colors: [
                        item.vinylAccent.withValues(alpha: 0.85),
                        const Color(0xFF0E1726),
                        item.vinylAccent.withValues(alpha: 0.45),
                        const Color(0xFF0E1726),
                        item.vinylAccent.withValues(alpha: 0.85),
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: item.vinylAccent.withValues(alpha: 0.35),
                        blurRadius: 28,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0E1726),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 2),
                      ),
                      child: Icon(
                        isThisPlaying ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                        color: accent,
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ),
              ),
            ),
          ),

          // 右侧汽水标志性竖向悬浮互动栏
          Positioned(
            right: 12,
            bottom: 76,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildVibeActionIcon(
                  icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: liked ? const Color(0xFFFF4D6D) : Colors.white,
                  label: _formatCount(displayLikes),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    if (widget.onToggleFavoriteSong != null) {
                      widget.onToggleFavoriteSong!(
                        item.toSongInfo(widget.settings.audio.defaultQuality),
                      );
                    } else {
                      setState(() {
                        if (liked) {
                          _likedVibeIds.remove(item.id);
                        } else {
                          _likedVibeIds.add(item.id);
                        }
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                _buildVibeActionIcon(
                  key: ValueKey('vibe_dislike_btn_${item.id}'),
                  icon: Icons.heart_broken_outlined,
                  color: const Color(0xFFFF8FA3),
                  label: '不推',
                  onTap: () => _dismissVibeCardAsDisliked(idx),
                ),
                const SizedBox(height: 10),
                _buildVibeActionIcon(
                  icon: Icons.chat_bubble_outline_rounded,
                  color: _showHotCommentBubble ? item.vinylAccent : Colors.white,
                  label: _formatCount(item.commentCount),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _showHotCommentBubble = !_showHotCommentBubble);
                  },
                ),
                const SizedBox(height: 10),
                _buildVibeActionIcon(
                  icon: (widget.isSongCollected?.call(item.id) ?? saved)
                      ? Icons.playlist_add_check_rounded
                      : Icons.playlist_add_rounded,
                  color: (widget.isSongCollected?.call(item.id) ?? saved)
                      ? item.vinylAccent
                      : Colors.white,
                  label: (widget.isSongCollected?.call(item.id) ?? saved)
                      ? '已入库'
                      : '入库',
                  onTap: () async {
                    HapticFeedback.lightImpact();
                    if (widget.onCollectSong != null) {
                      final song = item.toSongInfo(
                        widget.settings.audio.defaultQuality,
                      );
                      final collected = await widget.onCollectSong!(song);
                      if (!mounted) return;
                      setState(() {
                        if (collected) {
                          _savedVibeIds.add(item.id);
                        } else {
                          _savedVibeIds.remove(item.id);
                        }
                      });
                    } else {
                      setState(() {
                        if (saved) {
                          _savedVibeIds.remove(item.id);
                        } else {
                          _savedVibeIds.add(item.id);
                        }
                      });
                      _emitHint(saved ? '已取消入库标记（UI 预览）' : '已加入「${item.title}」入库预览');
                    }
                  },
                ),
                const SizedBox(height: 10),
                _buildVibeActionIcon(
                  icon: Icons.skip_next_rounded,
                  color: Colors.white70,
                  label: '下一首',
                  onTap: () {
                    final next = (_currentVibeIndex + 1) % _tracks.length;
                    _vibePageController.animateToPage(
                      next,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                    );
                  },
                ),
              ],
            ),
          ),

          // 热评气泡浮层（点击评论图标展开）
          if (_showHotCommentBubble)
            Positioned(
              left: 14,
              right: 64,
              bottom: 158,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.56),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: item.vinylAccent.withValues(alpha: 0.45)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '热评 · ${item.hotCommentAuthor}',
                      style: TextStyle(
                        color: item.vinylAccent,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.hotComment,
                      style: const TextStyle(color: Colors.white, fontSize: 11.5, height: 1.35),
                    ),
                  ],
                ),
              ),
            ),

          // 底部歌名、标签、双行歌词与律动播控条
          Positioned(
            left: 14,
            right: 64,
            bottom: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: item.tags
                      .map(
                        (tag) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            tag,
                            style: const TextStyle(color: Colors.white70, fontSize: 10),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 8),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  item.artist,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 12),
                ),
                const SizedBox(height: 8),
                Text(
                  item.lyricPrimary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: item.vinylAccent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.lyricSecondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.58), fontSize: 11.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    GestureDetector(
                      key: ValueKey('vibe_play_toggle_${item.id}'),
                      onTap: () => _playVibeItem(item),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isThisPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: const Color(0xFF0A1422),
                              size: 14,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              isThisPlaying ? '播放中' : '已暂停',
                              style: const TextStyle(
                                color: Color(0xFF0A1422),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3.2,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
                              activeTrackColor: accent,
                              inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
                              thumbColor: Colors.white,
                            ),
                            child: Slider(
                              key: ValueKey('vibe_progress_slider_${item.id}'),
                              value: progressVal,
                              onChanged: isCurrentTrack
                                  ? (v) => widget.onSeekFraction?.call(v)
                                  : null,
                            ),
                          ),
                          Text(
                            timeText,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 9.5,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVibeActionIcon({
    Key? key,
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.30),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Icon(icon, color: color, size: 19),
          ),
          const SizedBox(height: 2.5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// 视图 B：懂你音乐画像雷达 + 智能播放模式（熟悉偏好实时记忆）+ 四维歌曲分类 + 听感与睡眠助手
  Widget _buildExploreCategoriesView() {
    final familiarPct = ((1.0 - _exploreBalance) * 100).round();
    final explorePct = 100 - familiarPct;
    final pref = widget.settings.discoveryPreference;
    final nowHour = DateTime.now().hour;
    final exploreSig =
        '${widget.favorites.length}|${widget.recentlyPlayed.length}|'
        '${widget.currentSong?.id ?? ''}|$familiarPct|${pref.dislikedTrackCount}|'
        '${pref.totalCompletedCount}|${pref.totalQuickSkipCount}|'
        '${pref.trackCooldownHours}|${pref.trackLastPlayedAtMs.length}|'
        '${pref.quickSkipBlacklistEnabled}|${pref.quickSkipBlacklistSeconds}|'
        '${pref.categoryAffinityScores.length}|$nowHour';
    if (_cachedExploreSig != exploreSig ||
        _cachedTasteSummary == null ||
        _cachedAlgoReport == null) {
      _cachedExploreSig = exploreSig;
      _cachedTasteSummary = DiscoveryRecommendationService.buildUserTasteSummary(
        settings: widget.settings,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
      );
      _cachedAlgoReport =
          DiscoveryRecommendationService.analyzeUserListeningAlgorithm(
            settings: widget.settings,
            recentlyPlayed: widget.recentlyPlayed,
            favorites: widget.favorites,
            currentSong: widget.currentSong,
          );
      _cachedSmartRecs = DiscoveryRecommendationService.recommendSmartCategories(
        settings: widget.settings,
        recentlyPlayed: widget.recentlyPlayed,
        favorites: widget.favorites,
        currentSong: widget.currentSong,
        limit: 4,
      );
    }
    final tasteSummary = _cachedTasteSummary!;
    final algoReport = _cachedAlgoReport!;
    final smartRecs = _cachedSmartRecs;
    final smartBadgeByTileId = <String, ({int matchPercent, String badge})>{
      for (final r in smartRecs)
        r.tile.id: (matchPercent: r.matchPercent, badge: r.badge),
    };

    return RepaintBoundary(
      child: ListView(
        key: const ValueKey('side_drawer_explore_view'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        children: [
        // 0. 懂你 · 实时音乐画像与时段同频推荐雷达卡
        Container(
          key: const ValueKey('smart_taste_persona_card'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                widget.palette.accentColor.withValues(alpha: 0.22),
                Colors.white.withValues(alpha: 0.06),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: widget.palette.accentLightColor.withValues(alpha: 0.32),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.psychology_alt_rounded,
                    size: 17,
                    color: widget.palette.accentLightColor,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      tasteSummary.personaHeadline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (tasteSummary.dislikedCount > 0)
                    GestureDetector(
                      key: const ValueKey('clear_disliked_memory_chip'),
                      onTap: _clearAllDislikedMemory,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF4D6D).withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: const Color(0xFFFF4D6D).withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          '已屏蔽 ${tasteSummary.dislikedCount} 首 · 重置',
                          style: const TextStyle(
                            color: Color(0xFFFFB3C1),
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (final tag in tasteSummary.topTags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '#$tag',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                        ),
                      ),
                    ),
                ],
              ),
              if (smartRecs.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  '此刻懂你首选（时段 × 情绪 × 常听偏好）',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.62),
                    fontSize: 10.5,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: smartRecs.take(3).map((rec) {
                    return GestureDetector(
                      key: ValueKey('smart_rec_chip_${rec.tile.id}'),
                      onTap: () => _playCategoryTile(rec.group, rec.tile),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.24),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: widget.palette.accentLightColor
                                .withValues(alpha: 0.38),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              rec.tile.icon,
                              size: 12,
                              color: widget.palette.accentLightColor,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${rec.tile.label} · ${rec.matchPercent}%',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),

        // 0.5 实时听歌算法分析结果卡片（100% 真实本地听歌轨迹与权重建模输出）
        _buildListeningAlgorithmCard(algoReport),

        // 1. 汽水式智能播放模式（紧凑 2×3 图文网格）与熟悉/探索滑杆（实时持久化记忆）
        _buildExploreCard(
          title: '智能播放模式',
          subtitle: '融合听歌轨迹、情绪同频与偏好天平实时调优推荐流',
          child: Column(
            children: [
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: VibePlayMode.values.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 2.45,
                ),
                itemBuilder: (context, mIdx) {
                  final m = VibePlayMode.values[mIdx];
                  final active = m == _selectedMode;
                  return GestureDetector(
                    onTap: () => _selectMode(m),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: active
                            ? m.accentColor.withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: active
                              ? m.accentColor.withValues(alpha: 0.65)
                              : Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(m.icon, size: 17, color: m.accentColor),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  m.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.62),
                                    fontSize: 9.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (active)
                            Icon(
                              Icons.check_circle_rounded,
                              color: m.accentColor,
                              size: 15,
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    '熟悉偏好 $familiarPct%',
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      '实时记忆',
                      style: TextStyle(color: Colors.white54, fontSize: 9.5),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '探索新声 $explorePct%',
                    style: TextStyle(
                      color: _selectedMode.accentColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: _selectedMode.accentColor,
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
                  thumbColor: Colors.white,
                  trackHeight: 3.5,
                ),
                child: Slider(
                  key: const ValueKey('explore_balance_slider'),
                  value: _exploreBalance,
                  onChangeStart: (_) => _isDraggingExploreSlider = true,
                  onChanged: (v) {
                    setState(() => _exploreBalance = v);
                    // 拖动中仅更新本地与内存状态，避免 120Hz 高刷逐帧触发全量序列化拥堵；松手时在 onChangeEnd 一次性立即落盘
                    widget.settings.discoveryPreference.exploreBalance = v;
                  },
                  onChangeEnd: _onExploreBalanceChangeCommitted,
                ),
              ),
              const SizedBox(height: 8),
              _buildTrackCooldownSelector(),
              const SizedBox(height: 10),
              _buildQuickSkipBlacklistSelector(),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (_activeCategoryTile != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildExploreCard(
              title: '当前子集：${_selectedMode.label} · ${_activeCategoryTile!.label}',
              subtitle: '已同步至沉浸流（${_categoryLoadedSongs.length} 首）· 切换上方播放模式自动重排',
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _loadingMoreCategory ? null : _loadMoreCategoryTracks,
                      style: FilledButton.styleFrom(
                        backgroundColor: widget.palette.accentColor,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: Icon(
                        _loadingMoreCategory ? Icons.sync_rounded : Icons.add_circle_outline_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _loadingMoreCategory ? '正在追加…' : '追加同频好歌',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const ValueKey('explore_clear_category_subset_btn'),
                    onPressed: () => _clearCategorySubset(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    child: const Text('退出子集', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ),
        ],

        // 2. 四大专业歌曲分类导航
        ...DiscoveryUiRepository.categoryGroups.map(
          (group) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildExploreCard(
              title: group.title,
              subtitle: group.subtitle,
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: group.tiles.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 2.35,
                ),
                itemBuilder: (context, idx) {
                  final tile = group.tiles[idx];
                  final selected = _selectedCategoryIds.contains(tile.id);
                  final loadingThis = _loadingCategoryId == tile.id;
                  final smartHit = smartBadgeByTileId[tile.id];
                  return GestureDetector(
                    key: ValueKey('side_cat_${tile.id}'),
                    onTap: () => _playCategoryTile(group, tile),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        gradient: selected
                            ? LinearGradient(
                                colors: [
                                  widget.palette.accentColor,
                                  widget.palette.accentLightColor,
                                ],
                              )
                            : LinearGradient(
                                colors: [
                                  widget.palette.accentColor.withValues(alpha: 0.20),
                                  widget.palette.characterZoneGradient.first.withValues(alpha: 0.25),
                                ],
                              ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? Colors.white.withValues(alpha: 0.72)
                              : (smartHit != null
                                  ? widget.palette.accentLightColor.withValues(alpha: 0.52)
                                  : widget.palette.accentLightColor.withValues(alpha: 0.28)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            loadingThis ? Icons.sync_rounded : tile.icon,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        tile.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (smartHit != null) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4.5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(alpha: 0.28),
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          '${smartHit.matchPercent}%',
                                          style: TextStyle(
                                            color: selected
                                                ? Colors.white
                                                : widget.palette.accentLightColor,
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  smartHit != null
                                      ? '${smartHit.badge} · ${tile.subtitle}'
                                      : tile.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontSize: 10,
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
              ),
            ),
          ),
        ),

        // 3. 专业听感 EQ 预设 + 定时中心（定时播放 / 定时停播 / 定时关闭 App）
        _buildExploreCard(
          title: '空间听感与定时助手',
          subtitle: widget.settings.audio.fx.enabled
              ? '当前母带调音：${widget.settings.audio.fx.presetName}（C++20 32-bit 浮点 DSP 实时同步）'
              : '已联动底层 C++20 32-bit 浮点 DSP 声学引擎与完整定时任务',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.onOpenSongRecognition != null) ...[
                InkWell(
                  key: const ValueKey('open_song_recognition_from_drawer_btn'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: widget.onOpenSongRecognition,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0EA5E9).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: Color(0xFF38BDF8),
                        ),
                        SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '听歌识曲 · 悬浮识别本机音频',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '支持内录抖音/B站正在播放的音乐及麦克风听音识曲',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Color(0xFF7DD3FC),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (widget.onOpenScheduledTimerCenter != null) ...[
                InkWell(
                  key: const ValueKey('open_scheduled_timer_center_btn'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: widget.onOpenScheduledTimerCenter,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: widget.palette.accentLightColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: widget.palette.accentLightColor.withValues(alpha: 0.42),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.alarm_rounded,
                          size: 16,
                          color: widget.palette.accentLightColor,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '高级定时中心（定时播放 / 停播 / 关闭 App）',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (widget.activeScheduledTimerSummary != null &&
                                  widget.activeScheduledTimerSummary!.isNotEmpty)
                                Text(
                                  widget.activeScheduledTimerSummary!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: widget.palette.accentLightColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              const Text(
                '空间听感预设',
                style: TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: DiscoveryUiRepository.spatialEqPresets.map((preset) {
                  final active = preset == _selectedEqPreset;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _selectedEqPreset = preset);
                      widget.settings.discoveryPreference.lastSpatialEqPreset =
                          preset;
                      widget.onSelectSpatialEqPreset?.call(preset);
                      widget.onPreferenceChanged?.call();
                      _emitHint('已应用并记忆 DSP 听感预设：$preset');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: active
                            ? _selectedMode.accentColor
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        preset,
                        style: TextStyle(
                          color: active ? const Color(0xFF0A1422) : Colors.white70,
                          fontSize: 11,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              const Text(
                '睡眠定时 · 渐弱停播',
                style: TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: DiscoveryUiRepository.sleepTimerOptions.map((opt) {
                  final active = opt == _selectedSleepTimer;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _selectedSleepTimer = opt);
                      widget.onSelectSleepTimer?.call(opt);
                      _emitHint('睡眠定时已设置：$opt');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: active
                            ? widget.palette.accentLightColor
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        opt,
                        style: TextStyle(
                          color: active ? const Color(0xFF0A1422) : Colors.white70,
                          fontSize: 11,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ],
      ),
    );
  }

  Widget _buildListeningAlgorithmCard(UserListeningAlgorithmReport report) {
    final accent = widget.palette.accentLightColor;
    Widget statChip(String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: const TextStyle(color: Colors.white60, fontSize: 10)),
            const SizedBox(width: 4),
            Text(
              value,
              style: TextStyle(
                color: accent,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: const ValueKey('listening_algorithm_analysis_card'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.analytics_outlined, size: 16, color: accent),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '当前听歌算法分析结果',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                report.timeSlotLabel,
                style: const TextStyle(color: Colors.white54, fontSize: 10),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              statChip('样本轨迹', '${report.learnedTrackCount} 首'),
              statChip('收藏权重', '${report.favoriteCount} 首'),
              statChip('近期播放', '${report.recentCount} 首'),
              statChip('当前情绪', report.currentMoodLabel),
              statChip('策略天平', '熟${report.familiarPercent}% / 探${report.explorePercent}%'),
              if (report.completionRatePercent > 0 || report.quickSkipRatePercent > 0)
                statChip('完播 / 跳过', '${report.completionRatePercent}% / ${report.quickSkipRatePercent}%'),
              if (report.activeCooldownCount > 0)
                statChip('冷却防复推', '${report.activeCooldownCount} 首'),
              if (report.shortTermTrendLabel != '暂无短期漂移')
                statChip('短期动态', report.shortTermTrendLabel),
            ],
          ),
          if (report.topArtists.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              '常听歌手亲和度权重 Top',
              style: TextStyle(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            for (final a in report.topArtists)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 72,
                      child: Text(
                        a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 10.5),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: a.ratio,
                          minHeight: 5,
                          backgroundColor: Colors.white.withValues(alpha: 0.10),
                          valueColor: AlwaysStoppedAnimation<Color>(accent),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      a.score.toStringAsFixed(1),
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 9.8,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (report.topTagWeights.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              '听歌风格 DNA 真实占比',
              style: TextStyle(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final t in report.topTagWeights)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: accent.withValues(alpha: 0.38)),
                    ),
                    child: Text(
                      '${t.tag} ${t.percent}%',
                      style: TextStyle(
                        color: accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (report.topCategories.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '常逛分类偏爱：${report.topCategories.map((e) => e.label).join(' · ')}',
              style: const TextStyle(color: Colors.white70, fontSize: 10.5),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            report.strategyNote,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 10.2,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackCooldownSelector() {
    final pref = widget.settings.discoveryPreference;
    final activeHours = pref.trackCooldownHours;
    final cooledCount = pref.activeCooldownCount();
    final accent = widget.palette.accentLightColor;
    const options = <({int hours, String label})>[
      (hours: 0, label: '关闭'),
      (hours: 2, label: '2小时'),
      (hours: 6, label: '6小时'),
      (hours: 24, label: '24小时'),
      (hours: 72, label: '3天'),
      (hours: 168, label: '7天'),
    ];
    return Column(
      key: const ValueKey('track_cooldown_selector'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.hourglass_bottom_rounded, size: 13, color: accent),
            const SizedBox(width: 4),
            const Expanded(
              child: Text(
                '听完防复推冷却期',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (cooledCount > 0)
              GestureDetector(
                key: const ValueKey('clear_cooldown_history_btn'),
                onTap: () {
                  HapticFeedback.lightImpact();
                  pref.clearCooldownHistory();
                  widget.onPreferenceChanged?.call();
                  setState(() {});
                  _emitHint('已清空 $cooledCount 首冷却记录，全部歌曲重新参与推荐');
                },
                child: Text(
                  '冷却中 $cooledCount 首 · 清空',
                  style: TextStyle(
                    color: accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            else
              Text(
                activeHours == 0 ? '已关闭' : '听完 $activeHours 小时内不复推',
                style: const TextStyle(color: Colors.white54, fontSize: 10),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final opt in options)
              GestureDetector(
                key: ValueKey('track_cooldown_opt_${opt.hours}'),
                onTap: () {
                  if (pref.trackCooldownHours == opt.hours) return;
                  HapticFeedback.selectionClick();
                  setState(() => pref.trackCooldownHours = opt.hours);
                  widget.onPreferenceChanged?.call();
                  _emitHint(
                    opt.hours == 0
                        ? '已关闭单曲听完防复推冷却'
                        : '已设置：单曲听完后 ${opt.label}内不再重复推荐',
                  );
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: activeHours == opt.hours
                        ? accent
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    opt.label,
                    style: TextStyle(
                      color: activeHours == opt.hours
                          ? const Color(0xFF0A1422)
                          : Colors.white70,
                      fontSize: 10.5,
                      fontWeight: activeHours == opt.hours
                          ? FontWeight.w800
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '单曲播完或听满 65% 后自动记入冷却，设定时长内跨平台不再重复推荐（到期自动恢复）',
          key: const ValueKey('track_cooldown_rule_hint'),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.52),
            fontSize: 10,
            height: 1.35,
          ),
        ),
      ],
    );
  }

  Widget _buildQuickSkipBlacklistSelector() {
    final pref = widget.settings.discoveryPreference;
    final enabled = pref.quickSkipBlacklistEnabled;
    final activeSeconds = pref.quickSkipBlacklistSeconds.clamp(5, 120);
    final accent = widget.palette.accentLightColor;
    const options = <int>[10, 15, 20, 30, 45, 60];
    return Column(
      key: const ValueKey('quick_skip_blacklist_selector'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.skip_next_rounded, size: 14, color: accent),
            const SizedBox(width: 4),
            const Expanded(
              child: Text(
                '快切自动加入不推荐黑名单',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              enabled ? '$activeSeconds秒内切歌拉黑' : '已关闭',
              style: TextStyle(
                color: enabled ? accent : Colors.white54,
                fontSize: 10,
                fontWeight: enabled ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              height: 24,
              child: Transform.scale(
                scale: 0.72,
                alignment: Alignment.centerRight,
                child: Switch.adaptive(
                  key: const ValueKey('quick_skip_blacklist_switch'),
                  value: enabled,
                  activeTrackColor: accent.withValues(alpha: 0.55),
                  activeThumbColor: accent,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => pref.quickSkipBlacklistEnabled = v);
                    widget.onPreferenceChanged?.call();
                    _emitHint(
                      v
                          ? '已开启：$activeSeconds 秒内手动切歌将自动加入不推荐黑名单'
                          : '已关闭快切自动拉黑（仅保留左滑丢弃拉黑）',
                    );
                  },
                ),
              ),
            ),
          ],
        ),
        if (enabled) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final sec in options)
                GestureDetector(
                  key: ValueKey('quick_skip_blacklist_opt_$sec'),
                  onTap: () {
                    if (pref.quickSkipBlacklistSeconds == sec) return;
                    HapticFeedback.selectionClick();
                    setState(() => pref.quickSkipBlacklistSeconds = sec);
                    widget.onPreferenceChanged?.call();
                    _emitHint('已设置：$sec 秒内手动切歌自动加入不推荐黑名单');
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: activeSeconds == sec
                          ? accent
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$sec秒',
                      style: TextStyle(
                        color: activeSeconds == sec
                            ? const Color(0xFF0A1422)
                            : Colors.white70,
                        fontSize: 10.5,
                        fontWeight: activeSeconds == sec
                            ? FontWeight.w800
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: accent,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
              thumbColor: Colors.white,
              trackHeight: 2.8,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              key: const ValueKey('quick_skip_blacklist_slider'),
              value: activeSeconds.clamp(5, 90).toDouble(),
              min: 5,
              max: 90,
              divisions: 17,
              onChanged: (v) {
                final sec = v.round().clamp(5, 90);
                setState(() => pref.quickSkipBlacklistSeconds = sec);
              },
              onChangeEnd: (v) {
                final sec = v.round().clamp(5, 90);
                pref.quickSkipBlacklistSeconds = sec;
                widget.onPreferenceChanged?.call();
                _emitHint('已设置：$sec 秒内手动切歌自动加入不推荐黑名单');
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildExploreCard({
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.56), fontSize: 10.5),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  String _formatCount(int n) {
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}w';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }
}
