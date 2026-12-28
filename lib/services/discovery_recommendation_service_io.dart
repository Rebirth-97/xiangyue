import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../models/discovery_ui_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'custom_audio_source_service_io.dart';

/// 全平台真实推荐接口 + 享乐多平台融合重排推荐引擎（IO / Android 端）
class DiscoveryRecommendationService {
  DiscoveryRecommendationService._();

  static final Map<DiscoveryPlatform, ({DateTime fetchedAt, PlatformDiscoveryBundle bundle})>
      _cache = {};
  static const Duration _cacheTtl = Duration(minutes: 10);

  /// 拉取指定平台的真实推荐数据包（带 10 分钟缓存；离线或接口受限时优雅融合兜底）
  static Future<PlatformDiscoveryBundle> fetchBundle({
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    bool forceRefresh = false,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return DiscoveryUiRepository.bundleFor(platform);
    }
    if (!forceRefresh) {
      final hit = _cache[platform];
      if (hit != null && DateTime.now().difference(hit.fetchedAt) < _cacheTtl) {
        return hit.bundle;
      }
    }

    PlatformDiscoveryBundle? live;
    try {
      switch (platform) {
        case DiscoveryPlatform.netease:
          live = await _fetchNetEaseBundle(settings);
          break;
        case DiscoveryPlatform.qqmusic:
          live = await _fetchQqBundle();
          break;
        case DiscoveryPlatform.kugou:
          live = await _fetchKugouBundle();
          break;
        case DiscoveryPlatform.qishui:
          live = await _fetchQishuiBundle();
          break;
        case DiscoveryPlatform.kuwo:
          live = await _fetchKuwoBundle();
          break;
        case DiscoveryPlatform.xiangyue:
          live = await _buildXiangYueFusionBundle(
            settings: settings,
            recentlyPlayed: recentlyPlayed,
            favorites: favorites,
            forceRefresh: forceRefresh,
          );
          break;
      }
    } catch (_) {
      live = null;
    }

    final result = live ?? DiscoveryUiRepository.bundleFor(platform);
    _cache[platform] = (fetchedAt: DateTime.now(), bundle: result);
    return result;
  }

  /// 为「享乐沉浸流」按模式拉取多平台真实聚合曲目卡片
  static Future<List<VibeFlowTrackItem>> fetchImmersionFeed({
    required VibePlayMode mode,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
  }) async {
    try {
      final bundle = await fetchBundle(
        platform: DiscoveryPlatform.xiangyue,
        settings: settings,
        recentlyPlayed: recentlyPlayed,
        favorites: favorites,
      );
      final pool = <DiscoveryTrackPreview>[
        ...bundle.dailyRecommend.tracks,
        if (bundle.guessYouLike.batches.isNotEmpty) ...bundle.guessYouLike.batches.first,
        for (final c in bundle.charts) ...c.topTracks,
      ];
      final seen = <String>{};
      final unique = <DiscoveryTrackPreview>[];
      for (final t in pool) {
        final key = '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}';
        if (seen.add(key)) unique.add(t);
      }
      if (unique.length < 3) {
        return DiscoveryUiRepository.vibeFlowTracks;
      }

      // 根据所选模式做差异化重排与专属标签标记
      final ordered = List<DiscoveryTrackPreview>.from(unique);
      if (mode == VibePlayMode.explore) {
        ordered.shuffle();
      } else if (mode == VibePlayMode.deepNight) {
        ordered.sort((a, b) => b.durationSeconds.compareTo(a.durationSeconds));
      } else if (mode == VibePlayMode.audiophile) {
        ordered.sort((a, b) => (b.qualityBadge == 'Hi-Res' ? 1 : 0)
            .compareTo(a.qualityBadge == 'Hi-Res' ? 1 : 0));
      } else if (mode == VibePlayMode.resonance) {
        ordered.sort((a, b) => a.title.length.compareTo(b.title.length));
      } else if (mode == VibePlayMode.trending) {
        ordered.sort((a, b) => (b.trendLabel != null ? 1 : 0)
            .compareTo(a.trendLabel != null ? 1 : 0));
      }

      const gradients = <List<Color>>[
        [Color(0xFF0E2A38), Color(0xFF14424E), Color(0xFF0A1926)],
        [Color(0xFF181C3A), Color(0xFF28245C), Color(0xFF0D1126)],
        [Color(0xFF261C38), Color(0xFF42274D), Color(0xFF141122)],
        [Color(0xFF2B181A), Color(0xFF4E2420), Color(0xFF160E12)],
        [Color(0xFF102422), Color(0xFF1A3E3A), Color(0xFF091616)],
        [Color(0xFF10192E), Color(0xFF1E2D52), Color(0xFF0A1020)],
      ];
      const accents = <Color>[
        Color(0xFF34D399),
        Color(0xFF38BDF8),
        Color(0xFFC084FC),
        Color(0xFFFB923C),
        Color(0xFFFBBF24),
        Color(0xFF818CF8),
      ];

      final out = <VibeFlowTrackItem>[];
      for (int i = 0; i < ordered.length && i < 12; i++) {
        final t = ordered[i];
        final gIdx = i % gradients.length;
        out.add(
          VibeFlowTrackItem(
            id: t.id,
            title: t.title,
            artist: t.artist,
            qualityLabel: t.qualityBadge,
            bpmLabel: '${mode.label} · ${t.durationLabel}',
            tags: ['#${mode.label}', '#${t.qualityBadge}', '#跨平台聚合'],
            lyricPrimary: '${t.title} — ${t.artist}',
            lyricSecondary: t.reasonTag.isNotEmpty ? t.reasonTag : '点击沉浸播放，自动适配高品质音源与歌词',
            hotComment: '来自享乐多平台融合引擎精选：${t.reasonTag}',
            hotCommentAuthor: '享乐推荐官',
            likeCount: 3200 + (i * 1379) % 18000,
            commentCount: 180 + (i * 211) % 1600,
            bgGradient: gradients[gIdx],
            vinylAccent: accents[gIdx],
            mode: mode,
            trackPreview: t,
          ),
        );
      }
      return out;
    } catch (_) {
      return DiscoveryUiRepository.vibeFlowTracks;
    }
  }

