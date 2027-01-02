import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/main.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/app_storage_service.dart';

void main() {
  SongInfo makeSong(
    String id,
    String title,
    String artist, {
    String? onlineSource,
    Map<String, dynamic>? onlineMeta,
  }) {
    return SongInfo(
      id: id,
      title: title,
      artist: artist,
      quality: MockMusicData.playlist.first.quality,
      duration: const Duration(minutes: 3, seconds: 45),
      initialPosition: Duration.zero,
      lyrics: const [],
      onlineSource: onlineSource,
      onlineMeta: onlineMeta,
    );
  }

  testWidgets(
    '播放列表搜索：默认搜全部可见歌单/收藏夹/在线曲目，支持指定单个收藏夹或歌单搜索并点击播放',
    (WidgetTester tester) async {
      final favSong = makeSong('s_fav_1', '夜曲收藏版', '周杰伦');
      final nightPlSong = makeSong('s_night_1', '夜曲深夜版', '陈奕迅');
      final sportPlSong = makeSong('s_sport_1', '夜曲燃脂版', '林俊杰');
      final onlineSong = makeSong(
        's_online_1',
        '夜曲在线试听',
        '邓紫棋',
        onlineSource: 'wy',
        onlineMeta: const {'album': '在线专辑'},
      );
      final hiddenPlatSong = makeSong(
        's_hidden_kugou_1',
        '夜曲隐藏平台曲',
        '未知歌手',
        onlineSource: 'kg',
        onlineMeta: const {'importPlatform': 'kugou'},
      );

      final settings = PlayerSettings(
        customPlaylists: [
          CustomPlaylist(
            id: 'pl_night',
            name: '深夜歌单',
            tracks: [nightPlSong, onlineSong],
          ),
          CustomPlaylist(
            id: 'pl_sport',
            name: '运动歌单',
            tracks: [sportPlSong],
          ),
        ],
        activeLibraryKeys: ['pl:pl_night'],
      );
      final kugouPlat = settings.platforms.firstWhere((p) => p.id == 'kugou');
      kugouPlat.isConnected = true;
      kugouPlat.importedCount = 1;

      SharedPreferences.setMockInitialValues({});
      await AppStorageService.save(
        settings: settings,
        playlist: [nightPlSong, onlineSong],
        recentlyPlayed: const [],
        favoriteSongIds: {'s_fav_1'},
        favoriteSongs: [favSong],
        libraryCatalog: {
          'plat:kugou': [hiddenPlatSong],
        },
        loopMode: PlayLoopMode.listLoop,
        songIndex: 0,
      );
      final payload = (await SharedPreferences.getInstance())
          .getString('xiangyue_app_state_v1')!;
      SharedPreferences.setMockInitialValues({
        'xiangyue_app_state_v1': payload,
      });

      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 250));

      // 打开播放界面右下角播放列表
      await tester.tap(find.bySemanticsLabel('播放列表'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 400));

      // 确认搜索栏核心控件存在
      final scopeBtn = find.byKey(const ValueKey('playlist_search_scope_btn'));
      final inputField = find.byKey(const ValueKey('playlist_search_input'));
      final submitBtn = find.byKey(const ValueKey('playlist_search_submit_btn'));
      expect(scopeBtn, findsOneWidget);
      expect(inputField, findsOneWidget);
      expect(submitBtn, findsOneWidget);
      expect(find.text('全部可见'), findsOneWidget);

      // 1. 默认「全部可见」搜索「夜曲」：应命中收藏夹、深夜歌单、运动歌单与在线曲目，不含未显示的隐藏平台曲目
      await tester.enterText(inputField, '夜曲');
      await tester.tap(submitBtn);
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.byKey(const ValueKey('playlist_search_result_s_fav_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_night_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_sport_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_online_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_hidden_kugou_1')),
        findsNothing,
      );

      // 2. 切换范围为指定「收藏夹」：只显示收藏夹歌曲
      await tester.tap(scopeBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final favScopeItem = find.byKey(
        const ValueKey('playlist_search_scope_item_fav'),
      );
      await tester.ensureVisible(favScopeItem);
      await tester.tap(favScopeItem);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey('playlist_search_result_s_fav_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_night_1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_sport_1')),
        findsNothing,
      );

      // 3. 切换范围为指定「运动歌单」：只显示运动歌单歌曲，并可点击播放
      await tester.tap(scopeBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final sportScopeItem = find.byKey(
        const ValueKey('playlist_search_scope_item_pl:pl_sport'),
      );
      await tester.ensureVisible(sportScopeItem);
      await tester.tap(sportScopeItem);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final sportHit = find.byKey(
        const ValueKey('playlist_search_result_s_sport_1'),
      );
      expect(sportHit, findsOneWidget);
      expect(
        find.byKey(const ValueKey('playlist_search_result_s_fav_1')),
        findsNothing,
      );

      // 4. 清空搜索后恢复原播放列表视图
      await tester.tap(find.byKey(const ValueKey('playlist_search_clear_btn')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.textContaining('中找到'), findsNothing);
      expect(find.text('享乐 · 播放列表 (2)'), findsOneWidget);

      // 5. 再次搜索并点击结果播放，验证触发切歌（不破坏原播放列表）
      await tester.enterText(inputField, '燃脂');
      await tester.tap(submitBtn);
      await tester.pump(const Duration(milliseconds: 250));
      expect(sportHit, findsOneWidget);
      await tester.tap(sportHit);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('享乐 · 播放列表 (2)'), findsOneWidget);
    },
  );
}
