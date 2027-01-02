import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/custom_audio_source_service_io.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

CustomAudioSource _makeSource({
  required String id,
  required String name,
  String version = '1.0.0',
  String sourceUrl = 'https://example.com/source.js',
  String rawScript = '// @name Demo\n// @version 1.0.0\n',
  int? avgLatencyMs,
  bool enabled = true,
}) {
  return CustomAudioSource(
    id: id,
    name: name,
    version: version,
    sourceUrl: sourceUrl,
    rawScript: rawScript,
    avgLatencyMs: avgLatencyMs,
    enabled: enabled,
  );
}

void main() {
  setUp(() {
    CustomAudioSourceService.resetHealthMetrics();
  });

  group('CustomAudioSourceService P0/P1 Upgrades', () {
    test('Per-platform health scoring isolates platforms and circuit-breaks after 3 consecutive failures', () {
      final srcA = _makeSource(id: 'src_a', name: '音源A', avgLatencyMs: 200);
      final srcB = _makeSource(id: 'src_b', name: '音源B', avgLatencyMs: 500);
      final t0 = DateTime(2026, 12, 31, 15, 0, 0);

      // 音源A 在网易云 (wy) 连续失败 3 次触发熔断，但在 QQ (tx) 成功 2 次保持健康
      CustomAudioSourceService.recordPlatformOutcome(
        sourceId: srcA.id,
        platformCode: 'wy',
        success: false,
        now: t0,
      );
      CustomAudioSourceService.recordPlatformOutcome(
        sourceId: srcA.id,
        platformCode: 'wy',
        success: false,
        now: t0,
      );
      expect(
        CustomAudioSourceService.isInPlatformCooldown(srcA.id, 'wy', now: t0),
        isFalse,
      );
      CustomAudioSourceService.recordPlatformOutcome(
        sourceId: srcA.id,
        platformCode: 'wy',
        success: false,
        now: t0,
      );
      expect(
        CustomAudioSourceService.isInPlatformCooldown(srcA.id, 'wy', now: t0),
        isTrue,
      );

      // 音源A 在 tx 平台完全不受 wy 熔断影响
      CustomAudioSourceService.recordPlatformOutcome(
        sourceId: srcA.id,
        platformCode: 'tx',
        success: true,
        latencyMs: 180,
        now: t0,
      );
      expect(
        CustomAudioSourceService.isInPlatformCooldown(srcA.id, 'tx', now: t0),
        isFalse,
      );

      // wy 平台排序应剔除熔断的 srcA，仅保留健康的 srcB
      final wyRanked = CustomAudioSourceService.rankSourcesForPlatform(
        [srcA, srcB],
        'wy',
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(wyRanked.map((e) => e.id).toList(), ['src_b']);

      // tx 平台排序应优先低延迟健康的 srcA
      final txRanked = CustomAudioSourceService.rankSourcesForPlatform(
        [srcA, srcB],
        'tx',
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(txRanked.first.id, 'src_a');

      // 超过 5 分钟冷却期后，srcA 在 wy 自动恢复可试探
      final afterCooldown = t0.add(const Duration(minutes: 6));
      expect(
        CustomAudioSourceService.isInPlatformCooldown(
          srcA.id,
          'wy',
          now: afterCooldown,
        ),
        isFalse,
      );
      final wyRecovered = CustomAudioSourceService.rankSourcesForPlatform(
        [srcA, srcB],
        'wy',
        now: afterCooldown,
      );
      expect(wyRecovered.length, 2);

      // 若同平台所有启用源均处于熔断冷却，仍优雅放行兜底，避免完全无源可用
      for (int i = 0; i < 3; i++) {
        CustomAudioSourceService.recordPlatformOutcome(
          sourceId: srcB.id,
          platformCode: 'wy',
          success: false,
          now: t0,
        );
      }
      final fallback = CustomAudioSourceService.rankSourcesForPlatform(
        [srcA, srcB],
        'wy',
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(fallback.length, 2);
    });

    test('raceFastestPlayableUrl probes URLs to reject dead links and propagates custom headers', () async {
      final deadFastSrc = _makeSource(id: 'dead_fast', name: '秒回死链源', avgLatencyMs: 80);
      final aliveSrc = _makeSource(id: 'alive_good', name: '稳定有效源', avgLatencyMs: 260);

      final raced = await CustomAudioSourceService.raceFastestPlayableUrl(
        sources: [deadFastSrc, aliveSrc],
        platformCode: 'tx',
        quality: AudioQuality.sq,
        musicInfo: const {'name': '晴天', 'singer': '周杰伦'},
        probeUrl: true,
        resolverOverride: ({
          required source,
          required platformCode,
          required quality,
          required musicInfo,
        }) async {
          if (source.id == 'dead_fast') {
            return const ResolveUrlResult(
              success: true,
              url: 'https://cdn.example.com/dead_403.flac',
              latencyMs: 50,
              message: 'ok',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
          return const ResolveUrlResult(
            success: true,
            url: 'https://cdn.example.com/alive.flac',
            latencyMs: 210,
            headers: {'Referer': 'https://y.qq.com/'},
            message: 'ok',
          );
        },
        probeOverride: (url, headers) async {
          if (url.contains('dead_403')) return false;
          return headers?['Referer'] == 'https://y.qq.com/';
        },
      );

      expect(raced.result.success, isTrue);
      expect(raced.winner?.id, 'alive_good');
      expect(raced.result.url, 'https://cdn.example.com/alive.flac');
      expect(raced.result.headers?['Referer'], 'https://y.qq.com/');

      // 探活失败的源记为失败，胜出源记为成功
      expect(
        CustomAudioSourceService.getPlatformHealth('dead_fast', 'tx')?.failureCount,
        1,
      );
      expect(
        CustomAudioSourceService.getPlatformHealth('alive_good', 'tx')?.successCount,
        1,
      );
    });

    test('probePlayableUrl validates real HTTP responses (206 audio ok; 403 / html / tiny clip rejected)', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/ok.flac') {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/flac');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-1/3500000',
          );
          req.response.add(const [0x66, 0x4C]);
        } else if (path == '/forbidden.flac') {
          req.response.statusCode = HttpStatus.forbidden;
        } else if (path == '/error.html') {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'text/html; charset=utf-8');
          req.response.write('<html>error</html>');
        } else if (path == '/tiny.mp3') {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/mpeg');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-1/12000',
          );
          req.response.add(const [0x49, 0x44]);
        }
        await req.response.close();
      });

      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = prevOverrides;
      });

      final base = 'http://127.0.0.1:${server.port}';
      expect(await CustomAudioSourceService.probePlayableUrl('$base/ok.flac'), isTrue);
      expect(await CustomAudioSourceService.probePlayableUrl('$base/forbidden.flac'), isFalse);
      expect(await CustomAudioSourceService.probePlayableUrl('$base/error.html'), isFalse);
      expect(await CustomAudioSourceService.probePlayableUrl('$base/tiny.mp3'), isFalse);
    });

    test('checkAndUpdateAllSources hot-updates remote scripts in place and skips local-only sources', () async {
      final remoteUpdatable = _makeSource(
        id: 'remote_1',
        name: '星海音源',
        version: '1.0.0',
        sourceUrl: 'https://example.com/xinghai.js',
        rawScript: '// @name 星海音源\n// @version 1.0.0\nconsole.log(1);',
        enabled: true,
      );
      final remoteLatest = _makeSource(
        id: 'remote_2',
        name: '稳态音源',
        version: '2.1.0',
        sourceUrl: 'https://example.com/stable.js',
        rawScript: '// @name 稳态音源\n// @version 2.1.0\nconsole.log(2);',
        enabled: false,
      );
      final localOnly = _makeSource(
        id: 'local_1',
        name: '本地脚本',
        version: '1.0.0',
        sourceUrl: '',
        rawScript: '// local',
      );

      final list = <CustomAudioSource>[remoteUpdatable, remoteLatest, localOnly];
      final summary = await CustomAudioSourceService.checkAndUpdateAllSources(
        list,
        fetcherOverride: (url) async {
          if (url.contains('xinghai.js')) {
            return '// @name 星海音源\n// @version 1.2.5\n// @author 道焱\nconsole.log(2);';
          }
          return '// @name 稳态音源\n// @version 2.1.0\nconsole.log(2);';
        },
      );

      expect(summary.checkedCount, 2);
      expect(summary.updatedCount, 1);
      expect(summary.failedCount, 0);
      expect(list[0].id, 'remote_1');
      expect(list[0].version, '1.2.5');
      expect(list[0].enabled, isTrue);
      expect(list[0].rawScript, contains('console.log(2);'));
      expect(list[1].version, '2.1.0');
      expect(list[1].enabled, isFalse);
      expect(list[2].id, 'local_1');
    });

    testWidgets('SettingsSheet custom sources tab renders global and per-source update buttons', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = PlayerSettings(
        customSources: [
          _makeSource(
            id: 'remote_ui_1',
            name: '远程测试源',
            version: '1.0.0',
            sourceUrl: 'https://example.com/demo.js',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: SettingsSheet(
              settings: settings,
              initialTab: 0,
              initialSourceSubTab: 1,
              onSettingsChanged: () {},
              onPlatformSongsImported: (_, _) => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final checkAllBtn = find.byKey(
        const ValueKey('check_custom_sources_update_btn'),
      );
      final singleUpdateBtn = find.byKey(
        const ValueKey('update_custom_source_remote_ui_1'),
      );
      await tester.ensureVisible(checkAllBtn);
      expect(checkAllBtn, findsOneWidget);
      await tester.ensureVisible(singleUpdateBtn);
      expect(singleUpdateBtn, findsOneWidget);
    });

    test('testCustomSourceAllPlatforms checks tx/wy/kg/kw quality+latency and persists badges', () async {
      final src = _makeSource(
        id: 'full_check_1',
        name: '全能体检源',
      );
      final result = await CustomAudioSourceService.testCustomSourceAllPlatforms(
        src,
        probeUrl: true,
        resolverOverride: ({
          required source,
          required platformCode,
          required quality,
          required musicInfo,
        }) async {
          if (platformCode == 'tx' && quality == AudioQuality.sq) {
            return const ResolveUrlResult(
              success: true,
              url: 'https://cdn.example.com/tx_sq.flac',
              latencyMs: 180,
              message: 'ok',
            );
          }
          if (platformCode == 'wy' && quality == AudioQuality.hq) {
            return const ResolveUrlResult(
              success: true,
              url: 'https://cdn.example.com/wy_hq.mp3',
              latencyMs: 260,
              message: 'ok',
            );
          }
          if (platformCode == 'kw' && quality == AudioQuality.sq) {
            return const ResolveUrlResult(
              success: true,
              url: 'https://cdn.example.com/kw_sq.flac',
              latencyMs: 220,
              message: 'ok',
            );
          }
          return const ResolveUrlResult(success: false, message: 'unavailable');
        },
        probeOverride: (url, headers) async => true,
      );

      expect(result.anySuccess, isTrue);
      expect(result.items.length, 4);
      expect(result.badgesMap['tx'], 'SQ 180ms');
      expect(result.badgesMap['wy'], 'HQ 260ms');
      expect(result.badgesMap['kg'], '×');
      expect(result.badgesMap['kw'], 'SQ 220ms');
      expect(result.avgLatencyMs, 220);
      expect(src.platformHealthBadges['tx'], 'SQ 180ms');
      expect(src.platformHealthBadges['kg'], '×');

      // 校验 isPinned 与 platformHealthBadges 序列化往返
      src.isPinned = true;
      final restored = CustomAudioSource.fromJson(src.toJson());
      expect(restored.isPinned, isTrue);
      expect(restored.platformHealthBadges['tx'], 'SQ 180ms');
      expect(restored.platformHealthBadges['wy'], 'HQ 260ms');
      expect(restored.platformHealthBadges['kg'], '×');
    });

    test('togglePinAndReorder, moveSourceOrder, and pinned priority boost in rankSourcesForPlatform', () {
      final s1 = _makeSource(id: 's1', name: '源1', avgLatencyMs: 120);
      final s2 = _makeSource(id: 's2', name: '源2', avgLatencyMs: 350);
      final s3 = _makeSource(id: 's3', name: '源3', avgLatencyMs: 500);
      final list = <CustomAudioSource>[s1, s2, s3];

      // 置顶 s3 -> 移至首位且排在竞速最前
      expect(CustomAudioSourceService.togglePinAndReorder(list, 's3'), isTrue);
      expect(list.map((e) => e.id).toList(), ['s3', 's1', 's2']);
      expect(s3.isPinned, isTrue);

      final ranked = CustomAudioSourceService.rankSourcesForPlatform(list, 'tx');
      expect(ranked.first.id, 's3');

      // 同普通组内将 s2 上移至 s1 前
      expect(
        CustomAudioSourceService.moveSourceOrder(list, 's2', moveUp: true),
        isTrue,
      );
      expect(list.map((e) => e.id).toList(), ['s3', 's2', 's1']);

      // 取消置顶 s3 -> 移出置顶区
      expect(CustomAudioSourceService.togglePinAndReorder(list, 's3'), isFalse);
      expect(s3.isPinned, isFalse);
      expect(list.map((e) => e.id).toList(), ['s3', 's2', 's1']);
    });

    testWidgets('SettingsSheet supports pinning, health badges display, and restoring hidden invalid sources', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final s1 = _makeSource(
        id: 'active_1',
        name: '一号音源',
        sourceUrl: 'https://example.com/1.js',
      )..platformHealthBadges.addAll({'tx': 'SQ 180ms', 'kg': '×'});
      final s2 = _makeSource(
        id: 'active_2',
        name: '二号音源',
        sourceUrl: 'https://example.com/2.js',
      );
      final dead = _makeSource(
        id: 'dead_1',
        name: '失效隐藏源',
        sourceUrl: 'https://example.com/dead.js',
        enabled: false,
      )..isInvalid = true;

      final settings = PlayerSettings(
        customSources: [s1, s2, dead],
        invalidSourceUrls: ['https://example.com/dead.js'],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: SettingsSheet(
              settings: settings,
              initialTab: 0,
              initialSourceSubTab: 1,
              onSettingsChanged: () {},
              onPlatformSongsImported: (_, _) => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 卡片展示全平台体检徽章
      expect(find.text('QQ:SQ 180ms'), findsOneWidget);
      expect(find.text('酷狗:×'), findsOneWidget);

      // 2. 点击「置顶」将二号音源置顶并排至首位
      final pinBtn = find.byKey(const ValueKey('pin_custom_source_active_2'));
      await tester.ensureVisible(pinBtn);
      await tester.tap(pinBtn);
      await tester.pumpAndSettle();
      expect(settings.customSources.first.id, 'active_2');
      expect(settings.customSources.first.isPinned, isTrue);
      expect(find.text('已置顶'), findsOneWidget);

      // 3. 点击「查看/恢复已隐藏失效源」并执行「一键全部恢复」
      final invalidMgrBtn = find.byKey(
        const ValueKey('open_invalid_sources_manager_btn'),
      );
      await tester.ensureVisible(invalidMgrBtn);
      await tester.tap(invalidMgrBtn);
      await tester.pumpAndSettle();
      expect(find.text('已隐藏的失效音源'), findsOneWidget);
      expect(find.text('失效隐藏源'), findsOneWidget);

      final restoreAllBtn = find.byKey(
        const ValueKey('restore_all_invalid_sources_btn'),
      );
      await tester.tap(restoreAllBtn);
      await tester.pumpAndSettle();

      expect(dead.isInvalid, isFalse);
      expect(settings.invalidSourceUrls, isEmpty);
      expect(find.text('失效隐藏源'), findsOneWidget);
    });
  });
}
