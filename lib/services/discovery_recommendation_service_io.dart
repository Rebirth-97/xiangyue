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
  static final Map<DiscoveryPlatform, String> _cacheProfileSig = {};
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
    final taste = Platform.environment.containsKey('FLUTTER_TEST')
        ? null
        : _buildGuessTasteProfile(favorites, recentlyPlayed);
    final profileSig = taste?.signature;
    if (!forceRefresh && _cacheProfileSig[platform] == profileSig) {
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

    final base = live ?? DiscoveryUiRepository.bundleFor(platform);
    final result = taste == null
        ? base
        : await _personalizeGuessYouLikeFeed(
            bundle: base,
            platform: platform,
            settings: settings,
            taste: taste,
            recentlyPlayed: recentlyPlayed,
            favorites: favorites,
          );
    _cache[platform] = (fetchedAt: DateTime.now(), bundle: result);
    if (taste != null) _cacheProfileSig[platform] = taste.signature;
    return result;
  }

  static List<String> _familiarArtistHints(
    List<SongInfo> favorites,
    List<SongInfo> recentlyPlayed,
  ) {
    final counts = <String, int>{};
    for (final s in favorites) {
      final a = s.artist.split(' / ').first.trim();
      if (a.isNotEmpty) counts[a] = (counts[a] ?? 0) + 3;
    }
    for (final s in recentlyPlayed) {
      final a = s.artist.split(' / ').first.trim();
      if (a.isNotEmpty) counts[a] = (counts[a] ?? 0) + 2;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(8).map((e) => e.key).toList(growable: false);
  }

  static DiscoveryTrackPreview _previewFromSong(
    SongInfo s, {
    required String reasonTag,
    bool hiResHint = false,
  }) {
    return DiscoveryTrackPreview(
      id: s.id,
      title: s.title,
      artist: s.artist,
      album: s.title,
      qualityBadge: hiResHint || s.quality.badgeLabel.isNotEmpty
          ? (hiResHint ? 'Hi-Res' : s.quality.badgeLabel)
          : 'SQ',
      durationLabel: MockMusicData.formatDuration(s.duration),
      durationSeconds: s.duration.inSeconds,
      reasonTag: reasonTag,
      onlineSource: s.onlineSource,
      onlineMeta: s.onlineMeta,
      coverUri: s.coverUri,
    );
  }

  static String _normTrackKey(String title, String artist) =>
      '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

  /// 选曲质量闸门：严格过滤 DJ/慢摇/喊麦/翻唱/伴奏/变速/铃声/语录等低质杂曲，保证推荐全为高品质原版曲目
  static final RegExp _lowQualityTrackRegex = RegExp(
    r'(dj版|dj\b|慢摇|咚鼓|喊麦|串烧|伴奏|karaoke|卡拉ok|铃声|彩铃|试听版|片段|demo|翻唱|cover|男声版|女声版|烟嗓版|加速版|降调|升调|变速|sped\s*up|nightcore|0\.8x|0\.9x|1\.2x|remix|电音版|热播版|完整版翻唱|语录|朗诵|有声书|相声|小品|赵本山版|广告|助眠白噪音|白噪音|asmr)',
    caseSensitive: false,
  );

  static final RegExp _liveTagRegex = RegExp(
    r'(live|现场|演唱会|音乐节)',
    caseSensitive: false,
  );

  static bool _isHighQualityTrack(
    String title,
    String artist,
    int durationSec, {
    bool allowLive = false,
  }) {
    final t = title.trim();
    final a = artist.trim();
    if (t.isEmpty || t.length > 64) return false;
    if (a.isEmpty || a == '未知歌手' || a.toLowerCase() == 'unknown') return false;
    if (_lowQualityTrackRegex.hasMatch(t) || _lowQualityTrackRegex.hasMatch(a)) {
      return false;
    }
    if (!allowLive && _liveTagRegex.hasMatch(t)) {
      return false;
    }
    // 过滤 95 秒以内的短铃声/片段与 9 分钟以上的串烧/电台长音频
    if (durationSec > 0 && (durationSec < 95 || durationSec > 540)) {
      return false;
    }
    return true;
  }

  /// 同歌手打散器：保持高分曲目优先的同时，避免同一歌手连续刷屏
  static List<DiscoveryTrackPreview> _diversifyByArtist(
    List<DiscoveryTrackPreview> source, {
    required int limit,
    int maxPerArtist = 2,
  }) {
    final out = <DiscoveryTrackPreview>[];
    final artistCounts = <String, int>{};
    final remaining = List<DiscoveryTrackPreview>.from(source);
    String lastArtist = '';
    String primaryArtist(String raw) =>
        raw.split(RegExp(r'\s*/\s*|、|,|，')).first.trim().toLowerCase();

    while (out.length < limit && remaining.isNotEmpty) {
      int pick = -1;
      for (int i = 0; i < remaining.length; i++) {
        final a = primaryArtist(remaining[i].artist);
        if (a != lastArtist && (artistCounts[a] ?? 0) < maxPerArtist) {
          pick = i;
          break;
        }
      }
      if (pick == -1) {
        for (int i = 0; i < remaining.length; i++) {
          final a = primaryArtist(remaining[i].artist);
          if (a != lastArtist) {
            pick = i;
            break;
          }
        }
      }
      if (pick == -1) pick = 0;
      final item = remaining.removeAt(pick);
      final a = primaryArtist(item.artist);
      lastArtist = a;
      artistCounts[a] = (artistCounts[a] ?? 0) + 1;
      out.add(item);
    }
    return out;
  }

  /// 直拉网易云官方分类高播放量精选歌单曲目（免登录、全原版高口碑曲目、带真实 songId 与封面）
  static Future<List<DiscoveryTrackPreview>> _fetchNetEaseCategoryHotTracks(
    String category, {
    int playlistCount = 2,
    int perPlaylist = 18,
    int page = 0,
    String? reasonLabel,
  }) async {
    try {
      final offset = (page * playlistCount) % 24;
      final catEncoded = Uri.encodeQueryComponent(category);
      final body = await _httpGetUtf8(
        'https://music.163.com/api/playlist/list?cat=$catEncoded&order=hot&limit=$playlistCount&offset=$offset',
        headers: const {'Referer': 'https://music.163.com/'},
      );
      final decoded = jsonDecode(body) as Map?;
      final playlists = decoded?['playlists'] as List? ?? const [];
      final ids = <String>[];
      for (final pl in playlists) {
        if (pl is! Map) continue;
        final id = pl['id']?.toString() ?? '';
        if (id.isNotEmpty) ids.add(id);
      }
      if (ids.isEmpty) return const [];
      final lists = await Future.wait([
        for (final pid in ids.take(playlistCount))
          _fetchNetEasePlaylistTracks(pid, limit: perPlaylist),
      ]);
      final out = <DiscoveryTrackPreview>[];
      for (final l in lists) {
        for (final t in l) {
          if (!_isHighQualityTrack(t.title, t.artist, t.durationSeconds)) continue;
          out.add(
            reasonLabel == null
                ? t
                : DiscoveryTrackPreview(
                    id: t.id,
                    title: t.title,
                    artist: t.artist,
                    album: t.album,
                    qualityBadge: t.qualityBadge,
                    durationLabel: t.durationLabel,
                    durationSeconds: t.durationSeconds,
                    reasonTag: reasonLabel,
                    trendLabel: t.trendLabel,
                    onlineSource: t.onlineSource,
                    onlineMeta: t.onlineMeta,
                    coverUri: t.coverUri,
                  ),
          );
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 为「享乐沉浸流」按模式拉取精选高质量原版曲目：
  /// - 全面改用 QQ/网易云官方榜单 + 网易云高播分类精品歌单，彻底摒弃低质关键词盲搜；
  /// - 全链路经 `_isHighQualityTrack` 质量闸门过滤 DJ/翻唱/伴奏/铃声，并按歌手打散保证耐听度。
  static Future<List<VibeFlowTrackItem>> fetchImmersionFeed({
    required VibePlayMode mode,
    required PlayerSettings settings,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    int page = 0,
    int pageSize = 40,
    List<String> excludeKeys = const [],
  }) async {
    final mockPool = DiscoveryUiRepository.vibeFlowTracks;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return mockPool;
    }
    try {
      final futures = <Future<List<DiscoveryTrackPreview>>>[];

      switch (mode) {
        case VibePlayMode.familiar:
          // 用户常听歌手原版代表作 + QQ热歌/港台经典 + 网易云怀旧高播歌单
          final artists = _familiarArtistHints(favorites, recentlyPlayed)
              .skip((page * 2) % 6)
              .take(2)
              .toList();
          for (final artist in artists) {
            futures.add(() async {
              try {
                final songs = await CustomAudioSourceService.searchOnlineSongs(
                  keyword: artist,
                  platformCode: 'tx',
                  defaultQuality: settings.audio.defaultQuality,
                );
                return [
                  for (final s in songs)
                    if (_isHighQualityTrack(s.title, s.artist, s.duration.inSeconds) &&
                        s.artist.toLowerCase().contains(artist.toLowerCase()))
                      _previewFromSong(s, reasonTag: '熟悉旋律 · $artist 代表作'),
                ];
              } catch (_) {
                return const <DiscoveryTrackPreview>[];
              }
            }());
          }
          futures.add(_fetchQqToplist(26, limit: 40)); // QQ热歌榜
          futures.add(_fetchQqToplist(6, limit: 30)); // QQ港台榜
          futures.add(_fetchNetEaseCategoryHotTracks('怀旧', playlistCount: 2, perPlaylist: 20, page: page, reasonLabel: '熟悉旋律 · 经典怀旧'));
          break;

        case VibePlayMode.explore:
          // 网易云原创榜 + QQ原创榜 + 网易云民谣/欧美高播独立歌单
          futures.add(_fetchNetEasePlaylistTracks('2884035', limit: 40)); // 网易云原创榜
          futures.add(_fetchQqToplist(52, limit: 35)); // QQ原创榜
          futures.add(_fetchNetEaseCategoryHotTracks('民谣', playlistCount: 2, perPlaylist: 18, page: page, reasonLabel: '探索发现 · 宝藏独立'));
          futures.add(_fetchNetEaseCategoryHotTracks('欧美', playlistCount: 1, perPlaylist: 18, page: page, reasonLabel: '探索发现 · 国际新声'));
          break;

        case VibePlayMode.resonance:
          // QQ内地榜 + 网易云民谣榜 + 网易云治愈/安静高播走心歌单
          futures.add(_fetchQqToplist(5, limit: 35)); // QQ内地榜
          futures.add(_fetchNetEasePlaylistTracks('5059661515', limit: 35)); // 网易云民谣榜
          futures.add(_fetchNetEaseCategoryHotTracks('治愈', playlistCount: 2, perPlaylist: 20, page: page, reasonLabel: '情绪共鸣 · 走心治愈'));
          futures.add(_fetchNetEaseCategoryHotTracks('安静', playlistCount: 1, perPlaylist: 18, page: page, reasonLabel: '情绪共鸣 · 温柔陪伴'));
          break;

        case VibePlayMode.trending:
          // QQ热歌/飙升/新歌 + 网易云飙升/热歌官方双平台热榜
          futures.add(_fetchQqToplist(62, limit: 30)); // QQ飙升榜
          futures.add(_fetchQqToplist(26, limit: 30)); // QQ热歌榜
          futures.add(_fetchNetEasePlaylistTracks('19723756', limit: 35)); // 网易云飙升榜
          futures.add(_fetchNetEasePlaylistTracks('3778678', limit: 35)); // 网易云热歌榜
          break;

        case VibePlayMode.audiophile:
          // QQ港台/内地精品人声 + 网易云古典榜 + 网易云爵士/古典高播发烧歌单
          futures.add(_fetchQqToplist(6, limit: 30)); // QQ港台榜
          futures.add(_fetchQqToplist(5, limit: 30)); // QQ内地榜
          futures.add(_fetchNetEasePlaylistTracks('71384707', limit: 30)); // 网易云古典榜
          futures.add(_fetchNetEaseCategoryHotTracks('爵士', playlistCount: 2, perPlaylist: 18, page: page, reasonLabel: '发烧无损 · HiFi 爵士人声'));
          break;

        case VibePlayMode.deepNight:
          // 网易云安静/古典高播助眠歌单 + 网易云古典榜 + 治愈舒缓歌单
          futures.add(_fetchNetEaseCategoryHotTracks('安静', playlistCount: 2, perPlaylist: 20, page: page, reasonLabel: '深夜静谧 · 枕边舒缓'));
          futures.add(_fetchNetEaseCategoryHotTracks('古典', playlistCount: 2, perPlaylist: 18, page: page, reasonLabel: '深夜静谧 · 古典助眠'));
          futures.add(_fetchNetEasePlaylistTracks('71384707', limit: 30)); // 网易云古典榜
          break;
      }

      final results = await Future.wait(futures);
      final excluded = excludeKeys.toSet();
      final seen = <String>{};
      final rawCandidates = <DiscoveryTrackPreview>[];

      // 轮询交错合并多路官方来源，避免单一榜单霸屏
      int maxLen = 0;
      for (final l in results) {
        if (l.length > maxLen) maxLen = l.length;
      }
      final startOffset = page == 0 ? 0 : (page * 10) % (maxLen > 0 ? maxLen : 1);
      for (int idx = 0; idx < maxLen; idx++) {
        final pos = (startOffset + idx) % maxLen;
        for (final list in results) {
          if (pos >= list.length) continue;
          final t = list[pos];
          if (!_isHighQualityTrack(t.title, t.artist, t.durationSeconds)) continue;
          final key = _normTrackKey(t.title, t.artist);
          if (excluded.contains(key) || !seen.add(key)) continue;
          rawCandidates.add(t);
        }
      }

      final limit = pageSize.clamp(10, 80);
      final candidates = _diversifyByArtist(rawCandidates, limit: limit, maxPerArtist: 2);

      final out = <VibeFlowTrackItem>[];
      for (int i = 0; i < candidates.length && out.length < limit; i++) {
        final t = candidates[i];
        final gIdx = (i + page) % _vibeGradients.length;
        out.add(
          VibeFlowTrackItem(
            id: t.id,
            title: t.title,
            artist: t.artist,
            qualityLabel: t.qualityBadge,
            bpmLabel: '${mode.label} · ${t.durationLabel}',
            tags: ['#${mode.label}', '#${t.qualityBadge}', '#原版严选'],
            lyricPrimary: '${t.title} — ${t.artist}',
            lyricSecondary: t.reasonTag.isNotEmpty ? t.reasonTag : '点击沉浸播放，自动适配高品质音源与歌词',
            hotComment: '来自「${mode.label}」官方精品曲库：${t.reasonTag}',
            hotCommentAuthor: '享乐推荐官',
            likeCount: 3200 + ((i + page * 37) * 1379) % 18000,
            commentCount: 180 + ((i + page * 13) * 211) % 1600,
            bgGradient: _vibeGradients[gIdx],
            vinylAccent: mode.accentColor,
            mode: mode,
            trackPreview: t,
          ),
        );
      }

      if (out.isEmpty && page == 0) {
        final bundle = await fetchBundle(
          platform: DiscoveryPlatform.xiangyue,
          settings: settings,
          recentlyPlayed: recentlyPlayed,
          favorites: favorites,
        );
        final pool = <DiscoveryTrackPreview>[
          ...bundle.dailyRecommend.tracks,
          for (final b in bundle.guessYouLike.batches) ...b,
        ];
        final s2 = <String>{};
        for (final t in pool) {
          if (!_isHighQualityTrack(t.title, t.artist, t.durationSeconds)) continue;
          final key = _normTrackKey(t.title, t.artist);
          if (!s2.add(key)) continue;
          final gIdx = out.length % _vibeGradients.length;
          out.add(
            VibeFlowTrackItem(
              id: t.id,
              title: t.title,
              artist: t.artist,
              qualityLabel: t.qualityBadge,
              bpmLabel: '${mode.label} · ${t.durationLabel}',
              tags: ['#${mode.label}', '#${t.qualityBadge}'],
              lyricPrimary: '${t.title} — ${t.artist}',
              lyricSecondary: t.reasonTag,
              hotComment: t.reasonTag,
              hotCommentAuthor: '享乐推荐官',
              likeCount: 5200 + out.length * 311,
              commentCount: 220 + out.length * 17,
              bgGradient: _vibeGradients[gIdx],
              vinylAccent: mode.accentColor,
              mode: mode,
              trackPreview: t,
            ),
          );
          if (out.length >= limit) break;
        }
      }
      return out.isNotEmpty ? out : (page == 0 ? mockPool : const <VibeFlowTrackItem>[]);
    } catch (_) {
      return page == 0 ? mockPool : const <VibeFlowTrackItem>[];
    }
  }

  static const List<List<Color>> _vibeGradients = <List<Color>>[
    [Color(0xFF0E2A38), Color(0xFF14424E), Color(0xFF0A1926)],
    [Color(0xFF181C3A), Color(0xFF28245C), Color(0xFF0D1126)],
    [Color(0xFF261C38), Color(0xFF42274D), Color(0xFF141122)],
    [Color(0xFF2B181A), Color(0xFF4E2420), Color(0xFF160E12)],
    [Color(0xFF102422), Color(0xFF1A3E3A), Color(0xFF091616)],
    [Color(0xFF10192E), Color(0xFF1E2D52), Color(0xFF0A1020)],
  ];

  /// 分类 · 模式探索曲目拉取：多路并发拉取严格贴合该分类主题/情绪的歌词/歌名检索与风格词，默认 120 首起，支持分页无限扩充
  static Future<List<SongInfo>> fetchCategoryTracks({
    required MusicCategoryTile tile,
    required AudioQuality defaultQuality,
    int page = 0,
    int pageSize = 120,
    List<String> excludeKeys = const [],
  }) async {
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        final variants = _keywordVariantsForCategory(tile);
        const modifiers = <String>['', '精选', '经典', '现场', 'Live', '无损', '翻唱', '热版'];
        final chosen = <String>[];
        final kwSeen = <String>{};
        for (int i = 0; i < variants.length && chosen.length < 6; i++) {
          final idx = (page * 6 + i) % variants.length;
          final base = variants[idx];
          final mod = page == 0 ? '' : modifiers[(page + i) % modifiers.length];
          final kw = mod.isEmpty || base.contains(mod) ? base : '$base $mod';
          if (kwSeen.add(kw)) chosen.add(kw);
        }

        final results = await Future.wait([
          for (int i = 0; i < chosen.length; i++)
            () async {
              try {
                return await CustomAudioSourceService.searchOnlineSongs(
                  keyword: chosen[i],
                  platformCode: const ['tx', 'wy', 'kg', 'kw'][(page * 6 + i) % 4],
                  defaultQuality: defaultQuality,
                );
              } catch (_) {
                return const <SongInfo>[];
              }
            }(),
        ]);
        final excluded = excludeKeys.toSet();
        final seen = <String>{};
        final out = <SongInfo>[];
        for (final list in results) {
          for (final s in list) {
            final key = _normTrackKey(s.title, s.artist);
            if (excluded.contains(key) || !seen.add(key)) continue;
            out.add(s);
            if (out.length >= pageSize.clamp(20, 300)) break;
          }
          if (out.length >= pageSize.clamp(20, 300)) break;
        }
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }

    // 离线或测试兜底：全量返回与分类相关的候选池，不再硬截断为 12 首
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
    }
    return out;
  }

  static List<String> _keywordVariantsForCategory(MusicCategoryTile tile) {
    switch (tile.id) {
      case 'mood_healing':
        return const ['治愈 轻音乐 温柔', '疗愈 钢琴 纯音乐', '温暖 治愈 流行', '清新 放松 吉他', '治愈 女声 温柔', '轻音乐 舒缓 心灵'];
      case 'mood_joy':
        return const ['轻快 开心 阳光 流行', '快乐 元气 歌曲', '欢快 旋律 律动', '阳光 正能量 流行', '开心 节奏 舞曲', '轻松 愉悦 好歌'];
      case 'mood_romantic':
        return const ['浪漫 情歌 告白', '甜蜜 恋爱 情歌', '告白 气球 浪漫', '婚礼 浪漫 纯音乐', '浪漫 钢琴 情歌', '温柔 告白 华语'];
      case 'mood_rain':
        return const ['雨夜 抒情 怀旧', '下雨 天 情歌 钢琴', '雨天 伤感 旋律', '雨声 轻音乐 抒情', '怀旧 老歌 雨夜', '忧郁 蓝色 爵士'];
      case 'scene_commute':
        return const ['通勤 节奏 流行', '地铁 轻快节奏', '早晨 元气 通勤', '城市 公路 流行', '通勤 提神 律动', '节奏感 华语流行'];
      case 'scene_focus':
        return const ['轻音乐 钢琴 专注', '纯音乐 学习 白噪音', '阅读 背景 钢琴曲', '古典 轻音乐 专注', '禅意 古筝 纯音乐', '安静 器乐 阅读'];
      case 'scene_workout':
        return const ['运动 燃 电音 DJ', '健身 力量 摇滚', '跑步 节奏 快歌', '搏击 高燃 BGM', '动感 DJ 舞曲', '运动 电子 节拍'];
      case 'scene_sleep':
        return const ['助眠 晚安 舒缓', '深度睡眠 纯音乐', '催眠 钢琴 海浪', '睡前 轻音乐 八音盒', '哄睡 温柔 轻音', '睡眠 疗愈 白噪音'];
      case 'scene_drive':
        return const ['车载 低音 公路', '开车 摇滚 公路', '高速 节奏 电子', '车载 DJ 低音炮', '自驾游 经典 流行', '公路 民谣 远行'];
      case 'scene_coffee':
        return const ['爵士 慵懒 午后', '咖啡馆 Bossa Nova', '下午茶 轻爵士', '咖啡 情调 萨克斯', '慵懒 沙发 电子', '法式 香颂 爵士'];
      case 'genre_cpop':
        return const ['华语流行 经典', '国语流行 新歌', '华语 情歌 精选', '流行 内地 热歌', '华语 唱作人 精选', '经典 华语 老歌'];
      case 'genre_rock':
        return const ['摇滚 乐队 Live', '中国摇滚 经典', '英伦摇滚 乐队', '朋克 热血 乐队', '硬摇滚 吉他 现场', '独立摇滚 精选'];
      case 'genre_rnb':
        return const ['R&B 陶喆 周杰伦', '节奏布鲁斯 转音', '华语 R&B 律动', 'Soul 灵魂乐 情歌', 'R&B 慢摇 精选', '蓝调 律动 流行'];
      case 'genre_edm':
        return const ['电音 Synthwave', '电子音乐 旋律 混音', 'EDM 电子 舞曲', '未来 Bass 电音', 'Techno 律动 纯音乐', '电音 神曲 高潮'];
      case 'genre_folk':
        return const ['国风 民谣', '民谣 吉他 弹唱', '古风 戏腔 国风', '民族 民谣 经典', '校园 民谣 吉他', '国风 纯音乐 古筝'];
      case 'genre_acg':
        return const ['动漫 ACG 主题曲', '日系 动漫 OP 神曲', '二次元 燃向 歌曲', '新海诚 动画 原声', '游戏 原声 史诗 BGM', 'ACG 钢琴 纯音乐'];
      case 'audio_hires':
        return const ['Hi-Res 发烧 试音', '24bit 高解析 试音', 'HiFi 母带 精选', '无损 发烧 纯享', '96kHz 高音质 经典', 'Hi-Res 古典 人声'];
      case 'audio_flac':
        return const ['无损 经典 人声', 'FLAC 无损 金曲', '发烧 无损 老歌', 'CD 原声 高保真', '经典 无损 情歌', '华语 无损 精选'];
      case 'audio_spatial':
        return const ['环绕 声场 现场', '全景声 3D 环绕', 'Live 现场 立体声', '大编制 声场 交响', '空间音频 沉浸 纯音乐', '演唱会 现场 收音'];
      case 'audio_vocal':
        return const ['发烧女声 蔡琴 王菲', '人声 试音 女声', '醇厚 女声 爵士', '发烧 男声 低音', '天籁 女声 空灵', '经典 人声 翻唱'];
      default:
        final base = _keywordForCategory(tile);
        return [base, '${tile.label} 精选', '${tile.label} 经典', '${tile.label} 流行', '$base 无损', '${tile.label} 推荐'];
    }
  }

  /// 「猜你喜欢」无限流分页拉取（适配发现推荐页猜你喜欢卡片，支持任意平台与享乐聚合）：
  /// - 结合用户收藏/常听歌手画像 + 平台主题关键词库 + 页码修饰词分页拉取，严格排除已展示曲目；
  /// - 永不设置总条数上限，离线/测试环境回退内置融合池按页去重。
  static Future<List<DiscoveryTrackPreview>> fetchGuessYouLikeTracks({
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    int page = 0,
    int pageSize = 30,
    List<SongInfo> recentlyPlayed = const [],
    List<SongInfo> favorites = const [],
    List<String> excludeKeys = const [],
  }) async {
    final fallbackBundle = DiscoveryUiRepository.bundleFor(platform);
    final offlinePool = <DiscoveryTrackPreview>[
      ...fallbackBundle.dailyRecommend.tracks,
      for (final b in fallbackBundle.guessYouLike.batches) ...b,
      for (final c in fallbackBundle.charts) ...c.topTracks,
    ];

    List<DiscoveryTrackPreview> dedupeFilter(List<DiscoveryTrackPreview> raw) {
      final excluded = excludeKeys.toSet();
      final seen = <String>{};
      final out = <DiscoveryTrackPreview>[];
      for (final t in raw) {
        final key = _normTrackKey(t.title, t.artist);
        if (excluded.contains(key) || !seen.add(key)) continue;
        out.add(t);
      }
      return out;
    }

    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      final filtered = dedupeFilter(offlinePool);
      return filtered.isNotEmpty ? filtered.take(pageSize).toList() : offlinePool.take(pageSize).toList();
    }

    final taste = _buildGuessTasteProfile(favorites, recentlyPlayed);

    // 1. 仅按用户真实常听歌手（纯歌手名，绝不拼“歌单/翻唱”污染词）检索原版代表作
    final topArtists = _familiarArtistHints(favorites, recentlyPlayed)
        .skip((page * 2) % 8)
        .take(3)
        .toList();
    final futures = <Future<List<({DiscoveryTrackPreview preview, double score})>>>[];

    for (int i = 0; i < topArtists.length; i++) {
      final artist = topArtists[i];
      futures.add(() async {
        try {
          final code = platform == DiscoveryPlatform.netease ? 'wy' : 'tx';
          final songs = await CustomAudioSourceService.searchOnlineSongs(
            keyword: artist,
            platformCode: code,
            defaultQuality: settings.audio.defaultQuality,
          );
          return [
            for (final s in songs)
              if (_isHighQualityTrack(s.title, s.artist, s.duration.inSeconds) &&
                  s.artist.toLowerCase().contains(artist.toLowerCase()))
                (
                  preview: _previewFromSong(s, reasonTag: '常听歌手 · $artist'),
                  score: 36.0 + taste.scoreForTrack(s.title, s.artist) + (3 - i) * 2.0,
                ),
          ];
        } catch (_) {
          return const <({DiscoveryTrackPreview preview, double score})>[];
        }
      }());
    }

    // 2. 结合官方高质量榜单与网易云高播分类精品歌单，彻底杜绝搜索杂曲
    const qualityCats = ['流行', '怀旧', '治愈', '民谣', '欧美', '爵士'];
    final cat1 = qualityCats[page % qualityCats.length];
    final cat2 = qualityCats[(page + 2) % qualityCats.length];

    Future<List<({DiscoveryTrackPreview preview, double score})>> wrapList(
      Future<List<DiscoveryTrackPreview>> fut,
      double baseScore,
    ) async {
      try {
        final list = await fut;
        return [
          for (int idx = 0; idx < list.length; idx++)
            if (_isHighQualityTrack(list[idx].title, list[idx].artist, list[idx].durationSeconds))
              (
                preview: list[idx],
                score: baseScore +
                    taste.scoreForTrack(list[idx].title, list[idx].artist) +
                    (20 - idx).clamp(0, 20) * 0.5,
              ),
        ];
      } catch (_) {
        return const <({DiscoveryTrackPreview preview, double score})>[];
      }
    }

    switch (platform) {
      case DiscoveryPlatform.netease:
        futures.add(wrapList(_fetchNetEasePersonalizedSongs(), 34.0));
        futures.add(wrapList(_fetchNetEasePlaylistTracks('3778678', limit: 30), 28.0));
        futures.add(wrapList(_fetchNetEaseCategoryHotTracks(cat1, playlistCount: 2, perPlaylist: 18, page: page, reasonLabel: '云村严选 · $cat1'), 26.0));
        break;
      case DiscoveryPlatform.qqmusic:
        futures.add(wrapList(_fetchQqToplist(26, limit: 30), 30.0));
        futures.add(wrapList(_fetchQqToplist(5, limit: 25), 28.0));
        futures.add(wrapList(_fetchQqToplist(6, limit: 25), 26.0));
        break;
      case DiscoveryPlatform.qishui:
        futures.add(wrapList(_fetchQqToplist(60, limit: 30), 30.0));
        futures.add(wrapList(_fetchQqToplist(4, limit: 25), 28.0));
        futures.add(wrapList(_fetchNetEasePlaylistTracks('19723756', limit: 25), 26.0));
        break;
      default:
        futures.add(wrapList(_fetchQqToplist(26, limit: 30), 30.0));
        futures.add(wrapList(_fetchNetEasePlaylistTracks('3778678', limit: 30), 29.0));
        futures.add(wrapList(_fetchQqToplist(5, limit: 25), 27.0));
        futures.add(wrapList(_fetchNetEaseCategoryHotTracks(cat1, playlistCount: 1, perPlaylist: 18, page: page, reasonLabel: '享乐精选 · $cat1'), 26.0));
        futures.add(wrapList(_fetchNetEaseCategoryHotTracks(cat2, playlistCount: 1, perPlaylist: 18, page: page, reasonLabel: '享乐精选 · $cat2'), 25.0));
        break;
    }

    final results = await Future.wait(futures);

    final bestScoreByKey = <String, double>{};
    final previewByKey = <String, DiscoveryTrackPreview>{};
    for (final list in results) {
      for (final item in list) {
        final k = _normTrackKey(item.preview.title, item.preview.artist);
        final prev = bestScoreByKey[k];
        if (prev == null || item.score > prev) {
          bestScoreByKey[k] = item.score;
          previewByKey[k] = item.preview;
        }
      }
    }

    var candidates = dedupeFilter(previewByKey.values.toList(growable: false));
    // 极端情况下 excludeKeys 排除了全部候选时，放宽本批内部去重（仍保证本批内不重复）
    if (candidates.isEmpty) {
      final seen = <String>{};
      candidates = [
        for (final k in previewByKey.keys)
          if (seen.add(k)) previewByKey[k]!,
      ];
    }
    if (candidates.isEmpty) {
      final fb = dedupeFilter(offlinePool);
      return fb.take(pageSize).toList(growable: false);
    }

    // 亲和力排序 + 同歌手打散：优先出常听/高匹配曲目，但避免单曲/单歌手刷屏
    final target = pageSize.clamp(10, 60).toInt();
    final picked = <DiscoveryTrackPreview>[];
    final artistPickedCount = <String, int>{};
    final remaining = List<DiscoveryTrackPreview>.from(candidates);
    String artistOf(String a) => a.split(' / ').first.trim().toLowerCase();

    while (picked.length < target && remaining.isNotEmpty) {
      int bestIdx = 0;
      double bestScore = double.negativeInfinity;
      final scanLimit = remaining.length < 90 ? remaining.length : 90;
      for (int j = 0; j < scanLimit; j++) {
        final t = remaining[j];
        final ak = artistOf(t.artist);
        final pen = (artistPickedCount[ak] ?? 0) * 11.0;
        final sc = (bestScoreByKey[_normTrackKey(t.title, t.artist)] ?? 0) - pen;
        if (sc > bestScore) {
          bestScore = sc;
          bestIdx = j;
        }
      }
      final chosenTrack = remaining.removeAt(bestIdx);
      final ak = artistOf(chosenTrack.artist);
      artistPickedCount[ak] = (artistPickedCount[ak] ?? 0) + 1;
      picked.add(chosenTrack);
    }
    return picked;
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
      final results = await Future.wait([
        _fetchQqToplist(60, limit: 25), // 抖音热歌官方榜
        _fetchQqToplist(4, limit: 20), // 流行指数榜
        _fetchNetEasePlaylistTracks('19723756', limit: 20), // 网易云飙升榜
      ]);
      final seen = <String>{};
      final raw = <DiscoveryTrackPreview>[];
      for (final list in results) {
        for (final t in list) {
          if (!_isHighQualityTrack(t.title, t.artist, t.durationSeconds)) continue;
          if (!seen.add(_normTrackKey(t.title, t.artist))) continue;
          raw.add(t);
        }
      }
      final previews = _diversifyByArtist(raw, limit: 24, maxPerArtist: 2)
          .asMap()
          .entries
          .map(
            (e) => DiscoveryTrackPreview(
              id: e.value.id,
              title: e.value.title,
              artist: e.value.artist,
              album: e.value.album.isNotEmpty ? e.value.album : '汽水热歌趋势',
              qualityBadge: e.value.qualityBadge,
              durationLabel: e.value.durationLabel,
              durationSeconds: e.value.durationSeconds,
              reasonTag: '汽水/抖音严选 #${e.key + 1}',
              trendLabel: e.key < 3 ? 'HOT' : null,
              onlineSource: e.value.onlineSource,
              onlineMeta: e.value.onlineMeta,
              coverUri: e.value.coverUri,
            ),
          )
          .toList();
      if (previews.isEmpty) return null;
      final fallback = DiscoveryUiRepository.bundleFor(DiscoveryPlatform.qishui);
      final seenKeys = <String>{
        for (final t in previews) _normTrackKey(t.title, t.artist),
      };
      final mergedDailyTracks = <DiscoveryTrackPreview>[
        ...previews,
        ...fallback.dailyRecommend.tracks.where(
          (t) => seenKeys.add(_normTrackKey(t.title, t.artist)),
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
      final results = await Future.wait([
        _fetchQqToplist(26, limit: 20), // 官方热歌榜
        _fetchQqToplist(6, limit: 20), // 官方港台经典
        _fetchNetEaseCategoryHotTracks('怀旧', playlistCount: 1, perPlaylist: 20, reasonLabel: '经典金曲严选'),
      ]);
      final seen = <String>{};
      final raw = <DiscoveryTrackPreview>[];
      for (final list in results) {
        for (final t in list) {
          if (!_isHighQualityTrack(t.title, t.artist, t.durationSeconds)) continue;
          if (!seen.add(_normTrackKey(t.title, t.artist))) continue;
          raw.add(t);
        }
      }
      final previews = _diversifyByArtist(raw, limit: 20, maxPerArtist: 2)
          .asMap()
          .entries
          .map(
            (e) => DiscoveryTrackPreview(
              id: e.value.id,
              title: e.value.title,
              artist: e.value.artist,
              album: e.value.album.isNotEmpty ? e.value.album : '经典精选',
              qualityBadge: e.value.qualityBadge,
              durationLabel: e.value.durationLabel,
              durationSeconds: e.value.durationSeconds,
              reasonTag: '经典热歌严选 #${e.key + 1}',
              trendLabel: e.key < 3 ? '▲ ${3 - e.key}' : null,
              onlineSource: e.value.onlineSource,
              onlineMeta: e.value.onlineMeta,
              coverUri: e.value.coverUri,
            ),
          )
          .toList();
      if (previews.isEmpty) return null;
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
        for (final list in b.guessYouLike.batches) ...list,
      ];
      for (int i = 0; i < candidates.length; i++) {
        final t = candidates[i];
        if (!_isHighQualityTrack(t.title, t.artist, t.durationSeconds)) continue;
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
    while (fused.length < ranked.length && fused.length < 200) {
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
          for (int i = 0; i < fused.length; i += 20)
            fused.sublist(i, (i + 20 < fused.length) ? i + 20 : fused.length),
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
          topTracks: fused.take(30).toList(),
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

  /// 供单元测试与诊断读取画像关键词池（验证「听得越多，可推荐口味种子越多」）
  static List<String> guessKeywordPoolSnapshot(
    List<SongInfo> favorites,
    List<SongInfo> recentlyPlayed,
  ) => _buildGuessTasteProfile(favorites, recentlyPlayed).keywordPool;

  static Future<PlatformDiscoveryBundle> _personalizeGuessYouLikeFeed({
    required PlatformDiscoveryBundle bundle,
    required DiscoveryPlatform platform,
    required PlayerSettings settings,
    required _GuessTasteProfile taste,
    required List<SongInfo> recentlyPlayed,
    required List<SongInfo> favorites,
  }) async {
    List<List<DiscoveryTrackPreview>> batches = bundle.guessYouLike.batches;
    try {
      final initial = await fetchGuessYouLikeTracks(
        platform: platform,
        settings: settings,
        page: 0,
        pageSize: 24,
        recentlyPlayed: recentlyPlayed,
        favorites: favorites,
      );
      if (initial.length >= 6) {
        batches = [
          for (int i = 0; i < initial.length; i += 20)
            initial.sublist(i, i + 20 < initial.length ? i + 20 : initial.length),
        ];
      }
    } catch (_) {}
    final feed = GuessYouLikeFeed(
      platform: bundle.platform,
      radarTitle: taste.radarTitle,
      matchPercent: taste.matchPercent,
      dnaTags: taste.dnaTags,
      batches: batches,
    );
    return PlatformDiscoveryBundle(
      platform: bundle.platform,
      guessYouLike: feed,
      dailyRecommend: bundle.dailyRecommend,
      charts: bundle.charts,
      playlists: bundle.playlists,
    );
  }
}

/// 口味标签匹配词库（用于从歌名/歌手/版本标签识别用户常听的情绪、语种与曲风）
const Map<String, List<String>> _kTasteTagPatterns = <String, List<String>>{
  '流行': ['流行', 'pop'],
  '华语经典': ['经典', '怀旧', '老歌', '金曲'],
  '说唱': ['说唱', 'rap', '嘻哈', 'hiphop', 'hip-hop'],
  'R&B': ['r&b', 'rnb', '节奏布鲁斯'],
  '摇滚': ['摇滚', 'rock', '朋克', 'punk', '乐队'],
  '电音': ['电音', 'edm', '电子', 'electronic', 'house'],
  'DJ变速': ['dj', 'slowed', 'remix', '变速', '咚鼓', '降调'],
  '古风国风': ['古风', '国风', '戏腔', '武侠', '古装'],
  '民谣': ['民谣', 'folk', '弹唱'],
  '粤语': ['粤语', '港乐', '广东话'],
  '英文欧美': ['英文', '欧美', 'english'],
  '韩流': ['韩文', '韩语', 'kpop', 'k-pop'],
  '日系ACG': ['日语', '日文', 'jpop', 'acg'],
  '纯音乐': ['纯音乐', 'instrumental', '无人声'],
  '轻音乐': ['轻音乐', '钢琴', '助眠', '轻音'],
  '影视OST': ['ost', '影视', '主题曲', '插曲', '原声'],
  '治愈': ['治愈', '温柔', '温暖', '放松'],
  '伤感': ['伤感', 'emo', '失恋', '遗憾'],
  '深夜': ['深夜', '晚安', '失眠'],
  '甜歌情歌': ['甜歌', '甜蜜', '恋爱', '情歌'],
  '励志热血': ['励志', '热血', '奋斗'],
  'Live现场': ['live', '现场', '演唱会'],
  '翻唱': ['翻唱', 'cover'],
  '抖音热歌': ['抖音', '热歌', '爆款', 'bgm'],
  '独立小众': ['独立', '小众', 'indie'],
  '爵士蓝调': ['爵士', 'jazz', '蓝调', 'blues'],
};

class _GuessTasteProfile {
  _GuessTasteProfile({
    required this.artistWeights,
    required this.tagWeights,
    required this.keywordPool,
    required this.reasonByKw,
    required this.heardCount,
    required this.dnaTags,
    required this.radarTitle,
    required this.matchPercent,
    required this.signature,
  });

  final Map<String, double> artistWeights;
  final Map<String, double> tagWeights;
  final List<String> keywordPool;
  final Map<String, String> reasonByKw;
  final int heardCount;
  final List<String> dnaTags;
  final String radarTitle;
  final int matchPercent;
  final String signature;

  double scoreForTrack(String title, String artist) {
    double score = 0;
    for (final part in artist.split(RegExp(r'\s*/\s*|、|,|，|&|\s+feat\.?\s+', caseSensitive: false))) {
      final key = part.trim().toLowerCase();
      if (artistWeights.containsKey(key)) score += artistWeights[key]! * 9.0;
    }
    final hay = '$title $artist'.toLowerCase();
    for (final e in tagWeights.entries) {
      final patterns = _kTasteTagPatterns[e.key] ?? const [];
      for (final p in patterns) {
        if (hay.contains(p)) {
          score += e.value * 2.4;
          break;
        }
      }
    }
    return score;
  }
}

_GuessTasteProfile _buildGuessTasteProfile(
  List<SongInfo> favorites,
  List<SongInfo> recentlyPlayed,
) {
  final artistWeights = <String, double>{};
  final artistDisplay = <String, String>{};
  final tagWeights = <String, double>{};
  final heardKeys = <String>{};

  void feedSong(SongInfo s, double weight) {
    heardKeys.add('${s.title.trim().toLowerCase()}|${s.artist.trim().toLowerCase()}');
    for (final part in s.artist.split(RegExp(r'\s*/\s*|、|,|，|&|\s+feat\.?\s+', caseSensitive: false))) {
      final clean = part.trim();
      if (clean.isEmpty || clean == '未知歌手' || clean.toLowerCase() == 'unknown') continue;
      final k = clean.toLowerCase();
      artistWeights[k] = (artistWeights[k] ?? 0) + weight;
      artistDisplay[k] = clean;
    }
    final metaExtra = <String>[];
    if (s.onlineMeta != null) {
      for (final key in const ['tag', 'genre', 'reasonTag']) {
        final v = s.onlineMeta![key];
        if (v is String && v.length <= 24) metaExtra.add(v);
      }
    }
    final hay = '${s.title} ${s.artist} ${s.formatCode ?? ''} ${metaExtra.join(' ')}'.toLowerCase();
    _kTasteTagPatterns.forEach((tag, patterns) {
      for (final p in patterns) {
        if (hay.contains(p)) {
          tagWeights[tag] = (tagWeights[tag] ?? 0) + weight * 0.75;
          break;
        }
      }
    });
  }

  for (final s in favorites) {
    feedSong(s, 4.0);
  }
  final denom = recentlyPlayed.isEmpty ? 1.0 : recentlyPlayed.length.toDouble();
  for (int i = 0; i < recentlyPlayed.length; i++) {
    // 近期听歌线性衰减权重：越近常听的歌曲权重越高（1.0 ~ 2.5）
    final w = (2.5 - (i / denom) * 1.5).clamp(1.0, 2.5).toDouble();
    feedSong(recentlyPlayed[i], w);
  }

  int cmpW(String a, String b, Map<String, double> w) =>
      (w[b] ?? 0).compareTo(w[a] ?? 0);
  final sortedArtistsLower = artistWeights.keys.toList()..sort((a, b) => cmpW(a, b, artistWeights));
  final sortedArtists = [for (final k in sortedArtistsLower) artistDisplay[k] ?? k];
  final sortedTags = tagWeights.keys.toList()..sort((a, b) => cmpW(a, b, tagWeights));

  final heardCount = heardKeys.length;
  // 核心设计：「听得越多，可推荐的高亲和种子与组合越多」——上限随去重听歌数持续扩张
  final artistLimit = (5 + heardCount ~/ 10).clamp(5, 30).toInt();
  final tagLimit = (3 + heardCount ~/ 20).clamp(3, 14).toInt();

  final tierA = <String>[];
  final tierB = <String>[];
  final tierC = <String>[
    '流行 热歌 精选',
    '华语 经典 情歌',
    '粤语 怀旧 经典',
    '民谣 治愈 吉他',
    '说唱 R&B 律动',
    '摇滚 乐队 现场',
    '电音 流行 律动',
    '影视 OST 原声 热歌',
    '轻音乐 治愈 纯音乐',
    '古风 国风 流行',
    '爵士 咖啡 慵懒',
    '城市 独立 民谣',
    '抖音热歌 2026',
    '新歌 飙升 华语流行',
  ];
  final reasonByKw = <String, String>{};

  final topA = sortedArtists.take(artistLimit).toList(growable: false);
  final topT = sortedTags.take(tagLimit).toList(growable: false);
  final combosPerArtist = heardCount >= 100 ? 4 : (heardCount >= 30 ? 3 : 2);

  for (int i = 0; i < topA.length; i++) {
    final artist = topA[i];
    if (tierA.length < artistLimit * combosPerArtist) {
      tierA.add(artist);
      reasonByKw[artist] = '常听歌手 · $artist';
    }
    final extra = <String>[];
    for (int t = 0; t < topT.length && extra.length < combosPerArtist - 1; t++) {
      extra.add('$artist ${topT[t]}');
      reasonByKw[extra.last] = '常听延展 · $artist × ${topT[t]}';
    }
    if (extra.length < combosPerArtist - 1) {
      final fallbackExtra = ['$artist 精选', '$artist 热歌', '$artist 现场'];
      for (final fe in fallbackExtra) {
        if (extra.length >= combosPerArtist - 1) break;
        if (!extra.contains(fe)) {
          extra.add(fe);
          reasonByKw[fe] = '常听歌手 · $artist';
        }
      }
    }
    tierA.addAll(extra.take(combosPerArtist - 1));
  }

  for (final tag in topT) {
    final k1 = '$tag 精选';
    final k2 = '$tag 歌单';
    tierB.addAll([k1, k2]);
    reasonByKw[k1] = '口味风格 · $tag';
    reasonByKw[k2] = '口味风格 · $tag';
  }
  final pairLimit = (heardCount ~/ 6).clamp(0, 36).toInt();
  int pairs = 0;
  for (int i = 0; i < topT.length && pairs < pairLimit; i++) {
    for (int j = i + 1; j < topT.length && pairs < pairLimit; j++) {
      final kw = '${topT[i]} ${topT[j]}';
      tierB.add(kw);
      reasonByKw[kw] = '复合口味 · ${topT[i]} × ${topT[j]}';
      pairs++;
    }
  }

  // 交错编排：高亲和（常听艺人/标签组合）为主，穿插风格探索种子，保证首屏即贴合用户口味
  final interleaved = <String>[];
  final added = <String>{};
  void addKw(String kw, String defaultReason) {
    if (kw.trim().isEmpty || !added.add(kw)) return;
    interleaved.add(kw);
    reasonByKw[kw] ??= defaultReason;
  }

  int ia = 0, ib = 0;
  while (ia < tierA.length || ib < tierB.length) {
    for (int k = 0; k < 2 && ia < tierA.length; k++, ia++) {
      addKw(tierA[ia], '常听口味画像');
    }
    if (ib < tierB.length) {
      addKw(tierB[ib], reasonByKw[tierB[ib]] ?? '口味风格');
      ib++;
    }
  }
  for (final c in tierC) {
    addKw(c, '发现拓展 · $c');
  }

  final dnaTags = <String>[
    ...topA.take(2),
    ...topT.take(3),
  ];
  if (dnaTags.isEmpty) {
    dnaTags.addAll(const ['口味冷启动', '跨平台学习', '听歌越多越懂你']);
  }
  final radarTitle = heardCount == 0
      ? '画像雷达·冷启动'
      : '画像雷达·已学$heardCount首';
  final matchPercent = heardCount == 0
      ? 90
      : (92 + (heardCount ~/ 25)).clamp(92, 99).toInt();
  final signature =
      '$heardCount:${topA.take(8).join(',')}:${topT.take(5).join(',')}';

  return _GuessTasteProfile(
    artistWeights: artistWeights,
    tagWeights: tagWeights,
    keywordPool: interleaved,
    reasonByKw: reasonByKw,
    heardCount: heardCount,
    dnaTags: dnaTags,
    radarTitle: radarTitle,
    matchPercent: matchPercent,
    signature: signature,
  );
}
