import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/app_log_service.dart';
import 'package:xiangyue_music/services/audio_cache_service_io.dart';
import 'package:xiangyue_music/services/next_track_preloader.dart';
import 'package:xiangyue_music/services/preload_stream_proxy_io.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

SongInfo _makeSong({
  required String id,
  String? fileUri,
  String? onlineSource,
  Duration duration = const Duration(minutes: 4),
}) {
  return SongInfo(
    id: id,
    title: 'Track $id',
    artist: 'Artist $id',
    quality: AudioQuality.standard,
    duration: duration,
    initialPosition: Duration.zero,
    lyrics: const [],
    fileUri: fileUri,
    onlineSource: onlineSource,
  );
}

void main() {
  group('NextTrackPreloadPlanner', () {
    test('skips local library tracks and accepts online / remote network tracks', () {
      expect(
        NextTrackPreloadPlanner.isNetworkTrack(
          _makeSong(id: 'local_1', fileUri: '/storage/emulated/0/Music/a.flac'),
        ),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.isNetworkTrack(
          _makeSong(id: 'local_2', fileUri: 'content://media/external/audio/12'),
        ),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.isNetworkTrack(_makeSong(id: 'local_3')),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.isNetworkTrack(
          _makeSong(id: 'online_1', onlineSource: 'tx'),
        ),
        isTrue,
      );
      expect(
        NextTrackPreloadPlanner.isNetworkTrack(
          _makeSong(id: 'http_1', fileUri: 'https://example.com/music/a.flac'),
        ),
        isTrue,
      );
      expect(
        NextTrackPreloadPlanner.isNetworkTrack(
          _makeSong(id: 'smb_1', fileUri: 'smb://192.168.5.88/Music/a.flac'),
        ),
        isTrue,
      );
    });

    test('triggers only when playing >= 50% of track duration and allowed by mode', () {
      const total = Duration(seconds: 200);
      // 未到一半不触发
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 99),
          duration: total,
          isPlaying: true,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
        ),
        isFalse,
      );
      // 刚好一半（50%）触发
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 100),
          duration: total,
          isPlaying: true,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
        ),
        isTrue,
      );
      // 过半触发
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 145),
          duration: total,
          isPlaying: true,
          loopMode: PlayLoopMode.shuffle,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
        ),
        isTrue,
      );
      // 单曲循环 / 暂停 / 播完停止 / 单首歌单 不触发
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 150),
          duration: total,
          isPlaying: true,
          loopMode: PlayLoopMode.singleLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
        ),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 150),
          duration: total,
          isPlaying: false,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
        ),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 150),
          duration: total,
          isPlaying: true,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: true,
          playlistLength: 3,
        ),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 150),
          duration: total,
          isPlaying: true,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 1,
        ),
        isFalse,
      );
    });

    test('resolves next index consistently for sequence and planned shuffle', () {
      expect(
        NextTrackPreloadPlanner.resolveNextSongIndex(
          currentIndex: 2,
          playlistLength: 3,
          loopMode: PlayLoopMode.listLoop,
        ),
        0,
      );
      expect(
        NextTrackPreloadPlanner.resolveNextSongIndex(
          currentIndex: 1,
          playlistLength: 5,
          loopMode: PlayLoopMode.shuffle,
          plannedShuffleIndex: 4,
        ),
        4,
      );
      final generated = NextTrackPreloadPlanner.resolveNextSongIndex(
        currentIndex: 1,
        playlistLength: 5,
        loopMode: PlayLoopMode.shuffle,
        random: math.Random(42),
      );
      expect(generated, isNotNull);
      expect(generated, isNot(1));
      expect(generated, inInclusiveRange(0, 4));
    });

    test('generates cacheQualityKey matching player cache rules', () {
      final online = _makeSong(id: 'o1', onlineSource: 'wy');
      expect(
        NextTrackPreloadPlanner.cacheQualityKeyFor(online, AudioQuality.sq),
        'sq',
      );
      final remote = _makeSong(
        id: 'r1',
        fileUri: 'https://nas.example.com/a.flac',
      );
      expect(
        NextTrackPreloadPlanner.cacheQualityKeyFor(remote, AudioQuality.hiRes),
        startsWith('source_'),
      );
    });

    test('AudioCacheService supports memory index hit, cancellation abort, and evict invalidation', () async {
      final tmpDir = await Directory.systemTemp.createTemp('xy_preload_cache_');
      AudioCacheService.debugOverrideCacheDir = tmpDir;
      addTearDown(() async {
        AudioCacheService.debugOverrideCacheDir = null;
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      // 1. 已取消的后台预缓存任务直接中止不落盘
      final abortedPath = await AudioCacheService.cacheUrlInBackground(
        songId: 'cancel_song',
        qualityKey: 'sq',
        url: 'https://example.com/song.flac',
        isCancelled: () => true,
      );
      expect(abortedPath, isNull);

      // 2. 写入有效音频缓存后，首次查盘并填充内存索引，二次命中内存索引，evict 后失效
      final fileName = AudioCacheService.buildStandardCacheFileName(
        songId: 'mem_song_1',
        qualityKey: 'sq',
        extension: '.flac',
        title: '晴天',
        artist: '周杰伦',
        qualityLabel: 'SQ',
      );
      final cachedFile = File('${tmpDir.path}${Platform.pathSeparator}$fileName');
      await cachedFile.writeAsBytes(List<int>.filled(24 * 1024, 0x42));

      final hit1 = await AudioCacheService.getCachedFilePath(
        songId: 'mem_song_1',
        qualityKey: 'sq',
      );
      expect(hit1, cachedFile.path);

      final hit2 = await AudioCacheService.getCachedFilePath(
        songId: 'mem_song_1',
        qualityKey: 'sq',
      );
      expect(hit2, cachedFile.path);

      await AudioCacheService.evict(songId: 'mem_song_1', qualityKey: 'sq');
      final afterEvict = await AudioCacheService.getCachedFilePath(
        songId: 'mem_song_1',
        qualityKey: 'sq',
      );
      expect(afterEvict, isNull);
    });

    test('DownloadConfig persists dual switches and dual thresholds with clamping', () {
      final legacy = DownloadConfig.fromJson(const {});
      expect(legacy.playbackCacheEnabled, isTrue);
      expect(legacy.nextTrackPreloadEnabled, isTrue);
      expect(legacy.preloadTriggerPercent, 50);
      expect(legacy.preloadCachePercent, 50);

      final custom = DownloadConfig(
        playbackCacheEnabled: false,
        nextTrackPreloadEnabled: true,
        preloadTriggerPercent: 65,
        preloadCachePercent: 40,
      );
      final restored = DownloadConfig.fromJson(custom.toJson());
      expect(restored.playbackCacheEnabled, isFalse);
      expect(restored.nextTrackPreloadEnabled, isTrue);
      expect(restored.preloadTriggerPercent, 65);
      expect(restored.preloadCachePercent, 40);

      // 越界阈值自动夹逼到安全区间
      final clamped = DownloadConfig.fromJson(const {
        'preloadTriggerPercent': 5,
        'preloadCachePercent': 180,
      });
      expect(clamped.preloadTriggerPercent, 30);
      expect(clamped.preloadCachePercent, 100);

      // 自定义触发阈值生效
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 70),
          duration: const Duration(seconds: 200),
          isPlaying: true,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
          triggerPercent: 35,
        ),
        isTrue,
      );
      expect(
        NextTrackPreloadPlanner.shouldTriggerPreload(
          position: const Duration(seconds: 120),
          duration: const Duration(seconds: 200),
          isPlaying: true,
          loopMode: PlayLoopMode.listLoop,
          stopAfterCurrentTrack: false,
          playlistLength: 3,
          triggerPercent: 70,
        ),
        isFalse,
      );
      expect(
        NextTrackPreloadPlanner.computeTargetPreloadBytes(
          totalBytes: 100000,
          cachePercent: 50,
        ),
        50000,
      );
    });

    test('PreloadStreamProxy prebuffers 50%, streams full 100% via Range resume, and auto-cleans or promotes by master switch', () async {
      // 同一测试文件中包含 testWidgets 会激活 TestWidgetsFlutterBinding 的全局 HTTP 400 拦截，
      // 此处临时恢复真实本地 HttpClient 以测试 127.0.0.1 回环 Range 代理，结束后通过 tearDown 还原。
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final permDir = await Directory.systemTemp.createTemp('xy_perm_cache_');
      final tempDir = await Directory.systemTemp.createTemp('xy_temp_preload_');
      AudioCacheService.debugOverrideCacheDir = permDir;
      PreloadStreamProxy.debugOverrideTempDir = tempDir;

      // 构造 256KB 带 FLAC 文件头的伪音频字节流，并启动本地支持 Range 的模拟上游服务器
      final fullBytes = Uint8List(256 * 1024);
      fullBytes[0] = 0x66; // 'f'
      fullBytes[1] = 0x4C; // 'L'
      fullBytes[2] = 0x61; // 'a'
      fullBytes[3] = 0x43; // 'C'
      for (int i = 4; i < fullBytes.length; i++) {
        fullBytes[i] = (i * 31 + 7) & 0xFF;
      }

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        int start = 0;
        int end = fullBytes.length - 1;
        bool partial = false;
        if (range != null && range.startsWith('bytes=')) {
          final parts = range.substring(6).split('-');
          start = int.tryParse(parts[0]) ?? 0;
          if (parts.length > 1 && parts[1].isNotEmpty) {
            end = int.tryParse(parts[1]) ?? (fullBytes.length - 1);
          }
          partial = true;
        }
        final slice = fullBytes.sublist(start, end + 1);
        req.response.statusCode =
            partial ? HttpStatus.partialContent : HttpStatus.ok;
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/flac');
        req.response.headers.set(
          HttpHeaders.contentLengthHeader,
          slice.length.toString(),
        );
        if (partial) {
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${fullBytes.length}',
          );
        }
        // 分块 flush 输出以便确定性地验证 50% 提前截断
        const step = 16 * 1024;
        try {
          for (int off = 0; off < slice.length; off += step) {
            final chunkEnd = math.min(slice.length, off + step);
            req.response.add(slice.sublist(off, chunkEnd));
            await req.response.flush();
          }
          await req.response.close();
        } catch (_) {
          // 客户端达到 50% 主动断开连接属预期行为
        }
      });

      addTearDown(() async {
        await PreloadStreamProxy.clearAllTemp();
        await upstream.close(force: true);
        AudioCacheService.debugOverrideCacheDir = null;
        PreloadStreamProxy.debugOverrideTempDir = null;
        HttpOverrides.global = prevHttpOverrides;
        if (await permDir.exists()) await permDir.delete(recursive: true);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final upstreamUrl = 'http://127.0.0.1:${upstream.port}/song.flac';

      // 场景 A：主开关关闭（keepPermanent=false），预缓冲 50% -> 走本地 Range 代理无缝读完 100% -> 播完自动清空临时文件且不写永久缓存
      final entryA = await PreloadStreamProxy.preloadPartial(
        songId: 'track_a',
        qualityKey: 'sq',
        url: upstreamUrl,
        title: '曲目A',
        artist: '歌手A',
        qualityLabel: 'SQ',
        targetPercent: 50,
        promoteToPermanentIfComplete: false,
      );
      expect(entryA, isNotNull);
      expect(entryA!.isComplete, isFalse);
      expect(entryA.downloadedBytes, greaterThanOrEqualTo(128 * 1024));
      expect(entryA.downloadedBytes, lessThan(fullBytes.length));

      final playSrcA = await PreloadStreamProxy.preparePlaybackSource(
        songId: 'track_a',
        qualityKey: 'sq',
        keepPermanent: false,
      );
      expect(playSrcA, isNotNull);
      expect(playSrcA!.proxyUrl, isNotNull);
      expect(playSrcA.isTemporaryPrebuffer, isTrue);

      final httpClient = HttpClient();
      final proxyReq = await httpClient.getUrl(Uri.parse(playSrcA.proxyUrl!));
      final proxyResp = await proxyReq.close();
      final receivedA = <int>[];
      await for (final chunk in proxyResp) {
        receivedA.addAll(chunk);
      }
      httpClient.close(force: true);
      expect(receivedA.length, fullBytes.length);
      expect(Uint8List.fromList(receivedA), equals(fullBytes));

      // 模拟播完释放：临时文件自动删除，永久缓存为空
      await PreloadStreamProxy.releaseTrack(
        songId: 'track_a',
        qualityKey: 'sq',
        keepPermanent: false,
      );
      expect(await File(entryA.filePath).exists(), isFalse);
      expect(
        await AudioCacheService.getCachedFilePath(
          songId: 'track_a',
          qualityKey: 'sq',
        ),
        isNull,
      );

      // 场景 B：主开关开启（keepPermanent=true），预缓冲 50% -> 续传至 100% -> 释放时转正保留到永久缓存
      final entryB = await PreloadStreamProxy.preloadPartial(
        songId: 'track_b',
        qualityKey: 'sq',
        url: upstreamUrl,
        title: '曲目B',
        artist: '歌手B',
        qualityLabel: 'SQ',
        targetPercent: 50,
        promoteToPermanentIfComplete: true,
      );
      expect(entryB, isNotNull);

      final playSrcB = await PreloadStreamProxy.preparePlaybackSource(
        songId: 'track_b',
        qualityKey: 'sq',
        keepPermanent: true,
      );
      expect(playSrcB?.proxyUrl, isNotNull);

      final httpClient2 = HttpClient();
      final proxyReq2 = await httpClient2.getUrl(Uri.parse(playSrcB!.proxyUrl!));
      final proxyResp2 = await proxyReq2.close();
      final receivedB = <int>[];
      await for (final chunk in proxyResp2) {
        receivedB.addAll(chunk);
      }
      httpClient2.close(force: true);
      expect(receivedB.length, fullBytes.length);

      await PreloadStreamProxy.releaseTrack(
        songId: 'track_b',
        qualityKey: 'sq',
        keepPermanent: true,
      );
      final permHit = await AudioCacheService.getCachedFilePath(
        songId: 'track_b',
        qualityKey: 'sq',
      );
      expect(permHit, isNotNull);
      expect(await File(permHit!).length(), fullBytes.length);
    });

    testWidgets('SettingsSheet download tab toggles dual cache switches and displays threshold sliders', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = PlayerSettings();
      int changedCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: SettingsSheet(
              settings: settings,
              initialTab: 3,
              onSettingsChanged: () => changedCount++,
              onPlatformSongsImported: (_, _) => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final masterToggle = find.byKey(
        const ValueKey('playback_cache_enabled_switch'),
      );
      final subToggle = find.byKey(
        const ValueKey('next_track_preload_enabled_switch'),
      );
      final triggerSlider = find.byKey(
        const ValueKey('preload_trigger_percent_slider'),
      );
      final cacheSlider = find.byKey(
        const ValueKey('preload_cache_percent_slider'),
      );

      await tester.ensureVisible(masterToggle);
      expect(masterToggle, findsOneWidget);
      expect(subToggle, findsOneWidget);
      expect(triggerSlider, findsOneWidget);
      expect(cacheSlider, findsOneWidget);

      // 关闭主开关不影响子开关独立开启与双阈值滑块展示
      await tester.tap(masterToggle);
      await tester.pumpAndSettle();
      expect(settings.download.playbackCacheEnabled, isFalse);
      expect(settings.download.nextTrackPreloadEnabled, isTrue);
      expect(triggerSlider, findsOneWidget);
      expect(cacheSlider, findsOneWidget);
      expect(changedCount, greaterThanOrEqualTo(1));

      // 关闭子开关后，双阈值滑块收起
      await tester.ensureVisible(subToggle);
      await tester.tap(subToggle);
      await tester.pumpAndSettle();
      expect(settings.download.nextTrackPreloadEnabled, isFalse);
      expect(triggerSlider, findsNothing);
      expect(cacheSlider, findsNothing);

      // 重新开启子开关，双阈值滑块恢复显示
      await tester.tap(subToggle);
      await tester.pumpAndSettle();
      expect(settings.download.nextTrackPreloadEnabled, isTrue);
      expect(triggerSlider, findsOneWidget);
      expect(cacheSlider, findsOneWidget);
    });

    test('AppLogService.filterNoisyLogcat strips MIUI/ViewRootImpl noise while preserving ExoPlayer errors', () {
      const sampleLogcat = '''
12-31 14:11:14.235 W/RenderInspector(28146): QueueBuffer time out on LauncherIconPureWhite
12-31 14:11:14.243 D/ViewRootImplStubImpl(28146): onAnimationUpdate, value: 0.9018
12-31 14:09:46.047 E/ExoPlayerImplInternal(28146): Playback error
12-31 14:09:46.047 E/ExoPlayerImplInternal(28146):   Caused by: java.net.SocketTimeoutException: Read timed out
12-31 14:11:14.359 I/MIUIInput(28146): [MotionEvent] action=ACTION_DOWN
12-31 14:11:14.492 D/InsetsController(28146): onAnimationFinish showOnFinish: false
12-31 14:09:46.051 E/AudioPlayer(28146): TYPE_SOURCE: java.net.SocketTimeoutException: timeout
''';
      final filtered = AppLogService.filterNoisyLogcat(sampleLogcat);
      expect(filtered, isNot(contains('MIUIInput')));
      expect(filtered, isNot(contains('ViewRootImplStubImpl')));
      expect(filtered, isNot(contains('RenderInspector')));
      expect(filtered, isNot(contains('InsetsController')));
      expect(filtered, contains('ExoPlayerImplInternal'));
      expect(filtered, contains('SocketTimeoutException'));
      expect(filtered, contains('AudioPlayer'));
    });
  });
}
