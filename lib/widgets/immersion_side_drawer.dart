import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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
    this.onVibeFeedChanged,
    this.onResumeCurrentSong,
    this.recentlyPlayed = const [],
    this.favorites = const [],
    this.currentSong,
    this.isPlaying = false,
    this.currentPosition = Duration.zero,
    this.totalDuration = Duration.zero,
    this.activeSleepTimerLabel = '关闭',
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
  final void Function(VibePlayMode mode, List<VibeFlowTrackItem> tracks)? onVibeFeedChanged;
  final VoidCallback? onResumeCurrentSong;
  final List<SongInfo> recentlyPlayed;
  final List<SongInfo> favorites;
  final SongInfo? currentSong;
  final bool isPlaying;
  final Duration currentPosition;
  final Duration totalDuration;
  final String activeSleepTimerLabel;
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

  @override
  State<ImmersionSideDrawer> createState() => _ImmersionSideDrawerState();
}

class _ImmersionSideDrawerState extends State<ImmersionSideDrawer>
    with SingleTickerProviderStateMixin {
  late final PageController _vibePageController;
  late final AnimationController _vinylController;

  /// 0 = 享乐沉浸流；1 = 分类 · 模式探索
  int _activeTab = 0;
  VibePlayMode _selectedMode = VibePlayMode.familiar;
  bool _isPreviewPlaying = true;
  int _currentVibeIndex = 0;
  double _exploreBalance = 0.42; // 0 = 极度熟悉，1 = 极度探索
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
  MusicCategoryTile? _activeCategoryTile;
  MusicCategoryGroup? _activeCategoryGroup;
  int _categoryPage = 0;
  bool _loadingMoreCategory = false;
  final List<SongInfo> _categoryLoadedSongs = [];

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

  VibeFlowTrackItem _vibeItemFromSong(SongInfo song, VibePlayMode mode) {
    final qLabel = song.quality.badgeLabel;
    return VibeFlowTrackItem(
      id: song.id,
      title: song.title,
      artist: song.artist,
      qualityLabel: qLabel,
      bpmLabel: '${mode.label} · 当前曲目',
      tags: [mode.label, qLabel],
      lyricPrimary: song.lyrics.isNotEmpty ? song.lyrics.first.text : '${song.title} · ${song.artist}',
      lyricSecondary: song.lyrics.length > 1 ? song.lyrics[1].text : '沉浸律动 · 无缝续播',
      hotComment: '正在播放当前侧滑模式曲目',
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
        reasonTag: mode.label,
        onlineSource: song.onlineSource,
        onlineMeta: song.onlineMeta,
        coverUri: song.coverUri,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _selectedSleepTimer = widget.activeSleepTimerLabel;
    _selectedMode = widget.initialMode;
    final hasCachedTracks = widget.initialTracks != null && widget.initialTracks!.isNotEmpty;
    if (hasCachedTracks) {
      _liveTracks = widget.initialTracks!;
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
      // 当前播放列表有非侧滑栏歌曲（无论暂停还是播放）：不自动抢播，弹窗询问是否切换
      if (!hasCachedTracks) {
        _loadImmersionFeed(_selectedMode, autoPlayFirst: false);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future<void>.delayed(const Duration(milliseconds: 280), () {
          if (mounted && !_hasPromptedPlayOnOpen) {
            _hasPromptedPlayOnOpen = true;
            _promptPlayCurrentMode();
          }
        });
      });
    } else {
      // 空列表且没有任何播放歌曲：直接自动播放侧滑栏默认模式，不弹窗
      _loadImmersionFeed(_selectedMode, autoPlayFirst: true);
    }
  }

  Future<void> _promptPlayCurrentMode() async {
    if (!mounted) return;
    final shouldPlay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF122236),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: widget.palette.accentLightColor.withValues(alpha: 0.35)),
        ),
        title: const Text(
          '播放侧滑模式歌曲？',
          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          '当前已有正在播放或已加载的歌曲，是否切换播放侧滑栏「${_selectedMode.label}」模式的歌曲？',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.82), fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('暂不', style: TextStyle(color: Colors.white.withValues(alpha: 0.72))),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.palette.accentLightColor,
              foregroundColor: const Color(0xFF0A1422),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即播放', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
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
    // 若主界面切歌且新歌曲在当前沉浸流中，自动同步页码（加锁防止二次触发 onPageChanged 播歌）
    final curId = widget.currentSong?.id;
    if (_switchingToTrackId != null &&
        curId == _switchingToTrackId &&
        widget.currentPosition <= const Duration(seconds: 2)) {
      _switchingToTrackId = null;
    }
    if (curId != null && curId != oldWidget.currentSong?.id && _vibePageController.hasClients) {
      final idx = _findMatchingTrackIndex(_tracks, widget.currentSong);
      if (idx >= 0 && idx != _currentVibeIndex) {
        _isSyncingPageProgrammatically = true;
        _currentVibeIndex = idx;
        _vibePageController.jumpToPage(idx);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isSyncingPageProgrammatically = false;
        });
      }
    }
  }

  Future<void> _loadImmersionFeed(
    VibePlayMode mode, {
    required bool autoPlayFirst,
    bool preserveCurrentTrack = false,
  }) async {
    final list = await DiscoveryRecommendationService.fetchImmersionFeed(
      mode: mode,
      settings: widget.settings,
      recentlyPlayed: widget.recentlyPlayed,
      favorites: widget.favorites,
      page: 0,
      pageSize: 40,
    );
    if (!mounted || list.isEmpty) return;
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
      }
    } catch (_) {
    } finally {
      _isLoadingMoreVibe = false;
    }
  }

  @override
  void dispose() {
    _vibePageController.dispose();
    _vinylController.dispose();
    super.dispose();
  }

  void _emitHint(String msg) {
    HapticFeedback.selectionClick();
    setState(() => _statusHint = msg);
    widget.onPreviewNotice?.call(msg);
  }

  void _selectMode(VibePlayMode mode) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedMode = mode;
      _statusHint = '已切换「${mode.label}」· 自动同步至播放列表';
    });
    _loadImmersionFeed(mode, autoPlayFirst: true);
  }

  void _playVibeIndex(int index) {
    if (_tracks.isEmpty) return;
    final safeIdx = index.clamp(0, _tracks.length - 1);
    _switchingToTrackId = _tracks[safeIdx].id;
    final q = widget.settings.audio.defaultQuality;
    final songs = _tracks.map((t) => t.toSongInfo(q)).toList(growable: false);
    final queueTitle = '享乐沉浸 · ${_selectedMode.label}';
    final badge = '享乐沉浸 · ${_selectedMode.label}';
    if (widget.onPlayQueue != null) {
      widget.onPlayQueue!(songs, safeIdx, queueTitle, badge);
      setState(() {
        _isPreviewPlaying = true;
        _statusHint = '正在播放「${songs[safeIdx].title}」';
      });
    } else {
      _playVibeItem(_tracks[safeIdx]);
    }
  }

  void _playVibeItem(VibeFlowTrackItem item) {
    final idx = _tracks.indexWhere((t) => t.id == item.id);
    if (widget.currentSong?.id == item.id && widget.onTogglePlayPause != null) {
      HapticFeedback.lightImpact();
      widget.onTogglePlayPause!();
      return;
    }
    if (idx >= 0 && widget.onPlayQueue != null) {
      _playVibeIndex(idx);
      return;
    }
    HapticFeedback.lightImpact();
    final song = item.toSongInfo(widget.settings.audio.defaultQuality);
    if (widget.onPlaySong != null) {
      widget.onPlaySong!(song);
      setState(() {
        _isPreviewPlaying = true;
        _vinylController.repeat();
        _statusHint = '正在播放「${song.title} - ${song.artist}」';
      });
    } else {
      _togglePreviewPlay();
    }
  }

  Future<void> _playCategoryTile(MusicCategoryGroup group, MusicCategoryTile tile) async {
    HapticFeedback.lightImpact();
    setState(() {
      _selectedCategoryIds
        ..clear()
        ..add(tile.id);
      _loadingCategoryId = tile.id;
      _statusHint = '正在加载「${tile.label}」分类歌单...';
    });
    final tracks = await DiscoveryRecommendationService.fetchCategoryTracks(
      tile: tile,
      defaultQuality: widget.settings.audio.defaultQuality,
      page: 0,
      pageSize: 150,
    );
    if (!mounted) return;
    setState(() {
      _loadingCategoryId = null;
      if (tracks.isNotEmpty) {
        _activeCategoryTile = tile;
        _activeCategoryGroup = group;
        _categoryPage = 0;
        _categoryLoadedSongs
          ..clear()
          ..addAll(tracks);
      }
    });
    if (tracks.isEmpty) {
      _emitHint('暂未找到「${tile.label}」相关歌曲');
      return;
    }
    final queueTitle = '分类 · ${tile.label}';
    final badge = '${group.title} · ${tile.label}';
    if (widget.onPlayQueue != null) {
      widget.onPlayQueue!(tracks, 0, queueTitle, badge);
      setState(() {
        _statusHint = '已播放「${tile.label}」歌单（共 ${tracks.length} 首已加入播放列表）';
      });
    } else if (widget.onPlaySong != null) {
      widget.onPlaySong!(tracks.first);
    }
  }

  Future<void> _loadMoreCategoryTracks() async {
    final tile = _activeCategoryTile;
    final group = _activeCategoryGroup;
    if (tile == null || group == null || _loadingMoreCategory) return;
    setState(() => _loadingMoreCategory = true);
    final nextPage = _categoryPage + 1;
    try {
      final excludeKeys = [
        for (final s in _categoryLoadedSongs)
          '${s.title.trim().toLowerCase()}|${s.artist.trim().toLowerCase()}',
      ];
      final more = await DiscoveryRecommendationService.fetchCategoryTracks(
        tile: tile,
        defaultQuality: widget.settings.audio.defaultQuality,
        page: nextPage,
        pageSize: 120,
        excludeKeys: excludeKeys,
      );
      if (!mounted || _activeCategoryTile?.id != tile.id) return;
      if (more.isNotEmpty) {
        final existingIds = {for (final s in _categoryLoadedSongs) s.id};
        final fresh = [for (final s in more) if (existingIds.add(s.id)) s];
        if (fresh.isNotEmpty) {
          setState(() {
            _categoryLoadedSongs.addAll(fresh);
            _categoryPage = nextPage;
          });
          widget.onAppendQueueSongs?.call(fresh);
          _emitHint('已为「${tile.label}」追加 ${fresh.length} 首同频曲目，当前累计 ${_categoryLoadedSongs.length} 首');
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingMoreCategory = false);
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _selectedMode.accentColor.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _selectedMode.accentColor.withValues(alpha: 0.32)),
        ),
        child: Row(
          children: [
            Icon(Icons.auto_awesome_rounded, size: 13, color: _selectedMode.accentColor),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _statusHint ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
            GestureDetector(
              onTap: () => setState(() => _statusHint = null),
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
        const SizedBox(height: 8),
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
              Text(
                _isLoadingMoreVibe
                    ? '正在加载更多「${_selectedMode.label}」好歌…'
                    : '${_selectedMode.label} · 已载入 ${_tracks.length} 首 · 上下滑无限流',
                style: const TextStyle(color: Colors.white54, fontSize: 10.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        // 主体竖向 PageView（仿汽水音乐上下滑切换歌曲，卡片间保留清晰 12px 间距）
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: ClipRect(
              child: PageView.builder(
                controller: _vibePageController,
                scrollDirection: Axis.vertical,
                physics: const BouncingScrollPhysics(),
                itemCount: _tracks.length,
                onPageChanged: (idx) {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _currentVibeIndex = idx;
                    _showHotCommentBubble = false;
                  });
                  if (!_isSyncingPageProgrammatically) {
                    _playVibeIndex(idx);
                  }
                  if (idx >= _tracks.length - 5) {
                    _loadMoreImmersionFeed();
                  }
                },
                itemBuilder: (context, idx) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: _buildVibeCard(_tracks[idx], idx),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVibeCard(VibeFlowTrackItem item, int idx) {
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
                  '${idx + 1}/${_tracks.length} · 上下滑切歌',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.52), fontSize: 10.5),
                ),
              ],
            ),
          ),

          // 中央旋转黑胶极光盘（点击即触发主播放器真实播放）
          Align(
            alignment: const Alignment(0, -0.26),
            child: GestureDetector(
              onTap: () => _playVibeItem(item),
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

          // 右侧汽水标志性竖向悬浮互动栏
          Positioned(
            right: 12,
            bottom: 84,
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
                const SizedBox(height: 12),
                _buildVibeActionIcon(
                  icon: Icons.chat_bubble_outline_rounded,
                  color: _showHotCommentBubble ? item.vinylAccent : Colors.white,
                  label: _formatCount(item.commentCount),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _showHotCommentBubble = !_showHotCommentBubble);
                  },
                ),
                const SizedBox(height: 12),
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
                const SizedBox(height: 12),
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
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.30),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// 视图 B：专业播放模式 + 四维歌曲分类 + 听感与睡眠定时预留 UI
  Widget _buildExploreCategoriesView() {
    final familiarPct = ((1.0 - _exploreBalance) * 100).round();
    final explorePct = 100 - familiarPct;

    return ListView(
      key: const ValueKey('side_drawer_explore_view'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      physics: const BouncingScrollPhysics(),
      children: [
        // 1. 汽水式智能播放模式与熟悉/探索滑杆
        _buildExploreCard(
          title: '智能播放模式',
          subtitle: '类似汽水音乐的电台推流算法（UI 预览）',
          child: Column(
            children: [
              ...VibePlayMode.values.map((m) {
                final active = m == _selectedMode;
                return GestureDetector(
                  onTap: () => _selectMode(m),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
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
                        Icon(m.icon, size: 18, color: m.accentColor),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                m.label,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                m.subtitle,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.62),
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (active)
                          Icon(Icons.check_circle_rounded, color: m.accentColor, size: 18),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    '熟悉偏好 $familiarPct%',
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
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
                  value: _exploreBalance,
                  onChanged: (v) => setState(() => _exploreBalance = v),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (_activeCategoryTile != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildExploreCard(
              title: '当前分类：${_activeCategoryTile!.label}',
              subtitle: '已载入 ${_categoryLoadedSongs.length} 首 · 无数量上限 · 严格贴合该分类情绪',
              child: SizedBox(
                width: double.infinity,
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
                    _loadingMoreCategory ? '正在追加同分类好歌…' : '继续追加同分类好歌（无限扩充）',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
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
                              : widget.palette.accentLightColor.withValues(alpha: 0.28),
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
                                Text(
                                  tile.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  tile.subtitle,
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

        // 3. 专业听感 EQ 预设 + 睡眠定时渐弱停播（已接入底层 DSP）
        _buildExploreCard(
          title: '空间听感与睡眠助手',
          subtitle: '已联动底层 10 段 DSP 均衡器与渐弱停播引擎',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                      widget.onSelectSpatialEqPreset?.call(preset);
                      _emitHint('已应用 DSP 听感预设：$preset');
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
