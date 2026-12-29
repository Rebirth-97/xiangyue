import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/discovery_ui_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/app_log_service.dart';
import '../services/app_storage_service.dart';
import '../services/audio_cache_service_web.dart'
    if (dart.library.io) '../services/audio_cache_service_io.dart';
import '../services/audio_fx_service_web.dart'
    if (dart.library.io) '../services/audio_fx_service_io.dart';
import '../services/custom_audio_source_service_web.dart'
    if (dart.library.io) '../services/custom_audio_source_service_io.dart';
import '../services/download_service_web.dart'
    if (dart.library.io) '../services/download_service_io.dart';
import '../services/gitee_feedback_update_service_web.dart'
    if (dart.library.io) '../services/gitee_feedback_update_service_io.dart';
import '../services/library_scanner_web.dart'
    if (dart.library.io) '../services/library_scanner_io.dart';
import '../services/lyrics_adapt_service_web.dart'
    if (dart.library.io) '../services/lyrics_adapt_service_io.dart';
import '../services/media_notification_service.dart';
import '../services/mood_theme_engine.dart';
import '../services/platform_direct_play_service_web.dart'
    if (dart.library.io) '../services/platform_direct_play_service_io.dart';
import '../services/platform_playlist_importer_web.dart'
    if (dart.library.io) '../services/platform_playlist_importer_io.dart';
import '../services/smb_stream_proxy_web.dart'
    if (dart.library.io) '../services/smb_stream_proxy_io.dart';
import '../services/usage_analytics_service_web.dart'
    if (dart.library.io) '../services/usage_analytics_service_io.dart';
import '../services/visual_customization_service_web.dart'
    if (dart.library.io) '../services/visual_customization_service_io.dart';
import '../widgets/animated_ip_character.dart';
import '../widgets/audio_fx_panel.dart';
import '../widgets/bubble_path_animator.dart';
import '../widgets/circular_progress_ring.dart';
import '../widgets/custom_source_search_sheet.dart';
import '../widgets/download_confirm_dialog.dart';
import '../widgets/fullscreen_lyrics_page.dart';
import '../widgets/gitee_feedback_update_panel.dart';
import '../widgets/immersion_side_drawer.dart';
import '../widgets/irregular_islands_painter.dart';
import '../widgets/mood_scene_background.dart';
import '../widgets/profile_sheet.dart';
import '../widgets/recommendation_hub_sheet.dart';
import '../widgets/settings_sheet.dart';

enum _ActivePlaybackOrigin { none, sideDrawer, discoveryHub, other }

/// 《享乐》高还原不规则异型音乐播放主界面。
///
/// 严格按照五层 Stack 架构（从底到顶）：
/// 1. BackgroundLayer：全屏封面背景 + 底部深蓝灰至深海蓝线性渐变遮罩。
/// 2. LyricsAndHeaderLayer：极简居中顶栏 + 歌名/歌手/音质胶囊 + ShaderMask 渐隐滚动歌词。
/// 3. CharacterZoneLayer：左下角深色不规则弧形容器 + 严格边界约束的听歌角色插槽。
/// 4. BubblePathLayer：RepaintBoundary 包裹的双通道 PathMetric 约束气泡粒子动效。
/// 5. ControlIslandsLayer：右下角白色/绿色异型流体容器 + 发光环形进度条 + 全部矢量按钮 + 微笑设置区。
class MusicPlayerPage extends StatefulWidget {
  const MusicPlayerPage({super.key, this.characterSlot});

  /// 角色展示位插槽（默认使用内置听歌男孩插画，支持后续直接替换为 3D / Lottie / Rive 组件）
  final Widget? characterSlot;

  @override
  State<MusicPlayerPage> createState() => _MusicPlayerPageState();
}

enum _ActiveTopPopover { none, quality, loop }

