import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/main.dart';
import 'package:xiangyue_music/models/audio_format_spec.dart';
import 'package:xiangyue_music/models/gitee_service_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/platform_account_models.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/app_log_service.dart';
import 'package:xiangyue_music/services/app_storage_service.dart';
import 'package:xiangyue_music/services/audio_duration_parser.dart';
import 'package:xiangyue_music/services/config_backup_codec.dart';
import 'package:xiangyue_music/services/custom_audio_source_service_io.dart';
import 'package:xiangyue_music/services/gitee_feedback_update_service_io.dart';
import 'package:xiangyue_music/services/lyrics_adapt_service_io.dart';
import 'package:xiangyue_music/services/media_notification_service.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/services/platform_account_service_io.dart';
import 'package:xiangyue_music/services/platform_playlist_importer_io.dart';
import 'package:xiangyue_music/services/usage_analytics_service_io.dart';
import 'package:xiangyue_music/widgets/irregular_islands_painter.dart';

void main() {
  test('AudioDurationParser parses FLAC STREAMINFO and LyricsAdaptService parses bilingual LRC', () {
    // 构造 42 字节标准 FLAC STREAMINFO：44100 Hz，共 44100 * 185 = 8,158,500 采样点 = 03:05
    final flac = Uint8List(42);
    flac.setRange(0, 4, [0x66, 0x4C, 0x61, 0x43]); // "fLaC"
    flac[4] = 0x00; // STREAMINFO
    const sr = 44100;
    const totalSamples = 44100 * 185; // 185s = 03:05
    flac[18] = (sr >> 12) & 0xFF;
    flac[19] = (sr >> 4) & 0xFF;
    flac[20] = ((sr & 0x0F) << 4);
    flac[21] = (totalSamples >> 32) & 0x0F;
    flac[22] = (totalSamples >> 24) & 0xFF;
    flac[23] = (totalSamples >> 16) & 0xFF;
    flac[24] = (totalSamples >> 8) & 0xFF;
    flac[25] = totalSamples & 0xFF;
    final dur = AudioDurationParser.parseFromHeader(
      flac,
      fileName: 'demo.flac',
    );
    expect(dur.inSeconds, 185);

    final lines = LyricsAdaptService.parseLrc(
      '[00:12.50]Hello world\n[00:25.00]Second line',
      translationLrc: '[00:12.50]你好世界',
    );
    expect(lines.length, 2);
    expect(lines.first.text, 'Hello world · 你好世界');
    expect(lines.first.timestamp.inMilliseconds, 12500);
  });

  test(
    'AppStorageService persists and restores settings and scanned tracks',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = PlayerSettings();
      settings.librarySources[1] = LibrarySource(
        id: 'src_nas_sample',
        name: '我的群晖 SMB',
        type: LibrarySourceType.lanNas,
        protocol: 'SMB3',
        hostOrPath: '192.168.5.88',
        port: 445,
        remotePath: '/Music',
        username: 'nasuser',
        passwordOrToken: 'secret',
        enabled: true,
        trackCount: 1,
        status: SourceConnectionStatus.connected,
      );
      final scannedSong = SongInfo(
        id: 'smb_track_1',
        title: '晴天',
        artist: '周杰伦',
        quality: AudioQuality.hiRes,
        duration: const Duration(minutes: 4, seconds: 29),
        initialPosition: Duration.zero,
        lyrics: const [],
        sourceId: 'src_nas_sample',
        fileUri: 'smb://192.168.5.88/Music/周杰伦 - 晴天.flac',
        formatCode: 'FLAC',
      );

      await AppStorageService.save(
        settings: settings,
        playlist: [scannedSong],
        recentlyPlayed: [scannedSong],
        favoriteSongIds: {'smb_track_1'},
        loopMode: PlayLoopMode.singleLoop,
        songIndex: 0,
      );

      final loaded = await AppStorageService.load();
      expect(loaded, isNotNull);
      expect(loaded!.settings.librarySources[1].hostOrPath, '192.168.5.88');
      expect(loaded.settings.librarySources[1].username, 'nasuser');
      expect(loaded.settings.librarySources[1].passwordOrToken, 'secret');
      expect(loaded.playlist.length, 1);
      expect(
        loaded.playlist.first.fileUri,
        'smb://192.168.5.88/Music/周杰伦 - 晴天.flac',
      );
      expect(loaded.favoriteSongIds.contains('smb_track_1'), isTrue);
      expect(loaded.loopMode, PlayLoopMode.singleLoop);
    },
  );

  test('SVG bottom island paths parse cleanly within 1242x2280 bounds', () {
    final metrics = IslandLayoutMetrics(const Size(1242, 2280));
    final charBounds = metrics.buildCharacterArcPath().getBounds();
    final whiteBounds = metrics.buildWhiteIslandPath().getBounds();
    final greenBounds = metrics.buildGreenZonePath().getBounds();
    final smileBounds = metrics.buildSmileArcPath().getBounds();

    expect(charBounds.left, closeTo(0.0, 2.0));
    expect(charBounds.bottom, closeTo(2280.0, 2.0));
    expect(whiteBounds.width, greaterThan(600));
    expect(greenBounds.right, closeTo(1242.0, 2.0));
    expect(greenBounds.bottom, closeTo(2280.0, 2.0));
    expect(smileBounds.width, greaterThan(80));

    // 验证镜像布局与上一首/下一首左右槽位正确对调
    final mirrored = IslandLayoutMetrics(
      const Size(1242, 2280),
      isMirrored: true,
    );
    expect(
      mirrored.buildCharacterArcPath().getBounds().right,
      closeTo(1242.0, 2.0),
    );
    expect(mirrored.buildGreenZonePath().getBounds().left, closeTo(0.0, 2.0));
    expect(mirrored.prevTrackCenter.dx, lessThan(mirrored.mainPlayCenter.dx));
    expect(
      mirrored.nextTrackCenter.dx,
      greaterThan(mirrored.mainPlayCenter.dx),
    );

    // 验证安卓自由小窗(360x520)与超宽/横屏(640x400)无黑条全宽延展且底部岛不溢出上半屏
    final freeform = IslandLayoutMetrics(const Size(360, 520));
    expect(freeform.horizontalOffset, closeTo(0.0, 0.5));
    expect(
      freeform.buildCharacterArcPath().getBounds().left,
      closeTo(0.0, 1.0),
    );
    expect(
      freeform.buildSmileCornerPath().getBounds().right,
      closeTo(360.0, 1.0),
    );
    expect(freeform.upperContentBottomY, greaterThan(220.0));

    final landscape = IslandLayoutMetrics(const Size(640, 400));
    expect(landscape.horizontalOffset, greaterThan(0.0));
    expect(
      landscape.buildCharacterArcPath().getBounds().left,
      closeTo(0.0, 1.0),
    );
    expect(
      landscape.buildSmileCornerPath().getBounds().right,
      closeTo(640.0, 1.0),
    );
    expect(landscape.upperContentBottomY, greaterThanOrEqualTo(180.0));
  });

  test('AudioDurationParser classifies 16bit/44.1kHz FLAC as SQ and 24bit/96kHz FLAC as Hi-Res', () {
    final sq = AudioDurationParser.classifySpec(
      fileName: 'track.flac',
      sampleRate: 44100,
      bitsPerSample: 16,
    );
    expect(sq.quality, AudioQuality.sq);

    final hr = AudioDurationParser.classifySpec(
      fileName: 'master.flac',
      sampleRate: 96000,
      bitsPerSample: 24,
    );
    expect(hr.quality, AudioQuality.hiRes);

    final hqMp3 = AudioDurationParser.classifySpec(
      fileName: 'a.mp3',
      bitrateKbps: 320,
    );
    expect(hqMp3.quality, AudioQuality.hq);

    final sdMp3 = AudioDurationParser.classifySpec(
      fileName: 'b.mp3',
      bitrateKbps: 128,
    );
    expect(sdMp3.quality, AudioQuality.standard);
  });

  test('MoodThemeEngine analyzes song moods and produces soft non-garish cover palettes', () {
    final remixSong = SongInfo(
      id: '1',
      title: '若把你 (Remix)',
      artist: 'DJHZ',
      quality: AudioQuality.hq,
      duration: const Duration(minutes: 1, seconds: 9),
      initialPosition: Duration.zero,
      lyrics: const [],
    );
    expect(MoodThemeEngine.analyzeSong(remixSong), SongMood.energetic);

    final healingSong = SongInfo(
      id: '2',
      title: '终会与你同行',
      artist: '白挺',
      quality: AudioQuality.sq,
      duration: const Duration(minutes: 3, seconds: 44),
      initialPosition: Duration.zero,
      lyrics: const [],
    );
    expect(MoodThemeEngine.analyzeSong(healingSong), SongMood.healing);

    // 即使封面传入极刺眼纯霓虹绿，提取出的柔色主色饱和度也被约束在柔和区间
    final pal = MoodPalette.fromCoverColor(
      const Color(0xFF00FF00),
      SongMood.joyful,
    );
    final accentHsl = HSLColor.fromColor(pal.accentColor);
    expect(accentHsl.saturation, lessThanOrEqualTo(0.60));

    // 验证「悲·欢·离·合」实时歌词情绪分析
    final storySong = SongInfo(
      id: 'story',
      title: '终会与你同行',
      artist: '白挺',
      quality: AudioQuality.sq,
      duration: const Duration(minutes: 3, seconds: 44),
      initialPosition: Duration.zero,
      lyrics: const [
        LyricLine(timestamp: Duration(seconds: 0), text: '山风吹耳过 这条路多曲折'),
        LyricLine(timestamp: Duration(seconds: 20), text: '心痛流泪难过 悲伤碎落'),
        LyricLine(timestamp: Duration(seconds: 40), text: '阳光灿烂微笑 欢快奔跑'),
        LyricLine(timestamp: Duration(seconds: 60), text: '终会与你同行 温暖相伴重逢'),
      ],
    );
    expect(
      MoodThemeEngine.analyzeDramaticEmotion(storySong, activeLyricIndex: 0),
      DramaticEmotion.parting,
    );
    expect(
      MoodThemeEngine.analyzeDramaticEmotion(storySong, activeLyricIndex: 1),
      DramaticEmotion.sorrow,
    );
    expect(
      MoodThemeEngine.analyzeDramaticEmotion(storySong, activeLyricIndex: 2),
      DramaticEmotion.joy,
    );
    expect(
      MoodThemeEngine.analyzeDramaticEmotion(storySong, activeLyricIndex: 3),
      DramaticEmotion.reunion,
    );
  });

  testWidgets(
    'Lyrics ignore short tap/drag and only seek on long-press slide release',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = PlayerSettings();
      final testSong = SongInfo(
        id: 'drag_test_song',
        title: '终会与你同行',
        artist: '白挺',
        quality: AudioQuality.sq,
        duration: const Duration(minutes: 3, seconds: 44),
        initialPosition: Duration.zero,
        lyrics: const [
          LyricLine(timestamp: Duration(seconds: 0), text: '第一句起点歌词'),
          LyricLine(timestamp: Duration(seconds: 15), text: '第二句过渡歌词'),
          LyricLine(timestamp: Duration(seconds: 35), text: '第三句高潮歌词'),
          LyricLine(timestamp: Duration(seconds: 65), text: '第四句温暖歌词'),
          LyricLine(timestamp: Duration(seconds: 95), text: '第五句尾声歌词'),
        ],
      );
      await AppStorageService.save(
        settings: settings,
        playlist: [testSong],
        recentlyPlayed: const [],
        favoriteSongIds: const {},
        loopMode: PlayLoopMode.listLoop,
        songIndex: 0,
      );

      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      final listFinder = find.byKey(const ValueKey('lyrics_list_view'));
      expect(listFinder, findsOneWidget);

      final ScrollableState scrollable = tester.state(
        find.descendant(of: listFinder, matching: find.byType(Scrollable)),
      );
      final beforeOffset = scrollable.position.pixels;

      // 1. 普通单击或普通短滑动不触发任何滚动与进度切换
      await tester.tap(listFinder);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.drag(listFinder, const Offset(0, -140));
      await tester.pump(const Duration(milliseconds: 300));
      expect(scrollable.position.pixels, closeTo(beforeOffset, 0.5));

      // 2. 长按后向上滑动并在新歌词行松手，成功触发进度切换
      final center = tester.getCenter(listFinder);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 620)); // 触发长按
      await gesture.moveBy(const Offset(0, -130));
      await tester.pump(const Duration(milliseconds: 80));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));
      expect(scrollable.position.pixels, greaterThan(beforeOffset + 20));
    },
  );

  test(
    'AudioFormatRegistry recognizes unencrypted lossless & standard formats',
    () {
      expect(
        AudioFormatRegistry.detectByPath('/music/demo.flac')?.isLossless,
        isTrue,
      );
      expect(
        AudioFormatRegistry.detectByPath('/music/master.dsf')?.isHiResCapable,
        isTrue,
      );
      expect(AudioFormatRegistry.detectByPath('/music/song.wav')?.code, 'WAV');
      expect(
        AudioFormatRegistry.detectByPath('/music/song.mp3')?.isLossless,
        isFalse,
      );
      expect(
        AudioFormatRegistry.isSupportedUnencryptedFile('/music/locked.ncm'),
        isFalse,
      );
    },
  );

  testWidgets(
    'XiangYue starts paused with empty playlist and opens SettingsSheet',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 100));

      // 默认暂停态 + 空曲库状态验证
      expect(find.text('正在播放 · Now Playing'), findsOneWidget);
      expect(find.text('暂无播放曲目'), findsOneWidget);
      expect(find.bySemanticsLabel('播放'), findsOneWidget);

      // 验证空曲库点击播控按钮不崩溃
      await tester.tap(find.bySemanticsLabel('播放'));
      await tester.pump(const Duration(milliseconds: 100));

      // 验证单击微笑设置区打开重构后的 6 大核心模块设置中心（音质歌词合并 + 备份恢复归位）
      await tester.tap(find.bySemanticsLabel('设置'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('享乐 · 专业设置中心'), findsOneWidget);
      expect(find.text('曲库音源'), findsOneWidget);
      expect(find.text('主题外观'), findsOneWidget);
      expect(find.text('音质歌词'), findsOneWidget);
      expect(find.text('下载管理'), findsOneWidget);
      expect(find.text('备份恢复'), findsOneWidget);
      expect(find.text('反馈更新'), findsOneWidget);
      // 验证「曲库音源」下内置三段子切换完整保留
      expect(find.text('曲库源'), findsOneWidget);
      expect(find.text('自定义音源'), findsOneWidget);
      expect(find.text('平台导入'), findsOneWidget);
      // 切换至「主题外观」验证主题色板与 IP 角色切换唯一归位
      await tester.tap(find.text('主题外观'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('界面主题强调色'), findsOneWidget);
      final boyFinder = find.text('男孩角色');
      if (boyFinder.evaluate().isEmpty) {
        final scrollables = find.byType(Scrollable);
        if (scrollables.evaluate().isNotEmpty) {
          await tester.scrollUntilVisible(
            boyFinder,
            260,
            scrollable: scrollables.last,
          );
        }
      }
      expect(find.text('男孩角色'), findsOneWidget);
      expect(find.text('女孩角色'), findsOneWidget);
      // 验证「音质歌词」合并入口包含音质引擎与歌词适配子切换
      await tester.tap(find.text('音质歌词'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('音质引擎'), findsOneWidget);
      expect(find.text('歌词适配'), findsOneWidget);
      // 验证「备份恢复」已归位至六大核心模块
      await tester.tap(find.text('备份恢复'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('应用配置备份与恢复'), findsOneWidget);
      expect(find.text('备份配置文件'), findsOneWidget);
      // 验证「反馈更新」合并入口包含反馈需求与版本更新子切换，并展示作者/GitHub/开源声明
      await tester.tap(find.text('反馈更新'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('反馈需求'), findsOneWidget);
      expect(find.text('版本更新'), findsOneWidget);
      expect(find.text('关于《享乐》与开源声明'), findsOneWidget);
      expect(find.text('作者：Rebirth-97'), findsOneWidget);
      expect(find.text('Apache License 2.0'), findsOneWidget);

      // 关闭设置中心并验证双击微笑设置区弹出「享乐 · 自定义音源搜索」界面
      await tester.tap(find.byTooltip('关闭设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.bySemanticsLabel('设置'));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.bySemanticsLabel('设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('享乐 · 自定义音源搜索'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭搜索'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.bySemanticsLabel('我的'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('我的 · 享乐空间'), findsOneWidget);
      expect(find.text('当前正在使用的曲库'), findsOneWidget);
      expect(find.text('自定义歌单'), findsOneWidget);
      expect(find.text('本地曲库'), findsOneWidget);
      expect(find.text('最近播放'), findsOneWidget);
      expect(find.text('收藏夹'), findsOneWidget);
      expect(find.text('下载管理'), findsOneWidget);
      expect(find.text('平台歌单'), findsOneWidget);
    },
  );

  test(
    'ConfigBackupCodec round-trips full app state and rejects invalid JSON',
    () async {
      final settings = PlayerSettings();
      settings.librarySources[1] = LibrarySource(
        id: 'nas1',
        name: 'NAS',
        type: LibrarySourceType.lanNas,
        protocol: 'SMB3',
        hostOrPath: '192.168.5.88',
        port: 445,
        remotePath: '/Music',
        username: 'u',
        passwordOrToken: 'p@ss',
        enabled: true,
      );
      settings.characterRole = IpCharacterRole.girl;
      settings.activeLibraryKey = 'plat:kugou';
      final song = SongInfo(
        id: 's1',
        title: '晴天',
        artist: '周杰伦',
        quality: AudioQuality.sq,
        duration: const Duration(minutes: 4),
        initialPosition: Duration.zero,
        lyrics: const [],
        onlineSource: 'kg',
      );
      expect(song.isUndownloadedForLocalLibrary, isTrue);
      final downloadedSong = song.copyWith(
        onlineMeta: {
          'downloadedLocalPath': '/storage/emulated/0/Music/晴天.flac',
        },
      );
      expect(downloadedSong.isUndownloadedForLocalLibrary, isFalse);

      final json = await ConfigBackupCodec.encodeBackup(
        PersistedAppState(
          settings: settings,
          playlist: [song],
          recentlyPlayed: const [],
          favoriteSongIds: {'s1'},
          loopMode: PlayLoopMode.singleLoop,
          songIndex: 0,
          libraryCatalog: {
            'plat:kugou': [song],
          },
          favoriteSongs: [song],
        ),
      );
      final restored = await ConfigBackupCodec.decodeBackup('\uFEFF$json');
      expect(restored.settings.librarySources[1].passwordOrToken, 'p@ss');
      expect(restored.settings.characterRole, IpCharacterRole.girl);
      expect(restored.settings.activeLibraryKey, 'plat:kugou');
      expect(restored.libraryCatalog['plat:kugou']?.single.title, '晴天');
      expect(restored.favoriteSongs.single.title, '晴天');
      expect(restored.playlist.single.title, '晴天');
      expect(restored.favoriteSongIds, contains('s1'));
      expect(restored.loopMode, PlayLoopMode.singleLoop);
      expect(
        () => ConfigBackupCodec.decodeBackup('{"foo":1}'),
        throwsFormatException,
      );
    },
  );

  test('Double-tap zone: lyrics area is outside bottom islands, island body is inside', () {
    final m = IslandLayoutMetrics(const Size(414, 760));
    bool inIslands(Offset p) =>
        m.buildCharacterArcPath().contains(p) ||
        m.buildWhiteIslandPath().contains(p) ||
        m.buildGreenZonePath().contains(p);
    expect(inIslands(const Offset(207, 300)), isFalse);
    expect(inIslands(const Offset(30, 740)), isTrue);
  });

  testWidgets(
    'Playback playlist sheet displays Favorites and combines multiple playlists & platforms',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final favSearchSong = SongInfo(
        id: 'search_fav_1',
        title: '搜索新歌收藏曲',
        artist: '林俊杰',
        quality: AudioQuality.hiRes,
        duration: const Duration(minutes: 4, seconds: 10),
        initialPosition: Duration.zero,
        lyrics: const [],
        onlineSource: 'tx',
      );
      final customPlSong = SongInfo(
        id: 'custom_pl_1',
        title: '深夜自建专属曲',
        artist: '陈奕迅',
        quality: AudioQuality.sq,
        duration: const Duration(minutes: 3, seconds: 50),
        initialPosition: Duration.zero,
        lyrics: const [],
      );
      final kugouSong = SongInfo(
        id: 'kg_plat_1',
        title: '酷狗平台导入曲',
        artist: '邓紫棋',
        quality: AudioQuality.sq,
        duration: const Duration(minutes: 3, seconds: 35),
        initialPosition: Duration.zero,
        lyrics: const [],
        onlineSource: 'kg',
        onlineMeta: const {'importPlatform': 'kugou'},
      );

      final settings = PlayerSettings(
        customPlaylists: [
          CustomPlaylist(id: 'pl_night', name: '深夜歌单', tracks: [customPlSong]),
        ],
        activeLibraryKeys: ['src:src_local_default'],
      );
      final kugouPlat = settings.platforms.firstWhere((p) => p.id == 'kugou');
      kugouPlat.isConnected = true;
      kugouPlat.importedCount = 1;

      await AppStorageService.save(
        settings: settings,
        playlist: const [],
        recentlyPlayed: const [],
        favoriteSongIds: {'search_fav_1'},
        favoriteSongs: [favSearchSong],
        libraryCatalog: {
          'plat:kugou': [kugouSong],
        },
        loopMode: PlayLoopMode.listLoop,
        songIndex: 0,
      );

      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      // 打开播放界面「播放列表」（等待 240ms 单双击分流定时器 + 弹窗滑入动画）
      await tester.tap(find.bySemanticsLabel('播放列表'));
      await tester.pump(const Duration(milliseconds: 280));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('享乐 · 播放列表 (0)'), findsOneWidget);

      // 1. 勾选「收藏夹 (1)」，验证从搜索添加进收藏夹的新歌立即在播放界面列表中显示
      await tester.tap(find.text('收藏夹 (1)'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('搜索新歌收藏曲'), findsAtLeastNWidgets(1));
      expect(find.text('享乐 · 播放列表 (1)'), findsOneWidget);

      // 2. 继续叠加勾选「深夜歌单 (1)」与「酷狗音乐 (1)」，验证多歌单+多平台组合显示 3 首歌曲
      await tester.ensureVisible(find.text('深夜歌单 (1)'));
      await tester.tap(find.text('深夜歌单 (1)'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.ensureVisible(find.text('酷狗音乐 (1)'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('酷狗音乐 (1)'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('享乐 · 播放列表 (3)'), findsOneWidget);
      expect(find.text('搜索新歌收藏曲'), findsAtLeastNWidgets(1));
      expect(find.text('深夜自建专属曲'), findsOneWidget);
      expect(find.text('酷狗平台导入曲'), findsOneWidget);
    },
  );

  test(
    'Gitee feedback payload sanitizes logs and parses Gitee release versions',
    () {
      AppLogService.instance.clear();
      AppLogService.instance.log(
        'Test',
        'request access_token=secret123456 ok',
      );
      final exported = AppLogService.instance.exportRecentLogs();
      expect(exported.contains('secret123456'), isFalse);
      expect(exported.contains('access_token=***'), isTrue);

      const diag = DeviceDiagnosticInfo(
        appName: AppVersionMeta.appName,
        appVersion: '1.0.3',
        buildNumber: '4',
        packageName: AppVersionMeta.packageName,
        platform: 'android',
        osVersion: 'Android 15 (SDK 35)',
        manufacturer: 'Xiaomi',
        brand: 'Xiaomi',
        model: '23116PN5BC',
        device: 'shennong',
        supportedAbis: 'arm64-v8a',
        screenMetrics: '412×915 dp (DPR 3.00)',
        memorySummary: '可用 6200 MB / 总计 16384 MB',
        appStateSummary: '曲库源 1/3',
        collectedAtIso: '2026-12-24T12:00:00Z',
      );
      final payload = FeedbackSubmissionPayload(
        category: FeedbackCategory.featureRequest,
        title: '增加锁屏歌词',
        description: '希望支持锁屏状态展示滚动歌词',
        deviceInfo: diag,
        runtimeLogs: exported,
      );
      final body = payload.buildIssueBody();
      expect(payload.buildIssueTitle(), '[功能开发需求] 增加锁屏歌词');
      expect(body.contains('23116PN5BC'), isTrue);
      expect(body.contains('App 运行时日志'), isTrue);

      expect(SemVerUtils.compare('v1.0.10', '1.0.3'), greaterThan(0));
      expect(SemVerUtils.compare('1.0.3', 'v1.0.3'), equals(0));

      final rel = GiteeFeedbackUpdateService.parseReleaseJson(
        {
          'tag_name': 'v1.0.4',
          'name': '享乐 v1.0.4',
          'body': '新增 Gitee 反馈与更新推送',
          'html_url':
              'https://gitee.com/dream-feather-97/xiangyue/releases/tag/v1.0.4',
          'assets': [
            {
              'name': 'xiangyue-v1.0.4-arm64-release.apk',
              'browser_download_url': 'https://gitee.com/dream-feather-97/xiangyue/releases/download/v1.0.4/xiangyue-v1.0.4-arm64-release.apk',
              'size': 12582912,
            },
          ],
        },
        currentVersion: '1.0.3',
        fallbackHtmlUrl: 'https://gitee.com/dream-feather-97/xiangyue/releases',
      );
      expect(rel.hasNewerVersion, isTrue);
      expect(rel.apkFileName, 'xiangyue-v1.0.4-arm64-release.apk');
      expect(rel.apkSizeLabel, '12.0 MB');

      final cfg = GiteeConfig();
      expect(cfg.accessToken, GiteeConfig.defaultAccessToken);
      expect(cfg.normalizedFeedbackDir, 'feedback');
      final fbPath = GiteeFeedbackUpdateService.buildFeedbackRepoFilePath(
        feedbackDir: cfg.normalizedFeedbackDir,
        category: FeedbackCategory.featureRequest,
        title: '增加 锁屏歌词/桌面组件',
        now: DateTime(2026, 12, 24, 15, 30, 0),
      );
      expect(fbPath, 'feedback/20261224_153000_feature_增加_锁屏歌词_桌面组件.md');

      final vJson = GiteeFeedbackUpdateService.parseVersionJson(
        {
          'versionCode': 5,
          'versionName': '1.0.4',
          'changelog': '1.UI重构\n2.新增功能',
          'apkUrl': 'https://gitee.com/dream-feather-97/xiangyue/releases/download/v1.0.4/xiangyue-v1.0.4-arm64-release.apk',
          'directDownload': true,
          'force': false,
          'sha256': '',
        },
        currentVersion: '1.0.3',
        currentBuildNumber: 4,
        fallbackHtmlUrl: 'https://gitee.com/dream-feather-97/xiangyue/releases',
      );
      expect(vJson.hasNewerVersion, isTrue);
      expect(vJson.versionCode, 5);
      expect(vJson.directDownload, isTrue);
      expect(vJson.forceUpdate, isFalse);
      expect(vJson.sourceType, 'version.json');
      expect(vJson.apkFileName, 'xiangyue-v1.0.4-arm64-release.apk');
    },
  );

  test('MediaNotificationPayload maps song metadata and clamps position within duration', () {
    const song = SongInfo(
      id: 'track_notif_1',
      title: '遗失的心跳',
      artist: '萧亚轩',
      quality: AudioQuality.sq,
      duration: Duration(minutes: 3, seconds: 36),
      initialPosition: Duration.zero,
      lyrics: [],
      coverUri: 'https://example.com/cover.jpg',
      fileUri: '/storage/emulated/0/Music/heartbeat.flac',
    );
    final payload = MediaNotificationPayload.fromSong(
      song: song,
      isPlaying: true,
      position: const Duration(minutes: 5),
    );
    final args = payload.toChannelArgs();
    expect(args['title'], '遗失的心跳');
    expect(args['artist'], '萧亚轩');
    expect(args['isPlaying'], isTrue);
    expect(args['durationMs'], 216000);
    expect(args['positionMs'], 216000);
    expect(args['coverUri'], 'https://example.com/cover.jpg');

    final idle = MediaNotificationPayload.idle().toChannelArgs();
    expect(idle['songId'], 'xiangyue_idle');
    expect(idle['isPlaying'], isFalse);
    expect(idle['title'], '享乐 · 享受音乐');
  });

  test(
    'PlatformPlaylistImporter MD5 and Kugou pubsongs signature match RFC-1321',
    () {
      expect(
        PlatformPlaylistImporter.computeMd5Hex(''),
        'd41d8cd98f00b204e9800998ecf8427e',
      );
      expect(
        PlatformPlaylistImporter.computeMd5Hex('abc'),
        '900150983cd24fb0d6963f7d28e17f72',
      );
      expect(
        PlatformPlaylistImporter.computeMd5Hex('message digest'),
        'f96b697d7cb7938d525a2f31aaf161d0',
      );
      final sig = PlatformPlaylistImporter.signKugouParams({
        'page': '1',
        'appid': '1005',
        'pagesize': '300',
      });
      expect(sig.length, 32);
      expect(
        sig,
        PlatformPlaylistImporter.computeMd5Hex(
          'OIlwieks28dk2k092lksi2UIkpappid=1005page=1pagesize=300OIlwieks28dk2k092lksi2UIkp',
        ),
      );
      expect(AppVersionMeta.currentVersion, '1.0.2');
      expect(AppVersionMeta.currentBuildNumber, 2);

      // 验证酷狗多字段 hash 提取、无 hash 变灰曲目全量保留及导入差值统计格式
      expect(
        PlatformPlaylistImporter.extractKugouHash({'sqhash': 'ABCDEF123456'}),
        'abcdef123456',
      );
      expect(
        PlatformPlaylistImporter.extractKugouHash({
          'relate_goods': [
            {'hash': '99887766'},
          ],
        }),
        '99887766',
      );
      final built = PlatformPlaylistImporter.buildKugouSongsFromEntries([
        {'hash': '1111aaaa', 'filename': '周杰伦 - 晴天.flac', 'timelen': 269000},
        {'hash': '', 'filename': '林俊杰 - 江南', 'timelen': 268000},
      ], AudioQuality.hiRes);
      expect(built.length, 2);
      expect(built[0].id, 'kg_1111aaaa');
      expect(built[0].onlineMeta?['noHash'], isNull);
      expect(built[1].id, startsWith('kg_nohash_'));
      expect(built[1].title, '江南');
      expect(built[1].artist, '林俊杰');
      expect(built[1].onlineMeta?['noHash'], isTrue);
      expect(built[1].isSwitchableOnlineTrack, isTrue);

      final diffText = PlatformPlaylistImporter.formatImportDiffSummary(
        importedCount: 4353,
        declaredTotal: 4486,
        apiReturned: 4400,
        duplicateCount: 47,
        noHashRetained: 12,
      );
      expect(diffText, contains('歌单申报 4486 首'));
      expect(diffText, contains('接口返回 4400 首'));
      expect(diffText, contains('去重 47 首'));
      expect(diffText, contains('无hash保留 12 首'));
      expect(diffText, contains('服务端未下发 86 首'));
    },
  );

  test('PlatformAccountService parses cookies, credentials, and NetEase/QQ/Kugou overviews', () {
    // 1. 酷狗复合 Cookie 提取 userid / token / nickname（含 %uXXXX 与非法 % 编码容错）
    final kgCreds = PlatformAccountService.extractSessionCredentials(
      platformId: 'kugou',
      cookie: 'KuGoo=KugooID%3D889900%26t%3Dtok123456%26NickName%3D%E9%81%93%E7%84%B1; mid=abc',
    );
    expect(kgCreds.userId, '889900');
    expect(kgCreds.token, 'tok123456');
    expect(kgCreds.nickname, '道焱');

    final kgWeirdCreds = PlatformAccountService.extractSessionCredentials(
      platformId: 'kugou',
      cookie:
          'KuGoo=KugooID=776655&t=tok999&NickName=%u9053%u7131%C0%AF&a_id=1005',
    );
    expect(kgWeirdCreds.userId, '776655');
    expect(kgWeirdCreds.token, 'tok999');
    expect(kgWeirdCreds.nickname, contains('道焱'));

    // 2. QQ 音乐 Cookie 提取 uin / qm_keyst 与 g_tk 计算
    final qqCreds = PlatformAccountService.extractSessionCredentials(
      platformId: 'qqmusic',
      cookie: 'p_uin=o012345678; qm_keyst=Q_H_L_abc123',
    );
    expect(qqCreds.userId, '12345678');
    expect(qqCreds.token, 'Q_H_L_abc123');
    expect(PlatformAccountService.computeQqGtk('abc'), greaterThan(0));

    // 3. 网易云歌单目录解析（拆分「我喜欢」与其他多歌单）
    final wyParsed = PlatformAccountService.parseNetEasePlaylistsJson({
      'playlist': [
        {
          'id': 1001,
          'name': '道焱喜欢的音乐',
          'trackCount': 520,
          'specialType': 5,
          'creator': {'userId': 999},
        },
        {
          'id': 1002,
          'name': '深夜循环',
          'trackCount': 88,
          'specialType': 0,
          'creator': {'userId': 999},
        },
        {
          'id': 1003,
          'name': '收藏的纯音乐',
          'trackCount': 42,
          'specialType': 0,
          'creator': {'userId': 777},
        },
      ],
    }, '999');
    expect(wyParsed.liked?.id, '1001');
    expect(wyParsed.liked?.trackCount, 520);
    expect(wyParsed.others.length, 2);
    expect(wyParsed.others[0].isCreated, isTrue);
    expect(wyParsed.others[1].isCreated, isFalse);

    // 4. 酷狗 v7/get_all_list 解析（含「默认收藏」listid=2 映射为「我喜欢」及 POST body 签名验证）
    final kgParsed = PlatformAccountService.parseKugouAllListJson({
      'data': {
        'info': [
          {
            'listid': 2,
            'name': '默认收藏',
            'count': 4486,
            'type': 0,
            'global_collection_id': 'gid_like',
          },
          {
            'listid': 9,
            'name': '车载无损',
            'count': 120,
            'type': 0,
            'source': 1,
            'global_collection_id': 'gid_car',
          },
          {
            'listid': 10,
            'name': '收藏的精选',
            'count': 50,
            'type': 0,
            'source': 2,
            'global_collection_id': 'gid_col',
          },
        ],
      },
    });
    expect(kgParsed.liked?.name, '我喜欢');
    expect(kgParsed.liked?.trackCount, 4486);
    expect(kgParsed.liked?.globalCollectionId, 'gid_like');
    expect(kgParsed.others.length, 2);
    expect(kgParsed.others[0].isCreated, isTrue);
    expect(kgParsed.others[1].isCreated, isFalse);

    final webBodySig = PlatformPlaylistImporter.signKugouParams(
      {'appid': '1014', 'userid': '123'},
      body: '{"type":2}',
      isWeb: true,
    );
    expect(
      webBodySig,
      PlatformPlaylistImporter.computeMd5Hex(
        'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwtappid=1014userid=123{"type":2}NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt',
      ),
    );

    // 5. QQ 音乐个人主页解析
    final qqParsed = PlatformAccountService.parseQqProfileHomepageJson({
      'data': {
        'creator': {'nick': '梦羽', 'headpic': 'https://example.com/a.jpg'},
        'mymusic': [
          {'id': 556677, 'title': '我喜欢', 'num0': 312},
        ],
        'mydiss': {
          'list': [
            {'dissid': 889911, 'title': '工作专注', 'subtitle': '45首'},
          ],
        },
      },
    });
    expect(qqParsed.nickname, '梦羽');
    expect(qqParsed.liked?.id, '556677');
    expect(qqParsed.liked?.trackCount, 312);
    expect(qqParsed.others.single.trackCount, 45);

    // 6. 批量导入结果去重与 ThirdPartyPlatform 会话字段持久化
    const s1 = SongInfo(
      id: 'kg_1',
      title: 'A',
      artist: 'B',
      quality: AudioQuality.hiRes,
      duration: Duration(minutes: 3),
      initialPosition: Duration.zero,
      lyrics: [],
    );
    const s2 = SongInfo(
      id: 'kg_2',
      title: 'C',
      artist: 'D',
      quality: AudioQuality.hiRes,
      duration: Duration(minutes: 4),
      initialPosition: Duration.zero,
      lyrics: [],
    );
    final batch = AccountBatchImportResult(
      success: true,
      message: 'ok',
      likedSongs: const [s1],
      recentSongs: const [s1, s2],
      playlistSongsMap: const {
        '歌单1': [s2],
      },
    );
    expect(batch.allUniqueSongs.length, 2);

    final tp = ThirdPartyPlatform(
      id: 'kugou',
      name: '酷狗音乐',
      englishName: 'Kugou',
      brandColor: const Color(0xFF0091FF),
      supportedMethods: const [],
      authCookie: 't=abc',
      authUserId: '889900',
      authToken: 'tok',
      authNickname: '道焱',
    );
    final restored = ThirdPartyPlatform.fromJson(tp.toJson());
    expect(restored.hasLoginSession, isTrue);
    expect(restored.authUserId, '889900');
    expect(restored.authNickname, '道焱');

    // 7. 酷我音乐与汽水音乐支持账号登录、凭证提取与歌单/曲目解析
    for (final pid in const ['kugou', 'netease', 'qqmusic', 'kuwo']) {
      expect(PlatformAccountService.supportsAccountLogin(pid), isTrue);
    }
    expect(PlatformAccountService.supportsAccountLogin('qishui'), isFalse);

    final kwCreds = PlatformAccountService.extractSessionCredentials(
      platformId: 'kuwo',
      cookie: 'userid=334455; kw_token=KWTOK99; uname3=%E6%A2%A6%E7%BE%BD',
    );
    expect(kwCreds.userId, '334455');
    expect(kwCreds.token, 'KWTOK99');
    expect(kwCreds.nickname, '梦羽');

    final kwParsed = PlatformAccountService.parseKuwoPlaylistsJson({
      'data': {
        'list': [
          {'id': 7001, 'name': '我喜欢', 'total': 260, 'type': 1},
          {'id': 7002, 'name': '通勤精选', 'total': 48, 'isCollect': false},
        ],
      },
    });
    expect(kwParsed.liked?.id, '7001');
    expect(kwParsed.liked?.trackCount, 260);
    expect(kwParsed.others.single.name, '通勤精选');

    final qsCreds = PlatformAccountService.extractSessionCredentials(
      platformId: 'qishui',
      cookie: 'uid_tt=qs_u88; sessionid=sess_xyz123',
    );
    expect(qsCreds.userId, 'qs_u88');
    expect(qsCreds.token, 'sess_xyz123');

    final qsParsed = PlatformAccountService.parseQishuiPlaylistsJson({
      'data': {
        'playlists': [
          {
            'id': 'qs_pl_like',
            'title': '我喜欢的音乐',
            'count_tracks': 180,
            'is_default': true,
          },
          {
            'id': 'qs_pl_2',
            'title': '抖音热歌',
            'count_tracks': 65,
            'is_collected': true,
          },
        ],
      },
    });
    expect(qsParsed.liked?.id, 'qs_pl_like');
    expect(qsParsed.liked?.trackCount, 180);
    expect(qsParsed.others.single.isCreated, isFalse);

    final qsTracks = PlatformAccountService.parseQishuiTracksJson({
      'data': {
        'tracks': [
          {
            'name': '夜曲',
            'duration': 226000,
            'artists': [
              {'name': '周杰伦'},
            ],
          },
        ],
      },
    }, AudioQuality.hiRes);
    expect(qsTracks.single.title, '夜曲');
    expect(qsTracks.single.artist, '周杰伦');
    expect(qsTracks.single.onlineMeta?['noHash'], isTrue);
    expect(qsTracks.single.isSwitchableOnlineTrack, isTrue);

    final kgManual = PlatformAccountService.buildManualMobileSession(
      platformId: 'kugou',
      rawCredential: '{"userid":"998877","token":"kg_mobile_tok","a_id":"3116","dfid":"dev_dfid_01"}',
    );
    expect(kgManual.ok, isTrue);
    expect(kgManual.userId, '998877');
    expect(kgManual.token, 'kg_mobile_tok');
    expect(kgManual.cookie, contains('a_id=3116'));
    expect(kgManual.cookie, contains('dfid=dev_dfid_01'));

    final wyManual = PlatformAccountService.buildManualMobileSession(
      platformId: 'netease',
      rawCredential: 'wy_mobile_u_token_xyz',
    );
    expect(wyManual.ok, isTrue);
    expect(wyManual.token, 'wy_mobile_u_token_xyz');
    expect(wyManual.cookie, contains('MUSIC_U=wy_mobile_u_token_xyz'));
    expect(wyManual.cookie, contains('os=android'));

    expect(
      PlatformAccountService.resolveQqGtkKey(
        'uin=o123; qm_keyst=Q_KEY; p_skey=P_KEY; skey=S_KEY',
      ),
      'P_KEY',
    );
    expect(
      PlatformAccountService.resolveQqGtkKey('uin=o123; qm_keyst=Q_KEY'),
      'Q_KEY',
    );

    // 11. 抓包 request.json / 抓包 URL 直接解析酷狗移动端认证信息 + 「默认收藏(0)」不覆盖「我喜欢(4486)」
    final kgCaptureJson = PlatformAccountService.buildManualMobileSession(
      platformId: 'kugou',
      rawCredential: '{"headers":{"KG-FAKE":"570898533"},"url":"http://m.comment.service.kugou.com/v2/tab/cmt?dfid=4EpRLl0rQZdS2MNj4l3E1RjT&appid=1005&mid=242723610542609324784880215783910921316&clientver=22009&userid=570898533&token=20spJS30gA6MB0DuWBC2tDcUU"}',
    );
    expect(kgCaptureJson.ok, isTrue);
    expect(kgCaptureJson.userId, '570898533');
    expect(kgCaptureJson.token, '20spJS30gA6MB0DuWBC2tDcUU');
    expect(kgCaptureJson.cookie, contains('dfid=4EpRLl0rQZdS2MNj4l3E1RjT'));
    expect(
      kgCaptureJson.cookie,
      contains('mid=242723610542609324784880215783910921316'),
    );
    expect(kgCaptureJson.cookie, contains('clientver=22009'));

    final kgCaptureUrl = PlatformAccountService.buildManualMobileSession(
      platformId: 'kugou',
      rawCredential: 'https://qgw.kugou.com/lstatistics2/v1/memory_hall/entrance?dfid=4EpRLl0rQZdS2MNj4l3E1RjT&appid=1005&mid=242723610542609324784880215783910921316&clientver=22009&userid=570898533&token=20spJS30gA6MB0DuWBC2tDcUU{"errcode":0,"status":1}',
    );
    expect(kgCaptureUrl.ok, isTrue);
    expect(kgCaptureUrl.userId, '570898533');
    expect(kgCaptureUrl.token, '20spJS30gA6MB0DuWBC2tDcUU');

    final kgDefaultFirst = PlatformAccountService.parseKugouAllListJson({
      'data': {
        'info': [
          {
            'listid': '1',
            'name': '默认收藏',
            'count': '0',
            'is_def': '0',
            'type': '1',
            'source': '1',
            'global_collection_id': 'collection_3_570898533_1_0',
          },
          {
            'listid': '3',
            'name': '我喜欢',
            'count': '4486',
            'is_def': '2',
            'type': '1',
            'source': '1',
            'global_collection_id': 'collection_3_570898533_3_0',
          },
          {
            'listid': 6,
            'name': '工作歌单',
            'count': '16',
            'is_def': '',
            'type': '0',
            'source': '1',
            'global_collection_id': 'collection_3_570898533_6_0',
          },
        ],
      },
    }, currentUid: '570898533');
    expect(kgDefaultFirst.liked?.id, '3');
    expect(kgDefaultFirst.liked?.trackCount, 4486);
    expect(
      kgDefaultFirst.liked?.globalCollectionId,
      'collection_3_570898533_3_0',
    );
    expect(kgDefaultFirst.others.length, 1);
    expect(kgDefaultFirst.others.single.name, '工作歌单');

    // 12. 酷我移动端 pl3_getuserlists 解析、loginUid/loginSid 抓包导入与网易云 9.6.48 移动端 Cookie 补全
    final kwPl3 = PlatformAccountService.parseKuwoPlaylistsJson({
      'errcode': 0,
      'plist': [
        {'id': 3041813132, 'title': '', 'type': 'PC_DEFAULT', 'musicnum': 0},
        {'id': 3042084131, 'title': '', 'type': 'MOBI_DEFAULT', 'musicnum': 0},
        {
          'id': 3041813134,
          'title': '我喜欢听',
          'type': 'MYFAVORITE',
          'musicnum': 81,
        },
        {'id': 3042084133, 'title': '深夜精选', 'type': 'PLAYLIST', 'musicnum': 12},
      ],
    });
    expect(kwPl3.liked?.id, '3041813134');
    expect(kwPl3.liked?.name, '我喜欢听');
    expect(kwPl3.liked?.trackCount, 81);
    expect(kwPl3.others.length, 1);
    expect(kwPl3.others.single.name, '深夜精选');

    final kwCapture = PlatformAccountService.buildManualMobileSession(
      platformId: 'kuwo',
      rawCredential: 'https://nplserver.kuwo.cn/pl.svc?op=pl3_getuserlists&recommend=1&uid=521966234&sid=1756242107&encode=utf-8&plat=ar',
    );
    expect(kwCapture.ok, isTrue);
    expect(kwCapture.userId, '521966234');
    expect(kwCapture.token, '1756242107');
    expect(kwCapture.cookie, contains('loginUid=521966234'));
    expect(kwCapture.cookie, contains('loginSid=1756242107'));

    expect(wyManual.cookie, contains('appver=9.6.48'));
    expect(wyManual.cookie, contains('versioncode=9006048'));
  });

  testWidgets(
    'Double-tap playlist button opens multi-platform RecommendationHubSheet while single-tap opens playlist',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 300));

      final playlistBtn = find.bySemanticsLabel('播放列表');
      expect(playlistBtn, findsOneWidget);

      // 1. 双击播放列表按钮 -> 展开《享乐 · 发现推荐》跨平台推荐广场
      await tester.tap(playlistBtn);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(playlistBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        find.byKey(const ValueKey('recommendation_hub_sheet')),
        findsOneWidget,
      );
      expect(find.text('享乐 · 发现推荐'), findsOneWidget);
      expect(find.textContaining('享乐每日无损 30 首'), findsOneWidget);

      // 2. 切换至网易云音乐 -> 日推、猜你喜欢与排行榜同步切换为网易云专属内容
      await tester.tap(find.byKey(const ValueKey('rec_platform_netease')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('网易云 · 每日推荐 30 首'), findsOneWidget);
      expect(find.textContaining('网易云 · 云村私人雷达'), findsOneWidget);

      // 3. 切换至汽水音乐 -> 同步切换为汽水专属推荐
      await tester.tap(find.byKey(const ValueKey('rec_platform_qishui')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('汽水 · 每日气泡推荐 30 首'), findsOneWidget);

      // 关闭推荐抽屉后，验证单击播放列表按钮仍打开原《享乐 · 播放列表》
      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        find.byKey(const ValueKey('recommendation_hub_sheet')),
        findsNothing,
      );

      await tester.tap(playlistBtn);
      await tester.pump(const Duration(milliseconds: 280));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.textContaining('享乐 · 播放列表'), findsOneWidget);
    },
  );

  testWidgets(
    'ImmersionSideDrawer opens by dragging IP head toward center and shows 2x3 XiangYue immersion modes',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. 默认布局（IP 角色在左侧）-> 模拟真实手机分多帧轻滑（每次 5px 共 20px），验证 100% 完全展开（left == 0.0，绝不卡半路）
      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('ip_character_head_drag_zone')),
        findsOneWidget,
      );
      final headCenter = tester.getCenter(
        find.byKey(const ValueKey('ip_character_head_drag_zone')),
      );
      final gesture = await tester.startGesture(headCenter);
      for (int i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(5, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(
        find.byKey(const ValueKey('immersion_side_drawer')),
        findsOneWidget,
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('immersion_side_drawer')))
            .dx,
        closeTo(0.0, 0.5),
      );
      expect(find.text('IP 左伴 · 左侧滑出'), findsOneWidget);
      expect(find.text('享乐沉浸流'), findsOneWidget);
      expect(find.byKey(const ValueKey('vibe_mode_2x3_grid')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('vibe_mode_grid_audiophile')),
        findsOneWidget,
      );

      // 切换至「分类 · 模式探索」视图并点击「治愈晴空」分类 -> 自动加载分类歌单并在主页显示当前播放模式悬浮胶囊
      await tester.tap(find.byKey(const ValueKey('side_drawer_tab_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey('side_drawer_explore_view')),
        findsOneWidget,
      );
      expect(find.text('智能播放模式'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('side_cat_mood_healing')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('side_cat_mood_healing')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // 收起侧滑抽屉，验证主页顶栏出现当前侧滑模式悬浮胶囊
      await tester.tap(find.byKey(const ValueKey('side_drawer_close_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('immersion_side_drawer')), findsNothing);
      expect(
        find.byKey(const ValueKey('active_side_mode_badge')),
        findsOneWidget,
      );
      expect(find.textContaining('治愈晴空'), findsWidgets);

      // 2. 持久化镜像布局（IP 角色在右侧）-> 轻轻向左滑 32px 即可展开右侧滑
      final mirroredSettings = PlayerSettings(isBottomLayoutMirrored: true);
      await AppStorageService.save(
        settings: mirroredSettings,
        playlist: const [],
        recentlyPlayed: const [],
        favoriteSongIds: const {},
        loopMode: PlayLoopMode.listLoop,
        songIndex: 0,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(const XiangYueApp());
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.byKey(const ValueKey('ip_character_head_drag_zone')),
        findsOneWidget,
      );
      await tester.drag(
        find.byKey(const ValueKey('ip_character_head_drag_zone')),
        const Offset(-32, 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(find.text('IP 右伴 · 右侧滑出'), findsOneWidget);
    },
  );

  test('CustomAudioSourceService strict track matcher blocks DJ/cover mismatches & UsageAnalyticsService deduplicates devices', () {
    // 1. 精确同名同歌手 -> 高分通过
    expect(
      CustomAudioSourceService.computeStrictTrackMatchScore(
        expectedTitle: '晴天',
        expectedArtist: '周杰伦',
        candidateTitle: '晴天',
        candidateArtist: '周杰伦',
      ),
      greaterThanOrEqualTo(12),
    );
    // 2. 原曲非 DJ/Live，候选为 DJ 咚鼓版或翻唱 -> 直接 0 分拦截（防串歌）
    expect(
      CustomAudioSourceService.computeStrictTrackMatchScore(
        expectedTitle: '晴天',
        expectedArtist: '周杰伦',
        candidateTitle: '晴天 (DJ咚鼓版)',
        candidateArtist: '周杰伦',
      ),
      equals(0),
    );
    expect(
      CustomAudioSourceService.computeStrictTrackMatchScore(
        expectedTitle: '晴天',
        expectedArtist: '周杰伦',
        candidateTitle: '晴天',
        candidateArtist: '某翻唱歌手',
      ),
      equals(0),
    );

    // 3. 匿名装机设备去重与 DAU 合并统计
    final m1 = UsageAnalyticsService.mergeCloudStats(
      existing: const {},
      installId: 'XY-AAAA1111',
      today: '2026-12-27',
      appVersion: 'v1.0.2',
      updatedAtIso: '2026-12-27 20:00',
    );
    expect(m1['totalUniqueDevices'], 1);
    expect(m1['todayActiveDevices'], 1);
    expect(m1['totalLaunches'], 1);

    // 同一设备当日重复打卡：独立设备数不变，总启动次数 +1
    final m2 = UsageAnalyticsService.mergeCloudStats(
      existing: m1,
      installId: 'XY-AAAA1111',
      today: '2026-12-27',
      appVersion: 'v1.0.2',
      updatedAtIso: '2026-12-27 20:30',
    );
    expect(m2['totalUniqueDevices'], 1);
    expect(m2['todayActiveDevices'], 1);
    expect(m2['totalLaunches'], 2);

    // 新设备打卡：独立设备数与今日 DAU 均变为 2
    final m3 = UsageAnalyticsService.mergeCloudStats(
      existing: m2,
      installId: 'XY-BBBB2222',
      today: '2026-12-27',
      appVersion: 'v1.0.2',
      updatedAtIso: '2026-12-27 20:45',
    );
    expect(m3['totalUniqueDevices'], 2);
    expect(m3['todayActiveDevices'], 2);
    expect(m3['totalLaunches'], 3);
  });

  test('PlatformPlaylistImporter.parseQishuiShareMedias 精确解析歌名歌手并跳过二创视频', () {
    final parsed = PlatformPlaylistImporter.parseQishuiShareMedias({
      'playlistInfo': {
        'id': '7668749374478237731',
        'title': '测试喜欢的音乐',
        'count_tracks': 3,
      },
      'medias': [
        {
          'id': '111',
          'type': 'track',
          'entity': {
            'track': {
              'id': '6914575201078347778',
              'name': 'Cradles',
              'duration': 209829,
              'artists': [
                {'name': 'Sub Urban'},
              ],
              'url_cover': {
                'uri': 'tos-cn-v-2774c002/abc',
                'urls': ['https://p3-luna.douyinpic.com/img/'],
              },
            },
          },
        },
        {
          'id': '222',
          'type': 'video',
          'entity': {
            'video': {
              'title': '这是一条二创视频的长描述 #标签',
              'artists': [
                {
                  'user_info': {'nickname': '视频作者'},
                },
              ],
            },
          },
        },
        {
          'id': '333',
          'type': 'track',
          'entity': {
            'track': {
              'id': '7143143473007298562',
              'name': 'golden hour',
              'duration': 209260,
              'artists': [
                {'name': 'JVKE'},
              ],
            },
          },
        },
      ],
    }, defaultQuality: AudioQuality.hiRes);

    expect(parsed.title, '测试喜欢的音乐');
    expect(parsed.declaredMediaCount, 3);
    expect(parsed.skippedVideoCount, 1);
    expect(parsed.songs, hasLength(2));
    expect(parsed.songs[0].id, 'qs_6914575201078347778');
    expect(parsed.songs[0].title, 'Cradles');
    expect(parsed.songs[0].artist, 'Sub Urban');
    expect(parsed.songs[0].duration.inMilliseconds, 209829);
    expect(
      parsed.songs[0].coverUri,
      'https://p3-luna.douyinpic.com/img/tos-cn-v-2774c002/abc',
    );
    expect(parsed.songs[0].onlineMeta?['noHash'], isTrue);
    expect(parsed.songs[0].onlineMeta?['importPlatform'], 'qishui');
    expect(parsed.songs[1].title, 'golden hour');
    expect(parsed.songs[1].artist, 'JVKE');
  });
}
