import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 单首曲目的片头/片尾有效声音边界记忆档案（按 songId + thresholdDb 隔离持久化）
class TrackSilenceProfile {
  const TrackSilenceProfile({
    required this.firstSoundMs,
    required this.lastSoundMs,
    required this.durationMs,
    required this.thresholdDb,
  });

  /// 首个高于阈值的有效音频时间点（毫秒，-1 表示未检测到）
  final int firstSoundMs;

  /// 最后一个高于阈值的有效音频时间点（毫秒，-1 表示未检测到）
  final int lastSoundMs;

  /// 扫描时音频总时长（毫秒）
  final int durationMs;

  /// 扫描时采用的静音判定阈值（dBFS）
  final int thresholdDb;

  Map<String, dynamic> toJson() => {
    'firstSoundMs': firstSoundMs,
    'lastSoundMs': lastSoundMs,
    'durationMs': durationMs,
    'thresholdDb': thresholdDb,
  };

  factory TrackSilenceProfile.fromJson(Map<String, dynamic> json) =>
      TrackSilenceProfile(
        firstSoundMs: (json['firstSoundMs'] as num?)?.toInt() ?? -1,
        lastSoundMs: (json['lastSoundMs'] as num?)?.toInt() ?? -1,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        thresholdDb: (json['thresholdDb'] as num?)?.toInt() ?? -45,
      );
}

/// 实时 PCM 静音监测状态快照（由 Android XiangYueAudioProcessor 上报）
class RealtimeSilenceState {
  const RealtimeSilenceState({
    required this.rmsDb,
    required this.hasDetectedAudio,
    required this.consecutiveSilenceMs,
    this.trackToken = '',
  });

  final double rmsDb;
  final bool hasDetectedAudio;
  final int consecutiveSilenceMs;
  final String trackToken;
}

/// 智能跳过片头片尾静音纯逻辑决策器（零 UI / 平台耦合，100% 可单测）：
/// - 片头：若首音时间超过保留间隔（默认 1.5s），精准跳转到 `firstSoundMs - gapMs`（上限 15s），保留自然呼吸感；
/// - 片尾（本地/缓存扫描优先）：播到 `lastSoundMs + gapMs` 后平滑淡出切歌；
/// - 片尾（在线流实时兜底）：仅在歌曲末尾区间（>= 80% 或剩余 <= 25s）且已出声后，
///   连续静音达到 `gapMs` 才触发淡出切歌，绝不误切歌曲中段休止符。
class SilenceTrimPlanner {
  SilenceTrimPlanner._();

  static const double minGapSeconds = 0.5;
  static const double maxGapSeconds = 3.0;
  static const int maxLeadingSkipMs = 15000;
  static const int minTrackDurationForTailCutMs = 20000;
  static const int minRemainingToEarlyCutMs = 450;
  static const int tailZoneWindowMs = 25000;
  static const double tailZoneMinProgressRatio = 0.80;

  /// 计算片头应该跳转的毫秒位置；返回 0 表示无需跳过
  static int computeLeadingSeekMs({
    required int firstSoundMs,
    required double gapSeconds,
    int? durationMs,
  }) {
    if (firstSoundMs <= 0) return 0;
    if (durationMs != null && durationMs > 0 && durationMs < 10000) return 0;
    final gapMs = (gapSeconds.clamp(minGapSeconds, maxGapSeconds) * 1000)
        .round();
    final target = firstSoundMs - gapMs;
    // 跳过收益不足 250ms 时不做多余 seek
    if (target < 250) return 0;
    final capped = target > maxLeadingSkipMs ? maxLeadingSkipMs : target;
    if (durationMs != null && durationMs > 0 && capped >= durationMs - 3000) {
      return 0;
    }
    return capped;
  }

  /// 基于本地/缓存扫描结果，判断当前进度是否已达到片尾淡出切歌点
  static bool shouldCutTrailingByScan({
    required Duration position,
    required Duration duration,
    required int lastSoundMs,
    required double gapSeconds,
  }) {
    if (lastSoundMs <= 0) return false;
    final totalMs = duration.inMilliseconds;
    final posMs = position.inMilliseconds;
    if (totalMs < minTrackDurationForTailCutMs) return false;
    // 防止扫描异常导致在中段误切：尾音点必须位于歌曲后半段
    if (lastSoundMs < (totalMs * 0.55).round()) return false;
    final gapMs = (gapSeconds.clamp(minGapSeconds, maxGapSeconds) * 1000)
        .round();
    final cutPointMs = lastSoundMs + gapMs;
    if (cutPointMs >= totalMs - minRemainingToEarlyCutMs) return false;
    return posMs >= cutPointMs;
  }

  /// 判断当前是否已进入允许执行片尾实时静音检测的末尾区间（>= 80% 或剩余 <= 25s）
  static bool isInTrailingDetectionZone({
    required Duration position,
    required Duration duration,
  }) {
    final totalMs = duration.inMilliseconds;
    final posMs = position.inMilliseconds;
    if (totalMs < minTrackDurationForTailCutMs || posMs <= 0) return false;
    final remainingMs = totalMs - posMs;
    if (remainingMs <= minRemainingToEarlyCutMs) return false;
    return remainingMs <= tailZoneWindowMs ||
        (posMs / totalMs) >= tailZoneMinProgressRatio;
  }

