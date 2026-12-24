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
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/app_log_service.dart';
import '../services/app_storage_service.dart';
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
import '../services/platform_playlist_importer_web.dart'
    if (dart.library.io) '../services/platform_playlist_importer_io.dart';
import '../services/smb_stream_proxy_web.dart'
    if (dart.library.io) '../services/smb_stream_proxy_io.dart';
import '../widgets/animated_ip_character.dart';
import '../widgets/bubble_path_animator.dart';
import '../widgets/circular_progress_ring.dart';
import '../widgets/custom_source_search_sheet.dart';
import '../widgets/download_confirm_dialog.dart';
import '../widgets/gitee_feedback_update_panel.dart';
import '../widgets/irregular_islands_painter.dart';
import '../widgets/mood_scene_background.dart';
import '../widgets/profile_sheet.dart';
import '../widgets/settings_sheet.dart';

/// 《享乐》高还原不规则异型音乐播放主界面。
///
/// 严格按照五层 Stack 架构（从底到顶）：
/// 1. BackgroundLayer：全屏封面背景 + 底部深蓝灰至深海蓝线性渐变遮罩。
/// 2. LyricsAndHeaderLayer：极简居中顶栏 + 歌名/歌手/音质胶囊 + ShaderMask 渐隐滚动歌词。
/// 3. CharacterZoneLayer：左下角深色不规则弧形容器 + 严格边界约束的听歌角色插槽。
/// 4. BubblePathLayer：RepaintBoundary 包裹的双通道 PathMetric 约束气泡粒子动效。
/// 5. ControlIslandsLayer：右下角白色/绿色异型流体容器 + 发光环形进度条 + 全部矢量按钮 + 微笑设置区。
class MusicPlayerPage extends StatefulWidget {
  const MusicPlayerPage({
    super.key,
    this.characterSlot,
  });

  /// 角色展示位插槽（默认使用内置听歌男孩插画，支持后续直接替换为 3D / Lottie / Rive 组件）
  final Widget? characterSlot;

  @override
  State<MusicPlayerPage> createState() => _MusicPlayerPageState();
}

enum _ActiveTopPopover { none, quality, loop }

