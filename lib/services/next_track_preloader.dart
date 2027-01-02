import 'dart:math' as math;

import '../models/mock_music_data.dart';
import 'audio_cache_service_web.dart'
    if (dart.library.io) 'audio_cache_service_io.dart';

/// 下一首网络曲目半程预加载决策器（纯逻辑，零 UI 耦合）：
/// - 仅针对在线平台曲目与远程流（http/https/smb）触发预缓存，本地曲库直接跳过；
/// - 当当前歌曲播放进度达到整首总时长的 50% 及以上时触发，确保当前歌曲播完后下一首可命中本地缓存无缝秒切。
class NextTrackPreloadPlanner {
  NextTrackPreloadPlanner._();

  /// 触发预加载的默认进度比例阈值（默认 50%，可配置范围 30%~80%）
  static const double triggerProgressRatio = 0.5;
  static const int minTriggerPercent = 30;
  static const int maxTriggerPercent = 80;
  static const int minCachePercent = 30;
  static const int maxCachePercent = 100;

  /// 最短有效歌曲时长（防止元数据时常尚未就绪时误触发）
  static const Duration minTrackDuration = Duration(seconds: 5);

  /// 判断歌曲是否需要网络预加载缓存：
  /// - 第三方在线曲目（`isSwitchableOnlineTrack`）→ `true`
  /// - 公网/局域网远程曲目（`http://`、`https://`、`smb://`）→ `true`
  /// - 本地曲库文件（本地磁盘路径、`content://`、无网络来源）→ `false`
  static bool isNetworkTrack(SongInfo song) {
    if (song.isSwitchableOnlineTrack) return true;
    final uri = song.fileUri?.trim().toLowerCase() ?? '';
    if (uri.isEmpty) return false;
    return uri.startsWith('http://') ||
        uri.startsWith('https://') ||
        uri.startsWith('smb://');
  }

  /// 判断当前播放状态与进度是否满足预加载触发条件（默认 50%，支持 30%~80% 自定义阈值）
  static bool shouldTriggerPreload({
    required Duration position,
    required Duration duration,
    required bool isPlaying,
    required PlayLoopMode loopMode,
    required bool stopAfterCurrentTrack,
    required int playlistLength,
    int triggerPercent = 50,
  }) {
    if (!isPlaying) return false;
    if (stopAfterCurrentTrack) return false;
    if (loopMode == PlayLoopMode.singleLoop) return false;
    if (playlistLength <= 1) return false;
    if (duration < minTrackDuration) return false;
    final totalMs = duration.inMilliseconds;
    final posMs = position.inMilliseconds;
    if (totalMs <= 0 || posMs <= 0) return false;
    final clampedRatio =
        triggerPercent.clamp(minTriggerPercent, maxTriggerPercent) / 100.0;
    return posMs / totalMs >= clampedRatio;
  }

  /// 按配置的预缓存比例（30%~100%）计算需要预下载的目标字节数
  static int computeTargetPreloadBytes({
    required int totalBytes,
    required int cachePercent,
    int minBytes = 8 * 1024,
  }) {
    if (totalBytes <= 0) return 0;
    final clamped = cachePercent.clamp(minCachePercent, maxCachePercent);
    if (clamped >= 100) return totalBytes;
    final target = (totalBytes * clamped / 100.0).ceil();
    return math.min(totalBytes, math.max(minBytes, target));
  }

  /// 计算或复用下一首待播放曲目的索引：
  /// - 顺序/列表循环：`(currentIndex + 1) % playlistLength`
  /// - 随机模式：优先复用已锁定的 `plannedShuffleIndex`，避免预加载曲目与实际切歌曲目不一致
  static int? resolveNextSongIndex({
    required int currentIndex,
    required int playlistLength,
    required PlayLoopMode loopMode,
    int? plannedShuffleIndex,
    math.Random? random,
  }) {
    if (playlistLength <= 1) return null;
    if (loopMode == PlayLoopMode.singleLoop) return null;
    final safeCur = currentIndex.clamp(0, playlistLength - 1);
    if (loopMode == PlayLoopMode.shuffle) {
      if (plannedShuffleIndex != null &&
          plannedShuffleIndex >= 0 &&
          plannedShuffleIndex < playlistLength &&
          plannedShuffleIndex != safeCur) {
        return plannedShuffleIndex;
      }
      final rnd = random ?? math.Random();
      int candidate;
      do {
        candidate = rnd.nextInt(playlistLength);
      } while (candidate == safeCur);
      return candidate;
    }
    return (safeCur + 1) % playlistLength;
  }

  /// 计算与 `_loadAndPlaySong` 完全一致的缓存音质键，确保预加载落盘后切歌 100% 命中
  static String cacheQualityKeyFor(SongInfo song, AudioQuality targetQuality) {
    if (song.isSwitchableOnlineTrack) {
      return targetQuality.name;
    }
    final uri = song.fileUri?.trim();
    return 'source_${AudioCacheService.shortHash(uri ?? song.id)}';
  }
}
