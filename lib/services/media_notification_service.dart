import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';

typedef MediaNotificationActionHandler = void Function(String action, Duration? seekPosition);
typedef DesktopLyricsActionHandler = void Function(String action, dynamic value);

/// 系统通知栏媒体播放卡片数据载体（便于单元测试与跨层传参）
class MediaNotificationPayload {
  const MediaNotificationPayload({
    required this.songId,
    required this.title,
    required this.artist,
    required this.coverUri,
    required this.audioUri,
    required this.isPlaying,
    required this.positionMs,
    required this.durationMs,
    this.loopMode = 'sequence',
    this.desktopLyricsEnabled = false,
  });

  final String songId;
  final String title;
  final String artist;
  final String coverUri;
  final String audioUri;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final String loopMode;
  final bool desktopLyricsEnabled;

  factory MediaNotificationPayload.fromSong({
    required SongInfo song,
    required bool isPlaying,
    required Duration position,
    String loopMode = 'sequence',
    bool desktopLyricsEnabled = false,
  }) {
    final durMs = song.duration.inMilliseconds > 0 ? song.duration.inMilliseconds : 0;
    final posMs = durMs > 0
        ? position.inMilliseconds.clamp(0, durMs)
        : position.inMilliseconds.clamp(0, 1 << 30);
    return MediaNotificationPayload(
      songId: song.id,
      title: song.title.trim().isNotEmpty ? song.title.trim() : '享乐',
      artist: song.artist.trim(),
      coverUri: (song.coverUri ?? '').trim(),
      audioUri: (song.fileUri ?? '').trim(),
      isPlaying: isPlaying,
      positionMs: posMs,
      durationMs: durMs,
      loopMode: loopMode,
      desktopLyricsEnabled: desktopLyricsEnabled,
    );
  }

  /// 启动待机时的默认通知卡片（尚无曲目或等待播放时也立即在通知栏显示 UI 与状态栏图标）
  factory MediaNotificationPayload.idle({
    String loopMode = 'sequence',
    bool desktopLyricsEnabled = false,
  }) => MediaNotificationPayload(
        songId: 'xiangyue_idle',
        title: '享乐 · 享受音乐',
        artist: '点击选择曲目或导入曲库开始聆听',
        coverUri: '',
        audioUri: '',
        isPlaying: false,
        positionMs: 0,
        durationMs: 0,
        loopMode: loopMode,
        desktopLyricsEnabled: desktopLyricsEnabled,
      );

  Map<String, dynamic> toChannelArgs() => <String, dynamic>{
        'songId': songId,
        'title': title,
        'artist': artist,
        'coverUri': coverUri,
        'audioUri': audioUri,
        'isPlaying': isPlaying,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'loopMode': loopMode,
        'desktopLyricsEnabled': desktopLyricsEnabled,
      };
}

/// 《享乐》系统通知栏媒体播放控制桥接服务（Android 原生 MediaSession / MediaStyle）
class MediaNotificationService {
  MediaNotificationService._();

  static final MediaNotificationService instance = MediaNotificationService._();
  static const MethodChannel _channel = MethodChannel('com.xiangyue.music/media_notification');

  MediaNotificationActionHandler? _handler;
  DesktopLyricsActionHandler? _desktopLyricsHandler;
  bool _initialized = false;
  String? _lastSignature;
  String? _lastLyricSignature;

