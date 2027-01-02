import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/discovery_ui_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/app_storage_service.dart';
import 'package:xiangyue_music/services/config_backup_codec.dart';
import 'package:xiangyue_music/services/discovery_recommendation_service_io.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/immersion_side_drawer.dart';
import 'package:xiangyue_music/widgets/recommendation_hub_sheet.dart';

void main() {
  SongInfo makeSong(String id, String title, String artist) {
    return SongInfo(
      id: id,
      title: title,
      artist: artist,
      quality: AudioQuality.sq,
      duration: const Duration(minutes: 3, seconds: 40),
      initialPosition: Duration.zero,
      lyrics: const [],
    );
  }

  test(
    'DiscoveryRecommendationService filters disliked tracks permanently and adapts ranking to exploreBalance & feedback',
    () async {
      final settings = PlayerSettings();
      final favSong = makeSong('fav_1', '晴天', '周杰伦');
      final recentSong = makeSong('rec_1', '七里香', '周杰伦');

      final candidates = <SongInfo>[
        makeSong('c_new_1', '星河远航', '新锐独立乐队'),
        makeSong('c_disliked', '被滑掉的歌', '路人歌手'),
        makeSong('c_fam_1', '夜曲', '周杰伦'),
        makeSong('c_new_2', '海岸微风', '宝藏新人'),
      ];

      // 1. 左滑丢弃 c_disliked 后永久拉黑不再推荐（跨 ID 与 歌名+歌手 双重拦截）
      settings.discoveryPreference.recordDislikedTrack(
        id: 'c_disliked',
        title: '被滑掉的歌',
        artist: '路人歌手',
      );
      expect(
        settings.discoveryPreference.isTrackDisliked(
          id: 'other_platform_id',
          title: '被滑掉的歌',
          artist: '路人歌手',
        ),
        isTrue,
      );

      // 2. 高熟悉偏好（exploreBalance = 0.08 -> 熟悉 92%）：常听歌手周杰伦优先排在首位
      final familiarRanked =
          DiscoveryRecommendationService.rankSongsByUserPreference(
            candidates: candidates,
            settings: settings,
            favorites: [favSong],
            recentlyPlayed: [recentSong],
            exploreBalanceOverride: 0.08,
          );
      expect(familiarRanked.any((s) => s.id == 'c_disliked'), isFalse);
      expect(familiarRanked.first.artist, '周杰伦');

      // 3. 高探索偏好（exploreBalance = 0.94 -> 探索新声 94%）：未听过的新锐歌手优先排在前面
      final exploreRanked =
          DiscoveryRecommendationService.rankSongsByUserPreference(
            candidates: candidates,
            settings: settings,
            favorites: [favSong],
            recentlyPlayed: [recentSong],
            exploreBalanceOverride: 0.94,
          );
      expect(exploreRanked.any((s) => s.id == 'c_disliked'), isFalse);
      expect(exploreRanked.first.artist, isNot('周杰伦'));

      // 4. 时段与历史分类点击记忆驱动智能分类推荐
      final lateNightRecs =
          DiscoveryRecommendationService.recommendSmartCategories(
            settings: settings,
            now: DateTime(2026, 12, 30, 23, 30),
            limit: 3,
          );
      expect(
        lateNightRecs.map((e) => e.tile.id),
        contains('scene_sleep'),
      );

      settings.discoveryPreference.recordCategoryEngagement(
        'genre_rock',
        delta: 12.0,
      );
      final personalizedRecs =
          DiscoveryRecommendationService.recommendSmartCategories(
            settings: settings,
            now: DateTime(2026, 12, 30, 15, 0),
            limit: 3,
          );
      expect(
        personalizedRecs.first.tile.id,
        'genre_rock',
      );
      expect(personalizedRecs.first.badge, '常听偏爱');

      // 5. 沉浸流与分类拉取均严格排除已拉黑单曲
      settings.discoveryPreference.recordDislikedTrack(
        id: 'vibe_1',
        title: '晴空微风 (Master)',
        artist: '苏见晴',
      );
      final feed = await DiscoveryRecommendationService.fetchImmersionFeed(
        mode: VibePlayMode.familiar,
        settings: settings,
      );
      expect(feed.any((t) => t.id == 'vibe_1'), isFalse);
    },
  );

  testWidgets(
    'Swiping immersion card left discards track permanently, shifts bottom card up, and explore slider persists in real time',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = PlayerSettings();
      int persistCallCount = 0;
      final dislikedSongs = <SongInfo>[];
      List<SongInfo> latestPlayedQueue = const [];

      Future<void> pumpDrawer(PlayerSettings currentSettings) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImmersionSideDrawer(
                isFromRight: false,
                palette: MoodPalette.forMood(SongMood.healing),
                settings: currentSettings,
                onClose: () {},
                onDislikeSong: (s) => dislikedSongs.add(s),
                onPreferenceChanged: () {
                  persistCallCount++;
                  AppStorageService.save(
                    settings: currentSettings,
                    playlist: latestPlayedQueue,
                    recentlyPlayed: const [],
                    favoriteSongIds: const {},
                    loopMode: PlayLoopMode.listLoop,
                    songIndex: 0,
                  );
                },
                onPlayQueue: (songs, idx, title, badge) {
                  latestPlayedQueue = songs;
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await pumpDrawer(settings);

      // 初始第 1 张卡片为 vibe_1「晴空微风 (Master)」
      expect(find.text('晴空微风 (Master)'), findsOneWidget);
      expect(find.text('1/5 · 左滑光盘不推'), findsOneWidget);

      // 1a. 在卡片非光盘区域（右上角空白/信息区）向左滑动不应触发丢弃，保留给外层收回侧滑栏
      final firstCardFinder = find.byKey(const ValueKey('vibe_swipe_card_vibe_1'));
      expect(firstCardFinder, findsOneWidget);
      final cardTopLeft = tester.getTopLeft(firstCardFinder);
      await tester.dragFrom(cardTopLeft + const Offset(20, 24), const Offset(-140, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('晴空微风 (Master)'), findsOneWidget);
      expect(dislikedSongs, isEmpty);

      // 1b. 分步多帧模拟真机手指按住中间圆形光盘区域一次性向左滑动丢掉（验证首次拖动不会重建子树卡住）
      final firstDiscFinder = find.byKey(const ValueKey('vibe_swipe_disc_vibe_1'));
      expect(firstDiscFinder, findsOneWidget);
      final discCenter = tester.getCenter(firstDiscFinder);
      final discGesture = await tester.startGesture(discCenter);
      for (int step = 0; step < 10; step++) {
        await discGesture.moveBy(const Offset(-16, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await discGesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump(const Duration(milliseconds: 320));

      // 验证：原第 1 张卡片已被丢掉，底部第 2 张卡片「凌晨两点的霓虹海」自动往上移动补位成为新的 1/4
      expect(find.text('晴空微风 (Master)'), findsNothing);
      expect(find.text('凌晨两点的霓虹海'), findsOneWidget);
      expect(find.text('1/4 · 左滑光盘不推'), findsOneWidget);
      expect(dislikedSongs.single.id, 'vibe_1');
      expect(
        settings.discoveryPreference.isTrackDisliked(
          id: 'vibe_1',
          title: '晴空微风 (Master)',
          artist: '苏见晴',
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey('vibe_undo_dislike_btn')), findsOneWidget);

      // 2. 切换至「分类 · 模式探索」Tab，滑动「熟悉偏好 / 探索新声」滑动条并验证实时保存记忆
      await tester.tap(find.byKey(const ValueKey('side_drawer_tab_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('smart_taste_persona_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('listening_algorithm_analysis_card')), findsOneWidget);
      expect(find.textContaining('已屏蔽 1 首'), findsOneWidget);

      final sliderFinder = find.byKey(const ValueKey('explore_balance_slider'));
      await tester.ensureVisible(sliderFinder);
      await tester.pump(const Duration(milliseconds: 100));

      final prevPersistCount = persistCallCount;
      // 向右拖动滑条（提高探索新声比例）
      await tester.drag(sliderFinder, const Offset(110, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(persistCallCount, greaterThan(prevPersistCount));
      expect(settings.discoveryPreference.exploreBalance, greaterThan(0.60));
      final savedBalance = settings.discoveryPreference.exploreBalance;

      // 3. 模拟重启应用从本地持久化恢复配置 + 备份编解码往返验证
      final loaded = await AppStorageService.load();
      expect(loaded, isNotNull);
      expect(
        loaded!.settings.discoveryPreference.exploreBalance,
        closeTo(savedBalance, 0.001),
      );
      expect(
        loaded.settings.discoveryPreference.isTrackDisliked(
          id: 'vibe_1',
          title: '晴空微风 (Master)',
          artist: '苏见晴',
        ),
        isTrue,
      );

      final backupJson = await ConfigBackupCodec.encodeBackup(loaded);
      final restoredFromBackup = await ConfigBackupCodec.decodeBackup(backupJson);
      expect(
        restoredFromBackup.settings.discoveryPreference.exploreBalance,
        closeTo(savedBalance, 0.001),
      );
      expect(
        restoredFromBackup.settings.discoveryPreference.dislikedSongIds,
        contains('vibe_1'),
      );

      // 4. 用持久化恢复后的 settings 重新打开侧滑栏：
      // 验证被左滑丢掉的「晴空微风 (Master)」不再推荐，且熟悉偏好滑动条完美记忆上次位置
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await pumpDrawer(loaded.settings);

      expect(find.text('晴空微风 (Master)'), findsNothing);
      expect(find.text('凌晨两点的霓虹海'), findsOneWidget);
      expect(find.text('1/4 · 左滑光盘不推'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('side_drawer_tab_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final Slider restoredSlider = tester.widget(
        find.byKey(const ValueKey('explore_balance_slider')),
      );
      expect(restoredSlider.value, closeTo(savedBalance, 0.001));
    },
  );

  testWidgets(
    'RecommendationHubSheet syncs explore slider, supports swipe-left dislike, only-unheard filter, enqueue-next and real playlist saving',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 预设侧滑栏调好的熟悉偏好比例 0.72，以及一首已收藏曲目「云端漫游指南」
      final settings = PlayerSettings();
      settings.discoveryPreference.exploreBalance = 0.72;
      final alreadyFavSong = makeSong('xy_g_2', '云端漫游指南', '林澈 / 晚风乐队');
      final curPlayingSong = makeSong('cur_1', '夜曲', '周杰伦');
      final enqueuedSongs = <SongInfo>[];
      int persistHits = 0;

      // 1. 先验证 initialPlatform 为索引 > 1 的平台（如 kuwo）打开时，不再发生多 ScrollController 绑定冲突
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecommendationHubSheet(
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              initialPlatform: DiscoveryPlatform.kuwo,
              favorites: [alreadyFavSong],
              currentSong: curPlayingSong,
              onPreferenceChanged: () => persistHits++,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);

      // 2. 切回享乐聚合验证双向偏好同步、左滑不推、仅看未听新歌、下一首插播与歌单真实入库
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecommendationHubSheet(
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              initialPlatform: DiscoveryPlatform.xiangyue,
              favorites: [alreadyFavSong],
              currentSong: curPlayingSong,
              onEnqueueNextSong: enqueuedSongs.add,
              onPreferenceChanged: () => persistHits++,
              isPlaylistSavedInLibrary: (id, title) => settings.customPlaylists
                  .any((p) => p.id == 'pl_hub_$id' || p.name == title),
              onSavePlaylistToLibrary: (id, title, subtitle, songs) {
                final cid = 'pl_hub_$id';
                final idx =
                    settings.customPlaylists.indexWhere((p) => p.id == cid);
                if (idx >= 0) {
                  settings.customPlaylists.removeAt(idx);
                  return false;
                }
                settings.customPlaylists.add(
                  CustomPlaylist(
                    id: cid,
                    name: title,
                    description: subtitle,
                    tracks: songs,
                  ),
                );
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // 验证双向同步：推荐页滑条自动继承侧滑栏记忆的 0.72（熟悉偏好 28% / 探索新声 72%）
      final Slider hubSlider = tester.widget(
        find.byKey(const ValueKey('hub_explore_balance_slider')),
      );
      expect(hubSlider.value, closeTo(0.72, 0.001));
      expect(find.byKey(const ValueKey('hub_seed_song_chip')), findsOneWidget);

      // 验证「仅看未听新歌」：开启后已在 favorites 中的「云端漫游指南」自动隐藏
      expect(find.text('云端漫游指南'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hub_only_unheard_chip')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(settings.discoveryPreference.onlyUnheardInDiscovery, isTrue);
      expect(find.text('云端漫游指南'), findsNothing);

      // 验证单曲左滑丢掉不再推荐：按住「晴空微风 (24bit Master)」往左滑丢掉，下方「夜航星轨」自动上移补位
      expect(find.text('晴空微风 (24bit Master)'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('hub_track_dismiss_xy_g_1')),
        const Offset(-420, 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('晴空微风 (24bit Master)'), findsNothing);
      expect(
        settings.discoveryPreference.isTrackDisliked(
          id: 'xy_g_1',
          title: '晴空微风 (24bit Master)',
          artist: '苏见晴',
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey('hub_undo_dislike_btn')), findsOneWidget);

      // 验证「下一首播放」插播按钮
      await tester.tap(find.byKey(const ValueKey('hub_enqueue_next_xy_g_3')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(enqueuedSongs.single.title, '夜航星轨');

      // 切换至「甄选歌单」分段，打开首张歌单详情：验证曲目从原 2 首自动扩充为丰富歌单，并支持真实入库保存
      await tester.tap(find.byKey(const ValueKey('rec_section_playlists')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey('rec_playlist_card_xy_pl_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('收藏歌单'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hub_save_playlist_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('已入库歌单'), findsOneWidget);
      expect(settings.customPlaylists.length, 1);
      expect(
        settings.customPlaylists.single.tracks.length,
        greaterThan(5),
      );
      expect(persistHits, greaterThan(0));
    },
  );
}
