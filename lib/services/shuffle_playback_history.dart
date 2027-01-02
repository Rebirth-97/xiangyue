import 'dart:math' as math;

import '../models/mock_music_data.dart';

/// 随机模式播放历史回溯栈（本地曲库与在线曲库通用）：
/// - 随机模式下切「下一首」时记录当前曲目并随机选取下一首；
/// - 随机模式下切「上一首」时取消随机，优先按播放历史栈逐首回退到之前播放过的曲目；
///   若历史栈为空，则按列表顺序回退一首，绝不再随机跳曲。
class ShufflePlaybackHistory {
  ShufflePlaybackHistory({this.maxEntries = 100});

  final int maxEntries;
  final List<String> _backStack = <String>[];

  bool get isEmpty => _backStack.isEmpty;
  int get length => _backStack.length;
  List<String> get entries => List<String>.unmodifiable(_backStack);

  /// 将切换前正在播放的曲目 ID 压入回溯栈（避免栈顶连续重复）
  void push(String songId) {
    final trimmed = songId.trim();
    if (trimmed.isEmpty) return;
    if (_backStack.isNotEmpty && _backStack.last == trimmed) return;
    _backStack.add(trimmed);
    if (_backStack.length > maxEntries) {
      _backStack.removeRange(0, _backStack.length - maxEntries);
    }
  }

  /// 从历史栈顶弹出最近一首仍在当前播放列表中且不等于当前曲目的索引
  int? popPreviousIndex({
    required List<SongInfo> playlist,
    required int currentIndex,
  }) {
    if (playlist.isEmpty) return null;
    while (_backStack.isNotEmpty) {
      final prevId = _backStack.removeLast();
      final idx = playlist.indexWhere((s) => s.id == prevId);
      if (idx >= 0 && idx != currentIndex) {
        return idx;
      }
    }
    return null;
  }

  /// 统一计算切歌目标索引（兼容本地/在线曲库及半程预加载锁定的随机曲目）
  int resolveSwitchIndex({
    required int currentIndex,
    required int delta,
    required PlayLoopMode loopMode,
    required List<SongInfo> playlist,
    int? plannedShuffleIndex,
    math.Random? random,
  }) {
    final total = playlist.length;
    if (total <= 1) return 0;
    final safeCur = currentIndex.clamp(0, total - 1);

    if (loopMode == PlayLoopMode.shuffle) {
      // 随机模式下点击「上一首」：取消随机，优先回退到之前播放过的曲目
      if (delta < 0) {
        final historyIdx = popPreviousIndex(
          playlist: playlist,
          currentIndex: safeCur,
        );
        if (historyIdx != null) {
          return historyIdx;
        }
        // 无历史记录时按列表顺序退一首，不随机
        return (safeCur + delta + total) % total;
      }

      // 随机模式下点击「下一首」：记录当前曲目入历史栈，再随机切下一首
      if (delta > 0) {
        push(playlist[safeCur].id);
        if (plannedShuffleIndex != null &&
            plannedShuffleIndex >= 0 &&
            plannedShuffleIndex < total &&
            plannedShuffleIndex != safeCur) {
          return plannedShuffleIndex;
        }
        final rnd = random ?? math.Random();
        int nextIndex;
        do {
          nextIndex = rnd.nextInt(total);
        } while (nextIndex == safeCur);
        return nextIndex;
      }
      return safeCur;
    }

    return (safeCur + delta + total) % total;
  }

  void clear() => _backStack.clear();
}