class _MusicPlayerPageState extends State<MusicPlayerPage>
    with SingleTickerProviderStateMixin {
  final ScrollController _lyricsController = ScrollController();
  late final AnimationController _mirrorController;
  PlayerSettings _settings = PlayerSettings();
  final List<SongInfo> _playlist = [];
  final Map<String, List<SongInfo>> _libraryCatalog = {};
  final List<SongInfo> _favoriteSongsCatalog = [];
  final List<SongInfo> _recentlyPlayed = [];
  final Set<String> _favoriteSongIds = {};

  /// 搜索试听或跨非当前曲库试听时的临时播放曲目（默认不加入当前正在播放列表 `_playlist`）
  SongInfo? _ephemeralPlayingSong;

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
    return song != null && _favoriteSongIds.contains(song.id);
  }

  int _activeLyricIndex = 0;
  double _lyricItemExtent = 30.0;
  bool _isDraggingLyrics = false;
  int? _previewLyricIndex;
  int _lyricLongPressStartIndex = 0;
  Duration _lyricLongPressStartSongPos = Duration.zero;
  double _lyricLongPressStartGlobalY = 0.0;
  double _lyricLongPressStartScrollOffset = 0.0;
  int _volumeFadeEpoch = 0;
  Timer? _playbackTimer;

  // 右下角微笑设置入口：单击进设置、双击进自定义音源搜索
  Timer? _smileSingleTapTimer;
  DateTime? _lastSmileTapAt;

  AudioPlayer? _audioPlayer;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;
  String? _loadedSongId;
  bool _hasRealAudioSource = false;
  int _loadEpoch = 0;
  int _seekSeq = 0;
  bool _isModalSheetOpen = false;
  _ActiveTopPopover _activePopover = _ActiveTopPopover.none;

  SongInfo? get _currentSong =>
      _ephemeralPlayingSong ??
      (_playlist.isEmpty ? null : _playlist[_songIndex.clamp(0, _playlist.length - 1)]);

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
      return switchable.contains(_currentQuality) ? _currentQuality : switchable.first;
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
    MediaNotificationService.instance.init(_handleMediaNotificationAction);
    unawaited(_restorePersistedState());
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
          final maxMs = song.duration.inMilliseconds > 0 ? song.duration.inMilliseconds : 0;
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
    }
  }

  void _syncMediaNotification({bool force = false}) {
    final song = _currentSong;
    if (song == null) {
      unawaited(MediaNotificationService.instance.showIdle(force: force));
      return;
    }
    unawaited(
      MediaNotificationService.instance.updatePlayback(
        song: song,
        isPlaying: _isPlaying,
        position: _currentPosition,
        force: force,
      ),
    );
  }

  void _initAudioPlayer() {
    try {
      final player = AudioPlayer();
      _audioPlayer = player;

      _posSub = player.positionStream.listen((pos) {
        if (!mounted || !_hasRealAudioSource || _isSeeking || _isDraggingLyrics) return;
        final newIndex = _findLyricIndexFor(pos);
        final lyricChanged = newIndex != _activeLyricIndex;
        setState(() {
          _currentPosition = pos;
          _activeLyricIndex = newIndex;
        });
        if (lyricChanged) {
          _scrollLyricsToIndex(newIndex, animated: true);
        }
      });

      _durSub = player.durationStream.listen((realDur) {
        if (!mounted || realDur == null || realDur <= Duration.zero) return;
        final song = _currentSong;
        if (song == null || song.id != _loadedSongId) return;
        if ((song.duration - realDur).abs() > const Duration(milliseconds: 500)) {
          setState(() {
            if (_ephemeralPlayingSong?.id == song.id) {
              _ephemeralPlayingSong = _ephemeralPlayingSong!.copyWith(duration: realDur);
            }
            if (_playlist.isNotEmpty &&
                _songIndex < _playlist.length &&
                _playlist[_songIndex].id == song.id) {
              _playlist[_songIndex] = _playlist[_songIndex].copyWith(duration: realDur);
            }
          });
          _persistState();
          _syncMediaNotification(force: true);
        }
      });

      _stateSub = player.playerStateStream.listen((state) {
        if (!mounted || !_hasRealAudioSource) return;
        if (state.processingState == ProcessingState.completed) {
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

  static bool _sourceSupportsPlatform(CustomAudioSource source, String platformCode) {
    if (source.supportedPlatforms.isEmpty) return true;
    return source.supportedPlatforms.any((p) => p.toLowerCase() == platformCode.toLowerCase());
  }

  static String _normalizeMatchToken(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_·•()（）\[\]【】《》/、,&+]+'), '');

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

  /// 在线曲目多音源轮询 + 跨平台同名自动换源解析（兼容无 hash 变灰曲目与无版权曲目）
  Future<({String? url, String message, String? switchedLabel})?> _resolveOnlineTrackWithFallback({
    required SongInfo song,
    required List<CustomAudioSource> enabledSources,
    required AudioQuality quality,
    required int epoch,
  }) async {
    final origPlatform = (song.onlineSource ?? 'tx').toLowerCase();
    final hasDirectId = _hasDirectOnlineTrackId(song);
    String lastError = '所有已启用自定义音源均未能解析该曲目';

    // 1. 若具备原平台 hash / songmid，优先按支持度排序轮询全部已启用 JS 音源
    if (hasDirectId) {
      final orderedSources = <CustomAudioSource>[
        ...enabledSources.where((s) => _sourceSupportsPlatform(s, origPlatform)),
        ...enabledSources.where((s) => !_sourceSupportsPlatform(s, origPlatform)),
      ];
      for (int i = 0; i < orderedSources.length; i++) {
        final src = orderedSources[i];
        final res = await CustomAudioSourceService.resolvePlayableUrl(
          source: src,
          platformCode: origPlatform,
          quality: quality,
          musicInfo: song.onlineMeta ?? {'name': song.title, 'singer': song.artist},
        );
        if (epoch != _loadEpoch || !mounted) return null;
        if (res.success && res.url != null && res.url!.isNotEmpty) {
          return (
            url: res.url,
            message: res.message,
            switchedLabel: i > 0 ? '${_platformCodeLabel(origPlatform)} · ${src.name}' : null,
          );
        }
        if (res.message.isNotEmpty) lastError = res.message;
      }
    }

    // 2. 原平台取链失败或无 hash：按「歌名 + 歌手」跨平台自动搜歌并轮询已启用自定义 JS 音源换源起播
    const genericArtists = {'酷狗音乐', 'QQ音乐', '网易云音乐', '酷我音乐', '未知歌手', 'M3U8 导入', ''};
    final cleanArtist = genericArtists.contains(song.artist.trim()) ? '' : song.artist.trim();
    final keyword = cleanArtist.isNotEmpty ? '${song.title.trim()} $cleanArtist' : song.title.trim();
    if (keyword.isEmpty) {
      return (url: null, message: lastError, switchedLabel: null);
    }

    final candidatePlatforms = <String>[
      for (final p in const ['tx', 'wy', 'kw', 'kg'])
        if (p != origPlatform) p,
      if (!hasDirectId) origPlatform,
    ];

    final normTitle = _normalizeMatchToken(song.title);
    final normArtist = _normalizeMatchToken(cleanArtist);

    for (final p in candidatePlatforms) {
      final supporting = enabledSources.where((s) => _sourceSupportsPlatform(s, p)).toList();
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

      // 优先选择歌名与歌手最匹配的候选曲目（最多尝试前 2 个最佳匹配）
      final ranked = List<SongInfo>.from(found)
        ..sort((a, b) {
          int score(SongInfo s) {
            final t = _normalizeMatchToken(s.title);
            final ar = _normalizeMatchToken(s.artist);
            int sc = 0;
            if (t == normTitle) {
              sc += 6;
            } else if (t.contains(normTitle) || normTitle.contains(t)) {
              sc += 3;
            }
            if (normArtist.isNotEmpty) {
              if (ar == normArtist) {
                sc += 4;
              } else if (ar.contains(normArtist) || normArtist.contains(ar)) {
                sc += 2;
              }
            }
            return sc;
          }

          return score(b).compareTo(score(a));
        });

      for (final cand in ranked.take(2)) {
        for (final src in supporting) {
          final res = await CustomAudioSourceService.resolvePlayableUrl(
            source: src,
            platformCode: p,
            quality: quality,
            musicInfo: cand.onlineMeta ?? {'name': cand.title, 'singer': cand.artist},
          );
          if (epoch != _loadEpoch || !mounted) return null;
          if (res.success && res.url != null && res.url!.isNotEmpty) {
            return (
              url: res.url,
              message: res.message,
              switchedLabel: '${_platformCodeLabel(p)} · ${src.name}',
            );
          }
          if (res.message.isNotEmpty) lastError = res.message;
        }
      }
    }

    return (url: null, message: lastError, switchedLabel: null);
  }

  Future<void> _loadAndPlaySong(
    SongInfo song, {
    bool autoPlay = true,
    Duration? resumePosition,
    bool resetVolumeToFull = true,
  }) async {
    final epoch = ++_loadEpoch;
    final player = _audioPlayer;
    if (resetVolumeToFull) {
      ++_volumeFadeEpoch;
      try {
        await player?.setVolume(1.0);
      } catch (_) {}
    }

    // 异步自动在线适配真实歌词（仅当当前歌词不足 5 行且用户开启了歌词在线自动适配）
    if (song.lyrics.length <= 4 && _settings.lyrics.autoAdaptEnabled) {
      unawaited(_autoAdaptLyricsFor(song));
    }

    if (player == null) {
      _hasRealAudioSource = false;
      _loadedSongId = null;
      return;
    }

    String? uri = song.fileUri?.trim();

    // 第三方/在线平台曲目：自动轮询所有已启用自定义 .js 音源，失败或无 hash 时按「歌名+歌手」跨平台自动换源播放
    if (song.isSwitchableOnlineTrack) {
      final enabledSources = _settings.customSources.where((s) => s.enabled).toList();
      if (enabledSources.isEmpty) {
        _hasRealAudioSource = false;
        if (mounted) setState(() => _isPlaying = false);
        _showStatusToast('请先在「设置 → 曲库音源 → 自定义音源」中导入并启用一个 JS 音源');
        return;
      }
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
        _showStatusToast(resolved?.message ?? '所有已启用自定义音源均未能解析该曲目');
        return;
      }
      uri = resolved.url;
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
        final fileName = smbPath.split('/').where((e) => e.isNotEmpty).lastOrNull ?? 'track.flac';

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
      } else if (uri.startsWith('http://') || uri.startsWith('https://')) {
        Map<String, String>? headers;
        for (final s in _settings.librarySources) {
          if (s.id == song.sourceId && s.username.isNotEmpty) {
            final token = base64Encode(utf8.encode('${s.username}:${s.passwordOrToken}'));
            headers = {'Authorization': 'Basic $token'};
            break;
          }
        }
        await player.setUrl(uri, headers: headers);
      } else if (uri.startsWith('content://')) {
        await player.setAudioSource(AudioSource.uri(Uri.parse(uri)));
      } else {
        try {
          await player.setFilePath(uri);
        } catch (_) {
          final fallbackContentUri = song.onlineMeta?['contentUri']?.toString() ?? '';
          if (fallbackContentUri.startsWith('content://')) {
            await player.setAudioSource(AudioSource.uri(Uri.parse(fallbackContentUri)));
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
    } catch (e) {
      if (epoch != _loadEpoch || !mounted) return;
      _hasRealAudioSource = false;
      setState(() => _isPlaying = false);
      _showStatusToast('音频加载失败：$e');
    }
  }

  Future<void> _autoAdaptLyricsFor(SongInfo song) async {
    final adapted = await LyricsAdaptService.fetchLyricsForSong(
      song: song,
      config: _settings.lyrics,
    );
    if (!mounted || adapted == null || adapted.length < 4) return;
    final idx = _playlist.indexWhere((s) => s.id == song.id);
    final isEphemeral = _ephemeralPlayingSong?.id == song.id;
    if (idx == -1 && !isEphemeral) return;
    setState(() {
      if (isEphemeral) {
        _ephemeralPlayingSong = _ephemeralPlayingSong!.copyWith(lyrics: adapted);
      }
      if (idx != -1) {
        _playlist[idx] = _playlist[idx].copyWith(lyrics: adapted);
      }
      for (final list in _libraryCatalog.values) {
        final ci = list.indexWhere((s) => s.id == song.id);
        if (ci != -1) list[ci] = list[ci].copyWith(lyrics: adapted);
      }
      if (_currentSong?.id == song.id) {
        _activeLyricIndex = _findLyricIndexFor(_currentPosition);
      }
    });
    if (_settings.lyrics.cacheToLocal) {
      _persistState();
    }
    if (_currentSong?.id == song.id) {
      _refreshMoodAndPaletteForCurrentSong();
    }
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
        const int inSteps = 8;
        for (int i = 1; i <= inSteps; i++) {
          if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
          await player.setVolume((i / inSteps).clamp(0.0, 1.0));
          await Future<void>.delayed(const Duration(milliseconds: 32));
        }
      } catch (_) {
        try {
          await player.setVolume(1.0);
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
    if ((song.fileUri != null && song.fileUri!.isNotEmpty) || song.isSwitchableOnlineTrack) {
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
        const int inSteps = 8;
        for (int i = 1; i <= inSteps; i++) {
          if (!mounted || fadeEpoch != _volumeFadeEpoch) return;
          await player.setVolume((i / inSteps).clamp(0.0, 1.0));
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
            for (final e in saved.libraryCatalog.entries) e.key: List<SongInfo>.from(e.value),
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
      });
      _refreshMoodAndPaletteForCurrentSong();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _currentSong != null) {
          _scrollLyricsToIndex(0, animated: false);
        }
      });
    }
    _syncMediaNotification(force: true);

    // 真机安卓首次打开时一次性弹窗请求应用功能所需的全部运行时权限，随后自动扫描本机曲库
    if (!kIsWeb && Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_runFirstLaunchPermissionsAndAutoScan());
      unawaited(_checkGiteeUpdateOnLaunchIfNeeded());
    }
  }

  Future<void> _checkGiteeUpdateOnLaunchIfNeeded() async {
    final gitee = _settings.gitee;
    if (!gitee.autoCheckUpdateOnLaunch || !gitee.hasValidRepo) return;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    final res = await GiteeFeedbackUpdateService.checkLatestRelease(config: gitee);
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
    if ((_libraryCatalog[key]?.isNotEmpty ?? false) || _playlist.isNotEmpty) return;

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
    final basePal = MoodPalette.forMood(mood);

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
                _ephemeralPlayingSong = _ephemeralPlayingSong!.copyWith(coverUri: resolved);
              }
              if (idx >= 0) {
                _playlist[idx] = _playlist[idx].copyWith(coverUri: resolved);
              }
            });
            _persistState();
          }
        }
      }

      if (cover != null && cover.isNotEmpty && mounted && epoch == _paletteEpoch) {
        final coverPal = await MoodThemeEngine.extractPaletteForCover(
          coverUri: cover,
          mood: mood,
        );
        if (mounted && epoch == _paletteEpoch) {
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
    );
  }

  @override
  void dispose() {
    _smileSingleTapTimer?.cancel();
    if (_persistDebounce?.isActive ?? false) {
      _persistDebounce?.cancel();
      unawaited(_persistNow());
    }
    _toastTimer?.cancel();
    _mirrorController.dispose();
    _playbackTimer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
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
          song.duration <= Duration.zero) {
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
    if (key == 'fav') {
      final all = _collectAllKnownSongs();
      return all.where((s) => _favoriteSongIds.contains(s.id)).toList(growable: false);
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
    final keepIdx = prevId == null ? -1 : combined.indexWhere((s) => s.id == prevId);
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
  void _updateActiveLibraryKeys(List<String> nextKeys, {bool showToast = true}) {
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
    final keepIdx =
        prevPlaying == null ? -1 : combined.indexWhere((s) => s.id == prevPlaying.id);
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
        final src = _settings.librarySources.where((s) => s.id == sid).firstOrNull;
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
        final summary = cleanKeys.map(_settings.describeLibraryKeyName).join(' + ');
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
      _recordRecentlyPlayed(song);
    });
    _scrollLyricsToIndex(0, animated: false);
    _persistState();
    _refreshMoodAndPaletteForCurrentSong();
    _syncMediaNotification(force: true);
    unawaited(_loadAndPlaySong(song, autoPlay: true));
  }

  /// 双击微笑设置弹出的「自定义音源搜索」试听：默认绝不加入正在播放列表 `_playlist`
  void _playEphemeralSearchSong(SongInfo song) {
    setState(() {
      _ephemeralPlayingSong = song;
      _currentPosition = Duration.zero;
      _currentQuality = _settings.audio.defaultQuality;
      _activeLyricIndex = 0;
      _isPlaying = true;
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
    src.status = res.success ? SourceConnectionStatus.connected : SourceConnectionStatus.error;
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
      final localHint = src.type == LibrarySourceType.localPath ? ' · 已标记未下载到本地' : '';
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
    setState(() {
      _isPlaying = willPlay;
      if (willPlay) {
        _recordRecentlyPlayed(song);
      }
    });
    _persistState();
    _syncMediaNotification(force: true);

    if ((song.fileUri != null && song.fileUri!.isNotEmpty) || song.isSwitchableOnlineTrack) {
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
      unawaited(_loadAndPlaySong(song, autoPlay: _isPlaying, resumePosition: _currentPosition));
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
    _showStatusToast('播放模式：${mode.label}');
  }

  void _toggleFavorite() {
    final song = _currentSong;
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
            ? s.copyWith(onlineMeta: {...?s.onlineMeta, 'downloadedLocalPath': savedPath})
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
    final entries = <({String key, String label, int count, IconData icon, Color color})>[
      (
        key: 'fav',
        label: '收藏夹',
        count: _resolveSongsForLibraryKey('fav').length,
        icon: Icons.favorite_rounded,
        color: const Color(0xFFFF5C8A),
      ),
    ];

    for (final pl in _settings.customPlaylists) {
      entries.add((
        key: 'pl:${pl.id}',
        label: pl.name,
        count: pl.tracks.length,
        icon: Icons.queue_music_rounded,
        color: const Color(0xFF3BF58A),
      ));
    }

    for (final p in _settings.platforms) {
      final key = 'plat:${p.id}';
      final cnt = _libraryCatalog[key]?.length ?? (p.isConnected ? p.importedCount : 0);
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
          final entries = _buildAvailablePlaylistSourceEntries();
          final activeKeys = _settings.activeLibraryKeys;

          void applyKeys(List<String> next) {
            _updateActiveLibraryKeys(next, showToast: false);
            setModalState(() {});
            onOuterRefresh();
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(mctx).height * 0.74),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.layers_rounded, color: Color(0xFF3BF58A), size: 20),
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
                            applyKeys(nonEmpty.isNotEmpty ? nonEmpty : [entries.first.key]);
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
                      '可自由勾选收藏夹、多个自定义歌单、多个第三方平台及本地/NAS曲库组合显示；点击右侧「仅看」则单独显示该项',
                      style: TextStyle(color: Colors.white60, fontSize: 11.5, height: 1.35),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: entries.length,
                        itemBuilder: (context, idx) {
                          final item = entries[idx];
                          final checked = activeKeys.contains(item.key);
                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              final next = List<String>.from(activeKeys);
                              if (checked) {
                                next.remove(item.key);
                              } else {
                                next.add(item.key);
                              }
                              applyKeys(next);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: checked,
                                    activeColor: const Color(0xFF00C83C),
                                    checkColor: Colors.white,
                                    side: const BorderSide(color: Colors.white54),
                                    visualDensity: VisualDensity.compact,
                                    onChanged: (_) {
                                      HapticFeedback.selectionClick();
                                      final next = List<String>.from(activeKeys);
                                      if (checked) {
                                        next.remove(item.key);
                                      } else {
                                        next.add(item.key);
                                      }
                                      applyKeys(next);
                                    },
                                  ),
                                  Icon(item.icon, color: item.color, size: 19),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      '${item.label} (${item.count} 首)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: checked ? const Color(0xFF3BF58A) : Colors.white,
                                        fontSize: 13.5,
                                        fontWeight: checked ? FontWeight.w700 : FontWeight.w500,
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
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      applyKeys([item.key]);
                                      Navigator.of(mctx).pop();
                                    },
                                    child: const Text(
                                      '仅看',
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00C83C)),
                        onPressed: () => Navigator.of(mctx).pop(),
                        child: Text(
                          '确定（组合共 ${_playlist.length} 首曲目）',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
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
            final sheetHeight = (MediaQuery.sizeOf(ctx).height * 0.74).clamp(380.0, 720.0);
            final current = _currentSong;
            final sourceEntries = _buildAvailablePlaylistSourceEntries();
            final activeKeys = _settings.activeLibraryKeys;
            final multiMode = _settings.playlistMultiCombineMode;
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
                              backgroundColor: const Color(0xFF00C83C).withValues(alpha: 0.16),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () => _openPlaylistMultiCombineDialog(
                              ctx,
                              () {
                                if (ctx.mounted) setSheetState(() {});
                              },
                            ),
                            icon: const Icon(Icons.layers_rounded, size: 15),
                            label: Text(
                              activeKeys.length > 1
                                  ? '多库组合(${activeKeys.length})'
                                  : '组合曲库',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // 收藏夹 / 自定义歌单 / 第三方平台 / 曲库源 快捷单选或多选组合胶囊栏
                      SizedBox(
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
                                    _settings.playlistMultiCombineMode = !multiMode;
                                  });
                                  setSheetState(() {});
                                  _persistState();
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: const Color(0xFF3BF58A).withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        multiMode
                                            ? Icons.checklist_rounded
                                            : Icons.radio_button_checked_rounded,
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
                              final isSelected = activeKeys.contains(entry.key);
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    List<String> next;
                                    if (multiMode) {
                                      next = List<String>.from(activeKeys);
                                      if (isSelected) {
                                        next.remove(entry.key);
                                      } else {
                                        next.add(entry.key);
                                      }
                                    } else {
                                      next = [entry.key];
                                    }
                                    _updateActiveLibraryKeys(next, showToast: false);
                                    setSheetState(() {});
                                  },
                                  onLongPress: () {
                                    // 长按任意胶囊快捷单独显示该收藏夹/歌单/曲库
                                    HapticFeedback.mediumImpact();
                                    _updateActiveLibraryKeys([entry.key], showToast: false);
                                    setSheetState(() {});
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFF00C83C)
                                          : Colors.white.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: isSelected
                                            ? const Color(0xFF3BF58A)
                                            : Colors.white.withValues(alpha: 0.16),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isSelected ? Icons.check_rounded : entry.icon,
                                          size: 13,
                                          color: isSelected ? Colors.white : entry.color,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          '${entry.label} (${entry.count})',
                                          style: TextStyle(
                                            color: isSelected ? Colors.white : Colors.white70,
                                            fontSize: 11.5,
                                            fontWeight:
                                                isSelected ? FontWeight.w700 : FontWeight.w500,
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

                      if (current != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.dns_outlined, color: Color(0xFF3BF58A), size: 15),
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
                                  activeKeys.isEmpty ? '暂未勾选任何歌单或曲库' : '当前所选歌单/曲库为空',
                                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  '可点击上方「收藏夹 / 歌单 / 平台」胶囊勾选组合，或前往设置导入曲库',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.white54, fontSize: 12),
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
                                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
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
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (listScrollCtrl.hasClients) {
                                    final double target = playingIdxInList * rowExtent -
                                        (listBox.maxHeight - rowExtent) * 0.5;
                                    listScrollCtrl.jumpTo(
                                      target.clamp(0.0, listScrollCtrl.position.maxScrollExtent),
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
                                  final isFav = _favoriteSongIds.contains(song.id);
                                  final srcTag = shortSongSourceTag(song, _settings);
                                  final fmtLabel =
                                      (song.formatCode != null && song.formatCode != srcTag)
                                          ? song.formatCode!
                                          : song.quality.badgeLabel;
                                  final showUndownloaded =
                                      _settings.shouldShowLocalUndownloadedFor(song);
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: Icon(
                                      selected
                                          ? Icons.equalizer_rounded
                                          : Icons.music_note_rounded,
                                      color:
                                          selected ? const Color(0xFF00E03C) : Colors.white54,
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
                                              fontWeight:
                                                  selected ? FontWeight.w700 : FontWeight.w500,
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
                                              borderRadius: BorderRadius.circular(6),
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
                                          MockMusicData.formatTrackDuration(song),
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
                                            await _triggerSongDownload(song, dialogContext: ctx);
                                            if (ctx.mounted) setSheetState(() {});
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
                                        _recordRecentlyPlayed(song);
                                      });
                                      setSheetState(() {});
                                      _scrollLyricsToIndex(0, animated: false);
                                      _persistState();
                                      _refreshMoodAndPaletteForCurrentSong();
                                      unawaited(_loadAndPlaySong(song, autoPlay: true));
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
              final found = _collectAllKnownSongs().where((s) => s.id == songId).firstOrNull;
              if (found != null) _rememberFavoriteSongObject(found);
            }
            if (_settings.isLibraryKeySelected('fav')) {
              _refreshActivePlaylistInPlace();
            }
          });
          _persistState();
        },
        onClearRecentlyPlayed: () {
          setState(() => _recentlyPlayed.clear());
          _persistState();
        },
        onSettingsChanged: () {
          setState(() {
            _refreshActivePlaylistInPlace();
          });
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
              final remaining = List<String>.from(_settings.activeLibraryKeys)..remove(key);
              if (remaining.isEmpty) remaining.add('src:src_local_default');
              _settings.activeLibraryKeys
                ..clear()
                ..addAll(remaining);
              _refreshActivePlaylistInPlace();
            }
          });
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
          for (final e in _libraryCatalog.entries) e.key: List<SongInfo>.from(e.value),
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
          for (final e in restored.libraryCatalog.entries) e.key: List<SongInfo>.from(e.value),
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
      _songIndex = _playlist.isEmpty ? 0 : restored.songIndex.clamp(0, _playlist.length - 1);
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

  /// 右下角（或镜像左下角）微笑设置区：单击进入设置，双击弹出自定义音源搜索界面
  void _handleSmileCornerTap() {
    final now = DateTime.now();
    if (_lastSmileTapAt != null && now.difference(_lastSmileTapAt!).inMilliseconds <= 260) {
      _smileSingleTapTimer?.cancel();
      _lastSmileTapAt = null;
      HapticFeedback.mediumImpact();
      _openCustomSourceSearchSheet();
      return;
    }
    _lastSmileTapAt = now;
    _smileSingleTapTimer?.cancel();
    _smileSingleTapTimer = Timer(const Duration(milliseconds: 240), () {
      _lastSmileTapAt = null;
      if (mounted && !_isModalSheetOpen) {
        _openSettingsSheet();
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

  void _openSettingsSheet() {
    setState(() => _isModalSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SettingsSheet(
        settings: _settings,
        currentSong: _currentSong,
        favoriteSongIds: _favoriteSongIds,
        getPlatformSongs: (pid) =>
            List<SongInfo>.unmodifiable(_libraryCatalog['plat:$pid'] ?? const <SongInfo>[]),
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
          _persistState();
        },
        onDownloadSong: (song, dialogCtx) =>
            _triggerSongDownload(song, dialogContext: dialogCtx),
        onSettingsChanged: () {
          setState(() {
            _currentQuality = _settings.audio.defaultQuality;
            _activeLyricIndex = _findLyricIndexFor(_currentPosition);
            if (_isMirrored != _settings.isBottomLayoutMirrored) {
              _isMirrored = _settings.isBottomLayoutMirrored;
              _mirrorController.animateTo(
                _isMirrored ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeInOutCubic,
              );
            }
          });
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
          final fresh = songs.where((s) => existing.add(s.id)).toList(growable: false);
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
          final detailSuffix = (diffDetail != null && diffDetail.isNotEmpty) ? '（$diffDetail）' : '';
          _showStatusToast(
            '已切换至${platform.name}曲库：导入 ${songs.length} 首（新增 ${fresh.length} 首，共 $platformTotal 首）$detailSuffix',
          );
          return platformTotal;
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
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        // 禁止软键盘弹出时挤压重排 5 层主界面画布，彻底消除调起输入法掉帧卡顿
        resizeToAvoidBottomInset: false,
        backgroundColor: const Color(0xFFEAF2F8),
        body: LayoutBuilder(
          builder: (context, constraints) {
            // 全尺寸自适应铺满整个可用窗口（兼容所有比例安卓手机、自由小窗、分屏、折叠屏与平板），彻底消除左右黑条
            return _buildPlayerStack(Size(constraints.maxWidth, constraints.maxHeight));
          },
        ),
      ),
    );
  }

  bool _isPointOnControlButton(Offset pos, IslandLayoutMetrics m) {
    final ringR = 222.0 * m.scale;
    if ((pos - m.mainPlayCenter).distance <= ringR * 1.04) return true;
    if ((pos - m.prevTrackCenter).distance <= m.prevButtonR * 1.18) return true;
    if ((pos - m.nextTrackCenter).distance <= m.nextButtonR * 1.18) return true;
    if ((pos - m.qualityCenter).distance <= m.qualityButtonR * 1.22) return true;
    if ((pos - m.loopModeCenter).distance <= m.loopButtonR * 1.22) return true;
    if ((pos - m.playlistCenter).distance <= m.playlistButtonR * 1.22) return true;
    if ((pos - m.profileCenter).distance <= m.profileButtonR * 1.18) return true;
    if ((pos - m.favoriteCenter).distance <= m.favoriteButtonR * 1.22) return true;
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

  void _handleStackPointerDown(PointerDownEvent e, IslandLayoutMetrics currentMetrics) {
    if (_isModalSheetOpen || _activePopover != _ActiveTopPopover.none) {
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

  void _handleStackPointerUp(PointerUpEvent e, IslandLayoutMetrics currentMetrics) {
    final downPos = _pointerDownPos;
    final downAt = _pointerDownAt;
    _pointerDownPos = null;
    _pointerDownAt = null;
    if (downPos == null || downAt == null) return;
    if (_isModalSheetOpen || _activePopover != _ActiveTopPopover.none || _isDraggingLyrics) return;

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
                  fit: StackFit.expand,
                  children: [
                    // 1. BackgroundLayer：封面背景 / 6 套内置情绪插画背景 + 底部情绪柔雾渐变
                    RepaintBoundary(
                      child: MoodSceneBackground(
                        metrics: activeMetrics,
                        palette: palette,
                        useCoverAsBackground: _settings.useCoverAsBackground,
                        coverUri: _currentSong?.coverUri,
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
                              ? (1.0 - math.sin(mirrorT * math.pi) * 0.72).clamp(0.25, 1.0)
                              : 1.0,
                          child: BubblePathAnimator(
                            metrics: activeMetrics,
                            isPlaying: _isPlaying,
                            bubbleTint: palette.bubbleTint,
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
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildFloatingStatusToast(IslandLayoutMetrics metrics, MoodPalette palette) {
    final s = metrics.scale;
    final topY = metrics.mapSvgPoint(0, -188.0).dy.clamp(92.0, metrics.size.height * 0.62);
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
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: palette.mainGrooveGradient.first.withValues(alpha: 0.88),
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

  Widget _buildTopPopoverOverlay(IslandLayoutMetrics metrics, MoodPalette palette) {
    final isQuality = _activePopover == _ActiveTopPopover.quality;
    final song = _currentSong;
    const double popWidth = 186.0;

    final double anchorBottom = isQuality
        ? (metrics.size.height - (metrics.qualityCenter.dy - metrics.qualityButtonR - 10))
        : (metrics.size.height - (metrics.loopModeCenter.dy - metrics.loopButtonR - 10));

    final double anchorLeft = isQuality
        ? (metrics.qualityCenter.dx - popWidth / 2).clamp(12.0, metrics.size.width - popWidth - 12.0)
        : (metrics.loopModeCenter.dx - popWidth / 2)
            .clamp(12.0, metrics.size.width - popWidth - 12.0);

    return Positioned.fill(
      child: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => setState(() => _activePopover = _ActiveTopPopover.none),
            child: const SizedBox.expand(),
          ),
          Positioned(
            left: anchorLeft,
            bottom: anchorBottom.clamp(16.0, metrics.size.height - 160.0),
            width: popWidth,
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: palette.mainGrooveGradient.first.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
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
              Icon(Icons.lock_outline_rounded, color: palette.accentLightColor, size: 15),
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
            style: TextStyle(color: palette.accentLightColor, fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          const Text(
            '本地/固定格式文件已自动匹配真实音质，不可手动切换',
            style: TextStyle(color: Colors.white60, fontSize: 10.5, height: 1.3),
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
              color: active ? palette.accentColor.withValues(alpha: 0.24) : Colors.transparent,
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
                    style: const TextStyle(color: Colors.white60, fontSize: 10.5),
                  ),
                ),
                if (active) Icon(Icons.check_rounded, color: palette.accentLightColor, size: 15),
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
              color: active ? palette.accentColor.withValues(alpha: 0.24) : Colors.transparent,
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
                if (active) Icon(Icons.check_rounded, color: palette.accentLightColor, size: 15),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildLyricsAndHeaderLayer(IslandLayoutMetrics metrics, MoodPalette palette) {
    final s = metrics.scale;
    // 将歌词区底部锚定在异型控制岛上方，同时对小窗/分屏/矮屏做安全夹逼，避免覆盖控制岛或压没歌名
    final double rawBottomY = metrics.mapSvgPoint(0, -72.0).dy;
    final double lyricsAreaBottomY =
        rawBottomY.clamp(metrics.size.height * 0.40, metrics.size.height * 0.74);
    // 根据上方可用高度自动压缩顶部留白：小窗/分屏紧凑舒展，长屏(20:9/21:9)保持原比例
    final double vCompact =
        (lyricsAreaBottomY / math.max(1.0, metrics.size.width * 1.16)).clamp(0.16, 1.05);

    // 自适应高对比度排版配色：极浅纯白底自动切换深墨蓝，其余彩色/深色/风景封面统一使用通透高亮白层次 + 双重电影感阴影
    final bool useDarkInk = palette.isVeryLightBackdrop;
    final Color headerPrimary = useDarkInk ? const Color(0xFF14263B) : Colors.white;
    final Color headerSecondary = useDarkInk
        ? const Color(0xFF14263B).withValues(alpha: 0.80)
        : Colors.white.withValues(alpha: 0.90);
    final List<Shadow> headerShadows = useDarkInk
        ? const [Shadow(color: Color(0x66FFFFFF), blurRadius: 8, offset: Offset(0, 1))]
        : const [
            Shadow(color: Color(0x8807101C), blurRadius: 12, offset: Offset(0, 2)),
            Shadow(color: Color(0x55000000), blurRadius: 3, offset: Offset(0, 1)),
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
                                    color: Color(0x45123859),
                                    blurRadius: 10,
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
                                color: const Color(0xFF1F3C56).withValues(alpha: 0.70),
                                fontSize: (32 * s).clamp(11.5, 14.0),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    // 歌词放大 0.5 倍（1.5x），小窗矮屏按 3 行自适应，标准屏精准展示 5 行
                    final double visibleLines = lyricBox.maxHeight < 150.0 ? 3.0 : 5.0;
                    final double preferredExtent = (128.0 * s).clamp(32.0, 58.0);
                    final double maxFitExtent =
                        (lyricBox.maxHeight / visibleLines).clamp(24.0, 62.0);
                    final double itemExtent = math.min(preferredExtent, maxFitExtent);

                    if ((_lyricItemExtent - itemExtent).abs() > 0.5) {
                      _lyricItemExtent = itemExtent;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!_isDraggingLyrics) {
                          _scrollLyricsToIndex(_activeLyricIndex, animated: false);
                        }
                      });
                    }
                    final double viewportHeight = math.min(lyricBox.maxHeight, itemExtent * 5.0);
                    final double baseMax = math.max(16.5, itemExtent * 0.58);
                    final double activeMax = math.max(21.0, itemExtent * 0.72);
                    final int displayIndex = _isDraggingLyrics
                        ? (_previewLyricIndex ?? _activeLyricIndex)
                        : _activeLyricIndex;
                    final Duration previewTimestamp = (_isDraggingLyrics &&
                            _previewLyricIndex != null &&
                            _previewLyricIndex! >= 0 &&
                            _previewLyricIndex! < activeSong.lyrics.length)
                        ? activeSong.lyrics[_previewLyricIndex!].timestamp
                        : _currentPosition;

                    void finishLongPressLyricSeek() {
                      if (!_isDraggingLyrics) return;
                      final int maxIdx = activeSong.lyrics.length - 1;
                      final int targetIdx =
                          (_previewLyricIndex ?? _lyricLongPressStartIndex).clamp(0, maxIdx);
                      final Duration targetPos = activeSong.lyrics[targetIdx].timestamp;

                      // 若松手时进度仍停留在开始长按拖动时的原进度，则不做任何进度切换与音量过渡效果
                      final bool unchanged = targetIdx == _lyricLongPressStartIndex ||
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
                      unawaited(_seekWithVolumeCrossFade(activeSong, targetPos, targetIdx));
                    }

                    return Align(
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        height: viewportHeight,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // 歌词区域：点击/短触无任何事件，仅支持长按滑动后松手触发音量渐变切换进度
                            GestureDetector(
                              key: const ValueKey('lyrics_long_press_detector'),
                              behavior: HitTestBehavior.opaque,
                              onLongPressStart: (details) {
                                HapticFeedback.mediumImpact();
                                _lyricLongPressStartIndex = _activeLyricIndex;
                                _lyricLongPressStartSongPos = _currentPosition;
                                _lyricLongPressStartGlobalY = details.globalPosition.dy;
                                _lyricLongPressStartScrollOffset = _lyricsController.hasClients
                                    ? _lyricsController.offset
                                    : (_activeLyricIndex * itemExtent);
                                setState(() {
                                  _isDraggingLyrics = true;
                                  _previewLyricIndex = _activeLyricIndex;
                                });
                              },
                              onLongPressMoveUpdate: (details) {
                                if (!_isDraggingLyrics ||
                                    !_lyricsController.hasClients ||
                                    _lyricItemExtent <= 0) {
                                  return;
                                }
                                final double dy =
                                    details.globalPosition.dy - _lyricLongPressStartGlobalY;
                                final double nextOffset = (_lyricLongPressStartScrollOffset - dy)
                                    .clamp(0.0, _lyricsController.position.maxScrollExtent);
                                _lyricsController.jumpTo(nextOffset);
                                final int maxIdx = activeSong.lyrics.length - 1;
                                final int candidate =
                                    (nextOffset / _lyricItemExtent).round().clamp(0, maxIdx);
                                if (candidate != _previewLyricIndex) {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _previewLyricIndex = candidate;
                                  });
                                }
                              },
                              onLongPressEnd: (_) => finishLongPressLyricSeek(),
                              onLongPressCancel: finishLongPressLyricSeek,
                              child: ShaderMask(
                                shaderCallback: (bounds) => const LinearGradient(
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
                                  padding: EdgeInsets.symmetric(vertical: itemExtent * 2.0),
                                  itemExtent: itemExtent,
                                  itemCount: activeSong.lyrics.length,
                                  itemBuilder: (context, index) {
                                      final line = activeSong.lyrics[index];
                                      final dist = (index - displayIndex).abs();
                                      final isCurrent = dist == 0;
                                      final double baseFontSize = (54.0 * s).clamp(16.5, baseMax);
                                      final double activeFontSize =
                                          (68.0 * s).clamp(21.0, activeMax);

                                      // 专业级自适应歌词色彩层次：
                                      // 彩色/复杂/深色封面 -> 纯白高亮 (100%) + 柔色珠白邻行 (84%) + 淡白外行 (60%) + 双重深色对比投影
                                      // 极浅纯白极简封面 -> 深墨蓝高亮 (100%) + 深灰蓝邻行 (78%) + 柔灰蓝外行 (54%) + 柔白光晕
                                      final Color textColor;
                                      final List<Shadow> textShadows;
                                      if (useDarkInk) {
                                        final double a = switch (dist) {
                                          0 => 1.0,
                                          1 => 0.78,
                                          _ => 0.54,
                                        };
                                        textColor = const Color(0xFF14263B).withValues(alpha: a);
                                        textShadows = const [
                                          Shadow(
                                            color: Color(0x99FFFFFF),
                                            blurRadius: 8,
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
                                          0 => Colors.white,
                                          1 => pearl.withValues(alpha: 0.84),
                                          _ => Colors.white.withValues(alpha: 0.60),
                                        };
                                        textShadows = switch (dist) {
                                          0 => const [
                                              Shadow(
                                                color: Color(0xAA07101C),
                                                blurRadius: 14,
                                                offset: Offset(0, 2),
                                              ),
                                              Shadow(
                                                color: Color(0x78000000),
                                                blurRadius: 3.5,
                                                offset: Offset(0, 1),
                                              ),
                                            ],
                                          1 => const [
                                              Shadow(
                                                color: Color(0x9407101C),
                                                blurRadius: 10,
                                                offset: Offset(0, 1.5),
                                              ),
                                              Shadow(
                                                color: Color(0x66000000),
                                                blurRadius: 2.5,
                                                offset: Offset(0, 1),
                                              ),
                                            ],
                                          _ => const [
                                              Shadow(
                                                color: Color(0x7A07101C),
                                                blurRadius: 8,
                                                offset: Offset(0, 1.2),
                                              ),
                                              Shadow(
                                                color: Color(0x52000000),
                                                blurRadius: 2.0,
                                                offset: Offset(0, 1),
                                              ),
                                            ],
                                        };
                                      }

                                      // 歌词区仅支持上下拖动滚动调整进度，不响应点击/双击
                                      return SizedBox.expand(
                                        child: Center(
                                          child: Padding(
                                            padding: EdgeInsets.symmetric(horizontal: 12 * s),
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.center,
                                              child: AnimatedScale(
                                                scale: isCurrent ? 1.08 : 1.0,
                                                duration: const Duration(milliseconds: 200),
                                                curve: Curves.easeOutCubic,
                                                child: AnimatedDefaultTextStyle(
                                                  duration: const Duration(milliseconds: 200),
                                                  curve: Curves.easeOut,
                                                  style: TextStyle(
                                                    color: textColor,
                                                    fontSize:
                                                        isCurrent ? activeFontSize : baseFontSize,
                                                    fontWeight: isCurrent
                                                        ? FontWeight.w700
                                                        : FontWeight.w500,
                                                    shadows: textShadows,
                                                  ),
                                                  child: Text(
                                                    line.text,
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
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: palette.mainGrooveGradient.first
                                          .withValues(alpha: 0.82),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: palette.accentLightColor.withValues(alpha: 0.55),
                                      ),
                                    ),
                                    child: Text(
                                      MockMusicData.formatDuration(previewTimestamp),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: [FontFeature.tabularFigures()],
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
    final double islandAlpha =
        isSwapping ? (1.0 - math.pow(waveSin, 2.2).toDouble() * 0.48).clamp(0.45, 1.0) : 1.0;

    // IP 角色沿前景弧线优雅跃迁并平滑转身面向内侧
    final charT = _stagedCurve(mirrorT, 0.04, 0.92);
    final leftRect = leftMetrics.characterSlotRect;
    final rightRect = rightMetrics.characterSlotRect;
    final curCenter = _arcLerp(leftRect.center, rightRect.center, charT, 34.0 * s);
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
                          painter: CharacterZonePainter(activeMetrics, palette: palette),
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
                          child: _buildCharacterContent(activeMetrics, palette),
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
                            child: _buildCharacterContent(activeMetrics, palette),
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

  Widget _buildCharacterContent(IslandLayoutMetrics metrics, MoodPalette palette) {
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
      child: widget.characterSlot ??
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
    final double baseAlpha =
        isSwapping ? (1.0 - math.pow(waveSin, 2.2).toDouble() * 0.45).clamp(0.48, 1.0) : 1.0;
    final double smileSweepScale =
        isSwapping ? (1.0 - waveSin * 0.85).clamp(0.12, 1.0) : 1.0;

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
        body = Transform.rotate(angle: t * math.pi * 2 * spinTurns, child: body);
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
                    child: CustomPaint(
                      painter: ControlIslandsPainter(
                        activeMetrics,
                        palette: palette,
                        smileSweepScale: smileSweepScale,
                      ),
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
                _updatePosition(Duration(milliseconds: ms), animateLyrics: false);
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
                  type: _isPlaying ? PlayerVectorIconType.pause : PlayerVectorIconType.play,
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
              onTap: _openPlaylistSheet,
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
              onTap: _toggleFavorite,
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

    void drawArcTrail(Offset a, Offset b, double liftY, Color color, double width) {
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