  /// 为侧滑「分类 · 模式探索」点击的任意分类实时拉取对应主题歌单曲目（离线或测试环境优雅回退内置精选）
  static Future<List<SongInfo>> fetchCategoryTracks({
    required MusicCategoryTile tile,
    required AudioQuality defaultQuality,
  }) async {
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        final keyword = _keywordForCategory(tile);
        final searched = await CustomAudioSourceService.searchOnlineSongs(
          keyword: keyword,
          platformCode: 'tx',
          defaultQuality: defaultQuality,
        );
        if (searched.isNotEmpty) {
          return searched.take(15).toList(growable: false);
        }
      } catch (_) {}
    }

    // 离线或测试兜底：从享乐聚合包中提取与分类匹配的精选曲目列表
    final fallbackBundle = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.xiangyue);
    final pool = <DiscoveryTrackPreview>[
      ...fallbackBundle.dailyRecommend.tracks,
      for (final b in fallbackBundle.guessYouLike.batches) ...b,
      for (final c in fallbackBundle.charts) ...c.topTracks,
    ];
    final seen = <String>{};
    final out = <SongInfo>[];
    for (final t in pool) {
      if (seen.add(t.id)) {
        out.add(t.toSongInfo(defaultQuality));
      }
      if (out.length >= 12) break;
    }
    return out;
  }

  static String _keywordForCategory(MusicCategoryTile tile) {
    switch (tile.id) {
      case 'mood_healing':
        return '治愈 轻音乐 温柔';
      case 'mood_joy':
        return '轻快 开心 阳光 流行';
      case 'mood_romantic':
        return '浪漫 情歌 告白';
      case 'mood_rain':
        return '雨夜 抒情 怀旧';
      case 'scene_commute':
        return '通勤 节奏 流行';
      case 'scene_focus':
        return '轻音乐 钢琴 专注';
      case 'scene_workout':
        return '运动 燃 电音 DJ';
      case 'scene_sleep':
        return '助眠 晚安 舒缓';
      case 'scene_drive':
        return '车载 低音 公路';
      case 'scene_coffee':
        return '爵士 慵懒 午后';
      case 'genre_cpop':
        return '华语流行 经典';
      case 'genre_rock':
        return '摇滚 乐队 Live';
      case 'genre_rnb':
        return 'R&B 陶喆 周杰伦';
      case 'genre_edm':
        return '电音 Synthwave';
      case 'genre_folk':
        return '国风 民谣';
      case 'genre_acg':
        return '动漫 ACG 主题曲';
      case 'audio_hires':
        return 'Hi-Res 发烧 试音';
      case 'audio_flac':
        return '无损 经典 人声';
      case 'audio_spatial':
        return '环绕 声场 现场';
      case 'audio_vocal':
        return '发烧女声 蔡琴 王菲';
      default:
        return '${tile.label} ${tile.subtitle}';
    }
  }

  // ===========================================================================
  // 1. 网易云音乐真实推荐与榜单接口
  // ===========================================================================
  static Future<PlatformDiscoveryBundle?> _fetchNetEaseBundle(PlayerSettings settings) async {
    String cookie = '';
    for (final p in settings.platforms) {
      if (p.id == 'netease' && p.authCookie.trim().isNotEmpty) {
        cookie = p.authCookie.trim();
        break;
      }
    }

    final results = await Future.wait([
      _fetchNetEasePlaylistTracks('19723756', limit: 10), // 飙升榜
      _fetchNetEasePlaylistTracks('3778678', limit: 10), // 热歌榜
      _fetchNetEasePlaylistTracks('3779629', limit: 10), // 新歌榜
      _fetchNetEasePersonalizedSongs(cookie: cookie),
    ]);

    final soar = results[0];
    final hot = results[1];
    final fresh = results[2];
    final personal = results[3];

    if (soar.isEmpty && hot.isEmpty && personal.isEmpty) return null;

    final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.netease);
    final dailyTracks = personal.isNotEmpty ? personal : (soar.isNotEmpty ? soar : hot);
    final guessPool = <DiscoveryTrackPreview>[
      ...fresh,
      ...hot,
      ...soar,
    ];
    final batch1 = guessPool.take(3).toList();
    final batch2 = guessPool.skip(3).take(3).toList();

    final charts = <PlatformChartItem>[
      if (soar.isNotEmpty)
        PlatformChartItem(
          id: 'wy_19723756',
          platform: DiscoveryPlatform.netease,
          name: '网易云飙升榜',
          updateFrequency: '每日实时',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFFE60026), Color(0xFFFF6B81)],
          topTracks: soar.take(10).toList(),
        ),
      if (hot.isNotEmpty)
        PlatformChartItem(
          id: 'wy_3778678',
          platform: DiscoveryPlatform.netease,
          name: '网易云热歌榜',
          updateFrequency: '每周四更新',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFFBE123C), Color(0xFFF43F5E)],
          topTracks: hot.take(10).toList(),
        ),
      if (fresh.isNotEmpty)
        PlatformChartItem(
          id: 'wy_3779629',
          platform: DiscoveryPlatform.netease,
          name: '网易云新歌榜',
          updateFrequency: '每日更新',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFF9F1239), Color(0xFFFB7185)],
          topTracks: fresh.take(10).toList(),
        ),
    ];

    return PlatformDiscoveryBundle(
      platform: DiscoveryPlatform.netease,
      guessYouLike: GuessYouLikeFeed(
        platform: DiscoveryPlatform.netease,
        radarTitle: cookie.isNotEmpty ? '网易云 · 登录账号私人雷达' : '网易云 · 云村个性发现雷达',
        matchPercent: 97,
        dnaTags: const ['网易云实时', '云村热评', '高品质精选'],
        batches: [
          if (batch1.isNotEmpty) batch1,
          if (batch2.isNotEmpty) batch2,
          if (batch1.isEmpty) ...fallback.guessYouLike.batches,
        ],
      ),
      dailyRecommend: DailyRecommendCard(
        platform: DiscoveryPlatform.netease,
        title: '网易云 · 每日推荐 ${dailyTracks.length} 首',
        subtitle: cookie.isNotEmpty ? '已同步登录账号日推接口' : '实时拉取云村每日新声与热曲',
        trackCount: dailyTracks.length,
        moodNote: '今日云村实时推荐 · 点击直接播放',
        tracks: dailyTracks,
      ),
      charts: charts.isNotEmpty ? charts : fallback.charts,
      playlists: fallback.playlists,
    );
  }

  static Future<List<DiscoveryTrackPreview>> _fetchNetEasePlaylistTracks(
    String playlistId, {
    int limit = 10,
  }) async {
    try {
      final body = await _httpGetUtf8(
        'https://music.163.com/api/v6/playlist/detail?id=$playlistId&n=$limit',
        headers: const {'Referer': 'https://music.163.com/'},
      );
      final decoded = jsonDecode(body) as Map?;
      final tracks = (decoded?['playlist'] as Map?)?['tracks'] as List? ?? const [];
      final out = <DiscoveryTrackPreview>[];
      for (int i = 0; i < tracks.length && out.length < limit; i++) {
        final item = tracks[i];
        if (item is! Map) continue;
        final id = item['id']?.toString() ?? '';
        final title = item['name']?.toString() ?? '';
        if (id.isEmpty || title.isEmpty) continue;
        final artists = (item['ar'] as List? ?? const [])
            .whereType<Map>()
            .map((a) => a['name']?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .join(' / ');
        final al = item['al'] as Map?;
        final album = al?['name']?.toString() ?? '';
        final picUrl = al?['picUrl']?.toString();
        final dtSec = ((item['dt'] as num?)?.toInt() ?? 0) ~/ 1000;
        out.add(
          DiscoveryTrackPreview(
            id: 'wy_$id',
            title: title,
            artist: artists.isEmpty ? '网易云音乐' : artists,
            album: album,
            qualityBadge: 'Hi-Res',
            durationLabel: _fmtSec(dtSec),
            durationSeconds: dtSec,
            reasonTag: '网易云实时榜单 #${i + 1}',
            trendLabel: i < 3 ? '▲ ${3 - i}' : null,
            onlineSource: 'wy',
            coverUri: picUrl,
            onlineMeta: {
              'id': id,
              'songmid': id,
              'name': title,
              'singer': artists,
              'meta': {'songId': id},
            },
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<DiscoveryTrackPreview>> _fetchNetEasePersonalizedSongs({
    String cookie = '',
  }) async {
    try {
      final url = cookie.isNotEmpty
          ? 'https://music.163.com/api/v3/discovery/recommend/songs'
          : 'https://music.163.com/api/personalized/newsong?limit=15';
      final body = await _httpGetUtf8(
        url,
        headers: {
          'Referer': 'https://music.163.com/',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        },
      );
      final decoded = jsonDecode(body) as Map?;
      final list = cookie.isNotEmpty
          ? ((decoded?['data'] as Map?)?['dailySongs'] as List? ?? const [])
          : (decoded?['result'] as List? ?? const []);
      final out = <DiscoveryTrackPreview>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final song = raw['song'] is Map ? raw['song'] as Map : raw;
        final id = song['id']?.toString() ?? raw['id']?.toString() ?? '';
        final title = song['name']?.toString() ?? raw['name']?.toString() ?? '';
        if (id.isEmpty || title.isEmpty) continue;
        final arList = (song['ar'] ?? song['artists'] ?? const []) as List;
        final artists = arList
            .whereType<Map>()
            .map((a) => a['name']?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .join(' / ');
        final al = (song['al'] ?? song['album']) as Map?;
        final picUrl = raw['picUrl']?.toString() ?? al?['picUrl']?.toString();
        final dtMs = (song['dt'] ?? song['duration'] ?? 0) as num;
        final dtSec = dtMs.toInt() ~/ 1000;
        out.add(
          DiscoveryTrackPreview(
            id: 'wy_$id',
            title: title,
            artist: artists.isEmpty ? '网易云音乐' : artists,
            album: al?['name']?.toString() ?? '',
            qualityBadge: 'SQ',
            durationLabel: _fmtSec(dtSec),
            durationSeconds: dtSec,
            reasonTag: cookie.isNotEmpty ? '网易云每日推荐' : '云村新声精选',
            onlineSource: 'wy',
            coverUri: picUrl,
            onlineMeta: {
              'id': id,
              'songmid': id,
              'name': title,
              'singer': artists,
              'meta': {'songId': id},
            },
          ),
        );
        if (out.length >= 15) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  // ===========================================================================
  // 2. QQ音乐真实排行榜与推荐接口 (u.y.qq.com musicu.fcg)
  // ===========================================================================
  static Future<PlatformDiscoveryBundle?> _fetchQqBundle() async {
    final results = await Future.wait([
      _fetchQqToplist(62, limit: 10), // 飙升榜
      _fetchQqToplist(26, limit: 10), // 热歌榜
      _fetchQqToplist(27, limit: 10), // 新歌榜
    ]);
    final soar = results[0];
    final hot = results[1];
    final fresh = results[2];
    if (soar.isEmpty && hot.isEmpty && fresh.isEmpty) return null;

    final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.qqmusic);
    final daily = fresh.isNotEmpty ? fresh : (soar.isNotEmpty ? soar : hot);
    final guessPool = <DiscoveryTrackPreview>[...hot, ...soar, ...fresh];
    final b1 = guessPool.take(3).toList();
    final b2 = guessPool.skip(3).take(3).toList();

    final charts = <PlatformChartItem>[
      if (soar.isNotEmpty)
        PlatformChartItem(
          id: 'qq_top_62',
          platform: DiscoveryPlatform.qqmusic,
          name: '巅峰飙升榜',
          updateFrequency: '每日更新',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFF00B853), Color(0xFF10B981)],
          topTracks: soar,
        ),
      if (hot.isNotEmpty)
        PlatformChartItem(
          id: 'qq_top_26',
          platform: DiscoveryPlatform.qqmusic,
          name: '巅峰热歌榜',
          updateFrequency: '每周更新',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFF059669), Color(0xFF14B8A6)],
          topTracks: hot,
        ),
      if (fresh.isNotEmpty)
        PlatformChartItem(
          id: 'qq_top_27',
          platform: DiscoveryPlatform.qqmusic,
          name: '巅峰新歌榜',
          updateFrequency: '每日更新',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFF0EA5E9), Color(0xFF22D3EE)],
          topTracks: fresh,
        ),
    ];

    return PlatformDiscoveryBundle(
      platform: DiscoveryPlatform.qqmusic,
      guessYouLike: GuessYouLikeFeed(
        platform: DiscoveryPlatform.qqmusic,
        radarTitle: 'QQ音乐 · 巅峰臻品推荐雷达',
        matchPercent: 96,
        dnaTags: const ['QQ实时榜单', '臻品母带', '华语流行'],
        batches: [
          if (b1.isNotEmpty) b1,
          if (b2.isNotEmpty) b2,
          if (b1.isEmpty) ...fallback.guessYouLike.batches,
        ],
      ),
      dailyRecommend: DailyRecommendCard(
        platform: DiscoveryPlatform.qqmusic,
        title: 'QQ音乐 · 今日臻品推荐 ${daily.length} 首',
        subtitle: '实时同步 QQ 音乐官方飙升与新声风向',
        trackCount: daily.length,
        moodNote: '点击即可高品质直播或自定义音源解析',
        tracks: daily,
      ),
      charts: charts.isNotEmpty ? charts : fallback.charts,
      playlists: fallback.playlists,
    );
  }

  static Future<List<DiscoveryTrackPreview>> _fetchQqToplist(
    int topId, {
    int limit = 10,
  }) async {
    try {
      final payload = jsonEncode({
        'comm': {'ct': 24, 'cv': 0},
        'detail': {
          'module': 'musicToplist.ToplistInfoServer',
          'method': 'GetDetail',
          'param': {'topId': topId, 'offset': 0, 'num': limit},
        },
      });
      final resp = await _httpPostUtf8(
        'https://u.y.qq.com/cgi-bin/musicu.fcg',
        body: payload,
        headers: const {
          'Content-Type': 'application/json',
          'Referer': 'https://y.qq.com/',
        },
      );
      final decoded = jsonDecode(resp) as Map?;
      final list = (((decoded?['detail'] as Map?)?['data'] as Map?)?['songInfoList'] as List?) ??
          const [];
      final out = <DiscoveryTrackPreview>[];
      for (int i = 0; i < list.length && out.length < limit; i++) {
        final item = list[i];
        if (item is! Map) continue;
        final mid = item['mid']?.toString() ?? '';
        final title = item['title']?.toString() ?? item['name']?.toString() ?? '';
        if (mid.isEmpty || title.isEmpty) continue;
        final singers = (item['singer'] as List? ?? const [])
            .whereType<Map>()
            .map((s) => s['name']?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .join(' / ');
        final album = (item['album'] as Map?)?['name']?.toString() ?? '';
        final albumMid = (item['album'] as Map?)?['mid']?.toString() ?? '';
        final coverUri = albumMid.isNotEmpty
            ? 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg'
            : null;
        final sec = (item['interval'] as num?)?.toInt() ?? 0;
        out.add(
          DiscoveryTrackPreview(
            id: 'tx_$mid',
            title: title,
            artist: singers.isEmpty ? 'QQ音乐' : singers,
            album: album,
            qualityBadge: 'Hi-Res',
            durationLabel: _fmtSec(sec),
            durationSeconds: sec,
            reasonTag: 'QQ音乐巅峰榜 #${i + 1}',
            trendLabel: i < 3 ? '▲ ${4 - i}' : null,
            onlineSource: 'tx',
            coverUri: coverUri,
            onlineMeta: {
              'songmid': mid,
              'strMediaMid': mid,
              'id': mid,
              'name': title,
              'singer': singers,
              'meta': {'songmid': mid},
            },
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  // ===========================================================================
  // 3. 酷狗音乐真实榜单接口 (mobilecdn.kugou.com)
  // ===========================================================================
  static Future<PlatformDiscoveryBundle?> _fetchKugouBundle() async {
    final results = await Future.wait([
      _fetchKugouRankSongs(6666, limit: 10), // 飙升榜
      _fetchKugouRankSongs(8888, limit: 10), // TOP500
    ]);
    final soar = results[0];
    final top500 = results[1];
    if (soar.isEmpty && top500.isEmpty) return null;

    final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.kugou);
    final daily = soar.isNotEmpty ? soar : top500;
    final b1 = top500.take(3).toList();
    final b2 = soar.take(3).toList();

    final charts = <PlatformChartItem>[
      if (top500.isNotEmpty)
        PlatformChartItem(
          id: 'kg_rank_8888',
          platform: DiscoveryPlatform.kugou,
          name: '酷狗 TOP500',
          updateFrequency: '每日更新',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFF008CFF), Color(0xFF2563EB)],
          topTracks: top500,
        ),
      if (soar.isNotEmpty)
        PlatformChartItem(
          id: 'kg_rank_6666',
          platform: DiscoveryPlatform.kugou,
          name: '酷狗飙升榜',
          updateFrequency: '每日实时',
          playCountLabel: '官方榜单',
          gradientColors: const [Color(0xFF0284C7), Color(0xFF38BDF8)],
          topTracks: soar,
        ),
    ];

    return PlatformDiscoveryBundle(
      platform: DiscoveryPlatform.kugou,
      guessYouLike: GuessYouLikeFeed(
        platform: DiscoveryPlatform.kugou,
        radarTitle: '酷狗 · 实时声学热歌雷达',
        matchPercent: 95,
        dnaTags: const ['酷狗 TOP500', '飙升热歌', '无损 FLAC'],
        batches: [
          if (b1.isNotEmpty) b1,
          if (b2.isNotEmpty) b2,
          if (b1.isEmpty) ...fallback.guessYouLike.batches,
        ],
      ),
      dailyRecommend: DailyRecommendCard(
        platform: DiscoveryPlatform.kugou,
        title: '酷狗 · 今日热歌推荐 ${daily.length} 首',
        subtitle: '直连酷狗官方榜单实时刷新',
        trackCount: daily.length,
        moodNote: '今日节奏：酷狗实时飙升 × 无损音质',
        tracks: daily,
      ),
      charts: charts.isNotEmpty ? charts : fallback.charts,
      playlists: fallback.playlists,
    );
  }

  static Future<List<DiscoveryTrackPreview>> _fetchKugouRankSongs(
    int rankId, {
    int limit = 10,
  }) async {
    try {
      final resp = await _httpGetUtf8(
        'http://mobilecdn.kugou.com/api/v3/rank/song?version=9108&ranktype=1&plat=0&pagesize=$limit&area_code=1&page=1&rankid=$rankId&with_res_tag=1',
      );
      final cleaned = resp
          .replaceAll('<!--KG_TAG_RES_START-->', '')
          .replaceAll('<!--KG_TAG_RES_END-->', '')
          .trim();
      final decoded = jsonDecode(cleaned) as Map?;
      final list = ((decoded?['data'] as Map?)?['info'] as List?) ?? const [];
      final out = <DiscoveryTrackPreview>[];
      for (int i = 0; i < list.length && out.length < limit; i++) {
        final item = list[i];
        if (item is! Map) continue;
        final hash = (item['sqhash']?.toString().isNotEmpty == true
                ? item['sqhash']
                : item['hash'])
            ?.toString()
            .trim() ??
            '';
        final rawFile = (item['filename'] ?? '').toString().trim();
        if (hash.isEmpty || rawFile.isEmpty) continue;
        String artist = '酷狗音乐';
        String title = rawFile;
        if (rawFile.contains(' - ')) {
          final idx = rawFile.indexOf(' - ');
          artist = rawFile.substring(0, idx).trim();
          title = rawFile.substring(idx + 3).trim();
        }
        final sec = (item['duration'] as num?)?.toInt() ?? 0;
        final albumId = (item['album_id'] ?? '').toString();
        out.add(
          DiscoveryTrackPreview(
            id: 'kg_$hash',
            title: title,
            artist: artist,
            album: (item['remark'] ?? '').toString(),
            qualityBadge: (item['sqhash']?.toString().isNotEmpty == true) ? 'SQ' : 'HQ',
            durationLabel: _fmtSec(sec),
            durationSeconds: sec,
            reasonTag: '酷狗官方榜 #${i + 1}',
            trendLabel: i < 3 ? '▲ ${5 - i}' : null,
            onlineSource: 'kg',
            onlineMeta: {
              'hash': hash,
              'songmid': hash,
              'id': hash,
              'albumId': albumId,
              'name': title,
              'singer': artist,
              'meta': {'hash': hash, 'albumId': albumId},
            },
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  // ===========================================================================
  // 4. 汽水音乐热歌聚合（抖音热歌榜 + 跨平台高品质匹配）
  // ===========================================================================
  static Future<PlatformDiscoveryBundle?> _fetchQishuiBundle() async {
    try {
      final hot = await CustomAudioSourceService.searchOnlineSongs(
        keyword: '抖音热歌 2026',
        platformCode: 'tx',
        defaultQuality: AudioQuality.hiRes,
      );
      if (hot.isEmpty) return null;
      final previews = hot
          .take(12)
          .toList()
          .asMap()
          .entries
          .map(
            (e) => DiscoveryTrackPreview(
              id: e.value.id,
              title: e.value.title,
              artist: e.value.artist,
              album: '汽水热歌趋势',
              qualityBadge: 'SQ',
              durationLabel: MockMusicData.formatDuration(e.value.duration),
              durationSeconds: e.value.duration.inSeconds,
              reasonTag: '汽水/抖音热推 #${e.key + 1}',
              trendLabel: e.key < 3 ? 'HOT' : null,
              onlineSource: e.value.onlineSource,
              onlineMeta: e.value.onlineMeta,
              coverUri: e.value.coverUri,
            ),
          )
          .toList();
      final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.qishui);
      final seenKeys = <String>{
        for (final t in previews) '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
      };
      final mergedDailyTracks = <DiscoveryTrackPreview>[
        ...previews,
        ...fallback.dailyRecommend.tracks.where(
          (t) => seenKeys.add('${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}'),
        ),
      ].take(30).toList(growable: false);
      return PlatformDiscoveryBundle(
        platform: DiscoveryPlatform.qishui,
        guessYouLike: GuessYouLikeFeed(
          platform: DiscoveryPlatform.qishui,
          radarTitle: '汽水音乐 · 实时律动发现流',
          matchPercent: 98,
          dnaTags: const ['抖音热歌', '副歌直击', '自定义音源高品可播'],
          batches: [
            mergedDailyTracks.take(3).toList(),
            if (mergedDailyTracks.length > 3) mergedDailyTracks.skip(3).take(3).toList(),
          ],
        ),
        dailyRecommend: DailyRecommendCard(
          platform: DiscoveryPlatform.qishui,
          title: '汽水 · 每日气泡推荐 ${mergedDailyTracks.length} 首',
          subtitle: '聚合抖音与汽水实时热曲 · 自动匹配高品质播放',
          trackCount: mergedDailyTracks.length,
          moodNote: '今日气泡：清爽律动 · 沉浸上头',
          tracks: mergedDailyTracks,
        ),
        charts: [
          PlatformChartItem(
            id: 'qs_hot_live',
            platform: DiscoveryPlatform.qishui,
            name: '汽水热歌趋势榜',
            updateFrequency: '实时聚合',
            playCountLabel: '热门趋势',
            gradientColors: const [Color(0xFF0EA5E9), Color(0xFF14B8A6)],
            topTracks: previews.take(10).toList(),
          ),
          ...fallback.charts.skip(1),
        ],
        playlists: fallback.playlists,
      );
    } catch (_) {
      return null;
    }
  }

  // ===========================================================================
  // 5. 酷我音乐真实热歌榜接口
  // ===========================================================================
  static Future<PlatformDiscoveryBundle?> _fetchKuwoBundle() async {
    try {
      final songs = await CustomAudioSourceService.searchOnlineSongs(
        keyword: '热歌榜 经典',
        platformCode: 'kw',
        defaultQuality: AudioQuality.hiRes,
      );
      if (songs.isEmpty) return null;
      final previews = songs
          .take(12)
          .toList()
          .asMap()
          .entries
          .map(
            (e) => DiscoveryTrackPreview(
              id: e.value.id,
              title: e.value.title,
              artist: e.value.artist,
              album: '酷我精选',
              qualityBadge: 'SQ',
              durationLabel: MockMusicData.formatDuration(e.value.duration),
              durationSeconds: e.value.duration.inSeconds,
              reasonTag: '酷我热歌 #${e.key + 1}',
              trendLabel: e.key < 3 ? '▲ ${3 - e.key}' : null,
              onlineSource: 'kw',
              onlineMeta: e.value.onlineMeta,
            ),
          )
          .toList();
      final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.kuwo);
      return PlatformDiscoveryBundle(
        platform: DiscoveryPlatform.kuwo,
        guessYouLike: GuessYouLikeFeed(
          platform: DiscoveryPlatform.kuwo,
          radarTitle: '酷我 · 猜你喜欢金曲雷达',
          matchPercent: 95,
          dnaTags: const ['酷我实时', '经典发烧', '怀旧金曲'],
          batches: [
            previews.take(3).toList(),
            if (previews.length > 3) previews.skip(3).take(3).toList(),
          ],
        ),
        dailyRecommend: DailyRecommendCard(
          platform: DiscoveryPlatform.kuwo,
          title: '酷我 · 每日精选 ${previews.length} 首',
          subtitle: '酷我实时曲库精选 · 支持自定义音源无损播放',
          trackCount: previews.length,
          moodNote: '今日推荐：经典回响 · 温润耐听',
          tracks: previews,
        ),
        charts: [
          PlatformChartItem(
            id: 'kw_hot_live',
            platform: DiscoveryPlatform.kuwo,
            name: '酷我热歌榜',
            updateFrequency: '每日更新',
            playCountLabel: '官方曲库',
            gradientColors: const [Color(0xFFF59E0B), Color(0xFFEA580C)],
            topTracks: previews.take(10).toList(),
          ),
          ...fallback.charts.skip(1),
        ],
        playlists: fallback.playlists,
      );
    } catch (_) {
      return null;
    }
  }

  // ===========================================================================
  // 6. 享乐自研多平台融合重排推荐引擎（跨平台去重 + 用户偏好亲和度 + 交叉上榜加权）
  // ===========================================================================
  static Future<PlatformDiscoveryBundle?> _buildXiangYueFusionBundle({
    required PlayerSettings settings,
    required List<SongInfo> recentlyPlayed,
    required List<SongInfo> favorites,
    required bool forceRefresh,
  }) async {
    final results = await Future.wait([
      fetchBundle(platform: DiscoveryPlatform.netease, settings: settings, forceRefresh: forceRefresh),
      fetchBundle(platform: DiscoveryPlatform.qqmusic, settings: settings, forceRefresh: forceRefresh),
      fetchBundle(platform: DiscoveryPlatform.kugou, settings: settings, forceRefresh: forceRefresh),
    ]);

    // 1. 统计用户高频喜爱歌手画像
    final artistAffinity = <String, int>{};
    for (final s in favorites) {
      final a = s.artist.trim().toLowerCase();
      if (a.isNotEmpty) artistAffinity[a] = (artistAffinity[a] ?? 0) + 3;
    }
    for (final s in recentlyPlayed) {
      final a = s.artist.trim().toLowerCase();
      if (a.isNotEmpty) artistAffinity[a] = (artistAffinity[a] ?? 0) + 2;
    }

    // 2. 跨平台交叉汇总去重并按「交叉上榜热度 + 歌手亲和度 + 音质」融合打分
    final byKey = <String, ({DiscoveryTrackPreview track, int score, Set<String> platforms})>{};
    for (final b in results) {
      final candidates = <DiscoveryTrackPreview>[
        ...b.dailyRecommend.tracks,
        for (final c in b.charts) ...c.topTracks,
      ];
      for (int i = 0; i < candidates.length; i++) {
        final t = candidates[i];
        final key = '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}';
        final rankBonus = (15 - i).clamp(1, 15);
        final artBonus = artistAffinity[t.artist.trim().toLowerCase()] ?? 0;
        final hiResBonus = t.qualityBadge == 'Hi-Res' ? 4 : 2;
        final prev = byKey[key];
        if (prev == null) {
          byKey[key] = (
            track: t,
            score: rankBonus + artBonus * 5 + hiResBonus,
            platforms: {b.platform.shortLabel},
          );
        } else {
          // 多个平台同时上榜 -> 额外 +12 分交叉热度加权
          byKey[key] = (
            track: prev.track.coverUri != null ? prev.track : t,
            score: prev.score + 12 + rankBonus ~/ 2,
            platforms: {...prev.platforms, b.platform.shortLabel},
          );
        }
      }
    }

    final ranked = byKey.values.toList()..sort((a, b) => b.score.compareTo(a.score));
    if (ranked.isEmpty) return null;

    // 3. 多样性打散（避免同一歌手连续出现）
    final fused = <DiscoveryTrackPreview>[];
    final usedIdx = <int>{};
    String lastArtist = '';
    while (fused.length < ranked.length && fused.length < 24) {
      int pick = -1;
      for (int i = 0; i < ranked.length; i++) {
        if (usedIdx.contains(i)) continue;
        if (ranked[i].track.artist != lastArtist) {
          pick = i;
          break;
        }
      }
      if (pick == -1) {
        for (int i = 0; i < ranked.length; i++) {
          if (!usedIdx.contains(i)) {
            pick = i;
            break;
          }
        }
      }
      if (pick == -1) break;
      usedIdx.add(pick);
      final entry = ranked[pick];
      lastArtist = entry.track.artist;
      final platTag = entry.platforms.join('+');
      fused.add(
        DiscoveryTrackPreview(
          id: entry.track.id,
          title: entry.track.title,
          artist: entry.track.artist,
          album: entry.track.album,
          qualityBadge: entry.track.qualityBadge,
          durationLabel: entry.track.durationLabel,
          durationSeconds: entry.track.durationSeconds,
          reasonTag: entry.platforms.length > 1
              ? '享乐跨平台共推 ($platTag)'
              : '享乐智能重排 · 来自$platTag',
          trendLabel: fused.length < 3 ? 'TOP${fused.length + 1}' : null,
          onlineSource: entry.track.onlineSource,
          onlineMeta: entry.track.onlineMeta,
          coverUri: entry.track.coverUri,
        ),
      );
    }

    final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.xiangyue);
    return PlatformDiscoveryBundle(
      platform: DiscoveryPlatform.xiangyue,
      guessYouLike: GuessYouLikeFeed(
        platform: DiscoveryPlatform.xiangyue,
        radarTitle: '享乐 · 多平台智能融合雷达',
        matchPercent: 99,
        dnaTags: const ['跨平台交叉优选', '多歌手打散', '无损优先'],
        batches: [
          fused.take(3).toList(),
          if (fused.length > 3) fused.skip(3).take(3).toList(),
          if (fused.length > 6) fused.skip(6).take(3).toList(),
        ],
      ),
      dailyRecommend: DailyRecommendCard(
        platform: DiscoveryPlatform.xiangyue,
        title: '享乐 · 每日多平台融合 ${fused.length} 首',
        subtitle: '融合网易云 / QQ / 酷狗实时榜单与你的听歌偏好重排',
        trackCount: fused.length,
        moodNote: '今日主调：多平台跨源优选 · 零重复打散',
        tracks: fused,
      ),
      charts: [
        PlatformChartItem(
          id: 'xy_fusion_hot',
          platform: DiscoveryPlatform.xiangyue,
          name: '享乐全网融合热榜',
          updateFrequency: '实时融合',
          playCountLabel: '多平台聚合',
          gradientColors: const [Color(0xFF00C83C), Color(0xFF0F9D58)],
          topTracks: fused.take(10).toList(),
        ),
        ...fallback.charts.skip(1),
      ],
      playlists: fallback.playlists,
    );
  }

  static String _fmtSec(int sec) {
    if (sec <= 0) return '03:45';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static Future<String> _httpGetUtf8(
    String url, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _httpPostUtf8(
    String url, {
    required String body,
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      req.add(utf8.encode(body));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }
}
