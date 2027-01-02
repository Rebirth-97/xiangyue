import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song_recognition_models.dart';

export '../models/song_recognition_models.dart';

/// 《享乐》听歌识曲与本机悬浮音频识别服务（Android 原生桥接）
class SongRecognitionService {
  SongRecognitionService._() {
    _initChannelHandler();
  }

  static final SongRecognitionService instance = SongRecognitionService._();
  static const MethodChannel _channel =
      MethodChannel('com.xiangyue.music/song_recognition');
  static const String _historyPrefsKey = 'xiangyue_song_recognition_history_v1';

  final ValueNotifier<SongRecognitionSnapshot> state =
      ValueNotifier<SongRecognitionSnapshot>(const SongRecognitionSnapshot());

  final ValueNotifier<List<RecognizedSongItem>> history =
      ValueNotifier<List<RecognizedSongItem>>(const []);

  /// 当用户在桌面悬浮识曲窗点击播放时触发（syncProgress=true 表示同步到实时识曲进度）
  void Function(RecognizedSongItem item, bool syncProgress)?
      onFloatingPlayRequested;

  /// 当识别到歌曲时触发全局结果弹窗展示
  void Function(RecognizedSongItem item)? onMatchPopupRequested;

  bool _historyLoaded = false;

  bool get isAndroidRuntime =>
      Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST');

