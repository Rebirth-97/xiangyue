import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';

typedef MediaNotificationActionHandler = void Function(String action, Duration? seekPosition);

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
  });

  final String songId;
  final String title;
  final String artist;
  final String coverUri;
  final String audioUri;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;

  factory MediaNotificationPayload.fromSong({
    required SongInfo song,
    required bool isPlaying,
    required Duration position,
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
    );
  }

  /// 启动待机时的默认通知卡片（尚无曲目或等待播放时也立即在通知栏显示 UI 与状态栏图标）
  factory MediaNotificationPayload.idle() => const MediaNotificationPayload(
        songId: 'xiangyue_idle',
        title: '享乐 · 享受音乐',
        artist: '点击选择曲目或导入曲库开始聆听',
        coverUri: '',
        audioUri: '',
        isPlaying: false,
        positionMs: 0,
        durationMs: 0,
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
      };
}

/// 《享乐》系统通知栏媒体播放控制桥接服务（Android 原生 MediaSession / MediaStyle）
class MediaNotificationService {
  MediaNotificationService._();

  static final MediaNotificationService instance = MediaNotificationService._();
  static const MethodChannel _channel = MethodChannel('com.xiangyue.music/media_notification');

  MediaNotificationActionHandler? _handler;
  bool _initialized = false;
  String? _lastSignature;

  bool get _isSupportedPlatform {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  void init(MediaNotificationActionHandler handler) {
    _handler = handler;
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
      }
      return null;
    });
  }

  Future<void> updatePlayback({
    required SongInfo song,
    required bool isPlaying,
    required Duration position,
    bool force = false,
  }) async {
    if (!_isSupportedPlatform) return;
    final payload = MediaNotificationPayload.fromSong(
      song: song,
      isPlaying: isPlaying,
      position: position,
    );
    final signature =
        '${payload.songId}|${payload.isPlaying}|${payload.durationMs}|${payload.coverUri}';
    if (!force && signature == _lastSignature) return;
    _lastSignature = signature;
    try {
      await _channel.invokeMethod<bool>('updatePlayback', payload.toChannelArgs());
    } catch (_) {}
  }

  Future<void> showIdle({bool force = false}) async {
    if (!_isSupportedPlatform) return;
    final payload = MediaNotificationPayload.idle();
    final signature = '${payload.songId}|false|0|';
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
