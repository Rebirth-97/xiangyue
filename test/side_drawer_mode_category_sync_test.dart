import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/discovery_ui_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/discovery_recommendation_service_io.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/immersion_side_drawer.dart';

void main() {
  group('Side drawer mode × category subset × immersion feed 1:1 sync', () {
    testWidgets(
      'Selecting 华语流行 syncs immersion cards, retains subset across mode switch, and clears cleanly',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1242, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final settings = PlayerSettings();
        VibePlayMode? lastFeedMode;
        List<VibeFlowTrackItem>? lastFeedTracks;
        MusicCategoryTile? lastSubsetTile;
        String? lastQueueTitle;
        String? lastQueueBadge;
        List<SongInfo>? lastQueueSongs;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: Scaffold(
              body: ImmersionSideDrawer(
                isFromRight: false,
                palette: MoodPalette.forMood(SongMood.romantic),
                settings: settings,
                recentlyPlayed: const [],
                favorites: const [],
                currentSong: null,
                isPlaying: false,
                currentPosition: Duration.zero,
                totalDuration: Duration.zero,
                onClose: () {},
                onTogglePlayPause: () {},
                onSeekFraction: (_) {},
                onVibeFeedChanged: (mode, tracks) {
                  lastFeedMode = mode;
                  lastFeedTracks = tracks;
                },
                onCategorySubsetChanged: (group, tile) {
                  lastSubsetTile = tile;
                },
                onPlayQueue: (songs, idx, title, badge) {
                  lastQueueSongs = songs;
                  lastQueueTitle = title;
                  lastQueueBadge = badge;
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 1. 切换到「分类 · 模式探索」并点击「曲风流派 -> 华语流行」
        await tester.tap(find.byKey(const ValueKey('side_drawer_tab_1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final cpopTile = find.byKey(const ValueKey('side_cat_genre_cpop'));
        await tester.scrollUntilVisible(
          cpopTile,
          280,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(cpopTile);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 验证已同步回调分类子集、沉浸流卡片列表与主播放器队列
        expect(lastSubsetTile?.id, 'genre_cpop');
        expect(lastFeedMode, VibePlayMode.familiar);
        expect(lastFeedTracks, isNotNull);
        expect(lastFeedTracks, isNotEmpty);
        expect(lastQueueSongs, isNotNull);
        expect(lastFeedTracks!.length, lastQueueSongs!.length);
        expect(lastFeedTracks!.first.id, lastQueueSongs!.first.id);
        expect(lastFeedTracks!.first.bpmLabel, '熟悉模式 · 华语流行');
        expect(lastFeedTracks!.first.tags, containsAll(['熟悉模式', '华语流行']));
        expect(lastQueueTitle, '享乐沉浸 · 熟悉模式 · 华语流行');
        expect(lastQueueBadge, '熟悉模式 · 华语流行');

        // 2. 切回「享乐沉浸流」：顶部显示当前子集胶囊，卡片已同步为「熟悉模式 · 华语流行」
        await tester.tap(find.byKey(const ValueKey('side_drawer_tab_0')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.byKey(const ValueKey('vibe_active_category_subset_chip')),
          findsOneWidget,
        );
        expect(find.text('当前子集：曲风流派 · 华语流行'), findsOneWidget);
        expect(find.textContaining('熟悉模式 · 华语流行 · 已载入'), findsOneWidget);
        expect(find.text(lastQueueSongs!.first.title), findsWidgets);

        // 3. 在保留「华语流行」子集下切换上方模式为「探索模式」：自动重算为「探索模式 · 华语流行」
        await tester.tap(find.byKey(const ValueKey('vibe_mode_grid_explore')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(lastSubsetTile?.id, 'genre_cpop');
        expect(lastFeedMode, VibePlayMode.explore);
        expect(lastQueueTitle, '享乐沉浸 · 探索模式 · 华语流行');
        expect(lastQueueBadge, '探索模式 · 华语流行');
        expect(find.textContaining('探索模式 · 华语流行 · 已载入'), findsOneWidget);

        // 4. 点击「清除」退出分类子集，恢复纯「探索模式」全曲风推荐
        await tester.tap(
          find.byKey(const ValueKey('vibe_clear_category_subset_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(lastSubsetTile, isNull);
        expect(
          find.byKey(const ValueKey('vibe_active_category_subset_chip')),
          findsNothing,
        );
        expect(find.textContaining('探索模式 · 已载入'), findsOneWidget);
      },
    );

    test(
      'fetchCategoryTracks adjusts familiar vs explore weighting by VibePlayMode',
      () async {
        final settings = PlayerSettings();
        settings.discoveryPreference.exploreBalance = 0.50;

        final cpopTile = DiscoveryUiRepository.categoryGroups
            .expand((g) => g.tiles)
            .firstWhere((t) => t.id == 'genre_cpop');
        final bundle = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.xiangyue);
        // 挑一首候选池中靠后的曲目设为收藏常听，验证熟悉模式比探索模式将其排得更靠前
        final favPreview = bundle.dailyRecommend.tracks.last;
        final favSong = favPreview.toSongInfo(AudioQuality.standard);

        final familiarList = await DiscoveryRecommendationService.fetchCategoryTracks(
          tile: cpopTile,
          defaultQuality: AudioQuality.standard,
          settings: settings,
          favorites: [favSong],
          recentlyPlayed: [favSong],
          mode: VibePlayMode.familiar,
        );
        final exploreList = await DiscoveryRecommendationService.fetchCategoryTracks(
          tile: cpopTile,
          defaultQuality: AudioQuality.standard,
          settings: settings,
          favorites: [favSong],
          recentlyPlayed: [favSong],
          mode: VibePlayMode.explore,
        );

        expect(familiarList, isNotEmpty);
        expect(exploreList, isNotEmpty);
        final famIdx = familiarList.indexWhere((s) => s.id == favSong.id);
        final expIdx = exploreList.indexWhere((s) => s.id == favSong.id);
        expect(famIdx, greaterThanOrEqualTo(0));
        expect(expIdx, greaterThanOrEqualTo(0));
        expect(famIdx, lessThanOrEqualTo(expIdx));
      },
    );

    testWidgets(
      'Auto-loads more tracks and appends to active queue when remaining tracks drop to <= 8',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1242, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final settings = PlayerSettings();
        final initialTracks = List<VibeFlowTrackItem>.generate(
          12,
          (i) => VibeFlowTrackItem(
            id: 'custom_seed_$i',
            title: '测试种子曲目 $i',
            artist: '测试歌手 $i',
            qualityLabel: 'SQ',
            bpmLabel: '熟悉模式',
            tags: const ['熟悉模式'],
            lyricPrimary: 'lyric $i',
            lyricSecondary: 'lyric2 $i',
            hotComment: 'comment $i',
            hotCommentAuthor: 'tester',
            likeCount: 100,
            commentCount: 10,
            bgGradient: const [
              Color(0xFF0E2A38),
              Color(0xFF14424E),
              Color(0xFF0A1926),
            ],
            vinylAccent: const Color(0xFF63D2FF),
            mode: VibePlayMode.familiar,
          ),
        );

        final appendedSongs = <SongInfo>[];
        List<VibeFlowTrackItem>? latestFeed;

        Widget buildDrawer(SongInfo? currentSong) {
          return MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: Scaffold(
              body: ImmersionSideDrawer(
                isFromRight: false,
                palette: MoodPalette.forMood(SongMood.romantic),
                settings: settings,
                isPlayingFromSideDrawer: true,
                initialMode: VibePlayMode.familiar,
                initialTracks: initialTracks,
                recentlyPlayed: const [],
                favorites: const [],
                currentSong: currentSong,
                isPlaying: true,
                currentPosition: Duration.zero,
                totalDuration: const Duration(minutes: 3),
                onClose: () {},
                onTogglePlayPause: () {},
                onSeekFraction: (_) {},
                onVibeFeedChanged: (_, tracks) {
                  latestFeed = tracks;
                },
                onAppendQueueSongs: (more) {
                  appendedSongs.addAll(more);
                },
              ),
            ),
          );
        }

        // 1. 初始播到第 1 首（索引 0，剩余 11 首 > 8），不触发自动续拉
        await tester.pumpWidget(
          buildDrawer(initialTracks[0].toSongInfo(AudioQuality.standard)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(appendedSongs, isEmpty);

        // 2. 切到第 3 首（索引 2，剩余 9 首 > 8），仍不触发自动续拉
        await tester.pumpWidget(
          buildDrawer(initialTracks[2].toSongInfo(AudioQuality.standard)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(appendedSongs, isEmpty);

        // 3. 切到第 5 首（索引 4，剩余 7 首 <= 8），自动续拉新歌并追加到主播放队列
        await tester.pumpWidget(
          buildDrawer(initialTracks[4].toSongInfo(AudioQuality.standard)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(appendedSongs, isNotEmpty);
        expect(latestFeed, isNotNull);
        expect(latestFeed!.length, greaterThan(initialTracks.length));
        expect(
          latestFeed!.length,
          initialTracks.length + appendedSongs.length,
        );
      },
    );

    test(
      'Quick skip within 30s adds track to disliked blacklist, while >= 30s does not',
      () {
        expect(
          DiscoveryTastePreferenceConfig.shouldBlacklistOnQuickSkip(
            position: const Duration(seconds: 0),
            totalDuration: const Duration(minutes: 3),
          ),
          isTrue,
        );
        expect(
          DiscoveryTastePreferenceConfig.shouldBlacklistOnQuickSkip(
            position: const Duration(seconds: 29),
            totalDuration: const Duration(minutes: 3),
          ),
          isTrue,
        );
        expect(
          DiscoveryTastePreferenceConfig.shouldBlacklistOnQuickSkip(
            position: const Duration(seconds: 30),
            totalDuration: const Duration(minutes: 3),
          ),
          isFalse,
        );
        expect(
          DiscoveryTastePreferenceConfig.shouldBlacklistOnQuickSkip(
            position: const Duration(seconds: 1),
            totalDuration: const Duration(minutes: 3),
            requireMinPlaySeconds: true,
          ),
          isFalse,
        );
        // 短音频已播满 65% 不误拉黑
        expect(
          DiscoveryTastePreferenceConfig.shouldBlacklistOnQuickSkip(
            position: const Duration(seconds: 25),
            totalDuration: const Duration(seconds: 30),
          ),
          isFalse,
        );

        final pref = DiscoveryTastePreferenceConfig();
        pref.recordQuickSkip(
          artist: '测试歌手A',
          trackId: 'track_skip_1',
          title: '快切测试歌',
          blacklistTrack: true,
        );
        expect(
          pref.isTrackDisliked(
            id: 'track_skip_1',
            title: '快切测试歌',
            artist: '测试歌手A',
          ),
          isTrue,
        );

        // 开关关闭时不拉黑；自定义 15s 阈值时 14s 拉黑 / 15s 不拉黑；序列化往返保持一致
        pref.quickSkipBlacklistEnabled = false;
        pref.quickSkipBlacklistSeconds = 15;
        expect(
          pref.shouldBlacklistQuickSkipFor(
            position: const Duration(seconds: 5),
            totalDuration: const Duration(minutes: 3),
          ),
          isFalse,
        );
        pref.quickSkipBlacklistEnabled = true;
        expect(
          pref.shouldBlacklistQuickSkipFor(
            position: const Duration(seconds: 14),
            totalDuration: const Duration(minutes: 3),
          ),
          isTrue,
        );
        expect(
          pref.shouldBlacklistQuickSkipFor(
            position: const Duration(seconds: 15),
            totalDuration: const Duration(minutes: 3),
          ),
          isFalse,
        );
        final restored = DiscoveryTastePreferenceConfig.fromJson(pref.toJson());
        expect(restored.quickSkipBlacklistEnabled, isTrue);
        expect(restored.quickSkipBlacklistSeconds, 15);
      },
    );

    testWidgets(
      'Swiping to next card within 30s in ImmersionSideDrawer blacklists previous track',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1242, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final settings = PlayerSettings();
        final tracks = List<VibeFlowTrackItem>.generate(
          6,
          (i) => VibeFlowTrackItem(
            id: 'skip_card_$i',
            title: '律动快切歌 $i',
            artist: '律动歌手 $i',
            qualityLabel: 'SQ',
            bpmLabel: '熟悉模式',
            tags: const ['熟悉模式'],
            lyricPrimary: 'l1 $i',
            lyricSecondary: 'l2 $i',
            hotComment: 'c $i',
            hotCommentAuthor: 'tester',
            likeCount: 10,
            commentCount: 2,
            bgGradient: const [
              Color(0xFF0E2A38),
              Color(0xFF14424E),
              Color(0xFF0A1926),
            ],
            vinylAccent: const Color(0xFF63D2FF),
            mode: VibePlayMode.familiar,
          ),
        );

        int prefChangedCalls = 0;

        Widget buildDrawer(SongInfo curSong, Duration pos) {
          return MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: Scaffold(
              body: ImmersionSideDrawer(
                isFromRight: false,
                palette: MoodPalette.forMood(SongMood.romantic),
                settings: settings,
                isPlayingFromSideDrawer: true,
                initialMode: VibePlayMode.familiar,
                initialTracks: tracks,
                recentlyPlayed: const [],
                favorites: const [],
                currentSong: curSong,
                isPlaying: true,
                currentPosition: pos,
                totalDuration: const Duration(minutes: 3),
                onClose: () {},
                onTogglePlayPause: () {},
                onSeekFraction: (_) {},
                onPreferenceChanged: () => prefChangedCalls++,
              ),
            ),
          );
        }

        // 1. 当前第 0 首播到 15s，向下翻页切到第 1 首 -> 第 0 首应加入不推荐黑名单
        await tester.pumpWidget(
          buildDrawer(
            tracks[0].toSongInfo(AudioQuality.standard),
            const Duration(seconds: 15),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        await tester.drag(find.byType(PageView), const Offset(0, -600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(
          settings.discoveryPreference.isTrackDisliked(
            id: tracks[0].id,
            title: tracks[0].title,
            artist: tracks[0].artist,
          ),
          isTrue,
        );
        expect(prefChangedCalls, greaterThan(0));

        // 2. 当前第 1 首播到 35s，向下翻页切到第 2 首 -> 第 1 首不应加入黑名单
        await tester.pumpWidget(
          buildDrawer(
            tracks[1].toSongInfo(AudioQuality.standard),
            const Duration(seconds: 35),
          ),
        );
        await tester.pump();

        await tester.drag(find.byType(PageView), const Offset(0, -600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(
          settings.discoveryPreference.isTrackDisliked(
            id: tracks[1].id,
            title: tracks[1].title,
            artist: tracks[1].artist,
          ),
          isFalse,
        );
      },
    );
  });
}
