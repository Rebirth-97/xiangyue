import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/custom_audio_source_service_io.dart';

void main() {
  group('Built-in 4 audio sources & 77f77 latest directory & 24h auto checkup', () {
    test('All 4 built-in JS assets exist and load idempotently', () async {
      expect(CustomAudioSourceService.builtInAudioSourceSpecs.length, 4);

      final settings = PlayerSettings();
      final added1 =
          await CustomAudioSourceService.ensureBuiltInAudioSourcesLoaded(
        settings,
        assetLoader: (path) => File(path).readAsString(),
      );
      expect(added1, 4);
      expect(settings.customSources.length, 4);
      expect(
        settings.customSources.map((e) => e.id).toList(),
        [
          'builtin_lx_doubao',
          'builtin_lx_qixian',
          'builtin_lx_anne',
          'builtin_lx_xingchen',
        ],
      );
      for (final s in settings.customSources) {
        expect(s.rawScript.length, greaterThan(10000));
        expect(s.enabled, isTrue);
        expect(s.isInvalid, isFalse);
        expect(s.isBuiltInRepoOrigin, isTrue);
      }

      // 再次调用必须幂等不重复追加
      final added2 =
          await CustomAudioSourceService.ensureBuiltInAudioSourcesLoaded(
        settings,
        assetLoader: (path) => File(path).readAsString(),
      );
      expect(added2, 0);
      expect(settings.customSources.length, 4);
    });

    test('parseLxDirectoryAllFiles prioritizes latest Vxxxxxx/优质 and deduplicates', () {
      final rawFiles = <Map<String, dynamic>>[
        for (int i = 0; i < 35; i++)
          {
            'name': '旧源_$i.js',
            'path': 'V2603_latest/优质/旧源_$i.js',
            'category': '优质',
          },
        {
          'name': '星尘音源 V1.1.0.js',
          'path': 'V261228/优质/星尘音源 V1.1.0.js',
          'category': '优质',
        },
        {
          'name': '星尘音源 V1.1.0.js',
          'path': 'V270101-安卓6兼容/优质/星尘音源 V1.1.0.js',
          'category': '优质',
        },
        {
          'name': '星尘音源 V1.1.0.js',
          'path': 'V270101/优质/星尘音源 V1.1.0.js',
          'category': '优质',
        },
        {
          'name': '栖弦Dev1.1.2蛊.js',
          'path': 'V270101/优质/栖弦Dev1.1.2蛊.js',
          'category': '优质',
        },
      ];

      final parsed = CustomAudioSourceService.parseLxDirectoryAllFiles(
        rawFiles,
        baseUrl: 'https://77f77.48364836.xyz/lx/',
      );
      expect(parsed.length, 30);
      // 最新的 V270101/优质 必须排在最前面，且星尘不重复、不选安卓6兼容旧副本
      final topNames = parsed.take(2).map((e) => e.name).toSet();
      expect(topNames, containsAll(['星尘音源 V1.1.0', '栖弦Dev1.1.2蛊']));
      final xingchenItems =
          parsed.where((e) => e.name == '星尘音源 V1.1.0').toList();
      expect(xingchenItems.length, 1);
      expect(
        Uri.decodeComponent(xingchenItems.first.downloadUrl),
        contains('V270101/优质/星尘音源 V1.1.0.js'),
      );
    });

    test('24h periodic full-platform checkup checks built-in + custom, ranks best to top, and respects interval', () async {
      final t0 = DateTime(2027, 1, 1, 12, 0, 0);
      final settings = PlayerSettings(
        customSources: [
          CustomAudioSource(
            id: 'builtin_bad',
            name: '失效内置源',
            rawScript: '/* script */',
            isBuiltInRepoOrigin: true,
          ),
          CustomAudioSource(
            id: 'builtin_mid',
            name: '普通内置源',
            rawScript: '/* script */',
            isBuiltInRepoOrigin: true,
          ),
          CustomAudioSource(
            id: 'user_custom_best',
            name: '用户自定义全平台最优源',
            rawScript: '/* script */',
            isBuiltInRepoOrigin: false,
          ),
        ],
      );

      expect(
        CustomAudioSourceService.isPeriodicSourceCheckupDue(settings, now: t0),
        isTrue,
      );

      final res1 = await CustomAudioSourceService.runPeriodicAllSourcesCheckup(
        settings,
        now: t0,
        checkupOverride: (src) async {
          if (src.id == 'builtin_bad') {
            return const FullPlatformCheckupResult(
              items: [],
              anySuccess: false,
              summaryLine: 'QQ:× · 网易:× · 酷狗:× · 酷我:×',
              badgesMap: {'tx': '×', 'wy': '×', 'kg': '×', 'kw': '×'},
            );
          }
          if (src.id == 'builtin_mid') {
            return const FullPlatformCheckupResult(
              items: [],
              anySuccess: true,
              avgLatencyMs: 900,
              summaryLine: 'QQ:HQ · 网易:× · 酷狗:× · 酷我:SQ',
              badgesMap: {'tx': 'HQ 900ms', 'wy': '×', 'kg': '×', 'kw': 'SQ 900ms'},
            );
          }
          return const FullPlatformCheckupResult(
            items: [],
            anySuccess: true,
            avgLatencyMs: 320,
            summaryLine: 'QQ:SQ · 网易:SQ · 酷狗:SQ · 酷我:SQ',
            badgesMap: {
              'tx': 'SQ 320ms',
              'wy': 'SQ 300ms',
              'kg': 'SQ 340ms',
              'kw': 'SQ 320ms',
            },
          );
        },
      );

      expect(res1.executed, isTrue);
      expect(res1.checkedCount, 3);
      expect(res1.validCount, 2);
      expect(res1.bestSource?.id, 'user_custom_best');
      // 排序结果：最优 4/4 SQ 置顶 -> 次优 2/4 -> 失效源沉底并标 isInvalid
      expect(
        settings.customSources.map((s) => s.id).toList(),
        ['user_custom_best', 'builtin_mid', 'builtin_bad'],
      );
      expect(settings.customSources.first.enabled, isTrue);
      expect(settings.customSources.last.isInvalid, isTrue);
      expect(settings.lastFullSourceCheckupAtMs, t0.millisecondsSinceEpoch);

      // JSON 序列化往返保留时间戳
      final restored = PlayerSettings.fromJson(settings.toJson());
      expect(restored.lastFullSourceCheckupAtMs, t0.millisecondsSinceEpoch);

      // 未满 24 小时（例如 12 小时后）不会重复触发
      final t12h = t0.add(const Duration(hours: 12));
      expect(
        CustomAudioSourceService.isPeriodicSourceCheckupDue(settings, now: t12h),
        isFalse,
      );
      final resSkip =
          await CustomAudioSourceService.runPeriodicAllSourcesCheckup(
        settings,
        now: t12h,
        checkupOverride: (_) async => throw StateError('should not run'),
      );
      expect(resSkip.executed, isFalse);

      // 满 24 小时后再次自动触发
      final t24h = t0.add(const Duration(hours: 24));
      expect(
        CustomAudioSourceService.isPeriodicSourceCheckupDue(settings, now: t24h),
        isTrue,
      );
    });

    test('24h online repo read-only probe caches recommendations without auto-installing and sorts repo items', () async {
      await CustomAudioSourceService.clearCachedRepoProbeResults();
      final t0 = DateTime(2027, 1, 2, 10, 0, 0);
      final settings = PlayerSettings(
        sourceRepos: [
          AudioSourceRepoConfig(
            id: 'repo_test_online',
            name: '测试在线仓库',
            url: 'https://example.com/repo',
            isDefault: true,
          ),
        ],
      );

      final items = const [
        RepoAudioSourceItem(
          name: '失效在线源',
          downloadUrl: 'https://example.com/bad.js',
          repoTag: 'LX',
        ),
        RepoAudioSourceItem(
          name: '普通单平台源',
          downloadUrl: 'https://example.com/single.js',
          repoTag: 'LX',
        ),
        RepoAudioSourceItem(
          name: '全平台极速优质源',
          downloadUrl: 'https://example.com/super.js',
          repoTag: 'LX',
        ),
      ];

      final res = await CustomAudioSourceService.runPeriodicOnlineReposProbe(
        settings,
        now: t0,
        autoUpgradeDefaultIfBetter: false,
        repoFetcherOverride: (_) async => items,
        probeOverride: (item, repo) async {
          if (item.downloadUrl.endsWith('bad.js')) {
            return RepoSourceProbeResult(
              downloadUrl: item.downloadUrl,
              name: item.name,
              repoId: repo.id,
              repoName: repo.name,
              valid: false,
              okPlatformCount: 0,
              sqPlatformCount: 0,
              badgesMap: const {'tx': '×', 'wy': '×', 'kg': '×', 'kw': '×'},
              summaryLine: 'QQ:× · 网易:× · 酷狗:× · 酷我:×',
              score: -1000000,
              probedAtMs: t0.millisecondsSinceEpoch,
            );
          }
          if (item.downloadUrl.endsWith('single.js')) {
            return RepoSourceProbeResult(
              downloadUrl: item.downloadUrl,
              name: item.name,
              repoId: repo.id,
              repoName: repo.name,
              valid: true,
              okPlatformCount: 1,
              sqPlatformCount: 1,
              avgLatencyMs: 500,
              badgesMap: const {'kw': 'SQ 500ms'},
              summaryLine: '酷我:SQ 500ms',
              score: 12000,
              probedAtMs: t0.millisecondsSinceEpoch,
            );
          }
          return RepoSourceProbeResult(
            downloadUrl: item.downloadUrl,
            name: item.name,
            repoId: repo.id,
            repoName: repo.name,
            valid: true,
            okPlatformCount: 4,
            sqPlatformCount: 4,
            avgLatencyMs: 420,
            badgesMap: const {
              'tx': 'SQ 420ms',
              'wy': 'SQ 400ms',
              'kg': 'SQ 450ms',
              'kw': 'SQ 410ms',
            },
            summaryLine: 'QQ:SQ 420ms · 网易:SQ 400ms · 酷狗:SQ 450ms · 酷我:SQ 410ms',
            score: 49580,
            probedAtMs: t0.millisecondsSinceEpoch,
          );
        },
      );

      expect(res.executed, isTrue);
      expect(res.probedCount, 3);
      expect(res.validCount, 2);
      // 严格只读：绝不自动往 settings.customSources 写入脚本
      expect(settings.customSources, isEmpty);
      // 失效源自动记入隐藏列表
      expect(settings.invalidSourceUrls, contains('https://example.com/bad.js'));
      // 推荐列表仅含优质多平台源
      expect(res.recommended.length, 1);
      expect(res.recommended.first.name, '全平台极速优质源');
      expect(settings.lastOnlineRepoProbeAtMs, t0.millisecondsSinceEpoch);

      // 排序：高分优质源置顶 -> 普通可用源 -> 失效源沉底
      final probes = await CustomAudioSourceService.loadCachedRepoProbeResults(now: t0);
      final sorted = CustomAudioSourceService.sortRepoItemsWithProbes(items, probes);
      expect(
        sorted.map((e) => e.name).toList(),
        ['全平台极速优质源', '普通单平台源', '失效在线源'],
      );

      // 用户自行下载安装该优质源后，推荐提示自动消失
      settings.customSources.add(
        CustomAudioSource(
          id: 'installed_super',
          name: '全平台极速优质源',
          sourceUrl: 'https://example.com/super.js',
          rawScript: '/* ok */',
        ),
      );
      expect(
        CustomAudioSourceService.getRecommendedOnlineRepoSources(
          settings,
          probesOverride: probes,
        ),
        isEmpty,
      );

      // 未满 24h 不重复探测
      expect(
        CustomAudioSourceService.isOnlineRepoProbeDue(
          settings,
          now: t0.add(const Duration(hours: 10)),
        ),
        isFalse,
      );
      expect(
        CustomAudioSourceService.isOnlineRepoProbeDue(
          settings,
          now: t0.add(const Duration(hours: 24)),
        ),
        isTrue,
      );
      await CustomAudioSourceService.clearCachedRepoProbeResults();
    });

    test('Online high-quality source better than local default auto-downloads and promotes to top without confirmation', () async {
      await CustomAudioSourceService.clearCachedRepoProbeResults();
      final t0 = DateTime(2027, 1, 3, 9, 0, 0);
      final localOld = CustomAudioSource(
        id: 'local_default_3p',
        name: '本地3平台默认源',
        sourceUrl: 'https://example.com/local_3p.js',
        rawScript: '/* local */',
        avgLatencyMs: 900,
        platformHealthBadges: {
          'tx': 'HQ 900ms',
          'wy': 'SQ 850ms',
          'kw': 'SQ 950ms',
          'kg': '×',
        },
      );
      final settings = PlayerSettings(
        customSources: [localOld],
        sourceRepos: [
          AudioSourceRepoConfig(
            id: 'repo_auto_upgrade',
            name: '自动优选源库',
            url: 'https://example.com/repo_upgrade',
            isDefault: true,
          ),
        ],
      );

      const onlineBetterItem = RepoAudioSourceItem(
        name: '在线4平台无损神源',
        downloadUrl: 'https://example.com/better_4p.js',
        repoTag: 'LX',
      );
      const onlineWeakerItem = RepoAudioSourceItem(
        name: '在线2平台普通源',
        downloadUrl: 'https://example.com/weaker_2p.js',
        repoTag: 'LX',
      );

      int importedCalls = 0;
      final res = await CustomAudioSourceService.runPeriodicOnlineReposProbe(
        settings,
        now: t0,
        repoFetcherOverride: (_) async => [onlineWeakerItem, onlineBetterItem],
        probeOverride: (item, repo) async {
          if (item.downloadUrl.endsWith('better_4p.js')) {
            return RepoSourceProbeResult(
              downloadUrl: item.downloadUrl,
              name: item.name,
              repoId: repo.id,
              repoName: repo.name,
              valid: true,
              okPlatformCount: 4,
              sqPlatformCount: 4,
              avgLatencyMs: 380,
              badgesMap: const {
                'tx': 'SQ 380ms',
                'wy': 'SQ 360ms',
                'kg': 'SQ 400ms',
                'kw': 'SQ 380ms',
              },
              summaryLine: 'QQ:SQ 380ms · 网易:SQ 360ms · 酷狗:SQ 400ms · 酷我:SQ 380ms',
              score: 49620,
              probedAtMs: t0.millisecondsSinceEpoch,
            );
          }
          return RepoSourceProbeResult(
            downloadUrl: item.downloadUrl,
            name: item.name,
            repoId: repo.id,
            repoName: repo.name,
            valid: true,
            okPlatformCount: 2,
            sqPlatformCount: 2,
            avgLatencyMs: 500,
            badgesMap: const {'tx': 'SQ 500ms', 'kw': 'SQ 500ms'},
            summaryLine: 'QQ:SQ 500ms · 酷我:SQ 500ms',
            score: 24500,
            probedAtMs: t0.millisecondsSinceEpoch,
          );
        },
        importerOverride: (winner) async {
          importedCalls++;
          return CustomAudioSource(
            id: 'imported_better_4p',
            name: winner.name,
            sourceUrl: winner.downloadUrl,
            rawScript: '/* better 4p script */',
            isBuiltInRepoOrigin: true,
          );
        },
      );

      expect(res.executed, isTrue);
      expect(importedCalls, 1);
      expect(res.autoUpgradedSource?.id, 'imported_better_4p');
      // 新的更优在线源自动置顶为索引 0（默认首选源），原本地源保留为容灾备份
      expect(settings.customSources.length, 2);
      expect(settings.customSources.first.id, 'imported_better_4p');
      expect(settings.customSources.first.enabled, isTrue);
      expect(settings.customSources[1].id, 'local_default_3p');
      // 已自动安装的源不再出现在未安装推荐提示中，次优 2平台双SQ 源仍留在提示列表中
      expect(
        res.recommended.any((r) => r.downloadUrl == onlineBetterItem.downloadUrl),
        isFalse,
      );
      expect(
        res.recommended.any((r) => r.downloadUrl == onlineWeakerItem.downloadUrl),
        isTrue,
      );

      // 当本地默认源已经达到 4/4 SQ 380ms 时，同档位但仅快 80ms（<150ms防抖）的在线源不触发无意义替换
      final slightFaster = RepoSourceProbeResult(
        downloadUrl: 'https://example.com/slight.js',
        name: '略快源',
        valid: true,
        okPlatformCount: 4,
        sqPlatformCount: 4,
        avgLatencyMs: 300,
        badgesMap: const {'tx': 'SQ', 'wy': 'SQ', 'kg': 'SQ', 'kw': 'SQ'},
        summaryLine: '4/4 SQ',
        score: 49700,
        probedAtMs: t0.millisecondsSinceEpoch,
      );
      expect(
        CustomAudioSourceService.isOnlineSourceBetterThanLocalDefault(
          slightFaster,
          settings.customSources.first,
        ),
        isFalse,
      );

      await CustomAudioSourceService.clearCachedRepoProbeResults();
    });
  });
}
