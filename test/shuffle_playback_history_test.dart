import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/services/shuffle_playback_history.dart';

SongInfo _track(String id, {String? fileUri, String? onlineSource}) {
  return SongInfo(
    id: id,
    title: 'Song $id',
    artist: 'Artist $id',
    quality: AudioQuality.standard,
    duration: const Duration(minutes: 3, seconds: 30),
    initialPosition: Duration.zero,
    lyrics: const [],
    fileUri: fileUri,
    onlineSource: onlineSource,
  );
}

void main() {
  group('ShufflePlaybackHistory', () {
    test('next is random in shuffle mode, previous replays exact prior tracks (local & online)', () {
      final history = ShufflePlaybackHistory();
      final playlist = <SongInfo>[
        _track('local_0', fileUri: '/storage/emulated/0/Music/0.flac'),
        _track('online_1', onlineSource: 'tx'),
        _track('local_2', fileUri: '/storage/emulated/0/Music/2.flac'),
        _track('online_3', onlineSource: 'wy'),
        _track('online_4', onlineSource: 'kg'),
      ];
      final rnd = math.Random(7);

      int cur = 0;
      final visited = <int>[cur];

      // 连续点击 3 次下一首（随机）
      for (int step = 0; step < 3; step++) {
        final next = history.resolveSwitchIndex(
          currentIndex: cur,
          delta: 1,
          loopMode: PlayLoopMode.shuffle,
          playlist: playlist,
          random: rnd,
        );
        expect(next, isNot(cur));
        cur = next;
        visited.add(cur);
      }

      // 连续点击 3 次上一首：应严格按逆序回到之前播放的每一首歌
      for (int step = visited.length - 2; step >= 0; step--) {
        cur = history.resolveSwitchIndex(
          currentIndex: cur,
          delta: -1,
          loopMode: PlayLoopMode.shuffle,
          playlist: playlist,
          random: rnd,
        );
        expect(cur, visited[step]);
      }

      // 历史栈已空时再点上一首：按列表顺序退一首，不再随机
      final fallbackPrev = history.resolveSwitchIndex(
        currentIndex: 0,
        delta: -1,
        loopMode: PlayLoopMode.shuffle,
        playlist: playlist,
        random: rnd,
      );
      expect(fallbackPrev, playlist.length - 1);
    });

    test('skips removed songs in history and respects plannedShuffleIndex on next', () {
      final history = ShufflePlaybackHistory();
      final playlist = <SongInfo>[
        _track('s0', onlineSource: 'tx'),
        _track('s1', onlineSource: 'tx'),
        _track('s2', onlineSource: 'tx'),
        _track('s3', onlineSource: 'tx'),
      ];

      // 从 s0 -> 锁定下一首 s3 -> 再切到 s2
      var cur = history.resolveSwitchIndex(
        currentIndex: 0,
        delta: 1,
        loopMode: PlayLoopMode.shuffle,
        playlist: playlist,
        plannedShuffleIndex: 3,
      );
      expect(cur, 3);

      cur = history.resolveSwitchIndex(
        currentIndex: cur,
        delta: 1,
        loopMode: PlayLoopMode.shuffle,
        playlist: playlist,
        plannedShuffleIndex: 2,
      );
      expect(cur, 2);

      // 删除 s3 后点上一首：应跳过已删除的 s3，直接回到 s0
      playlist.removeWhere((s) => s.id == 's3');
      final back = history.resolveSwitchIndex(
        currentIndex: 2,
        delta: -1,
        loopMode: PlayLoopMode.shuffle,
        playlist: playlist,
      );
      expect(back, 0);
    });
  });
}