  void _initChannelHandler() {
    if (!isAndroidRuntime) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onRecognitionEvent' && call.arguments is Map) {
        _handleNativeEvent(call.arguments as Map<dynamic, dynamic>);
      } else if (call.method == 'onRecognizedPlayAction' &&
          call.arguments is Map) {
        final m = call.arguments as Map<dynamic, dynamic>;
        final title = m['title']?.toString().trim() ?? '';
        if (title.isEmpty) return;
        final item = RecognizedSongItem(
          title: title,
          artist: m['artist']?.toString().trim() ?? '',
          album: m['album']?.toString().trim() ?? '',
          coverUrl: m['coverUrl']?.toString().trim() ?? '',
          mode: m['mode']?.toString() ?? 'internal',
          recognizedAtMs: (m['matchedAtMs'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          offsetSec: (m['offsetSec'] as num?)?.toDouble() ?? -1.0,
          captureStartMs: (m['captureStartMs'] as num?)?.toInt() ?? 0,
        );
        final syncProgress = m['syncProgress'] == true;
        onFloatingPlayRequested?.call(item, syncProgress);
      }
    });
  }

  void _handleNativeEvent(Map<dynamic, dynamic> map) {
    final eventState = map['state']?.toString() ?? '';
    final mode = map['mode']?.toString() ?? state.value.mode;
    final floating = map['floatingVisible'] is bool
        ? map['floatingVisible'] as bool
        : state.value.floatingVisible;
    final hasProj = map['hasMediaProjection'] is bool
        ? map['hasMediaProjection'] as bool
        : state.value.hasMediaProjection;

    switch (eventState) {
      case 'listening':
        state.value = state.value.copyWith(
          status: SongRecognitionStatus.listening,
          mode: mode,
          level: ((map['level'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
          elapsedSec: (map['elapsedSec'] as num?)?.toInt() ?? 0,
          floatingVisible: floating,
          hasMediaProjection: hasProj,
          errorMessage: '',
        );
        break;
      case 'matched':
        final item = RecognizedSongItem(
          title: map['title']?.toString().trim() ?? '',
          artist: map['artist']?.toString().trim() ?? '',
          album: map['album']?.toString().trim() ?? '',
          coverUrl: map['coverUrl']?.toString().trim() ?? '',
          mode: mode,
          recognizedAtMs: (map['matchedAtMs'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          offsetSec: (map['offsetSec'] as num?)?.toDouble() ?? -1.0,
          captureStartMs: (map['captureStartMs'] as num?)?.toInt() ?? 0,
        );
        if (item.title.isNotEmpty) {
          HapticFeedback.mediumImpact();
          unawaited(recordHistoryItem(item));
        }
        state.value = state.value.copyWith(
          status: SongRecognitionStatus.matched,
          mode: mode,
          level: 0.0,
          floatingVisible: floating,
          hasMediaProjection: hasProj,
          lastMatch: item,
          errorMessage: '',
        );
        if (item.title.isNotEmpty) {
          onMatchPopupRequested?.call(item);
        }
        break;
      case 'no_match':
        state.value = state.value.copyWith(
          status: SongRecognitionStatus.noMatch,
          mode: mode,
          level: 0.0,
          floatingVisible: floating,
          errorMessage: map['error']?.toString() ?? '未识别到匹配歌曲，请重试',
        );
        break;
      case 'error':
        state.value = state.value.copyWith(
          status: SongRecognitionStatus.error,
          mode: mode,
          level: 0.0,
          floatingVisible: floating,
          errorMessage: map['error']?.toString() ?? '听歌识曲异常',
        );
        break;
      case 'stopped':
        state.value = state.value.copyWith(
          status: SongRecognitionStatus.idle,
          mode: mode,
          level: 0.0,
          elapsedSec: 0,
          floatingVisible: floating,
          errorMessage: '',
        );
        break;
      case 'projection_ready':
      case 'floating_changed':
        state.value = state.value.copyWith(
          mode: mode,
          floatingVisible: floating,
          hasMediaProjection: hasProj,
        );
        break;
    }
  }

  Future<void> loadHistory() async {
    if (_historyLoaded) return;
    _historyLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyPrefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        history.value = decoded
            .whereType<Map>()
            .map(
              (e) => RecognizedSongItem.fromJson(Map<String, dynamic>.from(e)),
            )
            .where((e) => e.title.isNotEmpty)
            .take(30)
            .toList(growable: false);
      }
    } catch (_) {}
  }

  Future<void> recordHistoryItem(RecognizedSongItem item) async {
    await loadHistory();
    final key = '${item.title.toLowerCase()}|${item.artist.toLowerCase()}';
    final next = <RecognizedSongItem>[
      item,
      for (final old in history.value)
        if ('${old.title.toLowerCase()}|${old.artist.toLowerCase()}' != key)
          old,
    ].take(30).toList(growable: false);
    history.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _historyPrefsKey,
        jsonEncode(next.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> clearHistory() async {
    history.value = const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_historyPrefsKey);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> refreshPermissions() async {
    await loadHistory();
    if (!isAndroidRuntime) {
      return const {
        'hasRecordAudio': false,
        'hasOverlay': false,
        'hasMediaProjection': false,
        'supportsInternalCapture': false,
        'floatingVisible': false,
        'isRecognizing': false,
      };
    }
    try {
      final res = await _channel.invokeMethod<dynamic>('checkPermissions');
      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        state.value = state.value.copyWith(
          floatingVisible: map['floatingVisible'] == true,
          hasMediaProjection: map['hasMediaProjection'] == true,
          supportsInternalCapture: map['supportsInternalCapture'] == true,
          status: map['isRecognizing'] == true
              ? SongRecognitionStatus.listening
              : state.value.status,
        );
        return map;
      }
    } catch (_) {}
    return const {};
  }

  Future<String?> startRecognition({required String mode}) async {
    if (!isAndroidRuntime) {
      state.value = state.value.copyWith(
        status: SongRecognitionStatus.error,
        mode: mode,
        errorMessage: '听歌识曲仅在 Android 真机端可用',
      );
      return '听歌识曲仅在 Android 真机端可用';
    }
    final perms = await refreshPermissions();

    // 无论是本机音频内录(AudioPlaybackCapture)还是麦克风(AudioRecord)，Android 均强制要求 RECORD_AUDIO 权限
    if (perms['hasRecordAudio'] != true) {
      final micGranted =
          await _channel.invokeMethod<bool>('requestMicPermission') ?? false;
      if (!micGranted) {
        return '未授予录音/音频采集权限，无法启动听歌识曲';
      }
    }

    if (mode == 'internal') {
      if (perms['supportsInternalCapture'] != true) {
        return '本机音频内录识曲需要 Android 10 及以上系统，请切换为麦克风识曲';
      }
      if (perms['hasMediaProjection'] != true) {
        final granted =
            await _channel.invokeMethod<bool>(
              'requestInternalCapturePermission',
              {'autoStart': true, 'showFloating': state.value.floatingVisible},
            ) ??
            false;
        if (!granted) {
          return '未授予本机音频捕获权限，无法识别本机正在播放的音频';
        }
        return null;
      }
    }
    await _channel.invokeMethod<dynamic>('startRecognition', {'mode': mode});
    return null;
  }

  Future<void> stopRecognition() async {
    if (!isAndroidRuntime) {
      state.value = state.value.copyWith(
        status: SongRecognitionStatus.idle,
        level: 0.0,
        elapsedSec: 0,
      );
      return;
    }
    try {
      await _channel.invokeMethod<dynamic>('stopRecognition');
    } catch (_) {}
  }

  Future<String?> setFloatingRecognizer({
    required bool enable,
    String mode = 'internal',
  }) async {
    if (!isAndroidRuntime) {
      return '悬浮识曲窗仅在 Android 真机端可用';
    }
    if (!enable) {
      try {
        await _channel.invokeMethod<dynamic>('hideFloatingRecognizer');
      } catch (_) {}
      state.value = state.value.copyWith(floatingVisible: false);
      return null;
    }

    final perms = await refreshPermissions();
    if (perms['hasOverlay'] != true) {
      await _channel.invokeMethod<dynamic>('requestOverlayPermission');
      return '请在系统设置中开启《享乐》的「显示在其他应用上层」权限后再次点击开启';
    }

    if (perms['hasRecordAudio'] != true) {
      final micGranted =
          await _channel.invokeMethod<bool>('requestMicPermission') ?? false;
      if (!micGranted) {
        return '未授予录音/音频采集权限，无法开启悬浮听歌识曲';
      }
    }

    if (mode == 'internal' && perms['supportsInternalCapture'] == true) {
      if (perms['hasMediaProjection'] != true) {
        final granted =
            await _channel.invokeMethod<bool>(
              'requestInternalCapturePermission',
              {'autoStart': false, 'showFloating': true},
            ) ??
            false;
        if (!granted) {
          return '未授予本机音频捕获权限，已取消开启内录悬浮识曲';
        }
        return null;
      }
    }

    await _channel.invokeMethod<dynamic>('showFloatingRecognizer', {
      'mode': mode,
    });
    return null;
  }
}