class _MusicPlayerPageState extends State<MusicPlayerPage>
    with TickerProviderStateMixin {
  final ScrollController _lyricsController = ScrollController();
  late final AnimationController _mirrorController;
  late final AnimationController _sideDrawerController;
  late final AnimationController _audioFxDrawerController;
  PlayerSettings _settings = PlayerSettings();
  final List<SongInfo> _playlist = [];
  final Map<String, List<SongInfo>> _libraryCatalog = {};
  final List<SongInfo> _favoriteSongsCatalog = [];
  final List<SongInfo> _recentlyPlayed = [];
  final Set<String> _favoriteSongIds = {};

  /// 搜索试听或跨非当前曲库试听时的临时播放曲目（默认不加入当前正在播放列表 `_playlist`）
  SongInfo? _ephemeralPlayingSong;

  /// 发现推荐 / 享乐沉浸流 / 分类探索 自动注入的「临时当前播放歌单」（优先循环播放，不污染原曲库）
  final List<SongInfo> _tempQueueCatalog = [];
  String _tempQueueTitle = '临时播放歌单';

  /// 当前通过侧滑栏模式/分类播放时的主页悬浮提醒标签（如「享乐沉浸 · 熟悉模式」「情绪磁场 · 治愈晴空」）
  String? _activeSideModeBadge;
  final GlobalKey _modeCapsuleAnchorKey = GlobalKey();
  final GlobalKey _playerStackKey = GlobalKey();
  final GlobalKey _lyricsViewportKey = GlobalKey();
  double? _measuredLyricsTopY;
  _ActivePlaybackOrigin _activePlaybackOrigin = _ActivePlaybackOrigin.none;
  VibePlayMode _activeSideVibeMode = VibePlayMode.familiar;
  List<VibeFlowTrackItem>? _activeSideVibeTracks;

  bool get _isSideDrawerQueueActive {
    if (_activePlaybackOrigin == _ActivePlaybackOrigin.sideDrawer) {
      return _playlist.isNotEmpty || _ephemeralPlayingSong != null;
    }
    if (_ephemeralPlayingSong == null &&
        _playlist.isNotEmpty &&
        _settings.isLibraryKeySelected('temp_queue') &&
        ((_activeSideModeBadge != null && _activeSideModeBadge!.isNotEmpty) ||
            _tempQueueTitle.startsWith('享乐沉浸 · ') ||
            _tempQueueTitle.startsWith('分类 · '))) {
      return true;
    }
    return false;
  }

  double _ipHeadDragAccumDx = 0.0;
  bool _isDraggingIpHead = false;
  bool _isSideDrawerAutoOpening = false;
  double _sideDrawerCloseDragAccumDx = 0.0;
  bool _isSideDrawerAutoClosing = false;
  DateTime? _drawerReopenSuppressUntil;
  double _qualityDragAccumDx = 0.0;
  bool _isDraggingQuality = false;
  bool _isAudioFxDrawerAutoOpening = false;
  double _audioFxDrawerCloseDragAccumDx = 0.0;
  bool _isAudioFxDrawerAutoClosing = false;

  /// 当前正在播放的「享乐 · 发现推荐」所属平台（再次打开发现推荐时自动聚焦该平台）
  DiscoveryPlatform? _activeDiscoveryPlatform;
  final ValueNotifier<DiscoveryPlaybackSnapshot> _discoveryPlaybackNotifier =
      ValueNotifier<DiscoveryPlaybackSnapshot>(
        const DiscoveryPlaybackSnapshot(),
      );

  void _syncDiscoveryPlaybackSnapshot() {
    final song = _currentSong;
    final next = DiscoveryPlaybackSnapshot(
      songId: song?.id,
      songTitle: song?.title,
      songArtist: song?.artist,
      isPlaying: _isPlaying,
      activeQueueTitle: _settings.isLibraryKeySelected('temp_queue')
          ? _tempQueueTitle
          : '',
    );
    if (_discoveryPlaybackNotifier.value != next) {
      _discoveryPlaybackNotifier.value = next;
    }
  }

  DiscoveryPlatform _resolveInitialDiscoveryPlatform() {
    if (!_isPlaying && _playlist.isEmpty) {
      return DiscoveryPlatform.xiangyue;
    }
    if (_settings.isLibraryKeySelected('temp_queue')) {
      if (_activeDiscoveryPlatform != null) {
        return _activeDiscoveryPlatform!;
      }
      final t = _tempQueueTitle;
      if (t.contains('汽水')) return DiscoveryPlatform.qishui;
      if (t.contains('网易云')) return DiscoveryPlatform.netease;
      if (t.contains('QQ')) return DiscoveryPlatform.qqmusic;
      if (t.contains('酷狗')) return DiscoveryPlatform.kugou;
      if (t.contains('酷我')) return DiscoveryPlatform.kuwo;
    }
    return DiscoveryPlatform.xiangyue;
  }

  int _songIndex = 0;
  Duration _currentPosition = Duration.zero;
  late AudioQuality _currentQuality;
  PlayLoopMode _loopMode = PlayLoopMode.listLoop;
  bool _isPlaying = false;
  bool _isSeeking = false;
  double _favoriteBounce = 1.0;

  bool _isMirrored = false;
  MoodPalette _targetPalette = MoodPalette.forMood(SongMood.healing);
  int _paletteEpoch = 0;

  // 图三红框位置悬浮状态提示条状态
  String? _toastMessage;
  bool _toastVisible = false;
  Timer? _toastTimer;

  // 原始指针双击非按钮区检测（零 300ms 单击延迟、绝不干扰按钮与歌词滚动）
  Offset? _pointerDownPos;
  DateTime? _pointerDownAt;
  DateTime? _lastNonButtonTapAt;
  Offset? _lastNonButtonTapPos;

  bool get _isFavorite {
    final song = _currentSong;
    if (song == null) return false;
    if (_favoriteSongIds.contains(song.id)) return true;
    for (final pl in _settings.customPlaylists) {
      if (!_isPlatformImportedCustomPlaylist(pl) &&
          pl.tracks.any((t) => t.id == song.id)) {
        return true;
      }
    }
    return false;
  }

  int _activeLyricIndex = 0;
  final Set<String> _inflightLyricsAdaptIds = <String>{};
  double _lyricItemExtent = 30.0;
  bool _isDraggingLyrics = false;
  int? _previewLyricIndex;
  int _lyricLongPressStartIndex = 0;
  Duration _lyricLongPressStartSongPos = Duration.zero;
  double _lyricLongPressStartGlobalY = 0.0;
  double _lyricLongPressStartScrollOffset = 0.0;
  int? _lastLiveSeekedLyricIndex;
  Timer? _liveLyricSeekThrottle;
  int _volumeFadeEpoch = 0;
  Timer? _playbackTimer;

  // 右下角微笑设置入口：单击进设置、双击进自定义音源搜索
  Timer? _smileSingleTapTimer;
  DateTime? _lastSmileTapAt;

  // 播放列表按钮：单击打开播放列表、双击展开跨平台歌曲推荐广场
  Timer? _playlistSingleTapTimer;
  DateTime? _lastPlaylistTapAt;

  // 睡眠定时渐弱停播
  Timer? _sleepTimer;
  String _sleepTimerLabel = '关闭';
  bool _stopAfterCurrentTrack = false;

  AudioPlayer? _audioPlayer;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<int?>? _audioSessionSub;
  String? _loadedSongId;
  bool _hasRealAudioSource = false;
  int _loadEpoch = 0;
  int _seekSeq = 0;
  bool _isModalSheetOpen = false;
  _ActiveTopPopover _activePopover = _ActiveTopPopover.none;

  SongInfo? get _currentSong =>
      _ephemeralPlayingSong ??
      (_playlist.isEmpty
          ? null
          : _playlist[_songIndex.clamp(0, _playlist.length - 1)]);

  /// 返回当前歌曲支持手动切换的在线多档音质列表；本地/NAS/单一格式文件返回空列表（自动按文件真实音质展示）
  List<AudioQuality> _switchableQualitiesFor(SongInfo? song) {
    if (song == null || !song.isSwitchableOnlineTrack) return const [];
    final avail = availableDownloadQualitiesForSong(song, _settings);
    return avail.length > 1 ? avail : const [];
  }

  /// 本地/NAS 固定格式文件强制自动切换显示文件真实音质（HR/SQ/HQ/SD）；仅在线多音质音源使用默认/手动切换音质
  AudioQuality get _effectiveQuality {
    final song = _currentSong;
    if (song == null) return _currentQuality;
    final switchable = _switchableQualitiesFor(song);
    if (switchable.isNotEmpty) {
      return switchable.contains(_currentQuality)
          ? _currentQuality
          : switchable.first;
    }
    return song.quality;
  }

  PlayerVectorIconType _qualityToIconType(AudioQuality q) => switch (q) {
    AudioQuality.hiRes => PlayerVectorIconType.qualityHr,
    AudioQuality.sq => PlayerVectorIconType.qualitySq,
    AudioQuality.hq => PlayerVectorIconType.qualityHq,
    AudioQuality.standard => PlayerVectorIconType.qualityStd,
  };

  double get _progress {
    final song = _currentSong;
    if (song == null) return 0.0;
    final totalMs = song.duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (_currentPosition.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _mirrorController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 780),
    );
    _sideDrawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _audioFxDrawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    final song = _currentSong;
    _currentPosition = song?.initialPosition ?? Duration.zero;
    _currentQuality = song?.quality ?? _settings.audio.defaultQuality;
    _activeLyricIndex = _findLyricIndexFor(_currentPosition);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_currentSong != null) {
        _scrollLyricsToIndex(_activeLyricIndex, animated: false);
      }
      _syncMediaNotification(force: true);
    });
    _startPlaybackTimer();
    _initAudioPlayer();
    MediaNotificationService.instance.init(
      _handleMediaNotificationAction,
      onDesktopLyricsAction: _handleDesktopLyricsAction,
    );
    unawaited(
      _restorePersistedState().whenComplete(() {
        if (mounted) {
          unawaited(
            UsageAnalyticsService.recordAppLaunch(giteeConfig: _settings.gitee),
          );
        }
      }),
    );
  }

  void _handleMediaNotificationAction(String action, Duration? seekPosition) {
    if (!mounted) return;
    switch (action) {
      case 'play':
        if (!_isPlaying) _togglePlayPause();
        break;
      case 'pause':
        if (_isPlaying) _togglePlayPause();
        break;
      case 'toggle':
        _togglePlayPause();
        break;
      case 'previous':
        _switchSong(-1, autoPlay: true);
        break;
      case 'next':
        _switchSong(1, autoPlay: true);
        break;
      case 'seek':
        final song = _currentSong;
        if (song != null && seekPosition != null) {
          final maxMs = song.duration.inMilliseconds > 0
              ? song.duration.inMilliseconds
              : 0;
          final clampedMs = maxMs > 0
              ? seekPosition.inMilliseconds.clamp(0, maxMs)
              : seekPosition.inMilliseconds.clamp(0, 1 << 30);
          final target = Duration(milliseconds: clampedMs);
          _updatePosition(target, animateLyrics: false);
          unawaited(_performAudioSeek(target));
          _syncMediaNotification(force: true);
        }
        break;
      case 'stop':
        if (_isPlaying) _togglePlayPause();
        break;
      case 'cycle_loop':
        final modes = PlayLoopMode.values;
        final nextMode = modes[(_loopMode.index + 1) % modes.length];
        _selectLoopMode(nextMode);
        break;
      case 'toggle_desktop_lyrics':
        unawaited(_toggleDesktopLyricsFromExternal());
        break;
    }
  }

  Future<void> _toggleDesktopLyricsFromExternal() async {
    if (!mounted) return;
    final nextEnabled = !_settings.lyrics.desktopLyricsEnabled;
    if (nextEnabled) {
      final hasPerm = await MediaNotificationService.instance
          .checkOverlayPermission();
      if (!mounted) return;
      if (!hasPerm) {
        await MediaNotificationService.instance.requestOverlayPermission();
        _showStatusToast('请先授予悬浮窗权限以开启桌面歌词');
        return;
      }
    }
    setState(() {
      _settings.lyrics.desktopLyricsEnabled = nextEnabled;
      if (!nextEnabled) {
        _settings.lyrics.desktopLyricsLocked = false;
      }
    });
    _persistState();
    _syncMediaNotification(force: true);
    _showStatusToast(nextEnabled ? '已开启桌面歌词' : '已关闭桌面歌词');
  }

  final ValueNotifier<FullScreenLyricsSnapshot> _fullScreenLyricsNotifier =
      ValueNotifier<FullScreenLyricsSnapshot>(
        const FullScreenLyricsSnapshot(
          title: '享乐',
          artist: '',
          primary: '',
          secondary: '',
          windowLines: <String>[],
          activeIndexInWindow: 0,
          isPlaying: false,
        ),
      );

  void _openFullScreenLyricsPage() {
    _syncLyricsOverlayAndBluetooth(force: true);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (pageCtx) => FullScreenLyricsPage(
          snapshotListenable: _fullScreenLyricsNotifier,
          config: _settings.lyrics,
          onConfigChanged: () {
            _persistState();
            _syncLyricsOverlayAndBluetooth(force: true);
          },
          onOpenPlayer: () {
            if (Navigator.of(pageCtx).canPop()) {
              Navigator.of(pageCtx).pop();
            }
          },
          onOpenLyricsSettings: () {
            if (Navigator.of(pageCtx).canPop()) {
              Navigator.of(pageCtx).pop();
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _openSettingsSheet(
                  initialTab: 2,
                  initialAudioLyricsSubTab: 2,
                );
              }
            });
          },
        ),
      ),
    );
  }

  void _handleDesktopLyricsAction(String action, dynamic value) {
    if (!mounted) return;
    switch (action) {
      case 'open_player':
        Navigator.of(context).popUntil((route) => route.isFirst);
        break;
      case 'open_lyrics_settings':
        Navigator.of(context).popUntil((route) => route.isFirst);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _openSettingsSheet(initialTab: 2, initialAudioLyricsSubTab: 2);
          }
        });
        break;
      case 'open_fullscreen_lyrics':
        Navigator.of(context).popUntil((route) => route.isFirst);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openFullScreenLyricsPage();
        });
        break;
      case 'close':
        setState(() {
          _settings.lyrics.desktopLyricsEnabled = false;
          _settings.lyrics.desktopLyricsLocked = false;
        });
        _persistState();
        _syncLyricsOverlayAndBluetooth(force: true);
        _showStatusToast('已关闭桌面歌词');
        break;
      case 'lock':
        setState(() {
          _settings.lyrics.desktopLyricsLocked = (value as bool?) ?? true;
        });
        _persistState();
        _showStatusToast(
          _settings.lyrics.desktopLyricsLocked
              ? '已锁定桌面歌词（可在设置 → 歌词适配中解锁）'
              : '已解锁桌面歌词',
        );
        break;
      case 'fontSize':
        if (value is num) {
          setState(() {
            _settings.lyrics.desktopLyricsFontSize =
                value.toDouble().clamp(13.0, 28.0);
          });
          _persistState();
        }
        break;
      case 'config_patch':
        if (value is Map) {
          setState(() {
            final cfg = _settings.lyrics;
            final s = value['style'];
            if (s is String && (s == 'player' || s == 'mv_dual')) {
              cfg.desktopLyricsStyle = s;
            }
            final lc = value['lineCount'];
            if (lc is num) {
              cfg.desktopLyricsLineCount = lc.toInt().clamp(1, 5);
            }
            final fs = value['fontSize'];
            if (fs is num) {
              cfg.desktopLyricsFontSize = fs.toDouble().clamp(13.0, 28.0);
            }
            final wp = value['widthPercent'];
            if (wp is num) {
              cfg.desktopLyricsWidthPercent = wp.toDouble().clamp(0.55, 1.0);
            }
            final hd = value['heightDp'];
            if (hd is num) {
              cfg.desktopLyricsHeightDp = hd.toDouble().clamp(0.0, 280.0);
            }
            final hc = value['highlightColor'];
            if (hc is num) {
              cfg.desktopLyricsHighlightColor = hc.toInt();
            }
            final nc = value['normalColor'];
            if (nc is num) {
              cfg.desktopLyricsNormalColor = nc.toInt();
            }
            final bc = value['bgColor'];
            if (bc is num) {
              cfg.desktopLyricsBgColor = bc.toInt();
            }
            final bo = value['bgOpacity'];
            if (bo is num) {
              cfg.desktopLyricsBgOpacity = bo.toDouble().clamp(0.0, 1.0);
            }
            final lk = value['locked'];
            if (lk is bool) {
              cfg.desktopLyricsLocked = lk;
            }
          });
          _persistState();
          _syncLyricsOverlayAndBluetooth(force: false);
        }
        break;
    }
  }

  ({String primary, String secondary}) _extractCurrentLyricPair() {
    final song = _currentSong;
    if (song == null) return (primary: '', secondary: '');
    if (song.lyrics.isEmpty) {
      return (primary: song.title.trim(), secondary: song.artist.trim());
    }
    final idx = _activeLyricIndex.clamp(0, song.lyrics.length - 1);
    final raw = song.lyrics[idx].text.trim();
    if (raw.contains('\n')) {
      final parts = raw
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parts.length >= 2) {
        return (primary: parts[0], secondary: parts[1]);
      }
      if (parts.isNotEmpty) {
        return (primary: parts[0], secondary: '');
      }
    }
    String nextLine = '';
    if (idx + 1 < song.lyrics.length) {
      final nextRaw = song.lyrics[idx + 1].text.trim();
      nextLine = nextRaw.split('\n').first.trim();
    }
    return (primary: raw, secondary: nextLine);
  }

  ({List<String> lines, int activeIndex}) _extractCurrentLyricWindow(
    int count,
  ) {
    final safeCount = count.clamp(1, 5);
    final song = _currentSong;
    if (song == null) {
      return (lines: const <String>[], activeIndex: 0);
    }
    if (song.lyrics.isEmpty) {
      return (
        lines: <String>[
          if (song.title.trim().isNotEmpty) song.title.trim(),
          if (safeCount >= 2 && song.artist.trim().isNotEmpty)
            song.artist.trim(),
        ],
        activeIndex: 0,
      );
    }
    final total = song.lyrics.length;
    final current = _activeLyricIndex.clamp(0, total - 1);
    final half = safeCount ~/ 2;
    int start = (current - half).clamp(0, math.max(0, total - safeCount));
    final end = math.min(total, start + safeCount);
    final window = <String>[
      for (int i = start; i < end; i++)
        song.lyrics[i].text.replaceAll('\n', ' · ').trim(),
    ];
    return (
      lines: window,
      activeIndex: (current - start).clamp(0, math.max(0, window.length - 1)),
    );
  }

  void _syncLyricsOverlayAndBluetooth({bool force = false}) {
    final cfg = _settings.lyrics;
    final song = _currentSong;
    final pair = _extractCurrentLyricPair();
    final window = _extractCurrentLyricWindow(cfg.desktopLyricsLineCount);

    _fullScreenLyricsNotifier.value = FullScreenLyricsSnapshot(
      title: song?.title ?? '享乐',
      artist: song?.artist ?? '',
      primary: pair.primary,
      secondary: pair.secondary,
      windowLines: window.lines,
      activeIndexInWindow: window.activeIndex,
      isPlaying: _isPlaying,
    );

    if (force) {
      unawaited(
        MediaNotificationService.instance.updateDesktopLyricsConfig(
          enabled: cfg.desktopLyricsEnabled,
          locked: cfg.desktopLyricsLocked,
          fontSize: cfg.desktopLyricsFontSize,
          dualLine: cfg.desktopLyricsDualLine,
          style: cfg.desktopLyricsStyle,
          lineCount: cfg.desktopLyricsLineCount,
          widthPercent: cfg.desktopLyricsWidthPercent,
          heightDp: cfg.desktopLyricsHeightDp,
          highlightColor: cfg.desktopLyricsHighlightColor,
          normalColor: cfg.desktopLyricsNormalColor,
          bgColor: cfg.desktopLyricsBgColor,
          bgOpacity: cfg.desktopLyricsBgOpacity,
        ),
      );
    }
    if (!cfg.desktopLyricsEnabled && !cfg.bluetoothLyricsEnabled && !force) {
      return;
    }
    unawaited(
      MediaNotificationService.instance.updateLyricBroadcast(
        primary: pair.primary,
        secondary: pair.secondary,
        lines: window.lines,
        activeIndex: window.activeIndex,
        title: song?.title ?? '享乐',
        artist: song?.artist ?? '',
        isPlaying: _isPlaying,
        bluetoothLyricsEnabled: cfg.bluetoothLyricsEnabled,
        desktopLyricsEnabled: cfg.desktopLyricsEnabled,
        force: force,
      ),
    );
  }

  void _syncMediaNotification({bool force = false}) {
    _syncLyricsOverlayAndBluetooth(force: force);
    _syncDiscoveryPlaybackSnapshot();
    final song = _currentSong;
    if (song == null) {
      unawaited(
        MediaNotificationService.instance.showIdle(
          loopMode: _loopMode.name,
          desktopLyricsEnabled: _settings.lyrics.desktopLyricsEnabled,
          force: force,
        ),
      );
      return;
    }
    unawaited(
      MediaNotificationService.instance.updatePlayback(
        song: song,
        isPlaying: _isPlaying,
        position: _currentPosition,
        loopMode: _loopMode.name,
        desktopLyricsEnabled: _settings.lyrics.desktopLyricsEnabled,
        force: force,
      ),
    );
  }

  void _initAudioPlayer() {
    try {
      final player = AudioPlayer(
        handleInterruptions: true,
        androidApplyAudioAttributes: true,
      );
      _audioPlayer = player;
      AudioFxService.instance.bindPlayer(player);
      _audioSessionSub = player.androidAudioSessionIdStream.listen((sid) {
        if (!mounted || sid == null || sid <= 0) return;
        unawaited(AudioFxService.instance.attachSession(sid, _settings.audio.fx));
        unawaited(AudioFxService.instance.applySpeedAndPitch(player, _settings.audio.fx));
      });

      _posSub = player.positionStream.listen((pos) {
        if (!mounted || !_hasRealAudioSource || _isSeeking || _isDraggingLyrics)
          return;
        final song = _currentSong;
        if (song == null || song.id != _loadedSongId) return;
        final newIndex = _findLyricIndexFor(pos);
        final lyricChanged = newIndex != _activeLyricIndex;
        setState(() {
          _currentPosition = pos;
          _activeLyricIndex = newIndex;
        });
        if (lyricChanged) {
          _scrollLyricsToIndex(newIndex, animated: true);
          _syncLyricsOverlayAndBluetooth();
        }
      });

      _durSub = player.durationStream.listen((realDur) {
        if (!mounted || realDur == null || realDur <= Duration.zero) return;
        final song = _currentSong;
        if (song == null || song.id != _loadedSongId) return;
        if ((song.duration - realDur).abs() >
            const Duration(milliseconds: 500)) {
          setState(() {
            if (_ephemeralPlayingSong?.id == song.id) {
              _ephemeralPlayingSong = _ephemeralPlayingSong!.copyWith(
                duration: realDur,
              );
            }
            if (_playlist.isNotEmpty &&
                _songIndex < _playlist.length &&
                _playlist[_songIndex].id == song.id) {
              _playlist[_songIndex] = _playlist[_songIndex].copyWith(
                duration: realDur,
              );
            }
          });
          _persistState();
          _syncMediaNotification(force: true);
        }
      });

      _stateSub = player.playerStateStream.listen((state) {
        if (!mounted || !_hasRealAudioSource) return;
        if (state.processingState == ProcessingState.completed) {
          if (_stopAfterCurrentTrack) {
            _stopAfterCurrentTrack = false;
            _sleepTimerLabel = '关闭';
            setState(() => _isPlaying = false);
            _showStatusToast('本首曲目已播完，睡眠定时自动停播');
            return;
          }
          if (_loopMode == PlayLoopMode.singleLoop) {
            unawaited(player.seek(Duration.zero).then((_) => player.play()));
          } else {
            _switchSong(1, autoPlay: true);
          }
          return;
        }
        if (state.playing != _isPlaying &&
            state.processingState != ProcessingState.loading &&
            state.processingState != ProcessingState.buffering) {
          setState(() => _isPlaying = state.playing);
          _syncMediaNotification(force: true);
        }
      });
    } catch (_) {
      _audioPlayer = null;
    }
  }

  static String _platformCodeLabel(String code) => switch (code) {
    'tx' => 'QQ音乐',
    'wy' => '网易云',
    'kw' => '酷我',
    'kg' => '酷狗',
    _ => code.toUpperCase(),
  };

  static bool _sourceSupportsPlatform(
    CustomAudioSource source,
    String platformCode,
  ) {
    if (source.supportedPlatforms.isEmpty) return true;
    return source.supportedPlatforms.any(
      (p) => p.toLowerCase() == platformCode.toLowerCase(),
    );
  }

  static bool _hasDirectOnlineTrackId(SongInfo song) {
    final meta = song.onlineMeta;
    if (meta == null) return false;
    if (meta['noHash'] == true) return false;
    for (final k in const ['hash', 'songmid', 'id']) {
      final v = meta[k]?.toString().trim() ?? '';
      if (v.isNotEmpty && v != '0') return true;
    }
    return false;
  }

  /// 在线曲目高品质解析链（平台原生高品质优先 -> 同平台同曲目自定义音源多档降级 -> 严格同名同歌手防串歌跨平台换源）
  Future<
    ({
      String? url,
      String message,
      String? switchedLabel,
      Map<String, String>? headers,
    })?
  >
  _resolveOnlineTrackWithFallback({
    required SongInfo song,
    required List<CustomAudioSource> enabledSources,
    required AudioQuality quality,
    required int epoch,
  }) async {
    final origPlatform = (song.onlineSource ?? 'tx').toLowerCase();
    final hasDirectId = _hasDirectOnlineTrackId(song);
    String lastError = '所有已启用自定义音源均未能解析该曲目';

    // 0. 第一优先级：尝试对应平台原生高品质完整直链（自动排除 30s 试听片段）
    final direct = await PlatformDirectPlayService.tryResolveNativeHighQuality(
      song: song,
      settings: _settings,
      requestedQuality: quality,
    );
    if (epoch != _loadEpoch || !mounted) return null;
    if (direct.success && direct.url != null && direct.url!.isNotEmpty) {
      return (
        url: direct.url,
        message: direct.platformLabel ?? '平台原生高品质',
        switchedLabel: null,
        headers: direct.headers,
      );
    }

    final activeSources = enabledSources
        .where((s) => s.enabled && !s.isInvalid)
        .toList();
    if (activeSources.isEmpty) {
      return (
        url: null,
        message: '当前平台无法直出高品质，请在「设置 → 自定义音源」启用一个 JS 音源',
        switchedLabel: null,
        headers: null,
      );
    }

    // 构建同曲目平滑降级音质序列（先保原曲身份，绝不因 Hi-Res 缺档就贸然跨平台搜别的歌）
    final qualityFallbackOrder = <AudioQuality>[
      quality,
      for (final q in const [
        AudioQuality.hiRes,
        AudioQuality.sq,
        AudioQuality.hq,
        AudioQuality.standard,
      ])
        if (q != quality && q.index >= quality.index) q,
    ];

    // 1. 若具备原平台 hash / songmid，优先在原平台同曲目 ID 上并发竞速全部已启用音源（最快响应胜出）
    if (hasDirectId) {
      final orderedSources = <CustomAudioSource>[
        ...activeSources.where((s) => _sourceSupportsPlatform(s, origPlatform)),
        ...activeSources.where(
          (s) => !_sourceSupportsPlatform(s, origPlatform),
        ),
      ];
      for (final tryQ in qualityFallbackOrder) {
        final raced = await CustomAudioSourceService.raceFastestPlayableUrl(
          sources: orderedSources,
          platformCode: origPlatform,
          quality: tryQ,
          musicInfo: {
            ...?song.onlineMeta,
            'name': song.title,
            'title': song.title,
            'singer': song.artist,
            'artist': song.artist,
          },
        );
        if (epoch != _loadEpoch || !mounted) return null;
        if (raced.result.success &&
            raced.result.url != null &&
            raced.result.url!.isNotEmpty) {
          final qNote = tryQ != quality ? ' · ${tryQ.badgeLabel}' : '';
          final winnerName = raced.winner?.name ?? '自定义音源';
          return (
            url: raced.result.url,
            message: raced.result.message,
            switchedLabel: (tryQ != quality || orderedSources.length > 1)
                ? '${_platformCodeLabel(origPlatform)} · $winnerName$qNote'
                : null,
            headers: null,
          );
        }
        if (raced.result.message.isNotEmpty) lastError = raced.result.message;
      }
    }

    // 2. 原平台取链失败或无 hash：按「歌名 + 歌手」跨平台搜索并执行严格同名同歌手防串歌校验（分数 >= 10 才放行）
    const genericArtists = {
      '酷狗音乐',
      'QQ音乐',
      '网易云音乐',
      '酷我音乐',
      '汽水音乐',
      '未知歌手',
      'M3U8 导入',
      '',
    };
    final cleanArtist = genericArtists.contains(song.artist.trim())
        ? ''
        : song.artist.trim();
    final keyword = cleanArtist.isNotEmpty
        ? '${song.title.trim()} $cleanArtist'
        : song.title.trim();
    if (keyword.isEmpty) {
      return (
        url: null,
        message: lastError,
        switchedLabel: null,
        headers: null,
      );
    }

    final candidatePlatforms = <String>[
      if (!hasDirectId) origPlatform,
      for (final p in const ['tx', 'kg', 'kw', 'wy'])
        if (p != origPlatform) p,
    ];

    for (final p in candidatePlatforms) {
      final supporting = activeSources
          .where((s) => _sourceSupportsPlatform(s, p))
          .toList();
      if (supporting.isEmpty) continue;
      List<SongInfo> found;
      try {
        found = await CustomAudioSourceService.searchOnlineSongs(
          keyword: keyword,
          platformCode: p,
          defaultQuality: quality,
        );
      } catch (_) {
        continue;
      }
      if (epoch != _loadEpoch || !mounted) return null;
      if (found.isEmpty) continue;

      // 严格防串歌评分：过滤掉 Live/DJ/Remix/翻唱/30秒铃声 及曲名/歌手不精确匹配的候选
      final scored = <({SongInfo song, int score, int durDiff})>[];
      final expSec = song.duration.inSeconds;
      for (final cand in found) {
        final candSec = cand.duration.inSeconds;
        if (expSec >= 90 && candSec > 0 && candSec < 55) continue;
        final sc = CustomAudioSourceService.computeStrictTrackMatchScore(
          expectedTitle: song.title,
          expectedArtist: cleanArtist,
          candidateTitle: cand.title,
          candidateArtist: cand.artist,
        );
        if (sc >= 10) {
          final diff = (expSec > 0 && candSec > 0)
              ? (expSec - candSec).abs()
              : 0;
          scored.add((song: cand, score: sc, durDiff: diff));
        }
      }
      if (scored.isEmpty) continue;
      scored.sort((a, b) {
        final cmp = b.score.compareTo(a.score);
        return cmp != 0 ? cmp : a.durDiff.compareTo(b.durDiff);
      });

      for (final item in scored.take(2)) {
        final cand = item.song;
        final raced = await CustomAudioSourceService.raceFastestPlayableUrl(
          sources: supporting,
          platformCode: p,
          quality: quality,
          musicInfo:
              cand.onlineMeta ?? {'name': cand.title, 'singer': cand.artist},
        );
        if (epoch != _loadEpoch || !mounted) return null;
        if (raced.result.success &&
            raced.result.url != null &&
            raced.result.url!.isNotEmpty) {
          final winnerName = raced.winner?.name ?? supporting.first.name;
          return (
            url: raced.result.url,
            message: raced.result.message,
            switchedLabel: '${_platformCodeLabel(p)} · $winnerName',
            headers: null,
          );
        }
        if (raced.result.message.isNotEmpty) lastError = raced.result.message;
      }
    }

    return (url: null, message: lastError, switchedLabel: null, headers: null);
  }

  bool _isMissingSourceDialogOpen = false;

  bool get _hasEnabledCustomAudioSource =>
      _settings.customSources.any((s) => s.enabled && !s.isInvalid);

  bool _canPlayWithoutCustomAudioSource(SongInfo song) {
    final srcId = song.sourceId?.trim() ?? '';
    if (srcId.isNotEmpty &&
        _settings.librarySources.any((s) => s.id == srcId)) {
      return true;
    }
    final uri = song.fileUri?.trim() ?? '';
    if (uri.isNotEmpty) {
      final lower = uri.toLowerCase();
      final isHttp =
          lower.startsWith('http://') || lower.startsWith('https://');
      if (!isHttp) return true;
      if (!song.isSwitchableOnlineTrack) return true;
    }
    return false;
  }

  void _showRequireCustomSourceDialog() {
    if (!mounted || _isMissingSourceDialogOpen) return;
    _isMissingSourceDialogOpen = true;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Row(
          children: [
            Icon(
              Icons.extension_off_rounded,
              color: Color(0xFF00C83C),
              size: 22,
            ),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                '请先设置自定义音源',
                style: TextStyle(
                  color: Color(0xFF162A40),
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: const Text(
          '当前曲目为在线流媒体曲目，但您尚未启用任何自定义 JS 音源，无法解析播放。\n\n（注：本地音乐、局域网 NAS、以及云服务自建歌单公网直链曲目无需设置自定义音源，可直接播放。）',
          style: TextStyle(
            color: Color(0xFF475569),
            fontSize: 13.5,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              '稍后再说',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF00C83C),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              _openSettingsSheet(initialTab: 0, initialSourceSubTab: 1);
            },
            child: const Text('去设置音源'),
          ),
        ],
      ),
    ).whenComplete(() {
      _isMissingSourceDialogOpen = false;
    });
  }

  void _closeActiveSideModeAndClearSongs() {
    _drawerReopenSuppressUntil = DateTime.now().add(
      const Duration(milliseconds: 900),
    );
    ++_loadEpoch;
    _hasRealAudioSource = false;
    _loadedSongId = null;
    unawaited(_audioPlayer?.stop());

    if (_sideDrawerController.value > 0.001) {
      _closeSideDrawer();
    }

    String keyOf(String title, String artist) =>
        '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

    final modeSongIds = <String>{
      ..._tempQueueCatalog.map((s) => s.id),
      ...(_activeSideVibeTracks ?? const <VibeFlowTrackItem>[]).map(
        (t) => t.id,
      ),
    };
    final modeKeys = <String>{
      ..._tempQueueCatalog.map((s) => keyOf(s.title, s.artist)),
      ...(_activeSideVibeTracks ?? const <VibeFlowTrackItem>[]).map(
        (t) => keyOf(t.title, t.artist),
      ),
    };

    final remainingKeys = <String>[
      for (final k in _settings.activeLibraryKeys)
        if (k != 'temp_queue') k,
    ];
    final bool tempWasSelected = _settings.isLibraryKeySelected('temp_queue');
    final remainingPlaylist = <SongInfo>[
      if (remainingKeys.isNotEmpty || !tempWasSelected)
        ..._buildCombinedSongsForKeys(remainingKeys).where(
          (s) =>
              !modeSongIds.contains(s.id) &&
              !modeKeys.contains(keyOf(s.title, s.artist)),
        ),
    ];
    final hadClearTarget =
        modeSongIds.isNotEmpty ||
        _playlist.isNotEmpty ||
        _activeSideModeBadge != null;

    setState(() {
      _activeSideModeBadge = null;
      _tempQueueCatalog.clear();
      _activeSideVibeTracks = null;
      _tempQueueTitle = '临时播放歌单';
      _settings.activeLibraryKeys
        ..clear()
        ..addAll(remainingKeys);
      _playlist
        ..clear()
        ..addAll(remainingPlaylist);
      if (_ephemeralPlayingSong != null &&
          (modeSongIds.contains(_ephemeralPlayingSong!.id) ||
              modeKeys.contains(
                keyOf(
                  _ephemeralPlayingSong!.title,
                  _ephemeralPlayingSong!.artist,
                ),
              ) ||
              _activePlaybackOrigin == _ActivePlaybackOrigin.sideDrawer)) {
        _ephemeralPlayingSong = null;
      }
      if (_activePlaybackOrigin == _ActivePlaybackOrigin.sideDrawer ||
          !remainingKeys.contains('temp_queue')) {
        if (_activePlaybackOrigin == _ActivePlaybackOrigin.sideDrawer) {
          _activePlaybackOrigin = _ActivePlaybackOrigin.none;
        }
      }
      _isPlaying = false;
      _currentPosition = Duration.zero;
      _activeLyricIndex = 0;
      _songIndex = 0;
    });
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    _syncMediaNotification(force: true);
    _showStatusToast(hadClearTarget ? '已关闭当前沉浸模式并清空对应列表曲目' : '当前没有正在生效的沉浸模式曲目');
  }

  /// 侧滑分类无限流追加同分类歌曲：追加到临时队列与当前播放列表（不打断正在播放的歌曲），并纳入模式曲目统计以便胶囊 × 同步清空
  void _appendSongsToCurrentQueue(List<SongInfo> moreSongs) {
    if (moreSongs.isEmpty) return;
    final existingIds = <String>{for (final s in _playlist) s.id};
    final existingTempIds = <String>{for (final s in _tempQueueCatalog) s.id};
    final freshPlaylist = <SongInfo>[];
    final freshTemp = <SongInfo>[];
    for (final s in moreSongs) {
      if (existingTempIds.add(s.id)) freshTemp.add(s);
      if (existingIds.add(s.id)) freshPlaylist.add(s);
    }
    setState(() {
      _tempQueueCatalog.addAll(freshTemp);
      if (!_settings.isLibraryKeySelected('temp_queue')) {
        _settings.activeLibraryKeys.add('temp_queue');
      }
      _playlist.addAll(freshPlaylist);
    });
    _persistState();
  }

  Future<void> _loadAndPlaySong(
    SongInfo song, {
    bool autoPlay = true,
    Duration? resumePosition,
    bool resetVolumeToFull = true,
  }) async {
    if (autoPlay &&
        !_canPlayWithoutCustomAudioSource(song) &&
        !_hasEnabledCustomAudioSource) {
      ++_loadEpoch;
      _hasRealAudioSource = false;
      _loadedSongId = null;
      try {
        await _audioPlayer?.stop();
      } catch (_) {}
      if (mounted) {
        setState(() => _isPlaying = false);
        _syncMediaNotification(force: true);
        _showRequireCustomSourceDialog();
      }
      return;
    }
    final epoch = ++_loadEpoch;
    final player = _audioPlayer;
    if (_loadedSongId != song.id) {
      _loadedSongId = null;
      _hasRealAudioSource = false;
      if (mounted) {
        setState(() {
          _currentPosition = resumePosition ?? Duration.zero;
          _activeLyricIndex = 0;
        });
      }
      try {
        await player?.pause();
        await player?.stop();
      } catch (_) {}
      if (epoch != _loadEpoch || !mounted) return;
    }
    if (resetVolumeToFull) {
      ++_volumeFadeEpoch;
      try {
        await player?.setVolume(
          AudioFxService.instance.recommendedPlayerVolume(_settings.audio.fx),
        );
      } catch (_) {}
    }

    // 异步自动在线适配真实歌词（纯独立歌词链路，丝毫不触碰音频流；当前缺真实时间轴歌词时自动跨内置音源获取）
    if (!LyricsAdaptService.hasRealTimedLyrics(song.lyrics) &&
        _settings.lyrics.autoAdaptEnabled) {
      unawaited(_autoAdaptLyricsFor(song));
    }

    if (player == null) {
      _hasRealAudioSource = false;
      _loadedSongId = null;
      return;
    }

    String? uri = song.fileUri?.trim();
    final bool isRemoteOrOnline =
        song.isSwitchableOnlineTrack ||
        (uri != null &&
            (uri.startsWith('http://') ||
                uri.startsWith('https://') ||
                uri.startsWith('smb://')));
    final String cacheQualityKey = song.isSwitchableOnlineTrack
        ? _currentQuality.name
        : 'source_${AudioCacheService.shortHash(uri ?? song.id)}';

    // 优先命中本地播放缓存：除非更换了音质或本地无缓存，否则免解析音源、免拉流直接秒播
    if (isRemoteOrOnline) {
      final cachedPath = await AudioCacheService.getCachedFilePath(
        songId: song.id,
        qualityKey: cacheQualityKey,
      );
      if (epoch != _loadEpoch || !mounted) return;
      if (cachedPath != null) {
        try {
          _hasRealAudioSource = true;
          _loadedSongId = song.id;
          unawaited(
            _tryRestoreCachedLyricsFor(song, cachedAudioPath: cachedPath),
          );
          await player.setFilePath(cachedPath);
          if (epoch != _loadEpoch || !mounted) return;
          if (resumePosition != null && resumePosition > Duration.zero) {
            await player.seek(resumePosition);
          }
          if (autoPlay) {
            await player.play();
          }
          return;
        } catch (_) {
          unawaited(
            AudioCacheService.evict(
              songId: song.id,
              qualityKey: cacheQualityKey,
            ),
          );
          if (epoch != _loadEpoch || !mounted) return;
        }
      }
    }

    // 第三方/在线平台曲目：优先平台原生高品质直链，不可用时无缝降级至已启用自定义 .js 音源（防串歌校验）
    Map<String, String>? extraHeaders;
    if (song.isSwitchableOnlineTrack) {
      final enabledSources = _settings.customSources
          .where((s) => s.enabled)
          .toList();
      final resolved = await _resolveOnlineTrackWithFallback(
        song: song,
        enabledSources: enabledSources,
        quality: _currentQuality,
        epoch: epoch,
      );
      if (epoch != _loadEpoch || !mounted) return;
      if (resolved == null || resolved.url == null || resolved.url!.isEmpty) {
        _hasRealAudioSource = false;
        setState(() => _isPlaying = false);
        _showStatusToast(resolved?.message ?? '未能解析该曲目高品质音源');
        return;
      }
      uri = resolved.url;
      extraHeaders = resolved.headers;
      if (resolved.switchedLabel != null) {
        _showStatusToast('已自动换源播放（${resolved.switchedLabel}）');
      }
    }

    if (uri == null || uri.isEmpty) {
      _hasRealAudioSource = false;
      _loadedSongId = null;
      try {
        await player.stop();
      } catch (_) {}
      return;
    }

    try {
      _hasRealAudioSource = true;
      _loadedSongId = song.id;

      String? cacheSourceUrl;
      Map<String, String>? cacheHeaders;
      String? cacheExtHint;

      if (uri.startsWith('smb://')) {
        LibrarySource? src;
        for (final s in _settings.librarySources) {
          if (s.id == song.sourceId) {
            src = s;
            break;
          }
        }
        src ??= _settings.librarySources
            .where((s) => s.type == LibrarySourceType.lanNas)
            .firstOrNull;
        if (src == null) {
          _showStatusToast('未找到对应的 SMB 曲库源配置');
          if (mounted) setState(() => _isPlaying = false);
          return;
        }

        final afterScheme = uri.substring(6);
        final slashIdx = afterScheme.indexOf('/');
        final smbPath = slashIdx >= 0 ? afterScheme.substring(slashIdx) : '/';
        final fileName =
            smbPath.split('/').where((e) => e.isNotEmpty).lastOrNull ??
            'track.flac';

        final proxyUrl = await SmbStreamProxy.registerTrack(
          source: src,
          smbPath: smbPath,
          fileName: fileName,
          knownSize: song.fileSizeBytes,
        );
        if (epoch != _loadEpoch || !mounted) return;
        if (proxyUrl == null) {
          _showStatusToast('当前平台暂不支持 SMB 直连播放，请在手机端播放');
          setState(() => _isPlaying = false);
          return;
        }
        await player.setUrl(proxyUrl);
        cacheSourceUrl = proxyUrl;
        cacheExtHint = fileName;
      } else if (uri.startsWith('http://') || uri.startsWith('https://')) {
        Map<String, String>? headers = extraHeaders;
        if (headers == null) {
          for (final s in _settings.librarySources) {
            if (s.id == song.sourceId && s.username.isNotEmpty) {
              final token = base64Encode(
                utf8.encode('${s.username}:${s.passwordOrToken}'),
              );
              headers = {'Authorization': 'Basic $token'};
              break;
            }
          }
        }
        await player.setUrl(uri, headers: headers);
        cacheSourceUrl = uri;
        cacheHeaders = headers;
        cacheExtHint = uri;
      } else if (uri.startsWith('content://')) {
        await player.setAudioSource(AudioSource.uri(Uri.parse(uri)));
      } else {
        try {
          await player.setFilePath(uri);
        } catch (_) {
          final fallbackContentUri =
              song.onlineMeta?['contentUri']?.toString() ?? '';
          if (fallbackContentUri.startsWith('content://')) {
            await player.setAudioSource(
              AudioSource.uri(Uri.parse(fallbackContentUri)),
            );
          } else {
            rethrow;
          }
        }
      }

      if (epoch != _loadEpoch || !mounted) return;
      if (resumePosition != null && resumePosition > Duration.zero) {
        await player.seek(resumePosition);
      }
      if (autoPlay) {
        await player.play();
      }
      if (cacheSourceUrl != null && cacheSourceUrl.isNotEmpty) {
        unawaited(
          AudioCacheService.cacheUrlInBackground(
            songId: song.id,
            qualityKey: cacheQualityKey,
            url: cacheSourceUrl,
            headers: cacheHeaders,
            extensionHint: cacheExtHint,
            title: song.title,
            artist: song.artist,
            qualityLabel: song.isSwitchableOnlineTrack
                ? _currentQuality.badgeLabel
                : (song.formatCode ?? song.quality.badgeLabel),
            lyrics: LyricsAdaptService.hasRealTimedLyrics(song.lyrics)
                ? song.lyrics
                : null,
          ),
        );
      }
    } catch (e) {
      if (epoch != _loadEpoch || !mounted) return;
      _hasRealAudioSource = false;
      setState(() => _isPlaying = false);
      _showStatusToast('音频加载失败：$e');
    }
  }

  Future<bool> _tryRestoreCachedLyricsFor(
    SongInfo song, {
    String? cachedAudioPath,
  }) async {
    if (LyricsAdaptService.hasRealTimedLyrics(song.lyrics)) return true;
    final rawLrc = await AudioCacheService.loadCachedLyricsLrc(
      songId: song.id,
      audioFilePath: cachedAudioPath,
    );
    if (!mounted || rawLrc == null || rawLrc.isEmpty) return false;
    final parsed = LyricsAdaptService.parseLrc(rawLrc);
    if (!LyricsAdaptService.hasRealTimedLyrics(parsed)) return false;
    _applyAdaptedLyricsInPlace(song.id, parsed);
    return true;
  }

  /// 纯就地更新歌曲歌词并平滑对齐当前播放时间轴（绝不触碰或重连 AudioPlayer 音频流，零卡顿）
  void _applyAdaptedLyricsInPlace(String songId, List<LyricLine> adapted) {
    if (!mounted) return;
    final idx = _playlist.indexWhere((s) => s.id == songId);
    final isEphemeral = _ephemeralPlayingSong?.id == songId;
    final tempIdx = _tempQueueCatalog.indexWhere((s) => s.id == songId);
    final favIdx = _favoriteSongsCatalog.indexWhere((s) => s.id == songId);
    if (idx == -1 && !isEphemeral && tempIdx == -1 && favIdx == -1) return;

    setState(() {
      if (isEphemeral) {
        _ephemeralPlayingSong = _ephemeralPlayingSong!.copyWith(
          lyrics: adapted,
        );
      }
      if (idx != -1) {
        _playlist[idx] = _playlist[idx].copyWith(lyrics: adapted);
      }
      if (tempIdx != -1) {
        _tempQueueCatalog[tempIdx] = _tempQueueCatalog[tempIdx].copyWith(
          lyrics: adapted,
        );
      }
      if (favIdx != -1) {
        _favoriteSongsCatalog[favIdx] = _favoriteSongsCatalog[favIdx].copyWith(
          lyrics: adapted,
        );
      }
      for (final list in _libraryCatalog.values) {
        final ci = list.indexWhere((s) => s.id == songId);
        if (ci != -1) list[ci] = list[ci].copyWith(lyrics: adapted);
      }
      for (final pl in _settings.customPlaylists) {
        final pi = pl.tracks.indexWhere((s) => s.id == songId);
        if (pi != -1) pl.tracks[pi] = pl.tracks[pi].copyWith(lyrics: adapted);
      }
      if (_currentSong?.id == songId) {
        _activeLyricIndex = _findLyricIndexFor(_currentPosition);
      }
    });

    if (_currentSong?.id == songId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _currentSong?.id == songId && !_isDraggingLyrics) {
          _scrollLyricsToIndex(_activeLyricIndex, animated: true);
        }
      });
      _syncLyricsOverlayAndBluetooth(force: true);
    }
  }

  Future<void> _autoAdaptLyricsFor(SongInfo song) async {
    if (LyricsAdaptService.hasRealTimedLyrics(song.lyrics)) return;
    if (!_inflightLyricsAdaptIds.add(song.id)) return;
    try {
      // 1. 优先读取本地同步缓存的真实 .lrc 歌词，离线也能瞬间加载
      final restoredFromCache = await _tryRestoreCachedLyricsFor(song);
      if (restoredFromCache) return;

      // 2. 自动遍历内置歌词音源（原音源获取不到自动无感切换到其他可用内置词源，完全不影响歌曲音频播放）
      final adapted = await LyricsAdaptService.fetchLyricsForSong(
        song: song,
        config: _settings.lyrics,
      );
      if (!mounted ||
          adapted == null ||
          !LyricsAdaptService.hasRealTimedLyrics(adapted)) {
        return;
      }

      _applyAdaptedLyricsInPlace(song.id, adapted);

      if (_settings.lyrics.cacheToLocal) {
        _persistState();
      }
      // 同步将在线适配到的真实歌词写入本地歌曲缓存（与缓存音频共存）
      unawaited(
        AudioCacheService.getCachedFilePath(
          songId: song.id,
          qualityKey: song.isSwitchableOnlineTrack
              ? _currentQuality.name
              : 'source_${AudioCacheService.shortHash(song.fileUri ?? song.id)}',
        ).then((cachedAudioPath) async {
          await AudioCacheService.saveCachedLyrics(
            songId: song.id,
            lyrics: adapted,
            audioFilePath: cachedAudioPath,
          );
        }),
      );
      if (_currentSong?.id == song.id) {
        _refreshMoodAndPaletteForCurrentSong();
      }
    } finally {
      _inflightLyricsAdaptIds.remove(song.id);
    }
  }

  /// 滑动歌词免抬手实时播放（类似 QQ 音乐：手指滑到哪一句歌词立即平滑跳转并直接播放该句进度）
  void _triggerInstantSlideLyricPlay(
    SongInfo song,
    Duration targetPos,
    int targetIdx,
  ) {
    if (!mounted) return;
    _lastLiveSeekedLyricIndex = targetIdx;
    setState(() {
      _currentPosition = targetPos;
      _activeLyricIndex = targetIdx;
      if (!_isPlaying) {
        _isPlaying = true;
        _recordRecentlyPlayed(song);
      }
    });
    _syncLyricsOverlayAndBluetooth(force: true);
    _syncMediaNotification(force: true);

    // 音频底层 seek 做 90ms 轻量节流，保证手指快速掠过多行时丝滑不卡顿且停在哪句立刻播哪句
    _liveLyricSeekThrottle?.cancel();
    _liveLyricSeekThrottle = Timer(const Duration(milliseconds: 90), () {
      if (!mounted || _currentSong?.id != song.id) return;
      final player = _audioPlayer;
      if (_hasRealAudioSource && player != null && _loadedSongId == song.id) {
        unawaited(() async {
          await _performAudioSeek(targetPos);
          if (mounted && _isPlaying && !player.playing) {
            unawaited(player.play());
          }
        }());
      } else if ((song.fileUri != null && song.fileUri!.isNotEmpty) ||
          song.isSwitchableOnlineTrack) {
        unawaited(
          _loadAndPlaySong(
            song,
            autoPlay: true,
            resumePosition: targetPos,
          ),
        );
      }
    });
  }

  /// 长按歌词滑动松手后的平滑音量交叉过渡切换：
  /// 先从当前音量线性减弱至 0 -> 跳转至目标进度 -> 再从 0 音量平滑恢复至正常音量 1.0
  Future<void> _seekWithVolumeCrossFade(
    SongInfo song,
    Duration targetPos,
    int targetIdx,
  ) async {
    final fadeEpoch = ++_volumeFadeEpoch;
    final player = _audioPlayer;

    if (_hasRealAudioSource && player != null && _loadedSongId == song.id) {
      setState(() => _isSeeking = true);
      try {
        final double startVol = player.volume.clamp(0.05, 1.0);
        const int outSteps = 6;
        for (int i = 1; i <= outSteps; i++) {
          if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
          final double v = startVol * (1.0 - i / outSteps);
          await player.setVolume(v.clamp(0.0, 1.0));
          await Future<void>.delayed(const Duration(milliseconds: 28));
        }
        if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
        await _performAudioSeek(targetPos);
        if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
        setState(() {
          _isSeeking = false;
          _currentPosition = targetPos;
          _activeLyricIndex = targetIdx;
          if (!_isPlaying) _isPlaying = true;
        });
        _scrollLyricsToIndex(targetIdx, animated: true);
        if (!player.playing) {
          unawaited(player.play());
        }
        final double targetFullVol = AudioFxService.instance
            .recommendedPlayerVolume(_settings.audio.fx);
        const int inSteps = 8;
        for (int i = 1; i <= inSteps; i++) {
          if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
          await player.setVolume(((i / inSteps) * targetFullVol).clamp(0.0, 1.0));
          await Future<void>.delayed(const Duration(milliseconds: 32));
        }
      } catch (_) {
        try {
          await player.setVolume(
            AudioFxService.instance.recommendedPlayerVolume(_settings.audio.fx),
          );
        } catch (_) {}
        if (mounted) setState(() => _isSeeking = false);
      }
      return;
    }

    // 尚未加载真实流（如暂停态首次拖动切进度）或模拟播放态
    setState(() {
      _currentPosition = targetPos;
      _activeLyricIndex = targetIdx;
      _isPlaying = true;
      _recordRecentlyPlayed(song);
    });
    _scrollLyricsToIndex(targetIdx, animated: true);
    if ((song.fileUri != null && song.fileUri!.isNotEmpty) ||
        song.isSwitchableOnlineTrack) {
      try {
        await player?.setVolume(0.0);
      } catch (_) {}
      await _loadAndPlaySong(
        song,
        autoPlay: true,
        resumePosition: targetPos,
        resetVolumeToFull: false,
      );
      if (player != null && mounted && fadeEpoch == _volumeFadeEpoch) {
        final double targetFullVol = AudioFxService.instance
            .recommendedPlayerVolume(_settings.audio.fx);
        const int inSteps = 8;
        for (int i = 1; i <= inSteps; i++) {
          if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
          await player.setVolume(((i / inSteps) * targetFullVol).clamp(0.0, 1.0));
          await Future<void>.delayed(const Duration(milliseconds: 32));
        }
      }
    }
  }

  Future<void> _performAudioSeek(Duration target) async {
    if (!_hasRealAudioSource || _audioPlayer == null) return;
    final seq = ++_seekSeq;
    try {
      await _audioPlayer!.seek(target);
      if (seq != _seekSeq) return;
    } catch (_) {}
  }

  Future<void> _restorePersistedState() async {
    final saved = await AppStorageService.load();
    if (!mounted) return;
    if (saved != null) {
      // 自动迁移旧版不存在的默认路径 /storage/emulated/0/Music/HiRes -> /storage/emulated/0/Music
      for (int i = 0; i < saved.settings.librarySources.length; i++) {
        final s = saved.settings.librarySources[i];
        if (s.id == 'src_local_default' &&
            s.hostOrPath == '/storage/emulated/0/Music/HiRes' &&
            s.trackCount == 0) {
          saved.settings.librarySources[i] = LibrarySource(
            id: s.id,
            name: s.name,
            type: s.type,
            protocol: s.protocol,
            hostOrPath: '/storage/emulated/0/Music',
            scanSubfolders: s.scanSubfolders,
            ignoreShortAudio: s.ignoreShortAudio,
            enabled: s.enabled,
            trackCount: 0,
            status: SourceConnectionStatus.idle,
          );
        }
      }
      setState(() {
        _settings = saved.settings;
        _libraryCatalog
          ..clear()
          ..addAll({
            for (final e in saved.libraryCatalog.entries)
              e.key: List<SongInfo>.from(e.value),
          });
        _favoriteSongsCatalog
          ..clear()
          ..addAll(saved.favoriteSongs);
        _playlist
          ..clear()
          ..addAll(saved.playlist);
        _recentlyPlayed
          ..clear()
          ..addAll(saved.recentlyPlayed);
        _favoriteSongIds
          ..clear()
          ..addAll(saved.favoriteSongIds);
        _loopMode = saved.loopMode;
        _songIndex = _playlist.isEmpty
            ? 0
            : saved.songIndex.clamp(0, _playlist.length - 1);
        _currentPosition = Duration.zero;
        _currentQuality = _settings.audio.defaultQuality;
        _activeLyricIndex = 0;
        _isMirrored = _settings.isBottomLayoutMirrored;
        _mirrorController.value = _isMirrored ? 1.0 : 0.0;
        _tempQueueTitle = saved.tempQueueTitle;
        _activeSideModeBadge = saved.activeSideModeBadge;
        if (_settings.isLibraryKeySelected('temp_queue') &&
            _playlist.isNotEmpty) {
          _tempQueueCatalog
            ..clear()
            ..addAll(_playlist);
          if ((_activeSideModeBadge != null &&
                  _activeSideModeBadge!.isNotEmpty) ||
              _tempQueueTitle.startsWith('享乐沉浸 · ') ||
              _tempQueueTitle.startsWith('分类 · ')) {
            _activePlaybackOrigin = _ActivePlaybackOrigin.sideDrawer;
            for (final m in VibePlayMode.values) {
              if (_tempQueueTitle.contains(m.label)) {
                _activeSideVibeMode = m;
                break;
              }
            }
          } else {
            _activePlaybackOrigin = _ActivePlaybackOrigin.discoveryHub;
          }
        } else if (_playlist.isNotEmpty) {
          _activePlaybackOrigin = _ActivePlaybackOrigin.other;
        } else {
          _activePlaybackOrigin = _ActivePlaybackOrigin.none;
        }
      });
      _refreshMoodAndPaletteForCurrentSong();
      _syncAudioFxEngine();
      if (_settings.customFontFilePath.trim().isNotEmpty) {
        unawaited(
          VisualCustomizationService.applyGlobalFontFromFile(
            _settings.customFontFilePath,
          ),
        );
      }
      final restoredSong = _currentSong;
      if (restoredSong != null &&
          !LyricsAdaptService.hasRealTimedLyrics(restoredSong.lyrics) &&
          _settings.lyrics.autoAdaptEnabled) {
        unawaited(_autoAdaptLyricsFor(restoredSong));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _currentSong != null) {
          _scrollLyricsToIndex(0, animated: false);
        }
      });
    }
    _syncMediaNotification(force: true);

    // 真机安卓首次打开时一次性弹窗请求应用功能所需的全部运行时权限，随后自动扫描本机曲库与检测最优多平台音源
    if (!kIsWeb &&
        Platform.isAndroid &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_runFirstLaunchPermissionsAndAutoScan());
      unawaited(_checkGiteeUpdateOnLaunchIfNeeded());
      unawaited(_triggerFirstLaunchAutoSourceSetup());
    }
  }

  /// 首次打开 App 且无可用音源时：弹窗提示 3 秒后自动消失，后台自动检测并下载最优多平台音源
  Future<void> _triggerFirstLaunchAutoSourceSetup() async {
    if (_settings.hasRunInitialSourceAutoSetup) return;
    final hasValid = _settings.customSources.any(
      (s) => s.enabled && !s.isInvalid,
    );
    if (hasValid) {
      _settings.hasRunInitialSourceAutoSetup = true;
      _persistState();
      return;
    }
    _settings.hasRunInitialSourceAutoSetup = true;
    _persistState();

    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;

    bool dialogOpen = true;
    BuildContext? dialogCtx;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) {
          dialogCtx = ctx;
          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            title: Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  color: _settings.themePreset.accentColor,
                  size: 22,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '正在自动配置最优音源',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF162A40),
                    ),
                  ),
                ),
              ],
            ),
            content: const Text(
              '首次使用正在为您检测可用音源连接并自动下载支持多平台的最优音源，3 秒后将自动转入后台完成，不影响正常使用。',
              style: TextStyle(
                fontSize: 13,
                color: Color(0xFF5D748B),
                height: 1.45,
              ),
            ),
          );
        },
      ).whenComplete(() {
        dialogOpen = false;
      }),
    );

    Timer(const Duration(seconds: 3), () {
      if (dialogOpen &&
          dialogCtx != null &&
          dialogCtx!.mounted &&
          Navigator.of(dialogCtx!).canPop()) {
        Navigator.of(dialogCtx!).pop();
      }
    });

    final best =
        await CustomAudioSourceService.autoDetectAndDownloadBestMultiPlatformSource(
          _settings,
        );
    if (!mounted) return;
    _persistState();
    if (best != null) {
      final lat = best.avgLatencyMs != null ? ' · ${best.avgLatencyMs}ms' : '';
      _showStatusToast('已自动配置最优多平台音源「${best.name}」$lat');
    }
  }

  Future<void> _checkGiteeUpdateOnLaunchIfNeeded() async {
    final gitee = _settings.gitee;
    if (!gitee.autoCheckUpdateOnLaunch || !gitee.hasValidRepo) return;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    final res = await GiteeFeedbackUpdateService.checkLatestRelease(
      config: gitee,
    );
    if (!mounted) return;
    gitee.lastCheckedAt = DateTime.now().toIso8601String();
    final release = res.release;
    if (release != null) {
      gitee.lastKnownLatestVersion = release.tagName;
      _persistState();
    }
    if (!res.ok || release == null || !release.hasNewerVersion) return;
    if (gitee.ignoredVersion == release.version) return;
    AppLogService.instance.log('Update', '启动检测到 Gitee 新版本 ${release.tagName}');
    if (gitee.enableUpdatePushDialog) {
      await GiteeUpdatePushDialog.show(
        context,
        release: release,
        onIgnoreVersion: () {
          gitee.ignoredVersion = release.version;
          _persistState();
        },
      );
    } else {
      _showStatusToast('发现新版本 ${release.tagName}，可在设置 → 更新推送中升级');
    }
  }

  Future<void> _runFirstLaunchPermissionsAndAutoScan() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      const permFlagKey = 'xiangyue_initial_perms_prompted_v1';
      final alreadyPrompted = prefs.getBool(permFlagKey) ?? false;
      if (!alreadyPrompted) {
        await prefs.setBool(permFlagKey, true);
        const channel = MethodChannel('com.xiangyue.music/local_media');
        await channel.invokeMethod<String>('requestInitialPermissions');
      }
    } catch (_) {}
    if (!mounted) return;
    _syncMediaNotification(force: true);
    await _autoScanDefaultLocalSourceIfNeeded();
    if (mounted) _syncMediaNotification(force: true);
  }

  Future<void> _autoScanDefaultLocalSourceIfNeeded() async {
    if (_settings.activeLibraryKey != 'src:src_local_default') return;
    final localSrc = _settings.librarySources
        .where((s) => s.type == LibrarySourceType.localPath && s.enabled)
        .firstOrNull;
    if (localSrc == null) return;
    final key = 'src:${localSrc.id}';
    if ((_libraryCatalog[key]?.isNotEmpty ?? false) || _playlist.isNotEmpty)
      return;

    final res = await LibraryScannerService.scanSource(localSrc);
    if (!mounted || !res.success || res.songs.isEmpty) return;
    setState(() {
      localSrc.trackCount = res.songs.length;
      localSrc.latencyMs = res.latencyMs;
      localSrc.status = SourceConnectionStatus.connected;
      _libraryCatalog[key] = List<SongInfo>.from(res.songs);
      if (_settings.activeLibraryKey == key) {
        _playlist
          ..clear()
          ..addAll(res.songs);
        _songIndex = 0;
        _currentPosition = Duration.zero;
        _activeLyricIndex = 0;
      }
    });
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    _showStatusToast('已自动发现本机 ${res.songs.length} 首曲目');
  }

  void _refreshMoodAndPaletteForCurrentSong() {
    final song = _currentSong;
    final epoch = ++_paletteEpoch;
    final mood = MoodThemeEngine.analyzeSong(song);
    final basePal = _settings.globalFixedThemeEnabled
        ? MoodPalette.forFixedThemePreset(_settings.themePreset.accentColor)
        : MoodPalette.forMood(mood);

    if (mounted) {
      setState(() => _targetPalette = basePal);
    }
    if (song == null) return;

    unawaited(() async {
      String? cover = song.coverUri;
      if (cover == null || cover.isEmpty) {
        final resolved = await MoodThemeEngine.resolveCoverUriIfMissing(song);
        if (!mounted || epoch != _paletteEpoch) return;
        if (resolved != null && resolved.isNotEmpty) {
          cover = resolved;
          final idx = _playlist.indexWhere((s) => s.id == song.id);
          final isEph = _ephemeralPlayingSong?.id == song.id;
          if (idx >= 0 || isEph) {
            setState(() {
              if (isEph) {
                _ephemeralPlayingSong = _ephemeralPlayingSong!.copyWith(
                  coverUri: resolved,
                );
              }
              if (idx >= 0) {
                _playlist[idx] = _playlist[idx].copyWith(coverUri: resolved);
              }
            });
            _persistState();
          }
        }
      }

      if (!_settings.globalFixedThemeEnabled &&
          cover != null &&
          cover.isNotEmpty &&
          mounted &&
          epoch == _paletteEpoch) {
        final coverPal = await MoodThemeEngine.extractPaletteForCover(
          coverUri: cover,
          mood: mood,
        );
        if (mounted &&
            epoch == _paletteEpoch &&
            !_settings.globalFixedThemeEnabled) {
          setState(() => _targetPalette = coverPal);
        }
      }
    }());
  }

  void _toggleBottomMirrorLayout() {
    HapticFeedback.mediumImpact();
    setState(() {
      _isMirrored = !_isMirrored;
      _settings.isBottomLayoutMirrored = _isMirrored;
      _activePopover = _ActiveTopPopover.none;
    });
    if (_isMirrored) {
      _mirrorController.forward();
    } else {
      _mirrorController.reverse();
    }
    _persistState();
    _showStatusToast(_isMirrored ? '已切换为左手镜像布局' : '已切换为右手经典布局');
  }

  Timer? _persistDebounce;
  bool _persistRunning = false;
  bool _persistPending = false;

  /// 防抖合并写入：短时间内多次状态变化只序列化一次，大歌单写入在后台 Isolate 完成
  void _persistState() {
    _persistDebounce?.cancel();
    _persistDebounce = Timer(const Duration(milliseconds: 700), _flushPersist);
  }

  Future<void> _flushPersist() async {
    if (_persistRunning) {
      _persistPending = true;
      return;
    }
    _persistRunning = true;
    try {
      await _persistNow();
    } finally {
      _persistRunning = false;
      if (_persistPending) {
        _persistPending = false;
        _persistState();
      }
    }
  }

  Future<void> _persistNow() {
    return AppStorageService.save(
      settings: _settings,
      playlist: _playlist,
      recentlyPlayed: _recentlyPlayed,
      favoriteSongIds: _favoriteSongIds,
      loopMode: _loopMode,
      songIndex: _songIndex,
      libraryCatalog: _libraryCatalog,
      favoriteSongs: _favoriteSongsCatalog,
      tempQueueTitle: _tempQueueTitle,
      activeSideModeBadge: _activeSideModeBadge,
    );
  }

  @override
  void dispose() {
    _smileSingleTapTimer?.cancel();
    _playlistSingleTapTimer?.cancel();
    _liveLyricSeekThrottle?.cancel();
    _sleepTimer?.cancel();
    if (_persistDebounce?.isActive ?? false) {
      _persistDebounce?.cancel();
      unawaited(_persistNow());
    }
    _toastTimer?.cancel();
    _mirrorController.dispose();
    _sideDrawerController.dispose();
    _audioFxDrawerController.dispose();
    _discoveryPlaybackNotifier.dispose();
    _playbackTimer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _audioSessionSub?.cancel();
    unawaited(AudioFxService.instance.release());
    try {
      _audioPlayer?.dispose();
    } catch (_) {}
    _lyricsController.dispose();
    super.dispose();
  }

  void _startPlaybackTimer() {
    _playbackTimer?.cancel();
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final song = _currentSong;
      if (!mounted ||
          _hasRealAudioSource ||
          !_isPlaying ||
          _isSeeking ||
          _isDraggingLyrics ||
          song == null ||
          song.duration <= Duration.zero ||
          (song.isSwitchableOnlineTrack && _loadedSongId != song.id)) {
        return;
      }
      final nextPos = _currentPosition + const Duration(milliseconds: 250);
      if (nextPos >= song.duration) {
        if (_loopMode == PlayLoopMode.singleLoop) {
          _updatePosition(Duration.zero);
        } else {
          _switchSong(1, autoPlay: true);
        }
      } else {
        _updatePosition(nextPos);
      }
    });
  }

  int _findLyricIndexFor(Duration pos) {
    final song = _currentSong;
    if (song == null || song.lyrics.isEmpty) return 0;
    final lyrics = song.lyrics;
    final offsetMs = (_settings.lyrics.offsetSeconds * 1000).round();
    final adjustedPos = pos - Duration(milliseconds: offsetMs);
    int idx = 0;
    for (int i = 0; i < lyrics.length; i++) {
      if (adjustedPos >= lyrics[i].timestamp) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  void _updatePosition(Duration newPos, {bool animateLyrics = true}) {
    final newIndex = _findLyricIndexFor(newPos);
    setState(() {
      _currentPosition = newPos;
      _activeLyricIndex = newIndex;
    });
    _scrollLyricsToIndex(newIndex, animated: animateLyrics);
    _syncLyricsOverlayAndBluetooth();
  }

  void _scrollLyricsToIndex(int index, {required bool animated}) {
    if (!_lyricsController.hasClients) return;
    // 5 行视口 + 上下各 2 行 padding -> 偏移量 index * itemExtent 恰好令当前激活行稳居第 3 行正中间
    final target = (index * _lyricItemExtent).clamp(
      0.0,
      _lyricsController.position.maxScrollExtent,
    );
    if (animated) {
      _lyricsController.animateTo(
        target,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    } else {
      _lyricsController.jumpTo(target);
    }
  }

  void _recordRecentlyPlayed(SongInfo song) {
    _recentlyPlayed.removeWhere((s) => s.id == song.id);
    _recentlyPlayed.insert(0, song);
    if (_recentlyPlayed.length > 50) {
      _recentlyPlayed.removeLast();
    }
  }

  void _rememberFavoriteSongObject(SongInfo song) {
    _favoriteSongsCatalog.removeWhere((s) => s.id == song.id);
    _favoriteSongsCatalog.insert(0, song);
  }

  /// 获取所有已知曲目的去重池，用于根据 `_favoriteSongIds` 还原完整收藏夹曲目列表
  List<SongInfo> _collectAllKnownSongs() {
    final seen = <String>{};
    final out = <SongInfo>[];
    void addAllFrom(Iterable<SongInfo> items) {
      for (final s in items) {
        if (seen.add(s.id)) out.add(s);
      }
    }

    addAllFrom(_favoriteSongsCatalog);
    addAllFrom(_playlist);
    for (final list in _libraryCatalog.values) {
      addAllFrom(list);
    }
    for (final pl in _settings.customPlaylists) {
      addAllFrom(pl.tracks);
    }
    addAllFrom(_recentlyPlayed);
    if (_ephemeralPlayingSong != null) addAllFrom([_ephemeralPlayingSong!]);
    return out;
  }

  /// 根据单个曲库/歌单/收藏夹 key 解析对应曲目列表
  List<SongInfo> _resolveSongsForLibraryKey(String key) {
    if (key == 'temp_queue') {
      return List<SongInfo>.from(_tempQueueCatalog);
    }
    if (key == 'fav') {
      final all = _collectAllKnownSongs();
      return all
          .where((s) => _favoriteSongIds.contains(s.id))
          .toList(growable: false);
    }
    if (key == 'custom:all') {
      return _buildCombinedSongsForKeys([
        for (final pl in _settings.customPlaylists) 'pl:${pl.id}',
      ]);
    }
    if (key.startsWith('psub:')) {
      return List<SongInfo>.from(_libraryCatalog[key] ?? const []);
    }
    if (key.startsWith('pl:')) {
      final plId = key.substring(3);
      for (final pl in _settings.customPlaylists) {
        if (pl.id == plId) return List<SongInfo>.from(pl.tracks);
      }
      return const [];
    }
    if (key.startsWith('plat:') || key.startsWith('src:')) {
      return List<SongInfo>.from(_libraryCatalog[key] ?? const []);
    }
    return const [];
  }

  /// 按选中的多个曲库/歌单/收藏夹 key 顺序合并去重生成播放列表
  List<SongInfo> _buildCombinedSongsForKeys(List<String> keys) {
    final seen = <String>{};
    final combined = <SongInfo>[];
    for (final k in keys) {
      for (final song in _resolveSongsForLibraryKey(k)) {
        if (seen.add(song.id)) {
          combined.add(song);
        }
      }
    }
    return combined;
  }

  /// 当某个已激活曲库/收藏夹/歌单内容发生变化时，实时同步刷新当前播放列表
  void _refreshActivePlaylistInPlace() {
    final prevId = _currentSong?.id;
    final combined = _buildCombinedSongsForKeys(_settings.activeLibraryKeys);
    final keepIdx = prevId == null
        ? -1
        : combined.indexWhere((s) => s.id == prevId);
    _playlist
      ..clear()
      ..addAll(combined);
    if (keepIdx >= 0) {
      _songIndex = keepIdx;
    } else if (_songIndex >= _playlist.length) {
      _songIndex = 0;
    }
  }

  /// 更新当前选中的单个或多个组合曲库/歌单/收藏夹：
  /// - 只更新内存播放列表 `_playlist`，绝不删除本地或 NAS 远程源文件及其他曲库缓存！
  /// - 若当前正在播放的歌曲仍包含在新组合列表中（如叠加勾选「收藏夹」），保持音乐无缝续播！
  void _updateActiveLibraryKeys(
    List<String> nextKeys, {
    bool showToast = true,
  }) {
    final seen = <String>{};
    final cleanKeys = <String>[
      for (final raw in nextKeys)
        if (raw.trim().isNotEmpty && seen.add(raw.trim())) raw.trim(),
    ];

    final prevPlaying = _currentSong;
    for (final s in _settings.librarySources) {
      s.enabled = cleanKeys.contains('src:${s.id}');
    }

    final combined = _buildCombinedSongsForKeys(cleanKeys);
    final keepIdx = prevPlaying == null
        ? -1
        : combined.indexWhere((s) => s.id == prevPlaying.id);
    final bool keepCurrentPlaying = keepIdx >= 0;

    if (!keepCurrentPlaying) {
      ++_loadEpoch;
      _hasRealAudioSource = false;
      _loadedSongId = null;
      try {
        unawaited(_audioPlayer?.stop());
      } catch (_) {}
    }

    setState(() {
      _settings.activeLibraryKeys
        ..clear()
        ..addAll(cleanKeys);
      _playlist
        ..clear()
        ..addAll(combined);
      if (keepCurrentPlaying) {
        _ephemeralPlayingSong = null;
        _songIndex = keepIdx;
      } else {
        _ephemeralPlayingSong = null;
        _songIndex = 0;
        _currentPosition = Duration.zero;
        _activeLyricIndex = 0;
        _isPlaying = false;
      }
      if (!cleanKeys.contains('temp_queue')) {
        _activeSideModeBadge = null;
        _activeDiscoveryPlatform = null;
        if (_activePlaybackOrigin == _ActivePlaybackOrigin.sideDrawer ||
            _activePlaybackOrigin == _ActivePlaybackOrigin.discoveryHub) {
          _activePlaybackOrigin = _isPlaying
              ? _ActivePlaybackOrigin.other
              : _ActivePlaybackOrigin.none;
        }
      }
    });
    _persistState();
    if (!keepCurrentPlaying) {
      _refreshMoodAndPaletteForCurrentSong();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollLyricsToIndex(0, animated: false);
      });
    }

    // 对新勾选但尚未扫描过的本地/NAS/公网曲库源自动触发后台扫描入库
    final needScanSources = <LibrarySource>[];
    for (final k in cleanKeys) {
      if (k.startsWith('src:') && (_libraryCatalog[k]?.isEmpty ?? true)) {
        final sid = k.substring(4);
        final src = _settings.librarySources
            .where((s) => s.id == sid)
            .firstOrNull;
        if (src != null) needScanSources.add(src);
      }
    }
    for (final src in needScanSources) {
      unawaited(_scanSourceIntoCatalogAndActivate(src));
    }

    if (showToast) {
      if (cleanKeys.isEmpty) {
        _showStatusToast('已清空播放列表显示（源曲库曲目已完整保留）');
      } else if (cleanKeys.length == 1) {
        final name = _settings.describeLibraryKeyName(cleanKeys.first);
        _showStatusToast(
          needScanSources.isNotEmpty
              ? '已切换至「$name」，正在扫描加载曲目...'
              : '已切换至「$name」（共 ${_playlist.length} 首）',
        );
      } else {
        final summary = cleanKeys
            .map(_settings.describeLibraryKeyName)
            .join(' + ');
        _showStatusToast('已组合显示：$summary（共 ${_playlist.length} 首）');
      }
    }
  }

  /// 在「我的」/ 列表页点击播放：若属于当前活动播放列表则定位切换，否则作为独立曲目播放，绝不污染当前曲库列表
  void _playSpecificSong(SongInfo song) {
    final idx = _playlist.indexWhere((s) => s.id == song.id);
    setState(() {
      if (idx >= 0) {
        _ephemeralPlayingSong = null;
        _songIndex = idx;
      } else {
        _ephemeralPlayingSong = song;
      }
      _currentPosition = Duration.zero;
      _currentQuality = _settings.audio.defaultQuality;
      _activeLyricIndex = 0;
      _isPlaying = true;
      _activePlaybackOrigin = _ActivePlaybackOrigin.other;
      _activeSideModeBadge = null;
      _activeDiscoveryPlatform = null;
      _recordRecentlyPlayed(song);
    });
    _scrollLyricsToIndex(0, animated: false);
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    _syncMediaNotification(force: true);
    unawaited(_loadAndPlaySong(song, autoPlay: true));
  }

  /// 将发现推荐 / 享乐沉浸流 / 分类探索的歌单自动注入为当前临时播放歌单，并优先循环播放
  void _playTemporaryQueue({
    required List<SongInfo> songs,
    int initialIndex = 0,
    required String queueTitle,
    String? modeBadgeLabel,
    _ActivePlaybackOrigin? origin,
  }) {
    if (songs.isEmpty) return;
    final safeIdx = initialIndex.clamp(0, songs.length - 1);
    final targetSong = songs[safeIdx];
    setState(() {
      _tempQueueCatalog
        ..clear()
        ..addAll(songs);
      _tempQueueTitle = queueTitle;
      _settings.activeLibraryKeys
        ..clear()
        ..add('temp_queue');
      _playlist
        ..clear()
        ..addAll(songs);
      _ephemeralPlayingSong = null;
      _songIndex = safeIdx;
      _currentPosition = Duration.zero;
      _currentQuality = _settings.audio.defaultQuality;
      _activeLyricIndex = 0;
      _isPlaying = true;
      if (modeBadgeLabel != null && modeBadgeLabel.trim().isNotEmpty) {
        _activeSideModeBadge = modeBadgeLabel.trim();
        _activePlaybackOrigin = origin ?? _ActivePlaybackOrigin.sideDrawer;
        _activeDiscoveryPlatform = null;
      } else {
        _activeSideModeBadge = null;
        _activePlaybackOrigin = origin ?? _ActivePlaybackOrigin.discoveryHub;
      }
      _recordRecentlyPlayed(targetSong);
    });
    _scrollLyricsToIndex(0, animated: false);
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    _syncMediaNotification(force: true);
    unawaited(_loadAndPlaySong(targetSong, autoPlay: true));
  }

  /// 双击微笑设置弹出的「自定义音源搜索」试听：默认绝不加入正在播放列表 `_playlist`
  void _playEphemeralSearchSong(
    SongInfo song, {
    _ActivePlaybackOrigin origin = _ActivePlaybackOrigin.other,
  }) {
    setState(() {
      _ephemeralPlayingSong = song;
      _currentPosition = Duration.zero;
      _currentQuality = _settings.audio.defaultQuality;
      _activeLyricIndex = 0;
      _isPlaying = true;
      _activePlaybackOrigin = origin;
      if (origin != _ActivePlaybackOrigin.sideDrawer) {
        _activeSideModeBadge = null;
      }
      if (origin != _ActivePlaybackOrigin.discoveryHub) {
        _activeDiscoveryPlatform = null;
      }
      _recordRecentlyPlayed(song);
    });
    _scrollLyricsToIndex(0, animated: false);
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    _syncMediaNotification(force: true);
    unawaited(_loadAndPlaySong(song, autoPlay: true));
  }

  /// 单一曲库排他切换快捷入口
  void _switchActiveLibrary(String targetKey) {
    _updateActiveLibraryKeys([targetKey]);
  }

  Future<void> _scanSourceIntoCatalogAndActivate(LibrarySource src) async {
    final key = 'src:${src.id}';
    src.status = SourceConnectionStatus.checking;
    final res = await LibraryScannerService.scanSource(src);
    if (!mounted) return;
    src.status = res.success
        ? SourceConnectionStatus.connected
        : SourceConnectionStatus.error;
    src.latencyMs = res.latencyMs;
    if (res.success) {
      // 保留用户此前从搜索手动加入该本地曲库的在线曲目（未重复部分）
      final prevAdded = (_libraryCatalog[key] ?? const <SongInfo>[])
          .where((s) => s.isSwitchableOnlineTrack)
          .toList();
      final ids = <String>{for (final s in res.songs) s.id};
      final merged = <SongInfo>[
        ...res.songs,
        ...prevAdded.where((s) => ids.add(s.id)),
      ];
      setState(() {
        _libraryCatalog[key] = merged;
        src.trackCount = merged.length;
        if (_settings.isLibraryKeySelected(key)) {
          _refreshActivePlaylistInPlace();
        }
      });
      _persistState();
      _refreshMoodAndPaletteForCurrentSong();
      _showStatusToast('已加载「${src.name}」共 ${merged.length} 首曲目');
    }
  }

  /// 将双击搜索界面中的歌曲加入收藏夹 / 现有曲库歌单 / 自定义歌单，并自动刷新对应曲库数量与组合播放列表
  String _addSearchSongToTarget(SongInfo song, String targetKey) {
    if (targetKey == 'fav') {
      final already = _favoriteSongIds.contains(song.id);
      setState(() {
        if (already) {
          _favoriteSongIds.remove(song.id);
          _favoriteSongsCatalog.removeWhere((s) => s.id == song.id);
        } else {
          _favoriteSongIds.add(song.id);
          _rememberFavoriteSongObject(song);
        }
        if (_settings.isLibraryKeySelected('fav')) {
          _refreshActivePlaylistInPlace();
        }
      });
      _persistState();
      final showHint = _settings.isLibraryKeySelected('fav')
          ? ' · 已同步至当前播放列表'
          : ' · 可在播放列表勾选「收藏夹」显示';
      return already
          ? '已从「我喜欢的音乐」移除（当前共 ${_favoriteSongIds.length} 首）'
          : '已加入「我喜欢的音乐」（共 ${_favoriteSongIds.length} 首$showHint）';
    }

    if (targetKey.startsWith('src:')) {
      final sid = targetKey.substring(4);
      LibrarySource? src;
      for (final s in _settings.librarySources) {
        if (s.id == sid) {
          src = s;
          break;
        }
      }
      if (src == null) return '未找到目标曲库源';
      final tagged = song.copyWith(sourceId: src.id);
      final list = _libraryCatalog.putIfAbsent(targetKey, () => <SongInfo>[]);
      if (list.any((s) => s.id == tagged.id)) {
        return '「${src.name}」中已包含该歌曲（共 ${list.length} 首）';
      }
      setState(() {
        list.add(tagged);
        src!.trackCount = list.length;
        if (_settings.isLibraryKeySelected(targetKey)) {
          _refreshActivePlaylistInPlace();
        }
      });
      _persistState();
      final localHint = src.type == LibrarySourceType.localPath
          ? ' · 已标记未下载到本地'
          : '';
      return '已加入「${src.name}」（曲库共 ${src.trackCount} 首$localHint）';
    }

    if (targetKey.startsWith('plat:')) {
      final pid = targetKey.substring(5);
      ThirdPartyPlatform? plat;
      for (final p in _settings.platforms) {
        if (p.id == pid) {
          plat = p;
          break;
        }
      }
      if (plat == null) return '未找到目标平台歌单';
      final tagged = song.copyWith(
        onlineMeta: {...?song.onlineMeta, 'importPlatform': plat.id},
      );
      final list = _libraryCatalog.putIfAbsent(targetKey, () => <SongInfo>[]);
      if (list.any((s) => s.id == tagged.id)) {
        return '「${plat.name}歌单」中已包含该歌曲（共 ${list.length} 首）';
      }
      setState(() {
        list.add(tagged);
        plat!.isConnected = true;
        plat.importedCount = list.length;
        if (_settings.isLibraryKeySelected(targetKey)) {
          _refreshActivePlaylistInPlace();
        }
      });
      _persistState();
      return '已加入「${plat.name}歌单」（曲库共 ${plat.importedCount} 首）';
    }

    if (targetKey.startsWith('pl:')) {
      final plId = targetKey.substring(3);
      CustomPlaylist? pl;
      for (final item in _settings.customPlaylists) {
        if (item.id == plId) {
          pl = item;
          break;
        }
      }
      if (pl == null) return '未找到目标自定义歌单';
      if (pl.tracks.any((s) => s.id == song.id)) {
        return '歌单「${pl.name}」中已包含该歌曲（共 ${pl.tracks.length} 首）';
      }
      setState(() {
        pl!.tracks.add(song);
        if (_settings.isLibraryKeySelected(targetKey)) {
          _refreshActivePlaylistInPlace();
        }
      });
      _persistState();
      return '已加入歌单「${pl.name}」（共 ${pl.tracks.length} 首）';
    }

    return '已加入目标歌单';
  }

  void _togglePlayPause() {
    final song = _currentSong;
    if (song == null) {
      _showStatusToast('当前暂无曲目，请先在设置中导入歌单');
      return;
    }
    final willPlay = !_isPlaying;
    if (willPlay &&
        !_canPlayWithoutCustomAudioSource(song) &&
        !_hasEnabledCustomAudioSource) {
      _showRequireCustomSourceDialog();
      return;
    }
    setState(() {
      _isPlaying = willPlay;
      if (willPlay) {
        if (_activePlaybackOrigin == _ActivePlaybackOrigin.none) {
          if (_settings.isLibraryKeySelected('temp_queue') &&
              (_tempQueueTitle.startsWith('享乐沉浸 · ') ||
                  _tempQueueTitle.startsWith('分类 · '))) {
            _activePlaybackOrigin = _ActivePlaybackOrigin.sideDrawer;
          } else if (_settings.isLibraryKeySelected('temp_queue')) {
            _activePlaybackOrigin = _ActivePlaybackOrigin.discoveryHub;
          } else {
            _activePlaybackOrigin = _ActivePlaybackOrigin.other;
          }
        }
        _recordRecentlyPlayed(song);
      }
    });
    _persistState();
    _syncMediaNotification(force: true);

    if ((song.fileUri != null && song.fileUri!.isNotEmpty) ||
        song.isSwitchableOnlineTrack) {
      if (willPlay) {
        if (_loadedSongId == song.id && _hasRealAudioSource) {
          unawaited(_audioPlayer?.play());
        } else {
          unawaited(_loadAndPlaySong(song, autoPlay: true));
        }
      } else {
        unawaited(_audioPlayer?.pause());
      }
    }
  }

  void _switchSong(int delta, {bool autoPlay = true}) {
    final total = _playlist.length;
    if (total == 0) {
      _showStatusToast('当前暂无曲目，请先在设置中导入歌单');
      return;
    }
    int nextIndex;
    if (_loopMode == PlayLoopMode.shuffle && total > 1) {
      final rnd = math.Random();
      do {
        nextIndex = rnd.nextInt(total);
      } while (nextIndex == _songIndex);
    } else {
      nextIndex = (_songIndex + delta + total) % total;
    }
    setState(() {
      _ephemeralPlayingSong = null;
      _songIndex = nextIndex;
      _currentPosition = Duration.zero;
      _currentQuality = _settings.audio.defaultQuality;
      _activeLyricIndex = 0;
      _activePopover = _ActiveTopPopover.none;
      if (autoPlay) {
        _isPlaying = true;
        final s = _currentSong;
        if (s != null) _recordRecentlyPlayed(s);
      }
    });
    _scrollLyricsToIndex(0, animated: false);
    _persistState();
    final nextSong = _currentSong;
    _refreshMoodAndPaletteForCurrentSong();
    _syncMediaNotification(force: true);
    if (nextSong != null) {
      unawaited(_loadAndPlaySong(nextSong, autoPlay: autoPlay));
    }
  }

  void _toggleQualityPopover() {
    setState(() {
      _activePopover = _activePopover == _ActiveTopPopover.quality
          ? _ActiveTopPopover.none
          : _ActiveTopPopover.quality;
    });
  }

  void _selectOnlineQuality(AudioQuality q) {
    final song = _currentSong;
    setState(() {
      _activePopover = _ActiveTopPopover.none;
      if (song != null && song.isSwitchableOnlineTrack) {
        _currentQuality = q;
        _settings.audio.defaultQuality = q;
      }
    });
    _persistState();
    if (song != null && song.isSwitchableOnlineTrack) {
      _showStatusToast('正在切换为 ${q.badgeLabel} (${q.description})...');
      unawaited(
        _loadAndPlaySong(
          song,
          autoPlay: _isPlaying,
          resumePosition: _currentPosition,
        ),
      );
    }
  }

  void _toggleLoopPopover() {
    setState(() {
      _activePopover = _activePopover == _ActiveTopPopover.loop
          ? _ActiveTopPopover.none
          : _ActiveTopPopover.loop;
    });
  }

  void _selectLoopMode(PlayLoopMode mode) {
    setState(() {
      _loopMode = mode;
      _activePopover = _ActiveTopPopover.none;
    });
    _persistState();
    _syncMediaNotification(force: true);
    _showStatusToast('播放模式：${mode.label}');
  }

  void _triggerFavoriteBounce() {
    if (!mounted) return;
    setState(() => _favoriteBounce = 1.24);
    Future<void>.delayed(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      setState(() => _favoriteBounce = 1.0);
    });
  }

  Future<String?> _promptCreateCollectionName(
    BuildContext parentContext, {
    required bool isFolder,
  }) async {
    String draftName = '';
    final kindLabel = isFolder ? '收藏夹' : '歌单';
    return showDialog<String>(
      context: parentContext,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF14263D),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '新建$kindLabel',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: TextField(
          key: ValueKey(
            isFolder ? 'new_folder_name_input' : 'new_playlist_name_input',
          ),
          autofocus: true,
          onChanged: (v) => draftName = v,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(
            hintText: isFolder ? '例如：深夜私藏 / 车载精选' : '例如：通勤歌单 / 跑步燃曲',
            hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.07),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: Colors.white.withValues(alpha: 0.16),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: Colors.white.withValues(alpha: 0.16),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(
                color: Color(0xFF3BF58A),
                width: 1.4,
              ),
            ),
          ),
          onSubmitted: (v) => Navigator.of(dialogCtx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('取消', style: TextStyle(color: Colors.white60)),
          ),
          FilledButton(
            key: const ValueKey('confirm_create_collection_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF00C83C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(draftName.trim()),
            child: const Text('创建并收藏'),
          ),
        ],
      ),
    );
  }

  /// 点击播放界面爱心按钮或律动空间「入库」按钮：弹出收藏/入库弹窗（默认收藏夹 + 播放列表已显示的收藏夹/歌单 + 新建收藏夹/歌单，新建后自动在播放列表显示）
  bool _isSongSavedInAnyCollection(String songId) {
    if (_favoriteSongIds.contains(songId)) return true;
    for (final pl in _settings.customPlaylists) {
      if (pl.tracks.any((t) => t.id == songId)) return true;
    }
    for (final entry in _libraryCatalog.entries) {
      if (entry.key == 'temp_queue') continue;
      if (entry.value.any((t) => t.id == songId)) return true;
    }
    return false;
  }

  Future<bool> _openFavoriteCollectSheet({SongInfo? targetSong}) async {
    final song = targetSong ?? _currentSong;
    if (song == null) {
      _showStatusToast('当前暂无曲目，请先在设置中导入歌单');
      return false;
    }
    setState(() => _isModalSheetOpen = true);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xF214263D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final inDefaultFav = _favoriteSongIds.contains(song.id);
          final defaultFavCombined = _settings.isLibraryKeySelected('fav');
          // 实时联动播放列表「标签」显示状态：加载除线上正在播放临时队列(temp_queue)外的本地曲库、收藏夹与已勾选显示的歌单/曲库
          final linkedTargets = _buildVisiblePlaylistSourceEntries()
              .where(
                (e) =>
                    e.key != 'temp_queue' &&
                    e.key != 'fav' &&
                    e.key != 'custom:all',
              )
              .toList(growable: false);

          Future<void> createAndCollect({required bool isFolder}) async {
            final name = await _promptCreateCollectionName(
              ctx,
              isFolder: isFolder,
            );
            if (name == null || name.isEmpty || !mounted) return;
            final newPl = CustomPlaylist(
              id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
              name: name,
              description: isFolder ? '自建收藏夹' : '自建歌单',
              isFolder: isFolder,
              tracks: [song],
            );
            final key = 'pl:${newPl.id}';
            setState(() {
              _settings.customPlaylists.insert(0, newPl);
              _settings.playlistHiddenLabelKeys.remove(key);
              if (!_settings.playlistShownLabelKeys.contains(key)) {
                _settings.playlistShownLabelKeys.add(key);
              }
            });
            _triggerFavoriteBounce();
            _persistState();
            if (ctx.mounted) setSheetState(() {});
            _showStatusToast(
              '已新建${isFolder ? '收藏夹' : '歌单'}「${newPl.name}」并收藏，已自动显示在播放列表',
            );
          }

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (MediaQuery.sizeOf(ctx).height * 0.68).clamp(
                  340.0,
                  620.0,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Icon(
                          Icons.favorite_rounded,
                          color: Color(0xFF3BF58A),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '收藏当前歌曲',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '${song.title} · ${song.artist}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('fav_sheet_new_folder_btn'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF3BF58A),
                              backgroundColor: const Color(
                                0xFF00C83C,
                              ).withValues(alpha: 0.14),
                              side: BorderSide(
                                color: const Color(
                                  0xFF3BF58A,
                                ).withValues(alpha: 0.55),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () => createAndCollect(isFolder: true),
                            icon: const Icon(
                              Icons.create_new_folder_rounded,
                              size: 18,
                            ),
                            label: const Text(
                              '新建收藏夹',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('fav_sheet_new_playlist_btn'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF38BDF8),
                              backgroundColor: const Color(
                                0xFF38BDF8,
                              ).withValues(alpha: 0.14),
                              side: BorderSide(
                                color: const Color(
                                  0xFF38BDF8,
                                ).withValues(alpha: 0.55),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () => createAndCollect(isFolder: false),
                            icon: const Icon(
                              Icons.playlist_add_rounded,
                              size: 18,
                            ),
                            label: const Text(
                              '新建歌单',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Material(
                      color: Colors.white.withValues(alpha: 0.06),
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: inDefaultFav
                              ? const Color(0xFF3BF58A).withValues(alpha: 0.65)
                              : Colors.white.withValues(alpha: 0.1),
                        ),
                      ),
                      child: ListTile(
                        key: const ValueKey('fav_sheet_default_fav_tile'),
                        leading: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFFFF5C8A,
                            ).withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            inDefaultFav
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: const Color(0xFFFF6B95),
                            size: 20,
                          ),
                        ),
                        title: Row(
                          children: [
                            const Text(
                              '我喜欢的音乐',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              '默认收藏夹',
                              style: TextStyle(
                                color: Color(0xFF3BF58A),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (defaultFavCombined) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFF3BF58A,
                                  ).withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  '已组合',
                                  style: TextStyle(
                                    color: Color(0xFF3BF58A),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          '${_favoriteSongIds.length} 首 · 点击即可收藏或取消',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 11.5,
                          ),
                        ),
                        trailing: Icon(
                          inDefaultFav
                              ? Icons.check_circle_rounded
                              : Icons.add_circle_outline_rounded,
                          color: inDefaultFav
                              ? const Color(0xFF3BF58A)
                              : Colors.white54,
                        ),
                        onTap: () {
                          _toggleFavorite(targetSong: song);
                          if (ctx.mounted) setSheetState(() {});
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      linkedTargets.isEmpty
                          ? '暂无其他已显示曲库或歌单，点击上方按钮新建或在播放列表「标签」中勾选显示'
                          : '播放列表已显示的曲库 / 收藏夹 / 歌单（${linkedTargets.length} 项，与标签及组合曲库联动）',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (linkedTargets.isNotEmpty)
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: linkedTargets.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final entry = linkedTargets[idx];
                            final key = entry.key;
                            final isCombined = _settings.isLibraryKeySelected(
                              key,
                            );
                            final existingSongs = _resolveSongsForLibraryKey(
                              key,
                            );
                            final contains = existingSongs.any(
                              (t) => t.id == song.id,
                            );
                            String typeBadge = '歌单';
                            Color badgeColor = const Color(0xFF38BDF8);
                            if (key.startsWith('pl:')) {
                              final plId = key.substring(3);
                              CustomPlaylist? hit;
                              for (final p in _settings.customPlaylists) {
                                if (p.id == plId) {
                                  hit = p;
                                  break;
                                }
                              }
                              final isFolder = hit?.isFolder ?? false;
                              typeBadge = isFolder ? '收藏夹' : '歌单';
                              badgeColor = isFolder
                                  ? const Color(0xFF3BF58A)
                                  : const Color(0xFF38BDF8);
                            } else if (key.startsWith('src:')) {
                              typeBadge = '本地曲库';
                              badgeColor = const Color(0xFF38BDF8);
                            } else if (key.startsWith('plat:')) {
                              typeBadge = '平台曲库';
                              badgeColor = entry.color;
                            }

                            return Material(
                              color: Colors.white.withValues(alpha: 0.05),
                              clipBehavior: Clip.antiAlias,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color: contains
                                      ? const Color(
                                          0xFF3BF58A,
                                        ).withValues(alpha: 0.55)
                                      : Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: ListTile(
                                key: ValueKey('fav_sheet_target_$key'),
                                dense: true,
                                leading: Icon(entry.icon, color: badgeColor),
                                title: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        entry.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      typeBadge,
                                      style: TextStyle(
                                        color: badgeColor,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (isCombined) ...[
                                      const SizedBox(width: 5),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(
                                            0xFF3BF58A,
                                          ).withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: const Text(
                                          '已组合',
                                          style: TextStyle(
                                            color: Color(0xFF3BF58A),
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                subtitle: Text(
                                  '${existingSongs.length} 首${contains ? ' · 已收藏' : ''}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11,
                                  ),
                                ),
                                trailing: Icon(
                                  contains
                                      ? Icons.check_circle_rounded
                                      : Icons.add_circle_outline_rounded,
                                  color: contains
                                      ? const Color(0xFF3BF58A)
                                      : Colors.white54,
                                ),
                                onTap: () {
                                  if (key.startsWith('pl:')) {
                                    final plId = key.substring(3);
                                    CustomPlaylist? targetPl;
                                    for (final item in _settings.customPlaylists) {
                                      if (item.id == plId) {
                                        targetPl = item;
                                        break;
                                      }
                                    }
                                    if (targetPl == null) return;
                                    setState(() {
                                      if (contains) {
                                        targetPl!.tracks.removeWhere(
                                          (t) => t.id == song.id,
                                        );
                                      } else {
                                        targetPl!.tracks.add(song);
                                        _settings.playlistHiddenLabelKeys
                                            .remove(key);
                                        if (!_settings.playlistShownLabelKeys
                                            .contains(key)) {
                                          _settings.playlistShownLabelKeys.add(
                                            key,
                                          );
                                        }
                                      }
                                      if (_settings.isLibraryKeySelected(key)) {
                                        _refreshActivePlaylistInPlace();
                                      }
                                    });
                                    _triggerFavoriteBounce();
                                    _persistState();
                                    if (ctx.mounted) setSheetState(() {});
                                    _showStatusToast(
                                      contains
                                          ? '已从「${entry.label}」移除'
                                          : '已收藏到「${entry.label}」',
                                    );
                                    return;
                                  }

                                  if (contains) {
                                    setState(() {
                                      _libraryCatalog[key]?.removeWhere(
                                        (t) => t.id == song.id,
                                      );
                                      if (key.startsWith('src:')) {
                                        final sid = key.substring(4);
                                        for (final s in _settings.librarySources) {
                                          if (s.id == sid) {
                                            s.trackCount =
                                                _libraryCatalog[key]?.length ??
                                                0;
                                          }
                                        }
                                      } else if (key.startsWith('plat:')) {
                                        final pid = key.substring(5);
                                        for (final p in _settings.platforms) {
                                          if (p.id == pid) {
                                            p.importedCount =
                                                _libraryCatalog[key]?.length ??
                                                0;
                                          }
                                        }
                                      }
                                      if (_settings.isLibraryKeySelected(key)) {
                                        _refreshActivePlaylistInPlace();
                                      }
                                    });
                                    _triggerFavoriteBounce();
                                    _persistState();
                                    if (ctx.mounted) setSheetState(() {});
                                    _showStatusToast('已从「${entry.label}」移除');
                                  } else {
                                    final msg = _addSearchSongToTarget(
                                      song,
                                      key,
                                    );
                                    _triggerFavoriteBounce();
                                    if (ctx.mounted) setSheetState(() {});
                                    _showStatusToast(msg);
                                  }
                                },
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (mounted) {
      setState(() => _isModalSheetOpen = false);
    }
    return _isSongSavedInAnyCollection(song.id);
  }

  void _toggleFavorite({SongInfo? targetSong}) {
    final song = targetSong ?? _currentSong;
    if (song == null) {
      _showStatusToast('当前暂无曲目，请先在设置中导入歌单');
      return;
    }
    final added = !_favoriteSongIds.contains(song.id);
    setState(() {
      if (added) {
        _favoriteSongIds.add(song.id);
        _rememberFavoriteSongObject(song);
      } else {
        _favoriteSongIds.remove(song.id);
        _favoriteSongsCatalog.removeWhere((s) => s.id == song.id);
      }
      if (_settings.isLibraryKeySelected('fav')) {
        _refreshActivePlaylistInPlace();
      }
      _favoriteBounce = 1.24;
    });
    _persistState();
    Future<void>.delayed(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      setState(() => _favoriteBounce = 1.0);
    });
    _showStatusToast(added ? '已添加到我喜欢的音乐' : '已取消收藏');
  }
  void _showStatusToast(String message) {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _toastMessage = message;
      _toastVisible = true;
    });
    _toastTimer = Timer(const Duration(milliseconds: 1650), () {
      if (mounted) {
        setState(() => _toastVisible = false);
      }
    });
  }

  Future<void> _triggerSongDownload(
    SongInfo song, {
    BuildContext? dialogContext,
  }) async {
    AudioQuality chosenQuality = _settings.download.downloadQuality;
    String chosenDir = _settings.download.saveDirectory;
    bool chosenDownloadLyrics = _settings.download.embedCoverAndLyrics;

    if (_settings.download.alwaysAskDownloadPath) {
      final res = await DownloadConfirmDialog.show(
        dialogContext ?? context,
        song: song,
        settings: _settings,
      );
      if (res == null || !mounted) return;
      chosenQuality = res.quality;
      chosenDir = res.directory;
      chosenDownloadLyrics = res.downloadLyrics;
      _settings.download.saveDirectory = chosenDir;
      _settings.download.downloadQuality = chosenQuality;
      _settings.download.embedCoverAndLyrics = chosenDownloadLyrics;
      if (res.makePermanent) {
        _settings.download.alwaysAskDownloadPath = false;
      }
      _persistState();
    } else {
      final avail = availableDownloadQualitiesForSong(song, _settings);
      if (!avail.contains(chosenQuality)) chosenQuality = avail.first;
    }

    final task = DownloadTask(
      id: 'dl_${DateTime.now().millisecondsSinceEpoch}',
      title: song.title,
      artist: song.artist,
      formatSpec: song.isSwitchableOnlineTrack
          ? chosenQuality.badgeLabel
          : (song.formatCode ?? song.quality.badgeLabel),
      fileSizeLabel: '下载中',
      progress: 0.02,
      status: DownloadStatus.downloading,
    );
    setState(() {
      _settings.download.tasks.insert(0, task);
    });
    _persistState();
    _showStatusToast('开始下载：${song.title}');

    try {
      final savedPath = await RealDownloadService.downloadSong(
        song: song,
        settings: _settings,
        task: task,
        overrideQuality: chosenQuality,
        overrideDirectory: chosenDir,
        overrideDownloadLyrics: chosenDownloadLyrics,
        onProgress: () {
          if (mounted) setState(() {});
        },
      );
      if (!mounted) return;
      // 标记该歌曲已完成本地落盘，使本地曲库中的「未下载到本地」提示自动消退
      setState(() {
        SongInfo markDownloaded(SongInfo s) => s.id == song.id
            ? s.copyWith(
                onlineMeta: {
                  ...?s.onlineMeta,
                  'downloadedLocalPath': savedPath,
                },
              )
            : s;
        for (int i = 0; i < _playlist.length; i++) {
          _playlist[i] = markDownloaded(_playlist[i]);
        }
        for (final list in _libraryCatalog.values) {
          for (int i = 0; i < list.length; i++) {
            list[i] = markDownloaded(list[i]);
          }
        }
        for (final pl in _settings.customPlaylists) {
          for (int i = 0; i < pl.tracks.length; i++) {
            pl.tracks[i] = markDownloaded(pl.tracks[i]);
          }
        }
        if (_ephemeralPlayingSong?.id == song.id) {
          _ephemeralPlayingSong = markDownloaded(_ephemeralPlayingSong!);
        }
      });
      _persistState();
      _showStatusToast('下载完成：${savedPath.split(RegExp(r'[/\\]')).last}');
    } catch (e) {
      if (!mounted) return;
      setState(() => task.status = DownloadStatus.paused);
      _persistState();
      _showStatusToast('下载失败：$e');
    }
  }

  /// 构建播放界面列表抽屉可用的全部歌单 / 收藏夹 / 第三方平台 / 曲库源条目
  List<({String key, String label, int count, IconData icon, Color color})>
  _buildAvailablePlaylistSourceEntries() {
    final entries =
        <({String key, String label, int count, IconData icon, Color color})>[
          if (_tempQueueCatalog.isNotEmpty)
            (
              key: 'temp_queue',
              label: _tempQueueTitle,
              count: _tempQueueCatalog.length,
              icon: Icons.auto_awesome_rounded,
              color: const Color(0xFF38BDF8),
            ),
          (
            key: 'fav',
            label: '收藏夹',
            count: _resolveSongsForLibraryKey('fav').length,
            icon: Icons.favorite_rounded,
            color: const Color(0xFFFF5C8A),
          ),
        ];

    // 用户自己创建/维护的本地歌单保留一级胶囊（支持多歌单+多平台组合）；
    // 平台账号自动同步进来的远端歌单不再单独冒出一级胶囊，统一收进「我的歌单」聚合与各平台二级歌单。
    for (final pl in _settings.customPlaylists) {
      if (_isPlatformImportedCustomPlaylist(pl)) continue;
      entries.add((
        key: 'pl:${pl.id}',
        label: pl.name,
        count: pl.tracks.length,
        icon: Icons.playlist_play_rounded,
        color: const Color(0xFF3BF58A),
      ));
    }
    if (_settings.customPlaylists.any(_isPlatformImportedCustomPlaylist)) {
      entries.add((
        key: 'custom:all',
        label: '我的歌单',
        count: _resolveSongsForLibraryKey('custom:all').length,
        icon: Icons.queue_music_rounded,
        color: const Color(0xFF3BF58A),
      ));
    }

    for (final p in _settings.platforms) {
      final key = 'plat:${p.id}';
      final cnt =
          _libraryCatalog[key]?.length ?? (p.isConnected ? p.importedCount : 0);
      if (p.isConnected || cnt > 0 || _settings.isLibraryKeySelected(key)) {
        entries.add((
          key: key,
          label: p.name,
          count: cnt,
          icon: Icons.cloud_done_rounded,
          color: p.brandColor,
        ));
      }
    }

    for (final src in _settings.librarySources) {
      final key = 'src:${src.id}';
      final cnt = _libraryCatalog[key]?.length ?? src.trackCount;
      entries.add((
        key: key,
        label: src.name,
        count: cnt,
        icon: src.type == LibrarySourceType.localPath
            ? Icons.folder_special_rounded
            : Icons.dns_rounded,
        color: const Color(0xFF38BDF8),
      ));
    }
    return entries;
  }

  static String _psubKeyFor(String platformId, String label) =>
      'psub:$platformId:${Uri.encodeComponent(label)}';

  /// 判断某个 CustomPlaylist 是否为历史/另建的平台账号同步歌单（而非用户本地手工自建歌单）。
  bool _isPlatformImportedCustomPlaylist(CustomPlaylist pl) {
    for (final p in _settings.platforms) {
      if (pl.id.startsWith('pl_${p.id}_') ||
          pl.description.startsWith('从 ${p.name} ')) {
        return true;
      }
    }
    return false;
  }

  /// 判断 key 是否为用户在本机手工创建的歌单（非平台账号导入歌单）
  bool _isLocalUserPlaylistKey(String key) {
    if (!key.startsWith('pl:')) return false;
    final pid = key.substring(3);
    for (final pl in _settings.customPlaylists) {
      if (pl.id == pid) return !_isPlatformImportedCustomPlaylist(pl);
    }
    return false;
  }

  /// 标签默认显示规则：当前播放模式里的歌单（模式临时队列/沉浸模式歌单）、App 本身的收藏夹、
  /// 本机歌单（本机路径曲库 + 本机手工自建歌单），以及当前正在播放使用的曲库。
  bool _isDefaultPlaylistLabelVisible(String key) {
    if (key == 'fav' || key == 'temp_queue') return true;
    if (_isLocalUserPlaylistKey(key)) return true;
    if (key.startsWith('src:')) {
      final sid = key.substring(4);
      for (final src in _settings.librarySources) {
        if (src.id == sid) return src.type == LibrarySourceType.localPath;
      }
      return true;
    }
    for (final ak in _settings.activeLibraryKeys) {
      if (ak == key || _playlistSubGroupParentKey(ak) == key) return true;
    }
    return false;
  }

  /// 标签当前是否应在标签栏显示：显式假删除（隐藏）优先，其次显式勾选显示，最后走默认规则
  bool _isPlaylistLabelVisible(String key) {
    if (_settings.playlistHiddenLabelKeys.contains(key)) return false;
    if (_settings.playlistShownLabelKeys.contains(key)) return true;
    return _isDefaultPlaylistLabelVisible(key);
  }

  List<({String key, String label, int count, IconData icon, Color color})>
  _buildVisiblePlaylistSourceEntries() {
    return [
      for (final e in _buildAvailablePlaylistSourceEntries())
        if (_isPlaylistLabelVisible(e.key)) e,
    ];
  }

  bool _isPlaylistLabelVisibleForCombine(String key) {
    if (_settings.playlistHiddenLabelKeys.contains(key)) return false;
    final parent = _playlistSubGroupParentKey(key);
    if (parent != null && parent != key) {
      // 二级子歌单默认随所属分组显示，仅在用户显式假删除（或所属一级被假删除）时隐藏
      return !_settings.playlistHiddenLabelKeys.contains(parent);
    }
    return _isPlaylistLabelVisible(key);
  }

  /// 标签可见性变化后同步组合曲库：只保留当前勾选显示标签的歌曲，只显示一两个标签时组合曲库也只含这一两个标签的曲目
  void _syncCombinedKeysWithVisibleLabels({bool keepChildSelection = true}) {
    final visibleMainKeys = [
      for (final e in _buildVisiblePlaylistSourceEntries()) e.key,
    ];
    final prev = List<String>.from(_settings.activeLibraryKeys);
    final next = <String>[];
    for (final vk in visibleMainKeys) {
      final childSel = keepChildSelection
          ? [
              for (final pk in prev)
                if (pk != vk &&
                    _playlistSubGroupParentKey(pk) == vk &&
                    _isPlaylistLabelVisibleForCombine(pk))
                  pk,
            ]
          : const <String>[];
      if (childSel.isNotEmpty && !prev.contains(vk)) {
        next.addAll(childSel);
      } else {
        next.add(vk);
      }
    }
    if (next.isEmpty) {
      for (final pk in prev) {
        final parent = _playlistSubGroupParentKey(pk);
        if (parent != null && visibleMainKeys.contains(parent)) {
          next.add(parent);
          break;
        }
      }
    }
    if (next.isEmpty && visibleMainKeys.isNotEmpty)
      next.add(visibleMainKeys.first);
    _updateActiveLibraryKeys(next, showToast: false);
  }

  /// 设置单个标签显示/假删除（只隐藏标签位置，不删除歌单或收藏夹数据）
  bool _setPlaylistLabelVisibility(
    String key,
    bool visible, {
    bool syncMainSelection = true,
  }) {
    final allMain = _buildAvailablePlaylistSourceEntries();
    final mainKeySet = {for (final e in allMain) e.key};
    final isMain = mainKeySet.contains(key);
    if (!visible && isMain) {
      final visibleMainAfter = allMain
          .where((e) => e.key != key && _isPlaylistLabelVisible(e.key))
          .length;
      if (visibleMainAfter == 0) {
        _showStatusToast('至少保留一个显示标签（假删除不会删除歌曲数据）');
        return false;
      }
    }
    setState(() {
      _settings.playlistHiddenLabelKeys.remove(key);
      _settings.playlistShownLabelKeys.remove(key);
      if (visible) {
        _settings.playlistShownLabelKeys.add(key);
      } else {
        _settings.playlistHiddenLabelKeys.add(key);
      }
    });

    final parent = _playlistSubGroupParentKey(key);
    final isSubOnlyKey = !isMain && parent != null && parent != key;
    if (isSubOnlyKey) {
      // 平台内子歌单：勾选显示 = 同步加入组合曲库；取消勾选 = 从组合曲库移除（若整组已选则展开为剩余可见子歌单）
      final cur = [
        for (final k in _settings.activeLibraryKeys)
          if (_isPlaylistLabelVisibleForCombine(k) || k == key) k,
      ];
      final List<String> next;
      if (visible) {
        next = [
          for (final k in cur)
            if (k != parent && k != key) k,
          key,
        ];
      } else {
        final expanded = <String>[];
        for (final k in cur) {
          if (k == key) continue;
          if (k == parent) {
            for (final se in _buildPlaylistSubGroupEntries(parent)) {
              if (se.key == parent ||
                  se.key == key ||
                  mainKeySet.contains(se.key))
                continue;
              if (_isPlaylistLabelVisibleForCombine(se.key))
                expanded.add(se.key);
            }
          } else {
            expanded.add(k);
          }
        }
        next = expanded.toSet().toList();
      }
      if (next.isEmpty) {
        final visMain = _buildVisiblePlaylistSourceEntries();
        if (visMain.isNotEmpty) next.add(visMain.first.key);
      }
      _updateActiveLibraryKeys(next.toSet().toList(), showToast: false);
      _persistState();
      return true;
    }

    if (syncMainSelection) {
      _syncCombinedKeysWithVisibleLabels(keepChildSelection: visible);
    } else {
      final filtered = [
        for (final k in _settings.activeLibraryKeys)
          if (_isPlaylistLabelVisibleForCombine(k)) k,
      ];
      if (filtered.isEmpty) {
        if (parent != null &&
            _buildVisiblePlaylistSourceEntries().any((e) => e.key == parent)) {
          filtered.add(parent);
        } else if (_buildVisiblePlaylistSourceEntries().isNotEmpty) {
          filtered.add(_buildVisiblePlaylistSourceEntries().first.key);
        }
      }
      _updateActiveLibraryKeys(filtered, showToast: false);
    }
    _persistState();
    return true;
  }

  List<({String key, String label, int count, String parentName})>
  _buildSubLabelsForVisibilityManager(Set<String> mainKeys) {
    final out = <({String key, String label, int count, String parentName})>[];
    final seen = <String>{...mainKeys};
    for (final p in _settings.platforms) {
      final pk = 'plat:${p.id}';
      for (final se in _buildPlaylistSubGroupEntries(pk)) {
        if (se.key == pk || !seen.add(se.key)) continue;
        out.add((
          key: se.key,
          label: se.label,
          count: se.count,
          parentName: p.name,
        ));
      }
    }
    for (final se in _buildPlaylistSubGroupEntries('custom:all')) {
      if (se.key == 'custom:all' || !seen.add(se.key)) continue;
      out.add((
        key: se.key,
        label: se.label,
        count: se.count,
        parentName: '我的歌单',
      ));
    }
    return out;
  }

  /// 标签栏最右侧入口：切换不同歌单/收藏夹的标签显示（假删除可恢复），并实时联动组合曲库
  /// 查找 key (`pl:<id>`) 对应的自定义收藏夹或自定义歌单
  CustomPlaylist? _findCustomPlaylistByKey(String key) {
    if (!key.startsWith('pl:')) return null;
    final id = key.substring(3);
    for (final pl in _settings.customPlaylists) {
      if (pl.id == id) return pl;
    }
    return null;
  }

  /// 在播放列表中直接永久删除/清空任意歌单、收藏夹、内置/群晖/私有云曲库、第三方平台导入歌单或正在播放歌单
  /// 均弹出二次确认弹窗（绝不删除手机或 NAS 上的真实音频文件）
  Future<bool> _confirmAndPermanentlyDeletePlaylistEntry({
    required BuildContext dialogParentCtx,
    required String key,
    required String label,
    required int count,
  }) async {
    String dialogTitle;
    String dialogContent;
    String confirmLabel = '永久删除';

    if (key == 'temp_queue') {
      dialogTitle = '删除正在播放歌单';
      dialogContent =
          '确定要删除并清空当前正在播放歌单「$label」（共 $count 首）吗？\n删除后会清空当前播放队列并停止播放，需要重新前往来源点播后才会再次在播放列表中显示。';
      confirmLabel = '清空并删除';
    } else if (key == 'fav') {
      dialogTitle = '清空并移除收藏夹';
      dialogContent =
          '确定要清空内置「收藏夹」（共 $count 首）并从播放列表标签中移除吗？\n此操作不可恢复，但不会删除手机本地音频文件。';
      confirmLabel = '清空并移除';
    } else if (key.startsWith('src:')) {
      dialogTitle = '永久删除曲库源';
      dialogContent =
          '确定要永久删除曲库「$label」（共 $count 首）吗？\n将从内置/本地/NAS 曲库源配置及播放列表中彻底移除，不会删除真实音频文件。';
    } else if (key.startsWith('plat:')) {
      dialogTitle = '永久删除平台导入歌单';
      dialogContent =
          '确定要删除「$label」导入的全部默认歌单与曲目记录（共 $count 首）吗？\n不会影响原平台账号歌单，也不会删除本地音频文件。';
    } else if (key.startsWith('psub:')) {
      dialogTitle = '永久删除平台子歌单';
      dialogContent =
          '确定要永久删除子歌单「$label」（共 $count 首）吗？\n不会影响原平台歌单，也不会删除本地音频文件。';
    } else if (key == 'custom:all') {
      dialogTitle = '永久删除全部同步歌单';
      dialogContent =
          '确定要永久删除「$label」下的全部平台同步歌单（共 $count 首）吗？此操作不可恢复。';
    } else if (key.startsWith('pl:')) {
      final target = _findCustomPlaylistByKey(key);
      if (target == null) return false;
      final kind = target.isFolder ? '收藏夹' : '自定义歌单';
      dialogTitle = '永久删除$kind';
      dialogContent =
          '确定要永久删除$kind「${target.name}」（共 ${target.tracks.length} 首）吗？此操作不可恢复，不会删除手机本地音频文件。';
    } else {
      return false;
    }

    final confirmed = await showDialog<bool>(
      context: dialogParentCtx,
      builder: (dctx) => AlertDialog(
        backgroundColor: const Color(0xFF13253B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          dialogTitle,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          dialogContent,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('取消', style: TextStyle(color: Colors.white60)),
          ),
          FilledButton(
            key: ValueKey('confirm_perm_delete_pl_$key'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;

    bool shouldStopPlayback = false;
    final removedKeys = <String>{key};

    setState(() {
      if (key == 'temp_queue') {
        _tempQueueCatalog.clear();
        _ephemeralPlayingSong = null;
        _activeSideModeBadge = null;
        _activePlaybackOrigin = _ActivePlaybackOrigin.none;
        _settings.playlistHiddenLabelKeys.remove('temp_queue');
        _settings.playlistShownLabelKeys.remove('temp_queue');
        if (_settings.activeLibraryKeys.contains('temp_queue')) {
          shouldStopPlayback = true;
        }
      } else if (key == 'fav') {
        _favoriteSongIds.clear();
        _favoriteSongsCatalog.clear();
        _settings.playlistShownLabelKeys.remove('fav');
        if (!_settings.playlistHiddenLabelKeys.contains('fav')) {
          _settings.playlistHiddenLabelKeys.add('fav');
        }
      } else if (key.startsWith('src:')) {
        final srcId = key.substring(4);
        _settings.librarySources.removeWhere((s) => s.id == srcId);
        _libraryCatalog.remove(key);
        _settings.playlistHiddenLabelKeys.remove(key);
        _settings.playlistShownLabelKeys.remove(key);
      } else if (key.startsWith('plat:')) {
        final pid = key.substring(5);
        final subPrefix = 'psub:$pid:';
        String? platName;
        for (final p in _settings.platforms) {
          if (p.id == pid) {
            platName = p.name;
            p.isConnected = false;
            p.importedCount = 0;
            break;
          }
        }
        _libraryCatalog.remove(key);
        final subKeys = _libraryCatalog.keys
            .where((k) => k.startsWith(subPrefix))
            .toList();
        for (final sk in subKeys) {
          _libraryCatalog.remove(sk);
          removedKeys.add(sk);
        }
        _settings.customPlaylists.removeWhere((pl) {
          final match = pl.id.startsWith('pl_${pid}_') ||
              (platName != null && pl.description.startsWith('从 $platName '));
          if (match) removedKeys.add('pl:${pl.id}');
          return match;
        });
        _settings.playlistHiddenLabelKeys.removeWhere(
          (k) => removedKeys.contains(k) || k.startsWith(subPrefix),
        );
        _settings.playlistShownLabelKeys.removeWhere(
          (k) => removedKeys.contains(k) || k.startsWith(subPrefix),
        );
      } else if (key.startsWith('psub:')) {
        final rest = key.substring(5);
        final sep = rest.indexOf(':');
        final pid = sep > 0 ? rest.substring(0, sep) : '';
        _libraryCatalog.remove(key);
        _settings.playlistHiddenLabelKeys.remove(key);
        _settings.playlistShownLabelKeys.remove(key);
        if (pid.isNotEmpty) {
          final subPrefix = 'psub:$pid:';
          final seen = <String>{};
          final rebuilt = <SongInfo>[];
          for (final entry in _libraryCatalog.entries) {
            if (!entry.key.startsWith(subPrefix)) continue;
            for (final s in entry.value) {
              if (seen.add(s.id)) rebuilt.add(s);
            }
          }
          if (rebuilt.isEmpty) {
            _libraryCatalog.remove('plat:$pid');
            for (final p in _settings.platforms) {
              if (p.id == pid) {
                p.isConnected = false;
                p.importedCount = 0;
                break;
              }
            }
            removedKeys.add('plat:$pid');
          } else {
            _libraryCatalog['plat:$pid'] = rebuilt;
            for (final p in _settings.platforms) {
              if (p.id == pid) {
                p.importedCount = rebuilt.length;
                break;
              }
            }
          }
        }
      } else if (key == 'custom:all') {
        _settings.customPlaylists.removeWhere((pl) {
          final match = _isPlatformImportedCustomPlaylist(pl);
          if (match) {
            removedKeys.add('pl:${pl.id}');
            _libraryCatalog.remove('pl:${pl.id}');
          }
          return match;
        });
        _settings.playlistHiddenLabelKeys.removeWhere(removedKeys.contains);
        _settings.playlistShownLabelKeys.removeWhere(removedKeys.contains);
      } else if (key.startsWith('pl:')) {
        final plId = key.substring(3);
        _settings.customPlaylists.removeWhere((p) => p.id == plId);
        _libraryCatalog.remove(key);
        _settings.playlistHiddenLabelKeys.remove(key);
        _settings.playlistShownLabelKeys.remove(key);
      }
    });

    final remainingActive = [
      for (final k in _settings.activeLibraryKeys)
        if (!removedKeys.contains(k)) k,
    ];

    if (key == 'temp_queue' && shouldStopPlayback && remainingActive.isEmpty) {
      setState(() {
        _settings.activeLibraryKeys.clear();
        _playlist.clear();
        _songIndex = 0;
        _isPlaying = false;
        _currentPosition = Duration.zero;
        _activeLyricIndex = 0;
        _loadedSongId = null;
        _hasRealAudioSource = false;
      });
      unawaited(_audioPlayer?.stop());
      _syncMediaNotification(force: true);
    } else if (remainingActive.isEmpty) {
      final vis = _buildVisiblePlaylistSourceEntries();
      if (vis.isNotEmpty) {
        _updateActiveLibraryKeys([vis.first.key], showToast: false);
      } else {
        setState(() {
          _settings.activeLibraryKeys.clear();
          _playlist.clear();
          _songIndex = 0;
          _isPlaying = false;
          _currentPosition = Duration.zero;
          _activeLyricIndex = 0;
          _loadedSongId = null;
          _hasRealAudioSource = false;
        });
        unawaited(_audioPlayer?.stop());
        _syncMediaNotification(force: true);
      }
    } else {
      _updateActiveLibraryKeys(remainingActive, showToast: false);
    }

    _persistState();
    _showStatusToast(
      key == 'temp_queue'
          ? '已清空正在播放歌单「$label」，重新点播来源后将再次显示'
          : '已删除「$label」',
    );
    return true;
  }

  Future<void> _openPlaylistLabelVisibilitySheet(
    BuildContext parentCtx,
    VoidCallback onOuterRefresh,
  ) async {
    await showModalBottomSheet<void>(
      context: parentCtx,
      backgroundColor: const Color(0xFA102033),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (mctx) => StatefulBuilder(
        builder: (mctx, setModalState) {
          final mainEntries = _buildAvailablePlaylistSourceEntries();
          final mainKeys = {for (final e in mainEntries) e.key};
          final subItems = _buildSubLabelsForVisibilityManager(mainKeys);

          void refreshBoth(VoidCallback fn) {
            setState(fn);
            setModalState(() {});
            onOuterRefresh();
          }

          void applySolo(String key, bool isSub, String parentKey) {
            refreshBoth(() {
              for (final m in mainEntries) {
                final keep = isSub ? m.key == parentKey : m.key == key;
                if (keep) {
                  _settings.playlistHiddenLabelKeys.remove(m.key);
                  if (!_settings.playlistShownLabelKeys.contains(m.key)) {
                    _settings.playlistShownLabelKeys.add(m.key);
                  }
                } else {
                  _settings.playlistShownLabelKeys.remove(m.key);
                  if (!_settings.playlistHiddenLabelKeys.contains(m.key)) {
                    _settings.playlistHiddenLabelKeys.add(m.key);
                  }
                }
              }
              if (isSub) {
                _settings.playlistHiddenLabelKeys.remove(key);
                if (!_settings.playlistShownLabelKeys.contains(key)) {
                  _settings.playlistShownLabelKeys.add(key);
                }
              }
            });
            _updateActiveLibraryKeys([key], showToast: false);
            onOuterRefresh();
          }

          Widget buildCheckRow({
            required String key,
            required String label,
            required int count,
            required String subtitle,
            required bool isSub,
            String parentKey = '',
          }) {
            final checked = isSub
                ? _isPlaylistLabelVisibleForCombine(key)
                : _isPlaylistLabelVisible(key);
            return Padding(
              key: ValueKey('label_vis_row_$key'),
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Checkbox(
                    value: checked,
                    activeColor: const Color(0xFF00C83C),
                    checkColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    visualDensity: VisualDensity.compact,
                    onChanged: (v) {
                      if (v == null) return;
                      HapticFeedback.selectionClick();
                      final ok = _setPlaylistLabelVisibility(
                        key,
                        v,
                        syncMainSelection: !isSub,
                      );
                      if (ok) {
                        setModalState(() {});
                        onOuterRefresh();
                      }
                    },
                  ),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        final ok = _setPlaylistLabelVisibility(
                          key,
                          !checked,
                          syncMainSelection: !isSub,
                        );
                        if (ok) {
                          setModalState(() {});
                          onOuterRefresh();
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$label ($count 首)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: checked
                                    ? const Color(0xFF3BF58A)
                                    : Colors.white70,
                                fontSize: 13,
                                fontWeight: checked
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF3BF58A),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      applySolo(key, isSub, parentKey);
                    },
                    child: const Text('仅显示', style: TextStyle(fontSize: 11)),
                  ),
                  IconButton(
                    key: ValueKey('perm_delete_pl_btn_$key'),
                    tooltip: key == 'temp_queue'
                        ? '清空并删除正在播放歌单'
                        : (key == 'fav' ? '清空并移除收藏夹' : '永久删除「$label」'),
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () async {
                      HapticFeedback.mediumImpact();
                      final deleted =
                          await _confirmAndPermanentlyDeletePlaylistEntry(
                            dialogParentCtx: mctx,
                            key: key,
                            label: label,
                            count: count,
                          );
                      if (deleted) {
                        if (mctx.mounted) setModalState(() {});
                        onOuterRefresh();
                      }
                    },
                    icon: const Icon(
                      Icons.delete_forever_rounded,
                      color: Color(0xFFFF6B6B),
                      size: 19,
                    ),
                  ),
                ],
              ),
            );
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(mctx).height * 0.8,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.tune_rounded,
                          color: Color(0xFF3BF58A),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '标签显示与歌单删除',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            refreshBoth(() {
                              _settings.playlistHiddenLabelKeys.clear();
                              _settings.playlistShownLabelKeys.clear();
                            });
                            _syncCombinedKeysWithVisibleLabels(
                              keepChildSelection: false,
                            );
                            onOuterRefresh();
                          },
                          child: const Text(
                            '恢复默认',
                            style: TextStyle(
                              color: Color(0xFF3BF58A),
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            refreshBoth(() {
                              _settings.playlistHiddenLabelKeys.clear();
                              for (final e in mainEntries) {
                                if (!_settings.playlistShownLabelKeys.contains(
                                  e.key,
                                )) {
                                  _settings.playlistShownLabelKeys.add(e.key);
                                }
                              }
                            });
                            _syncCombinedKeysWithVisibleLabels(
                              keepChildSelection: false,
                            );
                            onOuterRefresh();
                          },
                          child: const Text(
                            '全选显示',
                            style: TextStyle(
                              color: Color(0xFF3BF58A),
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Text(
                      '勾选 = 在列表标签位置显示，并同步纳入组合曲库；不勾选（假删除）= 只把标签从标签栏隐藏，歌单与歌曲数据全部保留。只勾选 1～2 个时，组合曲库也只含这 1～2 个标签的歌曲。长按标签也可快捷假删除。',
                      style: TextStyle(
                        color: Colors.white60,
                        fontSize: 11.5,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(bottom: 4, top: 2),
                            child: Text(
                              '歌单与收藏夹标签',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                          for (final e in mainEntries)
                            buildCheckRow(
                              key: e.key,
                              label: e.label,
                              count: e.count,
                              isSub: false,
                              subtitle: e.key == 'fav'
                                  ? 'App 收藏夹（默认显示）'
                                  : e.key == 'temp_queue'
                                  ? '当前播放模式歌单（默认显示）'
                                  : _isLocalUserPlaylistKey(e.key) ||
                                        (e.key.startsWith('src:') &&
                                            _isDefaultPlaylistLabelVisible(
                                              e.key,
                                            ))
                                  ? '本机歌单（默认显示）'
                                  : '歌单 / 平台曲库（可勾选切换显示）',
                            ),
                          if (subItems.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.only(top: 10, bottom: 4),
                              child: Text(
                                '平台内子歌单 / 自建歌单标签（假删除后也可在这里找回）',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                            for (final se in subItems)
                              buildCheckRow(
                                key: se.key,
                                label: se.label,
                                count: se.count,
                                isSub: true,
                                parentKey:
                                    _playlistSubGroupParentKey(se.key) ?? '',
                                subtitle: '所属：${se.parentName}（默认随平台展开，可单独假删除）',
                              ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF00C83C),
                        ),
                        onPressed: () => Navigator.of(mctx).pop(),
                        child: const Text(
                          '完成',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 长按标签弹出的快捷操作：假删除（只隐藏标签不删歌）或单独播放
  Future<void> _showPlaylistChipLabelActions({
    required BuildContext parentCtx,
    required String key,
    required String label,
    required int count,
    required bool isSubChip,
    required VoidCallback onRefreshSheet,
  }) async {
    await showModalBottomSheet<void>(
      context: parentCtx,
      backgroundColor: const Color(0xFA102033),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '标签「$label ($count)」',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.visibility_off_outlined,
                  color: Color(0xFFFF8A8A),
                ),
                title: const Text(
                  '假删除此标签（不在标签位置显示）',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  '只隐藏标签，歌单与歌曲完整保留；点标签栏最右「标签」按钮可重新勾选恢复',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _setPlaylistLabelVisibility(
                    key,
                    false,
                    syncMainSelection: !isSubChip,
                  );
                  onRefreshSheet();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.play_circle_outline_rounded,
                  color: Color(0xFF3BF58A),
                ),
                title: const Text(
                  '单独播放此标签',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _updateActiveLibraryKeys([key], showToast: false);
                  onRefreshSheet();
                },
              ),
              ListTile(
                key: ValueKey('chip_perm_delete_$key'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.delete_forever_rounded,
                  color: Color(0xFFFF5A5F),
                ),
                title: Text(
                  key == 'temp_queue'
                      ? '删除并清空正在播放歌单'
                      : (key == 'fav'
                            ? '清空并移除收藏夹'
                            : (key.startsWith('src:')
                                  ? '永久删除此曲库源'
                                  : (key.startsWith('plat:') ||
                                            key.startsWith('psub:')
                                        ? '永久删除此平台导入歌单'
                                        : (_findCustomPlaylistByKey(key)
                                                      ?.isFolder ==
                                                  true
                                              ? '永久删除此收藏夹'
                                              : '永久删除此歌单')))),
                  style: const TextStyle(
                    color: Color(0xFFFF6B6B),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  key == 'temp_queue'
                      ? '清空当前正在播放队列，重新去来源点播后才会再次显示'
                      : '弹出二次确认后彻底删除（不会删除手机/NAS 真实音频文件）',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final deleted =
                      await _confirmAndPermanentlyDeletePlaylistEntry(
                        dialogParentCtx: parentCtx,
                        key: key,
                        label: label,
                        count: count,
                      );
                  if (deleted) {
                    onRefreshSheet();
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 二级歌单 key 归属的一级平台/分组胶囊 key（用于保持一级胶囊高亮与二级筛选行显示）
  String? _playlistSubGroupParentKey(String key) {
    if (key == 'custom:all' || key.startsWith('pl:')) return 'custom:all';
    if (key.startsWith('psub:')) {
      final rest = key.substring(5);
      final sep = rest.indexOf(':');
      if (sep > 0) return 'plat:${rest.substring(0, sep)}';
    }
    if (key.startsWith('plat:')) return key;
    return null;
  }

  /// 某平台分类下挂的歌单子筛选（全部歌曲 / 我喜欢的音乐 / 最近播放 / 各我的歌单），不再各自冒到一级胶囊栏
  List<({String key, String label, int count})> _buildPlaylistSubGroupEntries(
    String parentKey,
  ) {
    if (parentKey == 'custom:all') {
      return [
        (
          key: 'custom:all',
          label: '全部自建歌单',
          count: _resolveSongsForLibraryKey('custom:all').length,
        ),
        for (final pl in _settings.customPlaylists)
          (key: 'pl:${pl.id}', label: pl.name, count: pl.tracks.length),
      ];
    }
    if (parentKey.startsWith('plat:')) {
      final pid = parentKey.substring(5);
      final prefix = 'psub:$pid:';
      final subKeys = <String>[
        for (final e in _libraryCatalog.entries)
          if (e.key.startsWith(prefix) && e.value.isNotEmpty) e.key,
      ];
      int rankOf(String k) {
        final raw = Uri.decodeComponent(k.substring(prefix.length));
        if (raw == '我喜欢的音乐') return 0;
        if (raw == '最近播放') return 1;
        return 2;
      }

      // 保持插入顺序同时把「我喜欢」「最近播放」排在最前
      final likedKeys = subKeys.where((k) => rankOf(k) == 0).toList();
      final recentKeys = subKeys.where((k) => rankOf(k) == 1).toList();
      final otherKeys = subKeys.where((k) => rankOf(k) == 2).toList();
      final ordered = [...likedKeys, ...recentKeys, ...otherKeys];
      return [
        (
          key: parentKey,
          label: '全部歌曲',
          count: _resolveSongsForLibraryKey(parentKey).length,
        ),
        for (final k in ordered)
          (
            key: k,
            label: Uri.decodeComponent(k.substring(prefix.length)),
            count: _libraryCatalog[k]?.length ?? 0,
          ),
      ];
    }
    return const [];
  }

  Future<void> _openPlaylistMultiCombineDialog(
    BuildContext parentCtx,
    VoidCallback onOuterRefresh,
  ) async {
    await showModalBottomSheet<void>(
      context: parentCtx,
      backgroundColor: const Color(0xFA102033),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (mctx) => StatefulBuilder(
        builder: (mctx, setModalState) {
          final entries = _buildVisiblePlaylistSourceEntries();
          final allMainKeys = {
            for (final e in _buildAvailablePlaylistSourceEntries()) e.key,
          };
          final activeKeys = _settings.activeLibraryKeys;

          void applyKeys(List<String> next) {
            _updateActiveLibraryKeys(next, showToast: false);
            setModalState(() {});
            onOuterRefresh();
          }

          // 组装一级可见标签 + 其下未在一级重复、未假删除的子歌单行
          final rows =
              <
                ({
                  String key,
                  String label,
                  int count,
                  IconData icon,
                  Color color,
                  bool isSub,
                  String parentKey,
                })
              >[];
          for (final item in entries) {
            rows.add((
              key: item.key,
              label: item.label,
              count: item.count,
              icon: item.icon,
              color: item.color,
              isSub: false,
              parentKey: '',
            ));
            if (item.key.startsWith('plat:') || item.key == 'custom:all') {
              for (final se in _buildPlaylistSubGroupEntries(item.key)) {
                if (se.key == item.key || allMainKeys.contains(se.key))
                  continue;
                if (!_isPlaylistLabelVisibleForCombine(se.key)) continue;
                rows.add((
                  key: se.key,
                  label: se.label,
                  count: se.count,
                  icon: Icons.playlist_play_rounded,
                  color: item.color,
                  isSub: true,
                  parentKey: item.key,
                ));
              }
            }
          }

          void toggleRow(int idx) {
            HapticFeedback.selectionClick();
            final r = rows[idx];
            final next = [
              for (final k in activeKeys)
                if (_isPlaylistLabelVisibleForCombine(k)) k,
            ];
            if (!r.isSub) {
              final checked = activeKeys.contains(r.key);
              if (checked) {
                next.removeWhere(
                  (k) => k == r.key || _playlistSubGroupParentKey(k) == r.key,
                );
              } else {
                next.removeWhere(
                  (k) => k != r.key && _playlistSubGroupParentKey(k) == r.key,
                );
                if (!next.contains(r.key)) next.add(r.key);
              }
            } else {
              final checked =
                  activeKeys.contains(r.key) ||
                  activeKeys.contains(r.parentKey);
              final parentWhole = next.contains(r.parentKey);
              if (checked) {
                if (parentWhole) {
                  next.remove(r.parentKey);
                  for (final se in _buildPlaylistSubGroupEntries(r.parentKey)) {
                    if (se.key == r.parentKey ||
                        se.key == r.key ||
                        allMainKeys.contains(se.key)) {
                      continue;
                    }
                    if (_isPlaylistLabelVisibleForCombine(se.key) &&
                        !next.contains(se.key)) {
                      next.add(se.key);
                    }
                  }
                } else {
                  next.remove(r.key);
                }
              } else {
                if (!parentWhole && !next.contains(r.key)) next.add(r.key);
              }
            }
            final cleanNext = next.toSet().toList();
            if (cleanNext.isEmpty) {
              _showStatusToast('至少保留一个选中的歌单、收藏夹或子歌单');
              return;
            }
            applyKeys(cleanNext);
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(mctx).height * 0.74,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.layers_rounded,
                          color: Color(0xFF3BF58A),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '歌单与多平台曲库组合 (${activeKeys.length} 项已选)',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            final nonEmpty = entries
                                .where((e) => e.count > 0)
                                .map((e) => e.key)
                                .toList();
                            if (entries.isNotEmpty) {
                              applyKeys(
                                nonEmpty.isNotEmpty
                                    ? nonEmpty
                                    : [entries.first.key],
                              );
                            }
                          },
                          child: const Text(
                            '全选有歌库',
                            style: TextStyle(
                              color: Color(0xFF3BF58A),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Text(
                      '仅列出标签栏当前勾选显示的标签及其下子歌单：假删除（未勾选）的标签不出现；一级与平台子歌单均可单独勾选参与组合。点「仅看」单独显示某一歌单或平台。',
                      style: TextStyle(
                        color: Colors.white60,
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          '当前没有勾选显示的标签，请先点右上角「标签」开启显示',
                          style: TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: rows.length,
                        itemBuilder: (context, idx) {
                          final item = rows[idx];
                          final checked = item.isSub
                              ? (activeKeys.contains(item.key) ||
                                    activeKeys.contains(item.parentKey))
                              : activeKeys.contains(item.key);
                          final rowBody = Row(
                            children: [
                              Checkbox(
                                key: ValueKey(
                                  item.isSub
                                      ? 'combine_sub_check_${item.key}'
                                      : 'combine_main_check_${item.key}',
                                ),
                                value: checked,
                                activeColor: const Color(0xFF00C83C),
                                checkColor: Colors.white,
                                side: const BorderSide(color: Colors.white54),
                                visualDensity: VisualDensity.compact,
                                onChanged: (_) => toggleRow(idx),
                              ),
                              if (!item.isSub) ...[
                                Icon(item.icon, color: item.color, size: 19),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  item.isSub
                                      ? '${item.label} (${item.count} 首)'
                                      : '${item.label} (${item.count} 首)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: checked
                                        ? const Color(0xFF3BF58A)
                                        : (item.isSub
                                              ? Colors.white70
                                              : Colors.white),
                                    fontSize: item.isSub ? 12.5 : 13.5,
                                    fontWeight: checked
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFF3BF58A),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  applyKeys([item.key]);
                                  Navigator.of(mctx).pop();
                                },
                                child: const Text(
                                  '仅看',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          );
                          return Padding(
                            key: ValueKey(
                              item.isSub
                                  ? 'combine_sub_row_${item.key}'
                                  : 'combine_main_row_${item.key}',
                            ),
                            padding: EdgeInsets.only(
                              left: item.isSub ? 22 : 0,
                              bottom: 2,
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => toggleRow(idx),
                              child: item.isSub
                                  ? DecoratedBox(
                                      decoration: BoxDecoration(
                                        border: Border(
                                          left: BorderSide(
                                            color: item.color.withValues(
                                              alpha: 0.35,
                                            ),
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.only(left: 8),
                                        child: rowBody,
                                      ),
                                    )
                                  : rowBody,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF00C83C),
                        ),
                        onPressed: () => Navigator.of(mctx).pop(),
                        child: Text(
                          '确定（组合共 ${_playlist.length} 首曲目）',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openPlaylistSheet() {
    setState(() => _isModalSheetOpen = true);
    final ScrollController listScrollCtrl = ScrollController();
    const double rowExtent = 64.0;
    bool didAutoCenter = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xF214263D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final sheetHeight = (MediaQuery.sizeOf(ctx).height * 0.74).clamp(
              380.0,
              720.0,
            );
            final current = _currentSong;
            final sourceEntries = _buildVisiblePlaylistSourceEntries();
            final activeKeys = _settings.activeLibraryKeys;
            final multiMode = _settings.playlistMultiCombineMode;
            String? subParentKey;
            if (activeKeys.length == 1) {
              subParentKey = _playlistSubGroupParentKey(activeKeys.first);
            } else if (activeKeys.isNotEmpty) {
              final firstP = _playlistSubGroupParentKey(activeKeys.first);
              if (firstP != null &&
                  firstP != 'custom:all' &&
                  activeKeys.every(
                    (k) => _playlistSubGroupParentKey(k) == firstP,
                  )) {
                subParentKey = firstP;
              }
            }
            final subEntries = subParentKey != null
                ? [
                    for (final se in _buildPlaylistSubGroupEntries(
                      subParentKey,
                    ))
                      if (_isPlaylistLabelVisibleForCombine(se.key)) se,
                  ]
                : const <({String key, String label, int count})>[];
            final int playingIdxInList = current == null
                ? -1
                : _playlist.indexWhere((s) => s.id == current.id);

            return SizedBox(
              height: sheetHeight,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '享乐 · 播放列表 (${_playlist.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFF3BF58A),
                              backgroundColor: const Color(0xFF00C83C)
                                  .withValues(alpha: 0.16),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () =>
                                _openPlaylistMultiCombineDialog(ctx, () {
                                  if (ctx.mounted) setSheetState(() {});
                                }),
                            icon: const Icon(Icons.layers_rounded, size: 15),
                            label: Text(
                              activeKeys.length > 1
                                  ? '多库组合(${activeKeys.length})'
                                  : '组合曲库',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // 「标签」显示/假删除切换入口：紧跟在组合曲库/多库组合按钮右侧
                          GestureDetector(
                            key: const ValueKey(
                              'playlist_label_visibility_btn',
                            ),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _openPlaylistLabelVisibilitySheet(ctx, () {
                                if (ctx.mounted) setSheetState(() {});
                              });
                            },
                            child: Container(
                              height: 28,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0xFF00C83C)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: const Color(0xFF3BF58A)
                                      .withValues(alpha: 0.6),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.tune_rounded,
                                    size: 13,
                                    color: Color(0xFF3BF58A),
                                  ),
                                  SizedBox(width: 3),
                                  Text(
                                    '标签',
                                    style: TextStyle(
                                      color: Color(0xFF3BF58A),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // 标签栏：当前显示的标签（可假删除）+ 最右侧固定的标签显示/假删除切换入口
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 32,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                children: [
                                  // 模式切换胶囊：多选组合 ↔ 单选切换
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        setState(() {
                                          _settings.playlistMultiCombineMode =
                                              !multiMode;
                                        });
                                        setSheetState(() {});
                                        _persistState();
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                        ),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(
                                            alpha: 0.12,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFF3BF58A)
                                                .withValues(alpha: 0.45),
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              multiMode
                                                  ? Icons.checklist_rounded
                                                  : Icons
                                                        .radio_button_checked_rounded,
                                              size: 13,
                                              color: const Color(0xFF3BF58A),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              multiMode ? '多选组合' : '单选切换',
                                              style: const TextStyle(
                                                color: Color(0xFF3BF58A),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  ...sourceEntries.map((entry) {
                                    final isSelected =
                                        activeKeys.contains(entry.key) ||
                                        activeKeys.any(
                                          (k) =>
                                              _playlistSubGroupParentKey(k) ==
                                              entry.key,
                                        );
                                    return Padding(
                                      key: ValueKey(
                                        'playlist_source_chip_${entry.key}',
                                      ),
                                      padding: const EdgeInsets.only(right: 6),
                                      child: GestureDetector(
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          List<String> next;
                                          if (multiMode) {
                                            next = [
                                              for (final k in activeKeys)
                                                if (_isPlaylistLabelVisibleForCombine(
                                                  k,
                                                ))
                                                  k,
                                            ];
                                            if (isSelected) {
                                              next.removeWhere(
                                                (k) =>
                                                    k == entry.key ||
                                                    _playlistSubGroupParentKey(
                                                          k,
                                                        ) ==
                                                        entry.key,
                                              );
                                            } else {
                                              next.removeWhere(
                                                (k) =>
                                                    _playlistSubGroupParentKey(
                                                          k,
                                                        ) ==
                                                        entry.key &&
                                                    k != entry.key,
                                              );
                                              next.add(entry.key);
                                            }
                                          } else {
                                            next = [entry.key];
                                          }
                                          if (next.isEmpty) {
                                            _showStatusToast('至少保留一个选中歌单或收藏夹');
                                            return;
                                          }
                                          _updateActiveLibraryKeys(
                                            next,
                                            showToast: false,
                                          );
                                          setSheetState(() {});
                                        },
                                        onLongPress: () {
                                          HapticFeedback.mediumImpact();
                                          _showPlaylistChipLabelActions(
                                            parentCtx: ctx,
                                            key: entry.key,
                                            label: entry.label,
                                            count: entry.count,
                                            isSubChip: false,
                                            onRefreshSheet: () {
                                              if (ctx.mounted)
                                                setSheetState(() {});
                                            },
                                          );
                                        },
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 160,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: isSelected
                                                ? const Color(0xFF00C83C)
                                                : Colors.white.withValues(
                                                    alpha: 0.08,
                                                  ),
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            border: Border.all(
                                              color: isSelected
                                                  ? const Color(0xFF3BF58A)
                                                  : Colors.white.withValues(
                                                      alpha: 0.16,
                                                    ),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                isSelected
                                                    ? Icons.check_rounded
                                                    : entry.icon,
                                                size: 13,
                                                color: isSelected
                                                    ? Colors.white
                                                    : entry.color,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                '${entry.label} (${entry.count})',
                                                style: TextStyle(
                                                  color: isSelected
                                                      ? Colors.white
                                                      : Colors.white70,
                                                  fontSize: 11.5,
                                                  fontWeight: isSelected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),

                      // 平台分类内的二级歌单筛选行：我喜欢 / 最近播放 / 我的歌单 / 全部歌曲，不再另起一级分类
                      if (subEntries.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 28,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            children: [
                              for (final se in subEntries)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: GestureDetector(
                                    key: ValueKey(
                                      'playlist_sub_filter_${se.key}',
                                    ),
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      _updateActiveLibraryKeys([
                                        se.key,
                                      ], showToast: false);
                                      setSheetState(() {});
                                    },
                                    onLongPress: se.key == subParentKey
                                        ? null
                                        : () {
                                            HapticFeedback.mediumImpact();
                                            _showPlaylistChipLabelActions(
                                              parentCtx: ctx,
                                              key: se.key,
                                              label: se.label,
                                              count: se.count,
                                              isSubChip: true,
                                              onRefreshSheet: () {
                                                if (ctx.mounted)
                                                  setSheetState(() {});
                                              },
                                            );
                                          },
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: activeKeys.contains(se.key)
                                            ? const Color(0xFF3BF58A)
                                                  .withValues(alpha: 0.22)
                                            : Colors.white.withValues(
                                                alpha: 0.05,
                                              ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: activeKeys.contains(se.key)
                                              ? const Color(0xFF3BF58A)
                                              : Colors.white.withValues(
                                                  alpha: 0.14,
                                                ),
                                        ),
                                      ),
                                      child: Text(
                                        '${se.label} (${se.count})',
                                        style: TextStyle(
                                          color: activeKeys.contains(se.key)
                                              ? const Color(0xFF3BF58A)
                                              : Colors.white70,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],

                      if (current != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.dns_outlined,
                                color: Color(0xFF3BF58A),
                                size: 15,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '当前播放来源：${describeSongSource(current, _settings)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (_playlist.isEmpty)
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.queue_music_rounded,
                                  color: Colors.white38,
                                  size: 40,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  activeKeys.isEmpty
                                      ? '暂未勾选任何歌单或曲库'
                                      : '当前所选歌单/曲库为空',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  '可点击上方「收藏夹 / 歌单 / 平台」胶囊勾选组合，或前往设置导入曲库',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF00C83C),
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: () {
                                    Navigator.of(ctx).pop();
                                    _openSettingsSheet();
                                  },
                                  icon: const Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('前往导入曲库'),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, listBox) {
                              if (!didAutoCenter && playingIdxInList >= 0) {
                                didAutoCenter = true;
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (listScrollCtrl.hasClients) {
                                    final double target =
                                        playingIdxInList * rowExtent -
                                        (listBox.maxHeight - rowExtent) * 0.5;
                                    listScrollCtrl.jumpTo(
                                      target.clamp(
                                        0.0,
                                        listScrollCtrl.position.maxScrollExtent,
                                      ),
                                    );
                                  }
                                });
                              }
                              return ListView.builder(
                                controller: listScrollCtrl,
                                itemExtent: rowExtent,
                                physics: const BouncingScrollPhysics(),
                                itemCount: _playlist.length,
                                itemBuilder: (context, i) {
                                  final song = _playlist[i];
                                  final selected = current?.id == song.id;
                                  final isFav = _favoriteSongIds.contains(
                                    song.id,
                                  );
                                  final srcTag = shortSongSourceTag(
                                    song,
                                    _settings,
                                  );
                                  final fmtLabel =
                                      (song.formatCode != null &&
                                          song.formatCode != srcTag)
                                      ? song.formatCode!
                                      : song.quality.badgeLabel;
                                  final showUndownloaded = _settings
                                      .shouldShowLocalUndownloadedFor(song);
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: Icon(
                                      selected
                                          ? Icons.equalizer_rounded
                                          : Icons.music_note_rounded,
                                      color: selected
                                          ? const Color(0xFF00E03C)
                                          : Colors.white54,
                                    ),
                                    title: Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            song.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: selected
                                                  ? const Color(0xFF3BF58A)
                                                  : Colors.white,
                                              fontWeight: selected
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        if (isFav) ...[
                                          const SizedBox(width: 5),
                                          const Icon(
                                            Icons.favorite_rounded,
                                            color: Color(0xFFFF5C8A),
                                            size: 13,
                                          ),
                                        ],
                                        if (showUndownloaded) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF59E0B)
                                                  .withValues(alpha: 0.22),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: const Color(0xFFFBBF24)
                                                    .withValues(alpha: 0.65),
                                              ),
                                            ),
                                            child: const Text(
                                              '未下载到本地',
                                              style: TextStyle(
                                                color: Color(0xFFFCD34D),
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    subtitle: Text(
                                      '${song.artist} · $fmtLabel · $srcTag',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white60,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          MockMusicData.formatTrackDuration(
                                            song,
                                          ),
                                          style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        IconButton(
                                          tooltip: '下载此曲目',
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 34,
                                            minHeight: 34,
                                          ),
                                          onPressed: () async {
                                            await _triggerSongDownload(
                                              song,
                                              dialogContext: ctx,
                                            );
                                            if (ctx.mounted)
                                              setSheetState(() {});
                                          },
                                          icon: const Icon(
                                            Icons.download_rounded,
                                            color: Color(0xFF3BF58A),
                                            size: 19,
                                          ),
                                        ),
                                      ],
                                    ),
                                    onTap: () {
                                      setState(() {
                                        _ephemeralPlayingSong = null;
                                        _songIndex = i;
                                        _currentPosition = Duration.zero;
                                        _currentQuality = song.quality;
                                        _activeLyricIndex = 0;
                                        _isPlaying = true;
                                        if (!_settings.isLibraryKeySelected(
                                          'temp_queue',
                                        )) {
                                          _activePlaybackOrigin =
                                              _ActivePlaybackOrigin.other;
                                          _activeSideModeBadge = null;
                                          _activeDiscoveryPlatform = null;
                                        }
                                        _recordRecentlyPlayed(song);
                                      });
                                      setSheetState(() {});
                                      _scrollLyricsToIndex(0, animated: false);
                                      _persistState();
                                      _refreshMoodAndPaletteForCurrentSong();
                                      unawaited(
                                        _loadAndPlaySong(song, autoPlay: true),
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      listScrollCtrl.dispose();
      if (mounted) setState(() => _isModalSheetOpen = false);
    });
  }

  void _openProfileSheet() {
    setState(() => _isModalSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ProfileSheet(
        settings: _settings,
        playlist: _playlist,
        libraryCatalog: _libraryCatalog,
        favoriteSongsCatalog: _favoriteSongsCatalog,
        recentlyPlayed: _recentlyPlayed,
        favoriteSongIds: _favoriteSongIds,
        initialPlayingSongId: _currentSong?.id,
        onPlaySong: _playSpecificSong,
        onSwitchActiveLibrary: _switchActiveLibrary,
        onUpdateActiveLibraryKeys: _updateActiveLibraryKeys,
        onToggleFavoriteById: (songId) {
          setState(() {
            if (_favoriteSongIds.contains(songId)) {
              _favoriteSongIds.remove(songId);
              _favoriteSongsCatalog.removeWhere((s) => s.id == songId);
            } else {
              _favoriteSongIds.add(songId);
              final found = _collectAllKnownSongs()
                  .where((s) => s.id == songId)
                  .firstOrNull;
              if (found != null) _rememberFavoriteSongObject(found);
            }
            if (_settings.isLibraryKeySelected('fav')) {
              _refreshActivePlaylistInPlace();
            }
          });
          _refreshMoodAndPaletteForCurrentSong();
          final activeSong = _currentSong;
          if (activeSong != null &&
              !LyricsAdaptService.hasRealTimedLyrics(activeSong.lyrics) &&
              _settings.lyrics.autoAdaptEnabled) {
            unawaited(_autoAdaptLyricsFor(activeSong));
          }
          _persistState();
        },
        onClearRecentlyPlayed: () {
          setState(() => _recentlyPlayed.clear());
          _persistState();
        },
        onSettingsChanged: () {
          _syncAudioFxEngine();
          setState(() {
            _refreshActivePlaylistInPlace();
          });
          _refreshMoodAndPaletteForCurrentSong();
          final activeSong = _currentSong;
          if (activeSong != null &&
              !LyricsAdaptService.hasRealTimedLyrics(activeSong.lyrics) &&
              _settings.lyrics.autoAdaptEnabled) {
            unawaited(_autoAdaptLyricsFor(activeSong));
          }
          _persistState();
        },
        onOpenSettings: _openSettingsSheet,
        onDownloadSong: (song, dialogCtx) =>
            _triggerSongDownload(song, dialogContext: dialogCtx),
        onRemovePlatformSongs: (platformId) {
          final key = 'plat:$platformId';
          setState(() {
            _libraryCatalog.remove(key);
            if (_settings.isLibraryKeySelected(key)) {
              final remaining = List<String>.from(_settings.activeLibraryKeys)
                ..remove(key);
              if (remaining.isEmpty) remaining.add('src:src_local_default');
              _settings.activeLibraryKeys
                ..clear()
                ..addAll(remaining);
              _refreshActivePlaylistInPlace();
            }
          });
          _refreshMoodAndPaletteForCurrentSong();
          final activeSong = _currentSong;
          if (activeSong != null &&
              !LyricsAdaptService.hasRealTimedLyrics(activeSong.lyrics) &&
              _settings.lyrics.autoAdaptEnabled) {
            unawaited(_autoAdaptLyricsFor(activeSong));
          }
          _persistState();
        },
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _isModalSheetOpen = false);
    });
  }

  PersistedAppState _captureCurrentAppState() => PersistedAppState(
    settings: _settings,
    playlist: List<SongInfo>.from(_playlist),
    recentlyPlayed: List<SongInfo>.from(_recentlyPlayed),
    favoriteSongIds: Set<String>.from(_favoriteSongIds),
    loopMode: _loopMode,
    songIndex: _songIndex,
    libraryCatalog: {
      for (final e in _libraryCatalog.entries)
        e.key: List<SongInfo>.from(e.value),
    },
    favoriteSongs: List<SongInfo>.from(_favoriteSongsCatalog),
  );

  Future<void> _applyRestoredAppState(PersistedAppState restored) async {
    ++_loadEpoch;
    _hasRealAudioSource = false;
    _loadedSongId = null;
    try {
      await _audioPlayer?.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _settings = restored.settings;
      _ephemeralPlayingSong = null;
      _libraryCatalog
        ..clear()
        ..addAll({
          for (final e in restored.libraryCatalog.entries)
            e.key: List<SongInfo>.from(e.value),
        });
      _favoriteSongsCatalog
        ..clear()
        ..addAll(restored.favoriteSongs);
      _playlist
        ..clear()
        ..addAll(restored.playlist);
      _recentlyPlayed
        ..clear()
        ..addAll(restored.recentlyPlayed);
      _favoriteSongIds
        ..clear()
        ..addAll(restored.favoriteSongIds);
      _loopMode = restored.loopMode;
      _songIndex = _playlist.isEmpty
          ? 0
          : restored.songIndex.clamp(0, _playlist.length - 1);
      _currentQuality = _settings.audio.defaultQuality;
      _isMirrored = _settings.isBottomLayoutMirrored;
      _mirrorController.value = _isMirrored ? 1.0 : 0.0;
      _currentPosition = Duration.zero;
      _activeLyricIndex = 0;
      _isPlaying = false;
    });
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollLyricsToIndex(0, animated: false);
    });
    _showStatusToast(
      '已恢复配置：${_settings.librarySources.length} 个曲库源 · ${_settings.customSources.length} 个音源 · ${_playlist.length} 首曲目',
    );
  }

  /// 播放列表按钮：单击打开播放列表，双击展开跨平台歌曲推荐广场（UI 预览）
  void _handlePlaylistButtonTap() {
    final now = DateTime.now();
    if (_lastPlaylistTapAt != null &&
        now.difference(_lastPlaylistTapAt!).inMilliseconds <= 260) {
      _playlistSingleTapTimer?.cancel();
      _lastPlaylistTapAt = null;
      HapticFeedback.mediumImpact();
      _openRecommendationHubSheet();
      return;
    }
    _lastPlaylistTapAt = now;
    _playlistSingleTapTimer?.cancel();
    _playlistSingleTapTimer = Timer(const Duration(milliseconds: 240), () {
      _lastPlaylistTapAt = null;
      if (mounted && !_isModalSheetOpen) {
        _openPlaylistSheet();
      }
    });
  }

  void _setSleepTimerOption(String option) {
    _sleepTimer?.cancel();
    _stopAfterCurrentTrack = false;
    setState(() => _sleepTimerLabel = option);
    if (option == '关闭') {
      _showStatusToast('已关闭睡眠定时');
      return;
    }
    if (option == '播完当前') {
      _stopAfterCurrentTrack = true;
      _showStatusToast('将在当前曲目播完后自动停播');
      return;
    }
    final mins = int.tryParse(option.replaceAll(RegExp(r'[^0-9]'), '')) ?? 15;
    _showStatusToast('睡眠定时已开启：$mins 分钟后渐弱停播');
    _sleepTimer = Timer(Duration(minutes: mins), () async {
      if (!mounted) return;
      final player = _audioPlayer;
      if (player != null && _isPlaying) {
        final double startVol = player.volume.clamp(0.0, 1.0);
        for (int step = 8; step >= 0; step--) {
          if (!mounted) return;
          try {
            await player.setVolume((startVol * (step / 8.0)).clamp(0.0, 1.0));
          } catch (_) {}
          await Future<void>.delayed(const Duration(milliseconds: 220));
        }
        try {
          await player.pause();
          await player.setVolume(
            AudioFxService.instance.recommendedPlayerVolume(_settings.audio.fx),
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _sleepTimerLabel = '关闭';
      });
      _syncMediaNotification(force: true);
      _showStatusToast('睡眠定时已到，已温柔暂停播放');
    });
  }

  void _openRecommendationHubSheet() {
    _syncDiscoveryPlaybackSnapshot();
    final initialPlatform = _resolveInitialDiscoveryPlatform();
    setState(() => _isModalSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => RecommendationHubSheet(
        palette: _targetPalette,
        settings: _settings,
        initialPlatform: initialPlatform,
        playbackStateListenable: _discoveryPlaybackNotifier,
        recentlyPlayed: _recentlyPlayed,
        favorites: _favoriteSongsCatalog,
        onTogglePlayPause: _togglePlayPause,
        onPlayQueue: (songs, initialIndex, queueTitle, platform) {
          _activeDiscoveryPlatform = platform;
          _playTemporaryQueue(
            songs: songs,
            initialIndex: initialIndex,
            queueTitle: queueTitle,
          );
          _syncDiscoveryPlaybackSnapshot();
        },
        onPlaySong: (song) => _playEphemeralSearchSong(
          song,
          origin: _ActivePlaybackOrigin.discoveryHub,
        ),
        onPlayTrackList: (songs) {
          if (songs.isEmpty) return;
          _playTemporaryQueue(
            songs: songs,
            initialIndex: 0,
            queueTitle: '发现推荐歌单',
          );
          _syncDiscoveryPlaybackSnapshot();
        },
        onToggleFavoriteSong: (song) {
          final msg = _addSearchSongToTarget(song, 'fav');
          _showStatusToast(msg);
        },
        onPreviewNotice: _showStatusToast,
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _isModalSheetOpen = false);
    });
  }

  bool get _isSideDrawerExpandedOrOpening =>
      _sideDrawerController.value > 0.001 || _isSideDrawerAutoOpening;

  bool get _isAudioFxDrawerExpandedOrOpening =>
      _audioFxDrawerController.value > 0.001 || _isAudioFxDrawerAutoOpening;

  void _openSideDrawer() {
    if (_isModalSheetOpen || _isAudioFxDrawerExpandedOrOpening) return;
    // 点胶囊 × 关闭模式触发布局更新时，抽屉外层拖拽手势会被取消/结算，抑制 900ms 内的误重开回调
    final suppressUntil = _drawerReopenSuppressUntil;
    if (suppressUntil != null && DateTime.now().isBefore(suppressUntil)) return;
    HapticFeedback.lightImpact();
    _isSideDrawerAutoClosing = false;
    _isSideDrawerAutoOpening = true;
    setState(() => _activePopover = _ActiveTopPopover.none);
    _sideDrawerController
        .animateTo(
          1.0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isSideDrawerAutoOpening = false;
        });
  }

  void _syncAudioFxEngine({
    bool temporaryBypass = false,
    bool smoothTransition = false,
  }) {
    AudioFxService.instance.applyConfig(
      _settings.audio.fx,
      temporaryBypass: temporaryBypass,
      smoothTransition: smoothTransition,
      player: _audioPlayer,
    );
  }

  void _openAudioFxDrawer() {
    if (_isModalSheetOpen || _isSideDrawerExpandedOrOpening) return;
    HapticFeedback.lightImpact();
    _isAudioFxDrawerAutoClosing = false;
    _isAudioFxDrawerAutoOpening = true;
    setState(() => _activePopover = _ActiveTopPopover.none);
    _audioFxDrawerController
        .animateTo(
          1.0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isAudioFxDrawerAutoOpening = false;
        });
  }

  void _closeAudioFxDrawer() {
    _isAudioFxDrawerAutoOpening = false;
    _isAudioFxDrawerAutoClosing = true;
    _audioFxDrawerCloseDragAccumDx = 0.0;
    _audioFxDrawerController
        .animateTo(
          0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isAudioFxDrawerAutoClosing = false;
        });
  }

  void _closeSideDrawer() {
    _isSideDrawerAutoOpening = false;
    _isSideDrawerAutoClosing = true;
    _sideDrawerCloseDragAccumDx = 0.0;
    _sideDrawerController
        .animateTo(
          0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isSideDrawerAutoClosing = false;
        });
  }

  /// 右下角（或镜像左下角）微笑设置区：单击进入设置，双击弹出自定义音源搜索界面
  void _handleSmileCornerTap() {
    final now = DateTime.now();
    if (_lastSmileTapAt != null &&
        now.difference(_lastSmileTapAt!).inMilliseconds <= 260) {
      _smileSingleTapTimer?.cancel();
      _lastSmileTapAt = null;
      HapticFeedback.mediumImpact();
      _openSettingsSheet();
      return;
    }
    _lastSmileTapAt = now;
    _smileSingleTapTimer?.cancel();
    _smileSingleTapTimer = Timer(const Duration(milliseconds: 240), () {
      _lastSmileTapAt = null;
      if (mounted && !_isModalSheetOpen) {
        _openCustomSourceSearchSheet();
      }
    });
  }

  void _openCustomSourceSearchSheet() {
    setState(() => _isModalSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => CustomSourceSearchSheet(
        settings: _settings,
        libraryCatalog: _libraryCatalog,
        favoriteSongIds: _favoriteSongIds,
        initialPlayingSongId: _currentSong?.id,
        onPlayEphemeralSong: _playEphemeralSearchSong,
        onAddSongToTarget: _addSearchSongToTarget,
        onDownloadSong: (song, dialogCtx) =>
            _triggerSongDownload(song, dialogContext: dialogCtx),
        onOpenSettings: _openSettingsSheet,
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _isModalSheetOpen = false);
    });
  }

  void _openSettingsSheet({
    int initialTab = 0,
    int initialSourceSubTab = 0,
    int initialAudioLyricsSubTab = 0,
  }) {
    setState(() => _isModalSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SettingsSheet(
        settings: _settings,
        currentSong: _currentSong,
        initialTab: initialTab,
        initialSourceSubTab: initialSourceSubTab,
        initialAudioLyricsSubTab: initialAudioLyricsSubTab,
        onOpenFullScreenLyrics: _openFullScreenLyricsPage,
        favoriteSongIds: _favoriteSongIds,
        getPlatformSongs: (pid) => List<SongInfo>.unmodifiable(
          _libraryCatalog['plat:$pid'] ?? const <SongInfo>[],
        ),
        onSwitchActiveLibrary: _switchActiveLibrary,
        onToggleFavoriteById: (songId) {
          setState(() {
            if (_favoriteSongIds.contains(songId)) {
              _favoriteSongIds.remove(songId);
              _favoriteSongsCatalog.removeWhere((s) => s.id == songId);
            } else {
              _favoriteSongIds.add(songId);
              for (final list in _libraryCatalog.values) {
                final hit = list.where((s) => s.id == songId).firstOrNull;
                if (hit != null) {
                  _rememberFavoriteSongObject(hit);
                  break;
                }
              }
            }
          });
          _refreshMoodAndPaletteForCurrentSong();
          final activeSong = _currentSong;
          if (activeSong != null &&
              !LyricsAdaptService.hasRealTimedLyrics(activeSong.lyrics) &&
              _settings.lyrics.autoAdaptEnabled) {
            unawaited(_autoAdaptLyricsFor(activeSong));
          }
          _persistState();
        },
        onDownloadSong: (song, dialogCtx) =>
            _triggerSongDownload(song, dialogContext: dialogCtx),
        onAudioFxDiscreteChanged: () {
          _syncAudioFxEngine(smoothTransition: true);
          _persistState();
        },
        onAudioFxBypassChanged: (bypass) {
          _syncAudioFxEngine(temporaryBypass: bypass, smoothTransition: true);
        },
        onSettingsChanged: () {
          _syncAudioFxEngine();
          setState(() {
            _currentQuality = _settings.audio.defaultQuality;
            _activeLyricIndex = _findLyricIndexFor(_currentPosition);
            _syncLyricsOverlayAndBluetooth(force: true);
            if (_isMirrored != _settings.isBottomLayoutMirrored) {
              _isMirrored = _settings.isBottomLayoutMirrored;
              _mirrorController.animateTo(
                _isMirrored ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeInOutCubic,
              );
            }
          });
          _refreshMoodAndPaletteForCurrentSong();
          final activeSong = _currentSong;
          if (activeSong != null &&
              !LyricsAdaptService.hasRealTimedLyrics(activeSong.lyrics) &&
              _settings.lyrics.autoAdaptEnabled) {
            unawaited(_autoAdaptLyricsFor(activeSong));
          }
          _persistState();
        },
        onSourceSongsScanned: (source, songs, message) {
          final key = 'src:${source.id}';
          final prevOnline = (_libraryCatalog[key] ?? const <SongInfo>[])
              .where((s) => s.isSwitchableOnlineTrack)
              .toList();
          final ids = <String>{for (final s in songs) s.id};
          final merged = <SongInfo>[
            ...songs,
            ...prevOnline.where((s) => ids.add(s.id)),
          ];
          setState(() {
            for (final s in _settings.librarySources) {
              s.enabled = s.id == source.id;
            }
            source.trackCount = merged.length;
            _libraryCatalog[key] = merged;
            _settings.activeLibraryKey = key;
            _ephemeralPlayingSong = null;
            // 切换为该曲库源：只清空当前播放列表中的旧曲库歌曲，不删除任何本地或远程文件与其他曲库记录
            _playlist
              ..clear()
              ..addAll(merged);
            _songIndex = 0;
            _currentPosition = Duration.zero;
            _activeLyricIndex = 0;
          });
          _persistState();
          _refreshMoodAndPaletteForCurrentSong();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollLyricsToIndex(0, animated: false);
          });
          _showStatusToast(message);
        },
        onPlatformSongsImported: (songs, platform) {
          final key = 'plat:${platform.id}';
          final prevList = _libraryCatalog[key] ?? const <SongInfo>[];
          final existing = <String>{for (final s in prevList) s.id};
          final fresh = songs
              .where((s) => existing.add(s.id))
              .toList(growable: false);
          final merged = <SongInfo>[...prevList, ...fresh];
          setState(() {
            _libraryCatalog[key] = merged;
            // 导入第三方平台歌单后自动将「我的 → 当前正在使用的曲库」切换为该第三方平台曲库，并清空播放列表中的旧曲库列表加载该平台曲目
            _settings.activeLibraryKey = key;
            _ephemeralPlayingSong = null;
            _playlist
              ..clear()
              ..addAll(merged);
            _songIndex = 0;
            _currentPosition = Duration.zero;
            _activeLyricIndex = 0;
          });
          _persistState();
          _refreshMoodAndPaletteForCurrentSong();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollLyricsToIndex(0, animated: false);
          });
          final platformTotal = merged.length;
          final diffDetail = PlatformPlaylistImporter.lastImportSummary;
          final detailSuffix = (diffDetail != null && diffDetail.isNotEmpty)
              ? '（$diffDetail）'
              : '';
          _showStatusToast(
            '已切换至${platform.name}曲库：导入 ${songs.length} 首（新增 ${fresh.length} 首，共 $platformTotal 首）$detailSuffix',
          );
          return platformTotal;
        },
        onAccountBatchImported: (platform, result, selection) {
          final allImported = result.allUniqueSongs;
          final key = 'plat:${platform.id}';
          final prevList = _libraryCatalog[key] ?? const <SongInfo>[];
          final existing = <String>{for (final s in prevList) s.id};
          final fresh = allImported
              .where((s) => existing.add(s.id))
              .toList(growable: false);
          final merged = <SongInfo>[...prevList, ...fresh];

          void upsertCustomPlaylist(
            String name,
            String desc,
            List<SongInfo> tracks,
          ) {
            if (tracks.isEmpty) return;
            CustomPlaylist? target;
            for (final pl in _settings.customPlaylists) {
              if (pl.name == name) {
                target = pl;
                break;
              }
            }
            if (target == null) {
              _settings.customPlaylists.add(
                CustomPlaylist(
                  id: 'pl_${platform.id}_${DateTime.now().millisecondsSinceEpoch}_${_settings.customPlaylists.length}',
                  name: name,
                  description: desc,
                  tracks: List<SongInfo>.from(tracks),
                ),
              );
            } else {
              final seen = <String>{for (final s in target.tracks) s.id};
              for (final s in tracks) {
                if (seen.add(s.id)) target.tracks.add(s);
              }
            }
          }

          void mergeIntoPlatformSubGroup(
            String subLabel,
            List<SongInfo> songs,
          ) {
            if (songs.isEmpty) return;
            final cleanLabel = subLabel.trim().isEmpty
                ? '未命名歌单'
                : subLabel.trim();
            final k = _psubKeyFor(platform.id, cleanLabel);
            final prev = _libraryCatalog[k] ?? const <SongInfo>[];
            final seen = <String>{for (final s in prev) s.id};
            final out = <SongInfo>[...prev];
            for (final s in songs) {
              if (seen.add(s.id)) out.add(s);
            }
            _libraryCatalog[k] = out;
          }

          void appendToExistingCustomPlaylist(
            String? targetId,
            List<SongInfo> tracks,
          ) {
            if (targetId == null || targetId.isEmpty || tracks.isEmpty) return;
            for (final pl in _settings.customPlaylists) {
              if (pl.id == targetId) {
                final seen = <String>{for (final s in pl.tracks) s.id};
                for (final s in tracks) {
                  if (seen.add(s.id)) pl.tracks.add(s);
                }
                break;
              }
            }
          }

          setState(() {
            // 1. 「我喜欢」：并入收藏夹 / 另建独立歌单 / 加入已有歌单（多选兼容），同时归入平台分类子歌单
            if (selection.importLiked && result.likedSongs.isNotEmpty) {
              if (selection.likedToFavorites) {
                for (final s in result.likedSongs) {
                  _favoriteSongIds.add(s.id);
                  _rememberFavoriteSongObject(s);
                }
              }
              if (selection.likedAsPlaylist) {
                upsertCustomPlaylist(
                  '${platform.name} · 我喜欢',
                  '从 ${platform.name} 账号同步的我喜欢歌单',
                  result.likedSongs,
                );
              }
              appendToExistingCustomPlaylist(
                selection.likedTargetPlaylistId,
                result.likedSongs,
              );
              mergeIntoPlatformSubGroup('我喜欢的音乐', result.likedSongs);
            }

            // 2. 「最近播放」：并入历史 / 另建独立歌单 / 加入已有歌单，同时归入平台分类子歌单
            if (selection.importRecent && result.recentSongs.isNotEmpty) {
              if (selection.recentToHistory) {
                final existingRecent = <String>{
                  for (final s in _recentlyPlayed) s.id,
                };
                final toAdd = result.recentSongs
                    .where((s) => existingRecent.add(s.id))
                    .toList();
                _recentlyPlayed.insertAll(0, toAdd);
                if (_recentlyPlayed.length > 300) {
                  _recentlyPlayed.removeRange(300, _recentlyPlayed.length);
                }
              }
              if (selection.recentAsPlaylist) {
                upsertCustomPlaylist(
                  '${platform.name} · 最近播放',
                  '从 ${platform.name} 账号同步的最近播放记录',
                  result.recentSongs,
                );
              }
              appendToExistingCustomPlaylist(
                selection.recentTargetPlaylistId,
                result.recentSongs,
              );
              mergeIntoPlatformSubGroup('最近播放', result.recentSongs);
            }

            // 3. 「我的歌单」：默认归入平台分类子歌单（不占一级胶囊）；按用户选择另建独立歌单或加入指定已有歌单
            result.playlistSongsMap.forEach((plName, tracks) {
              final cleanName = plName.trim().isEmpty ? '未命名歌单' : plName.trim();
              mergeIntoPlatformSubGroup(cleanName, tracks);
              if (selection.playlistsImportMode == 'separate') {
                upsertCustomPlaylist(
                  cleanName,
                  '从 ${platform.name} 账号同步',
                  tracks,
                );
              } else if (selection.playlistsImportMode == 'existing') {
                appendToExistingCustomPlaylist(
                  selection.myPlaylistsTargetPlaylistId,
                  tracks,
                );
              }
            });

            // 4. 同步写入该平台曲库目录并切换为当前曲库
            if (merged.isNotEmpty) {
              _libraryCatalog[key] = merged;
              platform.isConnected = true;
              platform.importedCount = merged.length;
              platform.lastSyncLabel = '账号同步';
              if (platform.authNickname.isNotEmpty) {
                platform.accountHint = platform.authNickname;
              }
              _settings.activeLibraryKey = key;
              _ephemeralPlayingSong = null;
              _playlist
                ..clear()
                ..addAll(merged);
              _songIndex = 0;
              _currentPosition = Duration.zero;
              _activeLyricIndex = 0;
            }
          });
          _persistState();
          _refreshMoodAndPaletteForCurrentSong();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollLyricsToIndex(0, animated: false);
          });
          _showStatusToast('${platform.name}${result.message}');
        },
        onPlayOnlineSong: (song) {
          // 在设置页点击播放/试听歌曲后一直停留在当前列表页面，绝不跳回播放主界面
          _playSpecificSong(song);
        },
        onCaptureAppState: _captureCurrentAppState,
        onRestoreAppState: (restored) async {
          await _applyRestoredAppState(restored);
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _isModalSheetOpen = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 拦截根页面系统边缘侧滑返回 / 返回键：
      // 1) 若当前展开了侧滑调音台、沉浸侧滑抽屉或顶部浮窗，优先优雅收起浮层；
      // 2) 否则仅将应用任务平滑退回桌面后台继续播放音乐（绝不 finish/dispose 导致音乐暂停断音）。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_audioFxDrawerController.value > 0.001 &&
            !_isAudioFxDrawerAutoClosing) {
          _closeAudioFxDrawer();
          return;
        }
        if (_sideDrawerController.value > 0.001 && !_isSideDrawerAutoClosing) {
          _closeSideDrawer();
          return;
        }
        if (_activePopover != _ActiveTopPopover.none) {
          setState(() => _activePopover = _ActiveTopPopover.none);
          return;
        }
        unawaited(VisualCustomizationService.moveAppTaskToBack());
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          // 禁止软键盘弹出时挤压重排 5 层主界面画布，彻底消除调起输入法掉帧卡顿
          resizeToAvoidBottomInset: false,
          backgroundColor: const Color(0xFFEAF2F8),
          body: LayoutBuilder(
            builder: (context, constraints) {
              // 全尺寸自适应铺满整个可用窗口
              return _buildPlayerStack(
                Size(constraints.maxWidth, constraints.maxHeight),
              );
            },
          ),
        ),
      ),
    );
  }

  bool _isPointOnControlButton(Offset pos, IslandLayoutMetrics m) {
    final ringR = 222.0 * m.scale;
    if ((pos - m.mainPlayCenter).distance <= ringR * 1.04) return true;
    if ((pos - m.prevTrackCenter).distance <= m.prevButtonR * 1.18) return true;
    if ((pos - m.nextTrackCenter).distance <= m.nextButtonR * 1.18) return true;
    if ((pos - m.qualityCenter).distance <= m.qualityButtonR * 1.22)
      return true;
    if ((pos - m.loopModeCenter).distance <= m.loopButtonR * 1.22) return true;
    if ((pos - m.playlistCenter).distance <= m.playlistButtonR * 1.22)
      return true;
    if ((pos - m.profileCenter).distance <= m.profileButtonR * 1.18)
      return true;
    if ((pos - m.favoriteCenter).distance <= m.favoriteButtonR * 1.22)
      return true;
    if ((pos - m.smileArcCenter).distance <= m.mapLength(108.0)) return true;
    if (m.buildSmileCornerPath().contains(pos)) return true;
    return false;
  }

  /// 仅底部三块异型岛屿（角色区 / 白色操控岛 / 功能区）的非按钮区域可双击切换布局
  bool _isPointOnBottomNonButtonIsland(Offset pos, IslandLayoutMetrics m) {
    if (_isPointOnControlButton(pos, m)) return false;
    return m.buildCharacterArcPath().contains(pos) ||
        m.buildWhiteIslandPath().contains(pos) ||
        m.buildGreenZonePath().contains(pos);
  }

  void _handleStackPointerDown(
    PointerDownEvent e,
    IslandLayoutMetrics currentMetrics,
  ) {
    if (_isModalSheetOpen ||
        _activePopover != _ActiveTopPopover.none ||
        _sideDrawerController.value > 0.001 ||
        _audioFxDrawerController.value > 0.001) {
      _pointerDownPos = null;
      _lastNonButtonTapAt = null;
      return;
    }
    if (!_isPointOnBottomNonButtonIsland(e.localPosition, currentMetrics)) {
      _pointerDownPos = null;
      _lastNonButtonTapAt = null;
      return;
    }
    _pointerDownPos = e.localPosition;
    _pointerDownAt = DateTime.now();
  }

  void _handleStackPointerUp(
    PointerUpEvent e,
    IslandLayoutMetrics currentMetrics,
  ) {
    final downPos = _pointerDownPos;
    final downAt = _pointerDownAt;
    _pointerDownPos = null;
    _pointerDownAt = null;
    if (downPos == null || downAt == null) return;
    if (_isModalSheetOpen ||
        _activePopover != _ActiveTopPopover.none ||
        _isDraggingLyrics ||
        _sideDrawerController.value > 0.001 ||
        _audioFxDrawerController.value > 0.001) {
      return;
    }

    final now = DateTime.now();
    // 排除滑动/长按，仅识别干脆的点击
    if (now.difference(downAt).inMilliseconds > 260) return;
    if ((e.localPosition - downPos).distance > 18.0) return;
    if (!_isPointOnBottomNonButtonIsland(e.localPosition, currentMetrics)) {
      _lastNonButtonTapAt = null;
      return;
    }

    final prevAt = _lastNonButtonTapAt;
    final prevPos = _lastNonButtonTapPos;
    if (prevAt != null &&
        prevPos != null &&
        now.difference(prevAt).inMilliseconds >= 40 &&
        now.difference(prevAt).inMilliseconds <= 340 &&
        (e.localPosition - prevPos).distance <= 46.0) {
      _lastNonButtonTapAt = null;
      _lastNonButtonTapPos = null;
      _toggleBottomMirrorLayout();
    } else {
      _lastNonButtonTapAt = now;
      _lastNonButtonTapPos = e.localPosition;
    }
  }

  /// 二次贝塞尔弧线轨迹插值：让每个控件沿柔和叙事圆弧划过屏幕
  Offset _arcLerp(Offset a, Offset b, double t, double arcLiftY) {
    final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5 + arcLiftY);
    final inv = 1.0 - t;
    return Offset(
      inv * inv * a.dx + 2 * inv * t * mid.dx + t * t * b.dx,
      inv * inv * a.dy + 2 * inv * t * mid.dy + t * t * b.dy,
    );
  }

  double _stagedCurve(double rawT, double begin, double end) {
    if (rawT <= begin) return 0.0;
    if (rawT >= end) return 1.0;
    final norm = (rawT - begin) / (end - begin);
    return Curves.easeInOutCubic.transform(norm);
  }

  Widget _buildPlayerStack(Size viewportSize) {
    final leftMetrics = IslandLayoutMetrics(viewportSize, isMirrored: false);
    final rightMetrics = IslandLayoutMetrics(viewportSize, isMirrored: true);

    // 弹窗或输入法激活时暂停底层 60fps 粒子动画，把全部 GPU/CPU 预算留给流畅输入
    return TickerMode(
      enabled: !_isModalSheetOpen,
      child: TweenAnimationBuilder<MoodPalette>(
        tween: MoodPaletteTween(begin: _targetPalette, end: _targetPalette),
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeOutCubic,
        builder: (context, palette, _) {
          return AnimatedBuilder(
            animation: _mirrorController,
            builder: (context, _) {
              final mirrorT = _mirrorController.value;
              final activeMetrics = mirrorT < 0.5 ? leftMetrics : rightMetrics;
              final isSwapping = mirrorT > 0.001 && mirrorT < 0.999;

              return Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (e) => _handleStackPointerDown(e, activeMetrics),
                onPointerUp: (e) => _handleStackPointerUp(e, activeMetrics),
                child: Stack(
                  key: _playerStackKey,
                  fit: StackFit.expand,
                  children: [
                    // 1. BackgroundLayer：自定义背景壁纸 / 封面背景 / 6 套内置情绪插画背景 + 底部情绪柔雾渐变
                    RepaintBoundary(
                      child: MoodSceneBackground(
                        metrics: activeMetrics,
                        palette: palette,
                        useCoverAsBackground: _settings.useCoverAsBackground,
                        coverUri: _currentSong?.coverUri,
                        customBackgroundPath: _settings.customPlayerBgImagePath,
                        customBackgroundBlur: _settings.customPlayerBgBlur,
                        customBackgroundDim: _settings.customPlayerBgDim,
                      ),
                    ),

                    // 2. LyricsAndHeaderLayer：极简顶栏 + 居中歌曲信息 + 滚动歌词
                    _buildLyricsAndHeaderLayer(activeMetrics, palette),

                    // 3. CharacterZoneLayer：IP 角色弧形容器 + 情绪动态表情与动作（带叙事跨屏互换动效）
                    _buildCharacterZoneLayer(
                      leftMetrics: leftMetrics,
                      rightMetrics: rightMetrics,
                      mirrorT: mirrorT,
                      palette: palette,
                    ),

                    // 4. BubblePathLayer：双通道路径约束气泡粒子动效（镜像态自动跟随镜像通道，可在主题外观中开关）
                    if (_settings.enableBubbleAnimation)
                      Positioned.fill(
                        child: Opacity(
                          opacity: isSwapping
                              ? (1.0 - math.sin(mirrorT * math.pi) * 0.72)
                                    .clamp(0.25, 1.0)
                              : 1.0,
                          child: BubblePathAnimator(
                            metrics: activeMetrics,
                            isPlaying: _isPlaying,
                            bubbleTint: palette.bubbleTint,
                            fixedThemeMode: _settings.globalFixedThemeEnabled,
                            paletteColors: [
                              palette.bubbleTint,
                              palette.accentLightColor,
                              palette.characterDecorPrimary,
                              palette.characterDecorSecondary,
                              palette.accentColor,
                            ],
                          ),
                        ),
                      ),

                    // 5. ControlIslandsLayer：白色/柔色异型流体岛 + 环形进度条 + 全部矢量按钮（带交错星轨互换动画）
                    _buildControlIslandsLayer(
                      leftMetrics: leftMetrics,
                      rightMetrics: rightMetrics,
                      mirrorT: mirrorT,
                      palette: palette,
                    ),

                    // 6. 互换瞬间星轨流光拖尾层（静止时完全零开销）
                    if (isSwapping)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _ChoreographyTrailPainter(
                              leftMetrics: leftMetrics,
                              rightMetrics: rightMetrics,
                              mirrorT: mirrorT,
                              palette: palette,
                            ),
                          ),
                        ),
                      ),

                    // 7. 音质切换 / 循环模式按钮顶部小弹窗浮层
                    if (_activePopover != _ActiveTopPopover.none)
                      _buildTopPopoverOverlay(activeMetrics, palette),

                    // 8. 图三红框位置悬浮状态提示横条（不再遮挡底部操控区）
                    _buildFloatingStatusToast(activeMetrics, palette),

                    // 8.5 顶部模式胶囊原位悬浮层（位于侧滑抽屉图层之下）：位置固定在播放界面原锚点槽位不变；
                    // 展开侧滑抽屉时由更高图层的抽屉 UI 自然遮住底层胶囊，收起抽屉后原位重新露出
                    if (_activeSideModeBadge != null)
                      _buildTopmostModeCapsuleOverlay(activeMetrics, palette),

                    // 9. 按住 IP 角色头部向屏幕中间滑动展开侧滑抽屉（在图层上位于模式胶囊之上，展开时遮住胶囊）
                    _buildSideDrawerOverlay(
                      viewportSize,
                      activeMetrics,
                      palette,
                    ),

                    // 10. 从音质按钮向屏幕中间滑动展开专业音效与均衡器侧滑抽屉
                    _buildAudioFxDrawerOverlay(
                      viewportSize,
                      activeMetrics,
                      palette,
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// 计算左右两侧对称的侧滑热区（顶边对齐可视歌词区顶部，底边对齐左侧 IP 角色头部下沿，宽度覆盖角色与音质区）
  Rect _computeEdgeDrawerDragRect({
    required Size viewportSize,
    required IslandLayoutMetrics activeMetrics,
    required bool isRightEdge,
  }) {
    final double s = activeMetrics.scale;
    final double h = viewportSize.height;
    final double w = viewportSize.width;
    final double lyricsBottomY = activeMetrics
        .mapSvgPoint(0, -72.0)
        .dy
        .clamp(h * 0.40, h * 0.74);
    final double estViewportH = (164.0 * s).clamp(44.0, 68.0) * 5.0;
    final double fallbackTopY = (lyricsBottomY - estViewportH).clamp(
      h * 0.28,
      math.max(h * 0.28, lyricsBottomY - 120.0),
    );
    final Rect charSlot = activeMetrics.characterSlotRect;
    final double bottomY = (charSlot.top + charSlot.height * 0.58).clamp(
      fallbackTopY + 80.0,
      h,
    );
    final double topY = (_measuredLyricsTopY ?? fallbackTopY).clamp(
      0.0,
      bottomY - 60.0,
    );
    final bool isCharacterSide = isRightEdge == _isMirrored;
    final double zoneW = isCharacterSide
        ? math.min(w * 0.255, math.max(76.0, activeMetrics.mapLength(316.0)))
        : math.min(w * 0.225, math.max(72.0, activeMetrics.mapLength(276.0)));
    final double leftX = isRightEdge ? (w - zoneW) : 0.0;
    return Rect.fromLTWH(leftX, topY, zoneW, math.max(60.0, bottomY - topY));
  }

  void _syncMeasuredLyricsTopY() {
    final stackCtx = _playerStackKey.currentContext;
    final lyricCtx = _lyricsViewportKey.currentContext;
    if (stackCtx == null || lyricCtx == null) return;
    final stackBox = stackCtx.findRenderObject() as RenderBox?;
    final lyricBox = lyricCtx.findRenderObject() as RenderBox?;
    if (stackBox == null ||
        lyricBox == null ||
        !stackBox.attached ||
        !lyricBox.attached) {
      return;
    }
    final Offset topLeft = lyricBox.localToGlobal(
      Offset.zero,
      ancestor: stackBox,
    );
    final double nextTop = topLeft.dy;
    if (nextTop > 40.0 &&
        (_measuredLyricsTopY == null ||
            (nextTop - _measuredLyricsTopY!).abs() > 1.5)) {
      if (mounted) {
        setState(() => _measuredLyricsTopY = nextTop);
      }
    }
  }

  Widget _buildSideDrawerOverlay(
    Size viewportSize,
    IslandLayoutMetrics activeMetrics,
    MoodPalette palette,
  ) {
    final bool isFromRight = _isMirrored;
    final double drawerWidth = viewportSize.width < 400
        ? viewportSize.width * 0.90
        : math.min(viewportSize.width * 0.86, 412.0);
    // 按图一左侧红框扩展侧滑热区：从顶部歌词顶部一直覆盖到 IP 角色头部下沿
    final Rect headRect = _computeEdgeDrawerDragRect(
      viewportSize: viewportSize,
      activeMetrics: activeMetrics,
      isRightEdge: isFromRight,
    );

    return AnimatedBuilder(
      animation: Listenable.merge([
        _sideDrawerController,
        _audioFxDrawerController,
      ]),
      builder: (context, _) {
        final double t = Curves.easeOutCubic.transform(
          _sideDrawerController.value,
        );
        final bool drawerMounted = _sideDrawerController.value > 0.001;

        return Stack(
          fit: StackFit.expand,
          children: [
            // IP 角色头部向中轻滑热区：始终挂载在 Stack 底层，绝不在手势中途卸载；
            // 轻轻向屏幕中间滑 14dp 即刻一气呵成 100% 展开侧滑，绝不卡在半路
            Positioned.fromRect(
              rect: headRect,
              child: IgnorePointer(
                ignoring:
                    (drawerMounted && !_isDraggingIpHead) ||
                    _isAudioFxDrawerExpandedOrOpening,
                child: GestureDetector(
                  key: const ValueKey('ip_character_head_drag_zone'),
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) {
                    _isDraggingIpHead = true;
                    _ipHeadDragAccumDx = 0.0;
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isSideDrawerAutoOpening ||
                        _isAudioFxDrawerExpandedOrOpening) {
                      return;
                    }
                    final double dx = details.delta.dx;
                    final double signed = isFromRight ? -dx : dx;
                    if (signed > 0) {
                      _ipHeadDragAccumDx += signed;
                      if (_ipHeadDragAccumDx >= 14.0) {
                        _ipHeadDragAccumDx = 0.0;
                        _openSideDrawer();
                      }
                    }
                  },
                  onHorizontalDragEnd: (details) {
                    final double vx = details.primaryVelocity ?? 0.0;
                    final double signedVx = isFromRight ? -vx : vx;
                    final bool shouldOpen =
                        _isSideDrawerAutoOpening ||
                        _ipHeadDragAccumDx >= 8.0 ||
                        signedVx > 60.0;
                    _isDraggingIpHead = false;
                    _ipHeadDragAccumDx = 0.0;
                    if (shouldOpen) {
                      if (!_isSideDrawerAutoOpening &&
                          _sideDrawerController.value < 0.999) {
                        _openSideDrawer();
                      }
                    } else if (_sideDrawerController.value > 0.001) {
                      _closeSideDrawer();
                    }
                  },
                  onHorizontalDragCancel: () {
                    final bool shouldOpen =
                        _isSideDrawerAutoOpening || _ipHeadDragAccumDx >= 8.0;
                    _isDraggingIpHead = false;
                    _ipHeadDragAccumDx = 0.0;
                    if (shouldOpen) {
                      if (!_isSideDrawerAutoOpening &&
                          _sideDrawerController.value < 0.999) {
                        _openSideDrawer();
                      }
                    } else if (_sideDrawerController.value > 0.001) {
                      _closeSideDrawer();
                    }
                  },
                  child: const SizedBox.expand(),
                ),
              ),
            ),

            // 展开态半透明遮罩（点击或反向轻滑立即收起，与滑出灵敏度一致）
            if (drawerMounted)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeSideDrawer,
                  onHorizontalDragStart: (_) {
                    _sideDrawerCloseDragAccumDx = 0.0;
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isSideDrawerAutoOpening || _isSideDrawerAutoClosing)
                      return;
                    final double dx = details.delta.dx;
                    final double signed = isFromRight ? -dx : dx;
                    if (signed < 0) {
                      _sideDrawerCloseDragAccumDx += -signed;
                      if (_sideDrawerCloseDragAccumDx >= 14.0) {
                        _closeSideDrawer();
                        return;
                      }
                    }
                    _sideDrawerController.value =
                        (_sideDrawerController.value + signed / drawerWidth)
                            .clamp(0.0, 1.0);
                  },
                  onHorizontalDragEnd: (details) {
                    if (_isSideDrawerAutoOpening || _isSideDrawerAutoClosing)
                      return;
                    final double vx = details.primaryVelocity ?? 0.0;
                    final double signedVx = isFromRight ? -vx : vx;
                    final bool shouldClose =
                        _sideDrawerCloseDragAccumDx >= 8.0 ||
                        signedVx < -60.0 ||
                        _sideDrawerController.value < 0.92;
                    _sideDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeSideDrawer();
                    } else {
                      _openSideDrawer();
                    }
                  },
                  onHorizontalDragCancel: () {
                    if (_isSideDrawerAutoOpening || _isSideDrawerAutoClosing)
                      return;
                    final bool shouldClose =
                        _sideDrawerCloseDragAccumDx >= 8.0 ||
                        _sideDrawerController.value < 0.92;
                    _sideDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeSideDrawer();
                    } else {
                      _openSideDrawer();
                    }
                  },
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.48 * t),
                  ),
                ),
              ),

            // 侧滑抽屉本体（反向轻滑 14dp 即刻丝滑收起，与滑出灵敏度完全一致）
            if (drawerMounted)
              Positioned(
                top: 0,
                bottom: 0,
                left: isFromRight ? null : -drawerWidth * (1.0 - t),
                right: isFromRight ? -drawerWidth * (1.0 - t) : null,
                width: drawerWidth,
                child: GestureDetector(
                  onHorizontalDragStart: (_) {
                    _sideDrawerCloseDragAccumDx = 0.0;
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isSideDrawerAutoOpening || _isSideDrawerAutoClosing)
                      return;
                    final double dx = details.delta.dx;
                    final double signed = isFromRight ? -dx : dx;
                    if (signed < 0) {
                      _sideDrawerCloseDragAccumDx += -signed;
                      if (_sideDrawerCloseDragAccumDx >= 14.0) {
                        _closeSideDrawer();
                        return;
                      }
                    }
                    if (signed < 0 || _sideDrawerController.value < 1.0) {
                      _sideDrawerController.value =
                          (_sideDrawerController.value + signed / drawerWidth)
                              .clamp(0.0, 1.0);
                    }
                  },
                  onHorizontalDragEnd: (details) {
                    if (_isSideDrawerAutoOpening || _isSideDrawerAutoClosing)
                      return;
                    final double vx = details.primaryVelocity ?? 0.0;
                    final double signedVx = isFromRight ? -vx : vx;
                    final bool shouldClose =
                        _sideDrawerCloseDragAccumDx >= 8.0 ||
                        signedVx < -60.0 ||
                        _sideDrawerController.value < 0.92;
                    _sideDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeSideDrawer();
                    } else {
                      _openSideDrawer();
                    }
                  },
                  onHorizontalDragCancel: () {
                    if (_isSideDrawerAutoOpening || _isSideDrawerAutoClosing)
                      return;
                    final bool shouldClose =
                        _sideDrawerCloseDragAccumDx >= 8.0 ||
                        _sideDrawerController.value < 0.92;
                    _sideDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeSideDrawer();
                    } else {
                      _openSideDrawer();
                    }
                  },
                  child: ImmersionSideDrawer(
                    isFromRight: isFromRight,
                    palette: palette,
                    settings: _settings,
                    isPlayingFromSideDrawer: _isSideDrawerQueueActive,
                    hasExternalActivePlayback:
                        !_isSideDrawerQueueActive &&
                        (_playlist.isNotEmpty || _ephemeralPlayingSong != null),
                    initialMode: _activeSideVibeMode,
                    initialTracks: _activeSideVibeTracks,
                    onVibeFeedChanged: (mode, tracks) {
                      _activeSideVibeMode = mode;
                      _activeSideVibeTracks = tracks;
                    },
                    onResumeCurrentSong: () {
                      if (!_isPlaying && _currentSong != null) {
                        _togglePlayPause();
                      }
                    },
                    recentlyPlayed: _recentlyPlayed,
                    favorites: _favoriteSongsCatalog,
                    currentSong: _currentSong,
                    isPlaying: _isPlaying,
                    currentPosition: _currentPosition,
                    totalDuration: _currentSong?.duration ?? Duration.zero,
                    activeSleepTimerLabel: _sleepTimerLabel,
                    onClose: _closeSideDrawer,
                    onTogglePlayPause: _togglePlayPause,
                    onSeekFraction: (fraction) {
                      final song = _currentSong;
                      if (song == null || song.duration <= Duration.zero)
                        return;
                      final target = Duration(
                        milliseconds:
                            (song.duration.inMilliseconds *
                                    fraction.clamp(0.0, 1.0))
                                .round(),
                      );
                      _updatePosition(target, animateLyrics: true);
                      if (_hasRealAudioSource) {
                        unawaited(_performAudioSeek(target));
                      }
                    },
                    onPlayQueue:
                        (songs, initialIndex, queueTitle, modeBadgeLabel) {
                          _playTemporaryQueue(
                            songs: songs,
                            initialIndex: initialIndex,
                            queueTitle: queueTitle,
                            modeBadgeLabel: modeBadgeLabel,
                          );
                        },
                    onAppendQueueSongs: _appendSongsToCurrentQueue,
                    onPlaySong: (song) => _playEphemeralSearchSong(
                      song,
                      origin: _ActivePlaybackOrigin.sideDrawer,
                    ),
                    onToggleFavoriteSong: (song) {
                      final msg = _addSearchSongToTarget(song, 'fav');
                      _showStatusToast(msg);
                    },
                    onCollectSong: (song) {
                      return _openFavoriteCollectSheet(targetSong: song);
                    },
                    isSongCollected: _isSongSavedInAnyCollection,
                    onSelectSleepTimer: _setSleepTimerOption,
                    onPreviewNotice: _showStatusToast,
                    onSelectSpatialEqPreset: (presetName) {
                      _settings.audio.fx.applySpatialPresetByName(presetName);
                      _syncAudioFxEngine(smoothTransition: true);
                      _persistState();
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildAudioFxDrawerOverlay(
    Size viewportSize,
    IslandLayoutMetrics activeMetrics,
    MoodPalette palette,
  ) {
    // 默认音质按钮在右侧 -> 向左滑出右侧抽屉；镜像时在左侧 -> 向右滑出左侧抽屉
    final bool isFromRight = !_isMirrored;
    final double drawerWidth = viewportSize.width < 400
        ? viewportSize.width * 0.92
        : math.min(viewportSize.width * 0.88, 420.0);
    // 按图一右侧红框扩展侧滑热区：与左侧同高，覆盖音质按钮并向上延伸到顶部歌词顶部
    final Rect qualityDragRect = _computeEdgeDrawerDragRect(
      viewportSize: viewportSize,
      activeMetrics: activeMetrics,
      isRightEdge: isFromRight,
    );

    return AnimatedBuilder(
      animation: Listenable.merge([
        _audioFxDrawerController,
        _sideDrawerController,
      ]),
      builder: (context, _) {
        final double t = Curves.easeOutCubic.transform(
          _audioFxDrawerController.value,
        );
        final bool drawerMounted = _audioFxDrawerController.value > 0.001;

        return Stack(
          fit: StackFit.expand,
          children: [
            // 音质按钮轻滑热区（单击仍透传至音质按钮弹窗，向屏幕中间滑 14dp 展开音效抽屉）
            Positioned.fromRect(
              rect: qualityDragRect,
              child: IgnorePointer(
                ignoring:
                    (drawerMounted && !_isDraggingQuality) ||
                    _isSideDrawerExpandedOrOpening,
                child: GestureDetector(
                  key: const ValueKey('quality_btn_audio_fx_drag_zone'),
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) {
                    _isDraggingQuality = true;
                    _qualityDragAccumDx = 0.0;
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isAudioFxDrawerAutoOpening ||
                        _isSideDrawerExpandedOrOpening) {
                      return;
                    }
                    final double dx = details.delta.dx;
                    final double towardCenter = isFromRight ? -dx : dx;
                    if (towardCenter > 0) {
                      _qualityDragAccumDx += towardCenter;
                      if (_qualityDragAccumDx >= 14.0) {
                        _qualityDragAccumDx = 0.0;
                        _openAudioFxDrawer();
                      }
                    }
                  },
                  onHorizontalDragEnd: (details) {
                    final double vx = details.primaryVelocity ?? 0.0;
                    final double towardCenterVx = isFromRight ? -vx : vx;
                    final bool shouldOpen =
                        _isAudioFxDrawerAutoOpening ||
                        _qualityDragAccumDx >= 8.0 ||
                        towardCenterVx > 60.0;
                    _isDraggingQuality = false;
                    _qualityDragAccumDx = 0.0;
                    if (shouldOpen) {
                      if (!_isAudioFxDrawerAutoOpening &&
                          _audioFxDrawerController.value < 0.999) {
                        _openAudioFxDrawer();
                      }
                    } else if (_audioFxDrawerController.value > 0.001) {
                      _closeAudioFxDrawer();
                    }
                  },
                  onHorizontalDragCancel: () {
                    final bool shouldOpen =
                        _isAudioFxDrawerAutoOpening || _qualityDragAccumDx >= 8.0;
                    _isDraggingQuality = false;
                    _qualityDragAccumDx = 0.0;
                    if (shouldOpen) {
                      if (!_isAudioFxDrawerAutoOpening &&
                          _audioFxDrawerController.value < 0.999) {
                        _openAudioFxDrawer();
                      }
                    } else if (_audioFxDrawerController.value > 0.001) {
                      _closeAudioFxDrawer();
                    }
                  },
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            if (drawerMounted)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeAudioFxDrawer,
                  onHorizontalDragStart: (_) {
                    _audioFxDrawerCloseDragAccumDx = 0.0;
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isAudioFxDrawerAutoOpening || _isAudioFxDrawerAutoClosing) return;
                    final double dx = details.delta.dx;
                    final double awayFromCenter = isFromRight ? dx : -dx;
                    if (awayFromCenter > 0) {
                      _audioFxDrawerCloseDragAccumDx += awayFromCenter;
                      if (_audioFxDrawerCloseDragAccumDx >= 14.0) {
                        _closeAudioFxDrawer();
                        return;
                      }
                    }
                    _audioFxDrawerController.value =
                        (_audioFxDrawerController.value - awayFromCenter / drawerWidth).clamp(0.0, 1.0);
                  },
                  onHorizontalDragEnd: (details) {
                    if (_isAudioFxDrawerAutoOpening || _isAudioFxDrawerAutoClosing) return;
                    final double vx = details.primaryVelocity ?? 0.0;
                    final double awayVx = isFromRight ? vx : -vx;
                    final bool shouldClose =
                        _audioFxDrawerCloseDragAccumDx >= 8.0 ||
                        awayVx > 60.0 ||
                        _audioFxDrawerController.value < 0.92;
                    _audioFxDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeAudioFxDrawer();
                    } else {
                      _openAudioFxDrawer();
                    }
                  },
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.48 * t),
                  ),
                ),
              ),
            if (drawerMounted)
              Positioned(
                top: 0,
                bottom: 0,
                left: isFromRight ? null : -drawerWidth * (1.0 - t),
                right: isFromRight ? -drawerWidth * (1.0 - t) : null,
                width: drawerWidth,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) {
                    _audioFxDrawerCloseDragAccumDx = 0.0;
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isAudioFxDrawerAutoOpening || _isAudioFxDrawerAutoClosing) return;
                    final double dx = details.delta.dx;
                    final double awayFromCenter = isFromRight ? dx : -dx;
                    if (awayFromCenter > 0) {
                      _audioFxDrawerCloseDragAccumDx += awayFromCenter;
                      if (_audioFxDrawerCloseDragAccumDx >= 14.0) {
                        _closeAudioFxDrawer();
                        return;
                      }
                    }
                    if (awayFromCenter > 0 || _audioFxDrawerController.value < 1.0) {
                      _audioFxDrawerController.value =
                          (_audioFxDrawerController.value - awayFromCenter / drawerWidth)
                              .clamp(0.0, 1.0);
                    }
                  },
                  onHorizontalDragEnd: (details) {
                    if (_isAudioFxDrawerAutoOpening || _isAudioFxDrawerAutoClosing) return;
                    final double vx = details.primaryVelocity ?? 0.0;
                    final double awayVx = isFromRight ? vx : -vx;
                    final bool shouldClose =
                        _audioFxDrawerCloseDragAccumDx >= 8.0 ||
                        awayVx > 60.0 ||
                        _audioFxDrawerController.value < 0.92;
                    _audioFxDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeAudioFxDrawer();
                    } else {
                      _openAudioFxDrawer();
                    }
                  },
                  onHorizontalDragCancel: () {
                    if (_isAudioFxDrawerAutoOpening || _isAudioFxDrawerAutoClosing) return;
                    final bool shouldClose =
                        _audioFxDrawerCloseDragAccumDx >= 8.0 ||
                        _audioFxDrawerController.value < 0.92;
                    _audioFxDrawerCloseDragAccumDx = 0.0;
                    if (shouldClose) {
                      _closeAudioFxDrawer();
                    } else {
                      _openAudioFxDrawer();
                    }
                  },
                  child: AudioFxSideDrawer(
                    isFromRight: isFromRight,
                    palette: palette,
                    fx: _settings.audio.fx,
                    onClose: _closeAudioFxDrawer,
                    onChanged: () {
                      _syncAudioFxEngine();
                      _persistState();
                    },
                    onDiscreteChanged: () {
                      _syncAudioFxEngine(smoothTransition: true);
                      _persistState();
                    },
                    onTemporaryBypassChanged: (bypass) {
                      _syncAudioFxEngine(
                        temporaryBypass: bypass,
                        smoothTransition: true,
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildFloatingStatusToast(
    IslandLayoutMetrics metrics,
    MoodPalette palette,
  ) {
    final s = metrics.scale;
    final topY = metrics
        .mapSvgPoint(0, -188.0)
        .dy
        .clamp(92.0, metrics.size.height * 0.62);
    final hPad = (48.0 * s).clamp(24.0, 56.0);
    return Positioned(
      top: topY,
      left: hPad,
      right: hPad,
      child: IgnorePointer(
        child: AnimatedSlide(
          offset: _toastVisible ? Offset.zero : const Offset(0, -0.28),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _toastVisible && _toastMessage != null ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 220),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.mainGrooveGradient.first.withValues(
                    alpha: 0.88,
                  ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: palette.accentLightColor.withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.18),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 15,
                      color: palette.accentLightColor,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        _toastMessage ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopPopoverOverlay(
    IslandLayoutMetrics metrics,
    MoodPalette palette,
  ) {
    final isQuality = _activePopover == _ActiveTopPopover.quality;
    final song = _currentSong;
    const double popWidth = 186.0;

    final double anchorBottom = isQuality
        ? (metrics.size.height -
              (metrics.qualityCenter.dy - metrics.qualityButtonR - 10))
        : (metrics.size.height -
              (metrics.loopModeCenter.dy - metrics.loopButtonR - 10));

    final double anchorLeft = isQuality
        ? (metrics.qualityCenter.dx - popWidth / 2).clamp(
            12.0,
            metrics.size.width - popWidth - 12.0,
          )
        : (metrics.loopModeCenter.dx - popWidth / 2).clamp(
            12.0,
            metrics.size.width - popWidth - 12.0,
          );

    return Positioned.fill(
      child: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () =>
                setState(() => _activePopover = _ActiveTopPopover.none),
            child: const SizedBox.expand(),
          ),
          Positioned(
            left: anchorLeft,
            bottom: anchorBottom.clamp(16.0, metrics.size.height - 160.0),
            width: popWidth,
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.mainGrooveGradient.first.withValues(
                    alpha: 0.94,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.30),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: isQuality
                    ? _buildQualityPopoverContent(song, palette)
                    : _buildLoopPopoverContent(palette),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQualityPopoverContent(SongInfo? song, MoodPalette palette) {
    if (song == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: Text(
          '暂无播放曲目',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70, fontSize: 12),
        ),
      );
    }

    final switchable = _switchableQualitiesFor(song);
    if (switchable.isEmpty) {
      final fmtText = song.formatCode ?? song.quality.badgeLabel;
      final specText = song.audioSpecLabel ?? song.quality.description;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                color: palette.accentLightColor,
                size: 15,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '$fmtText · ${song.quality.badgeLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '实测规格：$specText',
            style: TextStyle(
              color: palette.accentLightColor,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          const Text(
            '本地/固定格式文件已自动匹配真实音质，不可手动切换',
            style: TextStyle(
              color: Colors.white60,
              fontSize: 10.5,
              height: 1.3,
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: switchable.map((q) {
        final active = _effectiveQuality == q;
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            _selectOnlineQuality(q);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            decoration: BoxDecoration(
              color: active
                  ? palette.accentColor.withValues(alpha: 0.24)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Text(
                  q.badgeLabel,
                  style: TextStyle(
                    color: active ? palette.accentLightColor : Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    q.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 10.5,
                    ),
                  ),
                ),
                if (active)
                  Icon(
                    Icons.check_rounded,
                    color: palette.accentLightColor,
                    size: 15,
                  ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildLoopPopoverContent(MoodPalette palette) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: PlayLoopMode.values.map((mode) {
        final active = _loopMode == mode;
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            _selectLoopMode(mode);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            decoration: BoxDecoration(
              color: active
                  ? palette.accentColor.withValues(alpha: 0.24)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                PlayerVectorIcon(
                  type: loopModeToIconType(mode),
                  size: 16,
                  color: active ? palette.accentLightColor : Colors.white70,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    mode.label,
                    style: TextStyle(
                      color: active ? palette.accentLightColor : Colors.white,
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (active)
                  Icon(
                    Icons.check_rounded,
                    color: palette.accentLightColor,
                    size: 15,
                  ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildModeCapsulePill(MoodPalette palette) {
    final useDarkInk = palette.isVeryLightBackdrop;
    return Container(
      key: const ValueKey('active_side_mode_badge'),
      decoration: BoxDecoration(
        color: useDarkInk
            ? palette.accentColor.withValues(alpha: 0.14)
            : palette.mainGrooveGradient.first.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: palette.accentLightColor.withValues(alpha: 0.65),
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            key: const ValueKey('active_side_mode_open_btn'),
            behavior: HitTestBehavior.opaque,
            onTap: _openSideDrawer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 4, 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 12,
                    color: useDarkInk
                        ? palette.accentColor
                        : palette.accentLightColor,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _activeSideModeBadge!,
                    style: TextStyle(
                      color: useDarkInk
                          ? const Color(0xFF14263B)
                          : Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 右侧 × 独立热区：固定 44×38 可点击区域，HitTestBehavior.opaque 命中自身不穿透
          GestureDetector(
            key: const ValueKey('active_side_mode_close_btn'),
            behavior: HitTestBehavior.opaque,
            onTap: _closeActiveSideModeAndClearSongs,
            child: SizedBox(
              width: 44,
              height: 38,
              child: Center(
                child: Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: useDarkInk ? const Color(0xFF14263B) : Colors.white70,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopmostModeCapsuleOverlay(
    IslandLayoutMetrics metrics,
    MoodPalette palette,
  ) {
    Offset topLeft = Offset(0, MediaQuery.paddingOf(context).top + 118);
    double width = metrics.size.width;
    double height = 48;
    final anchor = _modeCapsuleAnchorKey.currentContext?.findRenderObject();
    final stackBox = _playerStackKey.currentContext?.findRenderObject();
    if (anchor is RenderBox &&
        anchor.hasSize &&
        stackBox is RenderBox &&
        stackBox.hasSize) {
      topLeft = anchor.localToGlobal(Offset.zero, ancestor: stackBox);
      width = anchor.size.width;
      final slotH = anchor.size.height;
      // 紧贴原槽位中心：把额外的热区高度向四周均匀扩展
      height = slotH + 12;
      topLeft = Offset(
        topLeft.dx,
        topLeft.dy + 4,
      ); // 相比原 -6 下移 10px，避免贴到「正在播放」文字
    }
    return Positioned(
      left: topLeft.dx,
      top: topLeft.dy,
      width: width,
      height: height,
      child: Center(
        child: Material(
          type: MaterialType.transparency,
          child: _buildModeCapsulePill(palette),
        ),
      ),
    );
  }

  Widget _buildLyricsAndHeaderLayer(
    IslandLayoutMetrics metrics,
    MoodPalette palette,
  ) {
    final s = metrics.scale;
    // 将歌词区底部锚定在异型控制岛上方，同时对小窗/分屏/矮屏做安全夹逼，避免覆盖控制岛或压没歌名
    final double rawBottomY = metrics.mapSvgPoint(0, -72.0).dy;
    final double lyricsAreaBottomY = rawBottomY.clamp(
      metrics.size.height * 0.40,
      metrics.size.height * 0.74,
    );
    // 根据上方可用高度自动压缩顶部留白：小窗/分屏紧凑舒展，长屏(20:9/21:9)保持原比例
    final double vCompact =
        (lyricsAreaBottomY / math.max(1.0, metrics.size.width * 1.16)).clamp(
          0.16,
          1.05,
        );

    // 自适应高对比度排版配色：极浅纯白底自动切换深墨蓝，其余彩色/深色/风景封面统一使用通透高亮白层次 + 双重电影感阴影
    final bool useDarkInk = palette.isVeryLightBackdrop;
    final Color headerPrimary = useDarkInk
        ? const Color(0xFF14263B)
        : Colors.white;
    final Color headerSecondary = useDarkInk
        ? const Color(0xFF14263B).withValues(alpha: 0.80)
        : Colors.white.withValues(alpha: 0.90);
    final List<Shadow> headerShadows = useDarkInk
        ? const [
            Shadow(
              color: Color(0x66FFFFFF),
              blurRadius: 8,
              offset: Offset(0, 1),
            ),
          ]
        : const [
            Shadow(
              color: Color(0x8807101C),
              blurRadius: 12,
              offset: Offset(0, 2),
            ),
            Shadow(
              color: Color(0x55000000),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ];

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: lyricsAreaBottomY,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 将“正在播放 · Now Playing”下移至原先曲目标题的位置（小窗/矮屏自动收紧留白）
              SizedBox(height: (96 * s * vCompact).clamp(6.0, 48.0)),
              Text(
                '正在播放 · Now Playing',
                style: TextStyle(
                  color: headerSecondary,
                  fontSize: (40 * s).clamp(12.0, 20.0),
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.4,
                  shadows: headerShadows,
                ),
              ),
              SizedBox(
                key: _modeCapsuleAnchorKey,
                width: double.infinity,
                height: _activeSideModeBadge != null
                    ? ((14 * s * vCompact).clamp(4.0, 10.0) + 28)
                    : 0,
              ),
              // 将曲目标题内容下移至图一红框位置
              SizedBox(height: (118 * s * vCompact).clamp(8.0, 56.0)),
              // 大号加粗歌名（空曲库时显示友好空态提示）
              Text(
                _currentSong?.title ?? '暂无播放曲目',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: headerPrimary,
                  fontSize: (72 * s).clamp(18.0, 34.0),
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                  shadows: headerShadows,
                ),
              ),
              SizedBox(height: (16 * s * vCompact).clamp(4.0, 12.0)),
              // 次级歌手名 + 右侧紧跟半透明圆角胶囊标签 (Hi-Res)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _currentSong?.artist ?? '享乐无损音乐',
                    style: TextStyle(
                      color: headerSecondary,
                      fontSize: (42 * s).clamp(13.0, 19.0),
                      fontWeight: FontWeight.w500,
                      shadows: headerShadows,
                    ),
                  ),
                  SizedBox(width: 18 * s),
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: (18 * s).clamp(7.0, 12.0),
                      vertical: (4 * s).clamp(2.0, 4.0),
                    ),
                    decoration: BoxDecoration(
                      color: useDarkInk
                          ? const Color(0xFF14263B).withValues(alpha: 0.10)
                          : Colors.black.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: headerPrimary.withValues(alpha: 0.65),
                        width: 1.0,
                      ),
                    ),
                    child: Text(
                      _effectiveQuality.badgeLabel,
                      style: TextStyle(
                        color: headerPrimary,
                        fontSize: (28 * s).clamp(9.5, 13.0),
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: (24 * s * vCompact).clamp(6.0, 16.0)),
              // 5 行居中滚动歌词（小窗矮屏自动退化为 3 行高可读显示）
              Expanded(
                child: LayoutBuilder(
                  builder: (context, lyricBox) {
                    if (lyricBox.maxHeight < 52.0) {
                      return const SizedBox.shrink();
                    }
                    final activeSong = _currentSong;
                    if (activeSong == null || activeSong.lyrics.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '曲库为空，等待导入歌单',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: (42 * s).clamp(14.0, 18.0),
                                fontWeight: FontWeight.w500,
                                shadows: const [
                                  Shadow(
                                    color: Color(0x22123859),
                                    blurRadius: 5,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: 12 * s),
                            Text(
                              '点击右下角设置图标，添加本地/NAS/服务器或导入第三方歌单',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: const Color(0xFF1F3C56)
                                    .withValues(alpha: 0.70),
                                fontSize: (32 * s).clamp(11.5, 14.0),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    // 歌词放大 0.5 倍（1.5x），小窗矮屏按 3 行自适应，标准屏精准展示 5 行
                    final double visibleLines = lyricBox.maxHeight < 150.0
                        ? 3.0
                        : 5.0;
                    final double preferredExtent = (164.0 * s).clamp(
                      44.0,
                      68.0,
                    );
                    final double maxFitExtent =
                        (lyricBox.maxHeight / visibleLines).clamp(30.0, 72.0);
                    final double itemExtent = math.min(
                      preferredExtent,
                      maxFitExtent,
                    );

                    if ((_lyricItemExtent - itemExtent).abs() > 0.5) {
                      _lyricItemExtent = itemExtent;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!_isDraggingLyrics) {
                          _scrollLyricsToIndex(
                            _activeLyricIndex,
                            animated: false,
                          );
                        }
                      });
                    }
                    final double viewportHeight = math.min(
                      lyricBox.maxHeight,
                      itemExtent * 5.0,
                    );
                    final double baseMax = math.max(16.5, itemExtent * 0.58);
                    final double activeMax = math.max(21.0, itemExtent * 0.72);
                    final int displayIndex = _isDraggingLyrics
                        ? (_previewLyricIndex ?? _activeLyricIndex)
                        : _activeLyricIndex;
                    final Duration previewTimestamp =
                        (_isDraggingLyrics &&
                            _previewLyricIndex != null &&
                            _previewLyricIndex! >= 0 &&
                            _previewLyricIndex! < activeSong.lyrics.length)
                        ? activeSong.lyrics[_previewLyricIndex!].timestamp
                        : _currentPosition;

                    final bool instantSlidePlay =
                        _settings.lyrics.slideLyricsInstantPlay;

                    void beginLyricSlideGesture(double globalDy) {
                      HapticFeedback.mediumImpact();
                      _lyricLongPressStartIndex = _activeLyricIndex;
                      _lyricLongPressStartSongPos = _currentPosition;
                      _lyricLongPressStartGlobalY = globalDy;
                      _lyricLongPressStartScrollOffset =
                          _lyricsController.hasClients
                          ? _lyricsController.offset
                          : (_activeLyricIndex * itemExtent);
                      _lastLiveSeekedLyricIndex = _activeLyricIndex;
                      setState(() {
                        _isDraggingLyrics = true;
                        _previewLyricIndex = _activeLyricIndex;
                      });
                    }

                    void updateLyricSlideGesture(double globalDy) {
                      if (!_isDraggingLyrics ||
                          !_lyricsController.hasClients ||
                          _lyricItemExtent <= 0) {
                        return;
                      }
                      final double dy = globalDy - _lyricLongPressStartGlobalY;
                      final double nextOffset =
                          (_lyricLongPressStartScrollOffset - dy).clamp(
                            0.0,
                            _lyricsController.position.maxScrollExtent,
                          );
                      _lyricsController.jumpTo(nextOffset);
                      final int maxIdx = activeSong.lyrics.length - 1;
                      final int candidate = (nextOffset / _lyricItemExtent)
                          .round()
                          .clamp(0, maxIdx);
                      if (candidate != _previewLyricIndex) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _previewLyricIndex = candidate;
                        });
                        if (instantSlidePlay &&
                            candidate != _lastLiveSeekedLyricIndex) {
                          _triggerInstantSlideLyricPlay(
                            activeSong,
                            activeSong.lyrics[candidate].timestamp,
                            candidate,
                          );
                        }
                      }
                    }

                    void finishLongPressLyricSeek() {
                      if (!_isDraggingLyrics) return;
                      final int maxIdx = activeSong.lyrics.length - 1;
                      final int targetIdx =
                          (_previewLyricIndex ?? _lyricLongPressStartIndex)
                              .clamp(0, maxIdx);
                      final Duration targetPos =
                          activeSong.lyrics[targetIdx].timestamp;

                      if (instantSlidePlay) {
                        final alreadyLiveSeeked =
                            _lastLiveSeekedLyricIndex == targetIdx;
                        setState(() {
                          _isDraggingLyrics = false;
                          _previewLyricIndex = null;
                        });
                        if (!alreadyLiveSeeked &&
                            targetIdx != _lyricLongPressStartIndex) {
                          _triggerInstantSlideLyricPlay(
                            activeSong,
                            targetPos,
                            targetIdx,
                          );
                        }
                        _scrollLyricsToIndex(_activeLyricIndex, animated: true);
                        return;
                      }

                      // 默认关闭模式：若松手时进度仍停留在开始长按拖动时的原进度，则不做任何进度切换与音量过渡效果
                      final bool unchanged =
                          targetIdx == _lyricLongPressStartIndex ||
                          (targetPos - _lyricLongPressStartSongPos).abs() <
                              const Duration(milliseconds: 120);
                      setState(() {
                        _isDraggingLyrics = false;
                        _previewLyricIndex = null;
                      });
                      if (unchanged) {
                        _scrollLyricsToIndex(_activeLyricIndex, animated: true);
                        return;
                      }
                      unawaited(
                        _seekWithVolumeCrossFade(
                          activeSong,
                          targetPos,
                          targetIdx,
                        ),
                      );
                    }

                    void cancelLongPressLyricSeek() {
                      if (!_isDraggingLyrics) return;
                      setState(() {
                        _isDraggingLyrics = false;
                        _previewLyricIndex = null;
                      });
                      _scrollLyricsToIndex(_activeLyricIndex, animated: true);
                    }

                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _syncMeasuredLyricsTopY();
                    });
                    return Align(
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        key: _lyricsViewportKey,
                        height: viewportHeight,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // 歌词区域：
                            // - 默认（开关关闭）：仅长按滑动并在抬手后触发音量渐变切换播放进度；
                            // - 开关开启：支持直接上下滑动或长按滑动歌词，滑到哪一句无需抬手立即播放该句（类似 QQ 音乐）。
                            GestureDetector(
                              key: const ValueKey('lyrics_long_press_detector'),
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragStart: instantSlidePlay
                                  ? (details) => beginLyricSlideGesture(
                                      details.globalPosition.dy,
                                    )
                                  : null,
                              onVerticalDragUpdate: instantSlidePlay
                                  ? (details) => updateLyricSlideGesture(
                                      details.globalPosition.dy,
                                    )
                                  : null,
                              onVerticalDragEnd: instantSlidePlay
                                  ? (_) => finishLongPressLyricSeek()
                                  : null,
                              onVerticalDragCancel: instantSlidePlay
                                  ? cancelLongPressLyricSeek
                                  : null,
                              onLongPressStart: (details) =>
                                  beginLyricSlideGesture(
                                    details.globalPosition.dy,
                                  ),
                              onLongPressMoveUpdate: (details) =>
                                  updateLyricSlideGesture(
                                    details.globalPosition.dy,
                                  ),
                              onLongPressEnd: (_) => finishLongPressLyricSeek(),
                              onLongPressCancel: cancelLongPressLyricSeek,
                              child: ShaderMask(
                                shaderCallback: (bounds) =>
                                    const LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.white,
                                        Colors.white,
                                        Colors.transparent,
                                      ],
                                      stops: [0.0, 0.12, 0.88, 1.0],
                                    ).createShader(bounds),
                                blendMode: BlendMode.dstIn,
                                child: ListView.builder(
                                  key: const ValueKey('lyrics_list_view'),
                                  controller: _lyricsController,
                                  physics: const NeverScrollableScrollPhysics(),
                                  padding: EdgeInsets.symmetric(
                                    vertical: itemExtent * 2.0,
                                  ),
                                  itemExtent: itemExtent,
                                  itemCount: activeSong.lyrics.length,
                                  itemBuilder: (context, index) {
                                    final line = activeSong.lyrics[index];
                                    final dist = (index - displayIndex).abs();
                                    final isCurrent = dist == 0;
                                    final double baseFontSize = (54.0 * s)
                                        .clamp(16.5, baseMax);
                                    final double activeFontSize = (68.0 * s)
                                        .clamp(21.0, activeMax);

                                    // 专业级自适应歌词色彩层次：
                                    // 彩色/复杂/深色封面 -> 纯白高亮 (100%) + 柔色珠白邻行 (84%) + 淡白外行 (60%) + 双重深色对比投影
                                    // 极浅纯白极简封面 -> 深墨蓝高亮 (100%) + 深灰蓝邻行 (78%) + 柔灰蓝外行 (54%) + 柔白光晕
                                    final bool useCustomPlayerColor =
                                        _settings.lyrics.playerLyricsCustomColorEnabled;
                                    final Color textColor;
                                    final List<Shadow> textShadows;
                                    if (useDarkInk) {
                                      final double a = switch (dist) {
                                        0 => 1.0,
                                        1 => 0.78,
                                        _ => 0.54,
                                      };
                                      textColor = useCustomPlayerColor
                                          ? (dist == 0
                                                ? Color(_settings.lyrics.playerLyricsHighlightColor)
                                                : Color(_settings.lyrics.playerLyricsNormalColor).withValues(alpha: a))
                                          : const Color(0xFF14263B)
                                          .withValues(alpha: a);
                                      textShadows = const [
                                        Shadow(
                                          color: Color(0x4CFFFFFF),
                                          blurRadius: 4,
                                          offset: Offset(0, 1),
                                        ),
                                      ];
                                    } else {
                                      final pearl = Color.lerp(
                                        Colors.white,
                                        palette.accentLightColor,
                                        0.12,
                                      )!;
                                      textColor = switch (dist) {
                                        0 => useCustomPlayerColor
                                            ? Color(_settings.lyrics.playerLyricsHighlightColor)
                                            : Colors.white,
                                        1 => (useCustomPlayerColor
                                                ? Color(_settings.lyrics.playerLyricsNormalColor)
                                                : pearl)
                                            .withValues(alpha: 0.84),
                                        _ => (useCustomPlayerColor
                                                ? Color(_settings.lyrics.playerLyricsNormalColor)
                                                : Colors.white)
                                            .withValues(
                                          alpha: 0.60,
                                        ),
                                      };
                                      textShadows = switch (dist) {
                                        0 => const [
                                          Shadow(
                                            color: Color(0x5507101C),
                                            blurRadius: 7,
                                            offset: Offset(0, 2),
                                          ),
                                          Shadow(
                                            color: Color(0x3C000000),
                                            blurRadius: 1.75,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                        1 => const [
                                          Shadow(
                                            color: Color(0x4A07101C),
                                            blurRadius: 5,
                                            offset: Offset(0, 1.5),
                                          ),
                                          Shadow(
                                            color: Color(0x33000000),
                                            blurRadius: 1.25,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                        _ => const [
                                          Shadow(
                                            color: Color(0x3D07101C),
                                            blurRadius: 4,
                                            offset: Offset(0, 1.2),
                                          ),
                                          Shadow(
                                            color: Color(0x29000000),
                                            blurRadius: 1.0,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      };
                                    }

                                    // 智能拆分为单行或双行（中英双语强制顶部中文、底部英文；超长单语均衡折两行）
                                    final split = LyricLine.splitDisplayLines(line.text);
                                    final bool hasTwoLines = split.secondary != null;
                                    final double primarySize = hasTwoLines
                                        ? (isCurrent
                                              ? (itemExtent * 0.35).clamp(13.5, 18.5)
                                              : (itemExtent * 0.30).clamp(11.5, 15.5))
                                        : (isCurrent ? activeFontSize : baseFontSize);
                                    final double secondarySize = split.isBilingual
                                        ? (primarySize * 0.74).clamp(10.0, 13.5)
                                        : primarySize;
                                    final Color secondaryColor = split.isBilingual
                                        ? textColor.withValues(
                                            alpha: (textColor.a * 0.80).clamp(0.32, 0.90),
                                          )
                                        : textColor;

                                    // 歌词区仅支持长按上下拖动滚动调整进度，不响应点击/双击；无暗底背景，仅保留歌词阴影
                                    return SizedBox.expand(
                                      child: Center(
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 10 * s,
                                          ),
                                          child: AnimatedScale(
                                            scale: isCurrent ? (hasTwoLines ? 1.04 : 1.08) : 1.0,
                                            duration: const Duration(
                                              milliseconds: 200,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            child: hasTwoLines
                                                ? Column(
                                                    mainAxisSize: MainAxisSize.min,
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    children: [
                                                      FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        alignment: Alignment.center,
                                                        child: Text(
                                                          split.primary,
                                                          textAlign: TextAlign.center,
                                                          maxLines: 1,
                                                          style: TextStyle(
                                                            color: textColor,
                                                            fontSize: primarySize,
                                                            fontWeight: isCurrent
                                                                ? FontWeight.w700
                                                                : FontWeight.w500,
                                                            height: 1.15,
                                                            shadows: textShadows,
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 1.5),
                                                      FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        alignment: Alignment.center,
                                                        child: Text(
                                                          split.secondary!,
                                                          textAlign: TextAlign.center,
                                                          maxLines: 1,
                                                          style: TextStyle(
                                                            color: secondaryColor,
                                                            fontSize: secondarySize,
                                                            fontWeight: split.isBilingual
                                                                ? (isCurrent ? FontWeight.w500 : FontWeight.w400)
                                                                : (isCurrent ? FontWeight.w700 : FontWeight.w500),
                                                            height: 1.14,
                                                            shadows: textShadows,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  )
                                                : FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    alignment: Alignment.center,
                                                    child: AnimatedDefaultTextStyle(
                                                      duration: const Duration(
                                                        milliseconds: 200,
                                                      ),
                                                      curve: Curves.easeOut,
                                                      style: TextStyle(
                                                        color: textColor,
                                                        fontSize: primarySize,
                                                        fontWeight: isCurrent
                                                            ? FontWeight.w700
                                                            : FontWeight.w500,
                                                        shadows: textShadows,
                                                      ),
                                                      child: Text(
                                                        split.primary,
                                                        textAlign: TextAlign.center,
                                                        maxLines: 1,
                                                      ),
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            // 长按滑动歌词预览进度时显示居中时间定位标尺
                            if (_isDraggingLyrics)
                              Positioned(
                                right: 4,
                                child: IgnorePointer(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.mainGrooveGradient.first
                                          .withValues(alpha: 0.82),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: palette.accentLightColor
                                            .withValues(alpha: 0.55),
                                      ),
                                    ),
                                    child: Text(
                                      MockMusicData.formatDuration(
                                        previewTimestamp,
                                      ),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCharacterZoneLayer({
    required IslandLayoutMetrics leftMetrics,
    required IslandLayoutMetrics rightMetrics,
    required double mirrorT,
    required MoodPalette palette,
  }) {
    final isSwapping = mirrorT > 0.001 && mirrorT < 0.999;
    final activeMetrics = mirrorT < 0.5 ? leftMetrics : rightMetrics;
    final s = activeMetrics.scale;
    final tideCurve = Curves.easeInOutCubic.transform(mirrorT);
    final waveSin = math.sin(tideCurve * math.pi);

    // 底部弧形岛潮汐滑动与平滑翻转过桥
    final double islandShiftX = mirrorT < 0.5
        ? tideCurve * activeMetrics.size.width * 0.46
        : -(1.0 - tideCurve) * activeMetrics.size.width * 0.46;
    final double islandShiftY = waveSin * 28.0 * s;
    final double islandAlpha = isSwapping
        ? (1.0 - math.pow(waveSin, 2.2).toDouble() * 0.48).clamp(0.45, 1.0)
        : 1.0;

    // IP 角色沿前景弧线优雅跃迁并平滑转身面向内侧
    final charT = _stagedCurve(mirrorT, 0.04, 0.92);
    final leftRect = leftMetrics.characterSlotRect;
    final rightRect = rightMetrics.characterSlotRect;
    final curCenter = _arcLerp(
      leftRect.center,
      rightRect.center,
      charT,
      34.0 * s,
    );
    final curRect = Rect.fromCenter(
      center: curCenter,
      width: leftRect.width,
      height: leftRect.height,
    );
    // 水平转身透视：0 -> 1 经过中点时平滑转身，防止 0 宽闪烁
    final rawCos = math.cos(charT * math.pi);
    final flipX = rawCos.abs() < 0.06 ? (rawCos >= 0 ? 0.06 : -0.06) : rawCos;
    final charScale = 1.0 - math.sin(charT * math.pi) * 0.08;

    return Positioned.fill(
      child: IgnorePointer(
        ignoring: widget.characterSlot == null,
        child: Stack(
          children: [
            // 1. 深色弧形背景岛 + 动态背景装饰（随潮汐流畅滑移与切换）
            Positioned.fill(
              child: Opacity(
                opacity: islandAlpha,
                child: Transform.translate(
                  offset: Offset(islandShiftX, islandShiftY),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: CharacterZonePainter(
                              activeMetrics,
                              palette: palette,
                            ),
                          ),
                        ),
                      ),
                      if (!kIsWeb &&
                          _settings.customComponentBgImagePath.trim().isNotEmpty)
                        Positioned.fill(
                          child: ClipPath(
                            clipper: CharacterArcClipper(activeMetrics),
                            child: Opacity(
                              opacity: (_settings.customComponentBgOpacity * 0.72)
                                  .clamp(0.05, 0.75),
                              child: Image.file(
                                File(_settings.customComponentBgImagePath.trim()),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ),
                      Positioned.fill(
                        child: ClipPath(
                          clipper: CharacterArcClipper(activeMetrics),
                          child: CharacterAmbientDecor(
                            metrics: activeMetrics,
                            isPlaying: _isPlaying,
                            palette: palette,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 2. IP 角色本体（静止时严格裁切在弧形内部；互换瞬间轻盈跃出弧形沿前景曲线跨屏转身落位）
            Positioned.fill(
              child: isSwapping
                  ? Stack(
                      children: [
                        Positioned.fromRect(
                          rect: curRect,
                          child: Transform(
                            alignment: Alignment.center,
                            transform: Matrix4.diagonal3Values(
                              flipX * charScale,
                              charScale,
                              1.0,
                            ),
                            child: _buildCharacterContent(
                              activeMetrics,
                              palette,
                            ),
                          ),
                        ),
                      ],
                    )
                  : ClipPath(
                      clipper: CharacterArcClipper(activeMetrics),
                      child: Stack(
                        children: [
                          Positioned.fromRect(
                            rect: activeMetrics.characterSlotRect,
                            child: Transform(
                              alignment: Alignment.center,
                              transform: Matrix4.diagonal3Values(
                                activeMetrics.isMirrored ? -1.0 : 1.0,
                                1.0,
                                1.0,
                              ),
                              child: _buildCharacterContent(
                                activeMetrics,
                                palette,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCharacterContent(
    IslandLayoutMetrics metrics,
    MoodPalette palette,
  ) {
    final dramatic = MoodThemeEngine.analyzeDramaticEmotion(
      _currentSong,
      activeLyricIndex: _activeLyricIndex,
    );
    return Padding(
      padding: EdgeInsets.only(
        left: metrics.mapLength(14),
        top: metrics.mapLength(16),
        right: metrics.mapLength(28),
        bottom: metrics.mapLength(14),
      ),
      child:
          widget.characterSlot ??
          AnimatedIpCharacter(
            mood: palette.mood,
            dramaticEmotion: dramatic,
            palette: palette,
            isPlaying: _isPlaying,
            isMirrored: false, // 镜像由外层 Transform 统一控制，保证内部表情坐标 100% 锁定
            role: _settings.characterRole,
          ),
    );
  }

  Widget _buildControlIslandsLayer({
    required IslandLayoutMetrics leftMetrics,
    required IslandLayoutMetrics rightMetrics,
    required double mirrorT,
    required MoodPalette palette,
  }) {
    final isSwapping = mirrorT > 0.001 && mirrorT < 0.999;
    final activeMetrics = mirrorT < 0.5 ? leftMetrics : rightMetrics;
    final s = activeMetrics.scale;
    final tideCurve = Curves.easeInOutCubic.transform(mirrorT);
    final waveSin = math.sin(tideCurve * math.pi);

    // 白色/彩色流体底板反方向潮汐滑移并伴随微笑弧线收放重绘
    final double baseShiftX = mirrorT < 0.5
        ? -tideCurve * activeMetrics.size.width * 0.42
        : (1.0 - tideCurve) * activeMetrics.size.width * 0.42;
    final double baseShiftY = -waveSin * 18.0 * s;
    final double baseAlpha = isSwapping
        ? (1.0 - math.pow(waveSin, 2.2).toDouble() * 0.45).clamp(0.48, 1.0)
        : 1.0;
    final double smileSweepScale = isSwapping
        ? (1.0 - waveSin * 0.85).clamp(0.12, 1.0)
        : 1.0;

    Widget placeOrbital({
      required Offset p0,
      required Offset p1,
      required double radius,
      required double begin,
      required double end,
      required double arcLiftY,
      required Widget child,
      double extraScaleBoost = 0.05,
      double spinTurns = 0.0,
    }) {
      final t = _stagedCurve(mirrorT, begin, end);
      final pos = _arcLerp(p0, p1, t, arcLiftY);
      final flightSin = math.sin(t * math.pi);
      final dynScale = 1.0 + flightSin * extraScaleBoost;

      Widget body = child;
      if (spinTurns != 0.0 && isSwapping) {
        body = Transform.rotate(
          angle: t * math.pi * 2 * spinTurns,
          child: body,
        );
      }
      if (isSwapping && extraScaleBoost != 0.0) {
        body = Transform.scale(scale: dynScale, child: body);
      }

      return Positioned(
        left: pos.dx - radius,
        top: pos.dy - radius,
        width: radius * 2,
        height: radius * 2,
        child: body,
      );
    }

    final ringExtentR = 222.0 * s;
    final mainT = _stagedCurve(mirrorT, 0.06, 0.84);
    final timeArcAngle = lerpDouble(-2.34, -0.80, mainT)!;
    final accent = palette.accentColor;

    return Positioned.fill(
      child: Stack(
        children: [
          // 流体控制岛底板（使用 IgnorePointer 防止全屏 CustomPaint 拦截上方歌词滑动手势！）
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: baseAlpha,
                child: Transform.translate(
                  offset: Offset(baseShiftX, baseShiftY),
                  child: RepaintBoundary(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomPaint(
                          painter: ControlIslandsPainter(
                            activeMetrics,
                            palette: palette,
                            smileSweepScale: smileSweepScale,
                          ),
                        ),
                        if (!kIsWeb &&
                            _settings.customComponentBgImagePath
                                .trim()
                                .isNotEmpty)
                          ClipPath(
                            clipper: ControlIslandsSkinClipper(activeMetrics),
                            child: Opacity(
                              opacity: _settings.customComponentBgOpacity.clamp(
                                0.08,
                                0.85,
                              ),
                              child: Image.file(
                                File(
                                  _settings.customComponentBgImagePath.trim(),
                                ),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // A1. 主播放/暂停按钮 + 可拖拽发光环形进度条 + 沿顶弧滑移的时间文字
          placeOrbital(
            p0: leftMetrics.mainPlayCenter,
            p1: rightMetrics.mainPlayCenter,
            radius: ringExtentR,
            begin: 0.06,
            end: 0.84,
            arcLiftY: -36.0 * s,
            extraScaleBoost: 0.055,
            child: CircularProgressRing(
              scale: s,
              progress: _progress,
              currentPosition: _currentPosition,
              totalDuration: _currentSong?.duration ?? Duration.zero,
              timeArcCenterAngle: timeArcAngle,
              palette: palette,
              onSeekStart: () {
                if (_currentSong == null) return;
                setState(() => _isSeeking = true);
              },
              onSeekUpdate: (value) {
                final song = _currentSong;
                if (song == null) return;
                final ms = (song.duration.inMilliseconds * value).round();
                _updatePosition(
                  Duration(milliseconds: ms),
                  animateLyrics: false,
                );
              },
              onSeekEnd: (value) {
                final song = _currentSong;
                if (song == null) return;
                final ms = (song.duration.inMilliseconds * value).round();
                final target = Duration(milliseconds: ms);
                setState(() => _isSeeking = false);
                _updatePosition(target, animateLyrics: true);
                if (_hasRealAudioSource) {
                  unawaited(_performAudioSeek(target));
                }
              },
              centerChild: CircularIconButton(
                radius: activeMetrics.mainPlayButtonR,
                semanticLabel: _isPlaying ? '暂停' : '播放',
                onTap: _togglePlayPause,
                icon: PlayerVectorIcon(
                  type: _isPlaying
                      ? PlayerVectorIconType.pause
                      : PlayerVectorIconType.play,
                  size: activeMetrics.mapLength(116),
                  color: accent,
                ),
              ),
            ),
          ),

          // A2. 下一首（默认右上中圆 ↔ 镜像右下中圆，始终位于主按钮右侧且执行下一首）
          placeOrbital(
            p0: leftMetrics.nextTrackCenter,
            p1: rightMetrics.nextTrackCenter,
            radius: activeMetrics.nextButtonR,
            begin: 0.08,
            end: 0.86,
            arcLiftY: 26.0 * s,
            child: CircularIconButton(
              radius: activeMetrics.nextButtonR,
              backgroundColor: accent,
              semanticLabel: '下一首',
              onTap: () => _switchSong(1),
              icon: PlayerVectorIcon(
                type: PlayerVectorIconType.nextTrack,
                size: activeMetrics.mapLength(68),
                color: Colors.white,
              ),
            ),
          ),

          // A3. 音质切换（先锋高弧飞跃：默认右上外圆 ↔ 镜像左上外圆）
          placeOrbital(
            p0: leftMetrics.qualityCenter,
            p1: rightMetrics.qualityCenter,
            radius: activeMetrics.qualityButtonR,
            begin: 0.00,
            end: 0.76,
            arcLiftY: -62.0 * s,
            extraScaleBoost: 0.09,
            child: CircularIconButton(
              radius: activeMetrics.qualityButtonR,
              backgroundColor: accent,
              semanticLabel: '切换音质',
              onTap: _toggleQualityPopover,
              icon: PlayerVectorIcon(
                type: _qualityToIconType(_effectiveQuality),
                size: activeMetrics.mapLength(64),
                color: Colors.white,
              ),
            ),
          ),

          // A4. 上一首（默认左下中圆 ↔ 镜像左上中圆，始终位于主按钮左侧且执行上一首）
          placeOrbital(
            p0: leftMetrics.prevTrackCenter,
            p1: rightMetrics.prevTrackCenter,
            radius: activeMetrics.prevButtonR,
            begin: 0.08,
            end: 0.86,
            arcLiftY: -42.0 * s,
            child: CircularIconButton(
              radius: activeMetrics.prevButtonR,
              backgroundColor: accent,
              semanticLabel: '上一首',
              onTap: () => _switchSong(-1),
              icon: PlayerVectorIcon(
                type: PlayerVectorIconType.prevTrack,
                size: activeMetrics.mapLength(68),
                color: Colors.white,
              ),
            ),
          ),

          // A5. 循环模式（托弧轻旋过桥）
          placeOrbital(
            p0: leftMetrics.loopModeCenter,
            p1: rightMetrics.loopModeCenter,
            radius: activeMetrics.loopButtonR,
            begin: 0.14,
            end: 0.88,
            arcLiftY: 20.0 * s,
            spinTurns: 1.0,
            child: CircularIconButton(
              radius: activeMetrics.loopButtonR,
              backgroundColor: accent,
              semanticLabel: '切换循环模式',
              onTap: _toggleLoopPopover,
              icon: PlayerVectorIcon(
                type: loopModeToIconType(_loopMode),
                size: activeMetrics.mapLength(58),
                color: Colors.white,
              ),
            ),
          ),

          // B1. 播放列表（三连音阶涟漪级联第 1 阶）
          placeOrbital(
            p0: leftMetrics.playlistCenter,
            p1: rightMetrics.playlistCenter,
            radius: activeMetrics.playlistButtonR,
            begin: 0.16,
            end: 0.90,
            arcLiftY: -36.0 * s,
            child: CircularIconButton(
              radius: activeMetrics.playlistButtonR,
              semanticLabel: '播放列表',
              onTap: _handlePlaylistButtonTap,
              icon: PlayerVectorIcon(
                type: PlayerVectorIconType.playlist,
                size: activeMetrics.mapLength(56),
                color: accent,
              ),
            ),
          ),

          // B2. 我的（三连音阶涟漪级联第 2 阶）
          placeOrbital(
            p0: leftMetrics.profileCenter,
            p1: rightMetrics.profileCenter,
            radius: activeMetrics.profileButtonR,
            begin: 0.21,
            end: 0.95,
            arcLiftY: -24.0 * s,
            child: CircularIconButton(
              radius: activeMetrics.profileButtonR,
              semanticLabel: '我的',
              onTap: _openProfileSheet,
              icon: PlayerVectorIcon(
                type: PlayerVectorIconType.profile,
                size: activeMetrics.mapLength(74),
                color: accent,
              ),
            ),
          ),

          // B3. 收藏（三连音阶涟漪级联第 3 阶）
          placeOrbital(
            p0: leftMetrics.favoriteCenter,
            p1: rightMetrics.favoriteCenter,
            radius: activeMetrics.favoriteButtonR,
            begin: 0.26,
            end: 1.00,
            arcLiftY: 16.0 * s,
            child: CircularIconButton(
              radius: activeMetrics.favoriteButtonR,
              semanticLabel: '收藏',
              onTap: _openFavoriteCollectSheet,
              icon: AnimatedScale(
                scale: _favoriteBounce,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutBack,
                child: PlayerVectorIcon(
                  type: _isFavorite
                      ? PlayerVectorIconType.favoriteFilled
                      : PlayerVectorIconType.favoriteOutline,
                  size: activeMetrics.mapLength(56),
                  color: accent,
                ),
              ),
            ),
          ),

          // C. 角落微笑设置区（右下 ↔ 左下镜像同步切换热区）
          placeOrbital(
            p0: leftMetrics.smileArcCenter,
            p1: rightMetrics.smileArcCenter,
            radius: activeMetrics.mapLength(102.0),
            begin: 0.0,
            end: 1.0,
            arcLiftY: 0.0,
            extraScaleBoost: 0.0,
            child: CircularIconButton(
              radius: activeMetrics.mapLength(102.0),
              backgroundColor: Colors.transparent,
              showElevation: false,
              semanticLabel: '设置',
              onTap: _handleSmileCornerTap,
              icon: const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

/// 布局互换瞬间星轨流光轨迹绘制器（仅在 780ms 过渡期间挂载，静止态零渲染开销）
class _ChoreographyTrailPainter extends CustomPainter {
  const _ChoreographyTrailPainter({
    required this.leftMetrics,
    required this.rightMetrics,
    required this.mirrorT,
    required this.palette,
  });

  final IslandLayoutMetrics leftMetrics;
  final IslandLayoutMetrics rightMetrics;
  final double mirrorT;
  final MoodPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final fade = math.sin(mirrorT * math.pi).clamp(0.0, 1.0);
    if (fade <= 0.02) return;
    final s = leftMetrics.scale;

    void drawArcTrail(
      Offset a,
      Offset b,
      double liftY,
      Color color,
      double width,
    ) {
      final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5 + liftY);
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, b.dx, b.dy);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * s
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * s)
          ..color = color.withValues(alpha: 0.32 * fade),
      );
    }

    drawArcTrail(
      leftMetrics.mainPlayCenter,
      rightMetrics.mainPlayCenter,
      -36.0 * s,
      palette.accentLightColor,
      10.0,
    );
    drawArcTrail(
      leftMetrics.qualityCenter,
      rightMetrics.qualityCenter,
      -62.0 * s,
      palette.characterDecorPrimary,
      6.0,
    );
    drawArcTrail(
      leftMetrics.characterSlotRect.center,
      rightMetrics.characterSlotRect.center,
      34.0 * s,
      palette.characterDecorSecondary,
      8.0,
    );
  }

  @override
  bool shouldRepaint(covariant _ChoreographyTrailPainter oldDelegate) =>
      oldDelegate.mirrorT != mirrorT;
}