  /// 基于实时 PCM 静音监测状态，判断是否应立即淡出并切下一首
  static bool shouldCutTrailingByRealtime({
    required Duration position,
    required Duration duration,
    required bool hasDetectedAudio,
    required int consecutiveSilenceMs,
    required double gapSeconds,
  }) {
    if (!hasDetectedAudio) return false;
    if (!isInTrailingDetectionZone(position: position, duration: duration)) {
      return false;
    }
    final gapMs = (gapSeconds.clamp(minGapSeconds, maxGapSeconds) * 1000)
        .round();
    return consecutiveSilenceMs >= gapMs;
  }
}

/// 智能跳过片头片尾静音服务（桥接 Android 原生 SilenceTrimEngine + 本地档案缓存）
class SilenceTrimService {
  SilenceTrimService._();

  static final SilenceTrimService instance = SilenceTrimService._();

  static const MethodChannel _channel = MethodChannel(
    'com.xiangyue.music/silence_trim',
  );
  static const String _prefsKey = 'xiangyue_silence_trim_profiles_v1';
  static const int _maxCachedProfiles = 300;

  final Map<String, TrackSilenceProfile> _profiles = {};
  bool _cacheLoaded = false;

  bool get _supportsNative =>
      !kIsWeb &&
      Platform.isAndroid &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  String _profileKey(String songId, int thresholdDb) =>
      '${songId.trim()}|$thresholdDb';

  Future<void> _ensureCacheLoaded() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        decoded.forEach((k, v) {
          if (v is Map<String, dynamic>) {
            _profiles[k] = TrackSilenceProfile.fromJson(v);
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveCache() async {
    try {
      while (_profiles.length > _maxCachedProfiles) {
        _profiles.remove(_profiles.keys.first);
      }
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        for (final e in _profiles.entries) e.key: e.value.toJson(),
      };
      await prefs.setString(_prefsKey, jsonEncode(payload));
    } catch (_) {}
  }

  /// 读取已记忆的单曲静音边界档案
  Future<TrackSilenceProfile?> getCachedProfile({
    required String songId,
    required int thresholdDb,
  }) async {
    await _ensureCacheLoaded();
    return _profiles[_profileKey(songId, thresholdDb)];
  }

  /// 同步原生实时静音监测开关与阈值
  Future<void> configureNative({
    required bool enabled,
    required int thresholdDb,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod('configure', {
        'enabled': enabled,
        'thresholdDb': thresholdDb,
      });
    } catch (_) {}
  }

  /// 切歌时重置原生实时静音累计状态
  Future<void> resetTrack(String trackToken) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod('resetTrack', {'trackToken': trackToken});
    } catch (_) {}
  }

  /// 查询原生 XiangYueAudioProcessor 当前实时静音监测状态
  Future<RealtimeSilenceState?> getRealtimeState() async {
    if (!_supportsNative) return null;
    try {
      final raw = await _channel.invokeMethod<String>('getRealtimeState');
      if (raw == null || raw.isEmpty) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['ok'] != true) return null;
      return RealtimeSilenceState(
        rmsDb: (data['rmsDb'] as num?)?.toDouble() ?? -120.0,
        hasDetectedAudio: data['hasDetectedAudio'] == true,
        consecutiveSilenceMs:
            (data['consecutiveSilenceMs'] as num?)?.toInt() ?? 0,
        trackToken: (data['trackToken'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// 对本地/已缓存音频文件执行极速片头片尾静音扫描并自动持久化缓存结果
  Future<TrackSilenceProfile?> scanAndCacheLocalFile({
    required String songId,
    required String filePath,
    required int thresholdDb,
  }) async {
    await _ensureCacheLoaded();
    final key = _profileKey(songId, thresholdDb);
    final cached = _profiles[key];
    if (cached != null) return cached;
    if (!_supportsNative) return null;
    if (filePath.trim().isEmpty ||
        filePath.startsWith('http://') ||
        filePath.startsWith('https://') ||
        filePath.startsWith('content://')) {
      return null;
    }
    try {
      final raw = await _channel
          .invokeMethod<String>('scanFileSilence', {
            'path': filePath,
            'thresholdDb': thresholdDb,
          })
          .timeout(const Duration(milliseconds: 2200));
      if (raw == null || raw.isEmpty) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['ok'] != true) return null;
      final profile = TrackSilenceProfile(
        firstSoundMs: (data['firstSoundMs'] as num?)?.toInt() ?? -1,
        lastSoundMs: (data['lastSoundMs'] as num?)?.toInt() ?? -1,
        durationMs: (data['durationMs'] as num?)?.toInt() ?? 0,
        thresholdDb: thresholdDb,
      );
      _profiles[key] = profile;
      unawaited(_saveCache());
      return profile;
    } catch (_) {
      return null;
    }
  }
}
