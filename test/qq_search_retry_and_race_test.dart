import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/custom_audio_source_service_io.dart';
import 'package:xiangyue_music/widgets/custom_source_search_sheet.dart';

SongInfo _makeSong({
  required String id,
  required String title,
  required String artist,
  required String formatCode,
  required String onlineSource,
}) {
  return SongInfo(
    id: id,
    title: title,
    artist: artist,
    quality: AudioQuality.standard,
    duration: const Duration(minutes: 4, seconds: 43),
    initialPosition: Duration.zero,
    lyrics: const [],
    formatCode: formatCode,
    onlineSource: onlineSource,
  );
}

void main() {
  group('QQ Music search 2001 retry & CustomSourceSearchSheet race guard', () {
    test('searchOnlineSongs retries QQ Music with mobile comm when first attempt returns req.code=2001 empty list', () async {
      final calls = <({Map<String, dynamic> comm, String ua})>[];
      final songs = await CustomAudioSourceService.searchOnlineSongs(
        keyword: '浮夸',
        platformCode: 'tx',
        defaultQuality: AudioQuality.standard,
        qqPostOverride: (url, body, headers) async {
          final parsed = jsonDecode(body) as Map<String, dynamic>;
          final comm = (parsed['comm'] as Map).cast<String, dynamic>();
          calls.add((comm: comm, ua: headers['User-Agent'] ?? ''));

          if (calls.length == 1) {
            // 模拟 QQ 音乐网关偶发返回 HTTP 200 + req.code=2001 空列表
            return jsonEncode({
              'code': 0,
              'req': {
                'code': 2001,
                'data': {
                  'body': {
                    'song': {'list': []},
                  },
                },
              },
            });
          }

          return jsonEncode({
            'code': 0,
            'req': {
              'code': 0,
              'data': {
                'body': {
                  'song': {
                    'list': [
                      {
                        'mid': '003aAYrm3GE0Ac',
                        'name': '浮夸',
                        'singer': [
                          {'name': '陈奕迅'},
                        ],
                        'interval': 283,
                      },
                    ],
                  },
                },
              },
            },
          });
        },
      );

      expect(calls.length, 2);
      expect(calls[0].comm['ct'], '19');
      expect(calls[0].ua, contains('Windows NT'));
      expect(calls[1].comm['ct'], '11');
      expect(calls[1].comm['tmeAppID'], 'qqmusic');
      expect(songs.length, 1);
      expect(songs.first.id, 'tx_003aAYrm3GE0Ac');
      expect(songs.first.title, '浮夸');
      expect(songs.first.artist, '陈奕迅');
    });

    testWidgets('CustomSourceSearchSheet ignores stale response when switching platforms rapidly', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1242, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final wyCompleter = Completer<List<SongInfo>>();
      final txSecondCompleter = Completer<List<SongInfo>>();
      int txCount = 0;

      final settings = PlayerSettings(
        customSources: [
          CustomAudioSource(
            id: 'src_invalid',
            name: '失效源',
            rawScript: '// invalid',
            enabled: true,
            isInvalid: true,
            supportedPlatforms: const ['kw'],
          ),
          CustomAudioSource(
            id: 'src_valid',
            name: '有效源',
            rawScript: '// valid',
            enabled: true,
            isInvalid: false,
            supportedPlatforms: const ['tx', 'wy'],
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: CustomSourceSearchSheet(
              settings: settings,
              libraryCatalog: const {},
              favoriteSongIds: const {},
              onPlayEphemeralSong: (_) {},
              onAddSongToTarget: (_, _) => 'ok',
              onDownloadSong: (_, _) async {},
              onOpenSettings: () {},
              searchOverride: ({
                required keyword,
                required platformCode,
                required defaultQuality,
              }) {
                if (platformCode == 'tx') {
                  txCount++;
                  if (txCount == 1) {
                    return Future.value(const []);
                  }
                  return txSecondCompleter.future;
                }
                return wyCompleter.future;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 输入「浮夸」并在 QQ 音乐首次搜索
      await tester.enterText(
        find.byKey(const ValueKey('custom_search_input')),
        '浮夸',
      );
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();

      // 快速切到网易云（慢响应），再立刻切回 QQ 音乐（快响应）
      await tester.tap(find.byKey(const ValueKey('search_platform_chip_wy')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('search_platform_chip_tx')));
      await tester.pump();

      // QQ 音乐结果先返回
      txSecondCompleter.complete([
        _makeSong(
          id: 'tx_fukua',
          title: '浮夸 (QQ版)',
          artist: '陈奕迅',
          formatCode: 'QQ在线',
          onlineSource: 'tx',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('浮夸 (QQ版)'), findsOneWidget);

      // 网易云过期结果晚返回，必须被 _searchSeq 丢弃，绝不覆盖 QQ 音乐结果
      wyCompleter.complete([
        _makeSong(
          id: 'wy_fukua',
          title: '浮夸 (网易云过期)',
          artist: '陈奕迅',
          formatCode: '网易在线',
          onlineSource: 'wy',
        ),
      ]);
      await tester.pumpAndSettle();

      expect(find.text('浮夸 (QQ版)'), findsOneWidget);
      expect(find.text('浮夸 (网易云过期)'), findsNothing);
    });
  });
}