  bool get _isSupportedPlatform {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  void init(
    MediaNotificationActionHandler handler, {
    DesktopLyricsActionHandler? onDesktopLyricsAction,
  }) {
    _handler = handler;
    if (onDesktopLyricsAction != null) {
      _desktopLyricsHandler = onDesktopLyricsAction;
    }
    if (_initialized || !_isSupportedPlatform) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onMediaAction') {
        final args = call.arguments;
        if (args is Map) {
          final action = (args['action'] ?? '').toString();
          final rawPos = args['positionMs'];
          final posMs = rawPos is num ? rawPos.toInt() : null;
          _handler?.call(
            action,
            posMs != null ? Duration(milliseconds: posMs) : null,
          );
        }
      } else if (call.method == 'onDesktopLyricsAction') {
        final args = call.arguments;
        if (args is Map) {
          final action = (args['action'] ?? '').toString();
          _desktopLyricsHandler?.call(action, args['value']);
        }
      }
      return null;
    });
  }

  void setDesktopLyricsActionHandler(DesktopLyricsActionHandler? handler) {
    _desktopLyricsHandler = handler;
  }

  Future<bool> checkOverlayPermission() async {
    if (!_isSupportedPlatform) return true;
    try {
      return (await _channel.invokeMethod<bool>('checkOverlayPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestOverlayPermission() async {
    if (!_isSupportedPlatform) return false;
    try {
      return (await _channel.invokeMethod<bool>('requestOverlayPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateDesktopLyricsConfig({
    required bool enabled,
    required bool locked,
    required double fontSize,
    required bool dualLine,
    String style = 'mv_dual',
    int lineCount = 2,
    double widthPercent = 0.92,
    double heightDp = 0.0,
    int highlightColor = 0xFF3BF58A,
    int normalColor = 0xFFE8F4FF,
    int bgColor = 0xFF102036,
    double bgOpacity = 0.78,
  }) async {
    if (!_isSupportedPlatform) return true;
    try {
      return (await _channel.invokeMethod<bool>(
            'updateDesktopLyricsConfig',
            <String, dynamic>{
              'enabled': enabled,
              'locked': locked,
              'fontSize': fontSize,
              'dualLine': dualLine,
              'style': style,
              'lineCount': lineCount,
              'widthPercent': widthPercent,
              'heightDp': heightDp,
              'highlightColor': highlightColor,
              'normalColor': normalColor,
              'bgColor': bgColor,
              'bgOpacity': bgOpacity,
            },
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> updateLyricBroadcast({
    required String primary,
    required String secondary,
    List<String> lines = const [],
    int activeIndex = 0,
    required String title,
    required String artist,
    required bool isPlaying,
    required bool bluetoothLyricsEnabled,
    required bool desktopLyricsEnabled,
    bool force = false,
  }) async {
    if (!_isSupportedPlatform) return;
    final sig =
        '$primary|$secondary|${lines.join('\u0001')}|$activeIndex|$title|$artist|$isPlaying|$bluetoothLyricsEnabled|$desktopLyricsEnabled';
    if (!force && sig == _lastLyricSignature) return;
    _lastLyricSignature = sig;
    try {
      await _channel.invokeMethod<bool>(
        'updateLyricBroadcast',
        <String, dynamic>{
          'primary': primary,
          'secondary': secondary,
          'lines': lines,
          'activeIndex': activeIndex,
          'title': title,
          'artist': artist,
          'isPlaying': isPlaying,
          'bluetoothLyricsEnabled': bluetoothLyricsEnabled,
          'desktopLyricsEnabled': desktopLyricsEnabled,
        },
      );
    } catch (_) {}
  }

  Future<void> updatePlayback({
    required SongInfo song,
    required bool isPlaying,
    required Duration position,
    String loopMode = 'sequence',
    bool desktopLyricsEnabled = false,
    bool force = false,
  }) async {
    if (!_isSupportedPlatform) return;
    final payload = MediaNotificationPayload.fromSong(
      song: song,
      isPlaying: isPlaying,
      position: position,
      loopMode: loopMode,
      desktopLyricsEnabled: desktopLyricsEnabled,
    );
    final signature =
        '${payload.songId}|${payload.isPlaying}|${payload.durationMs}|${payload.coverUri}|${payload.loopMode}|${payload.desktopLyricsEnabled}';
    if (!force && signature == _lastSignature) return;
    _lastSignature = signature;
    try {
      await _channel.invokeMethod<bool>('updatePlayback', payload.toChannelArgs());
    } catch (_) {}
  }

  Future<void> showIdle({
    String loopMode = 'sequence',
    bool desktopLyricsEnabled = false,
    bool force = false,
  }) async {
    if (!_isSupportedPlatform) return;
    final payload = MediaNotificationPayload.idle(
      loopMode: loopMode,
      desktopLyricsEnabled: desktopLyricsEnabled,
    );
    final signature = '${payload.songId}|false|0||$loopMode|$desktopLyricsEnabled';
    if (!force && signature == _lastSignature) return;
    _lastSignature = signature;
    try {
      await _channel.invokeMethod<bool>('updatePlayback', payload.toChannelArgs());
    } catch (_) {}
  }

  Future<void> clear() async {
    _lastSignature = null;
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('clear');
    } catch (_) {}
  }
}
