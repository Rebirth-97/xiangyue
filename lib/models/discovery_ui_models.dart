import 'package:material_ui/material_ui.dart';
import 'mock_music_data.dart';

/// 发现推荐弹窗实时播放状态快照（用于联动播放/暂停按钮与歌曲正在播放图标）
class DiscoveryPlaybackSnapshot {
  const DiscoveryPlaybackSnapshot({
    this.songId,
    this.songTitle,
    this.songArtist,
    this.isPlaying = false,
    this.activeQueueTitle = '',
  });

  final String? songId;
  final String? songTitle;
  final String? songArtist;
  final bool isPlaying;
  final String activeQueueTitle;

  bool matchesTrack(DiscoveryTrackPreview track) {
    if (songId != null && songId == track.id) return true;
    if (songTitle != null &&
        songArtist != null &&
        songTitle == track.title &&
        songArtist == track.artist) {
      return true;
    }
    return false;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DiscoveryPlaybackSnapshot &&
            songId == other.songId &&
            songTitle == other.songTitle &&
            songArtist == other.songArtist &&
            isPlaying == other.isPlaying &&
            activeQueueTitle == other.activeQueueTitle;
  }

  @override
  int get hashCode =>
      Object.hash(songId, songTitle, songArtist, isPlaying, activeQueueTitle);
}

/// 跨平台推荐广场支持的平台枚举（预留真实接口平台标识与品牌视觉色）
enum DiscoveryPlatform {
  xiangyue(
    id: 'xiangyue',
    label: '享乐聚合',
    shortLabel: '享乐',
    tagline: 'AI 情绪融合 · 全网无损精选',
    brandColor: Color(0xFF00C83C),
    accentGradient: [Color(0xFF00C83C), Color(0xFF14B8A6)],
  ),
  netease(
    id: 'netease',
    label: '网易云音乐',
    shortLabel: '网易云',
    tagline: '云村私人雷达 · 每日 30 首',
    brandColor: Color(0xFFE60026),
    accentGradient: [Color(0xFFE60026), Color(0xFFFF5A5F)],
  ),
  qqmusic(
    id: 'qqmusic',
    label: 'QQ音乐',
    shortLabel: 'QQ音乐',
    tagline: '巅峰潮流榜单 · 臻品母带推荐',
    brandColor: Color(0xFF00C25E),
    accentGradient: [Color(0xFF00B853), Color(0xFF22D3EE)],
  ),
  kugou(
    id: 'kugou',
    label: '酷狗音乐',
    shortLabel: '酷狗',
    tagline: 'TOP500 热歌 · 蝰蛇声学推荐',
    brandColor: Color(0xFF008CFF),
    accentGradient: [Color(0xFF008CFF), Color(0xFF38BDF8)],
  ),
  qishui(
    id: 'qishui',
    label: '汽水音乐',
    shortLabel: '汽水',
    tagline: '抖音热歌直通 · 律动发现电台',
    brandColor: Color(0xFF15C5CE),
    accentGradient: [Color(0xFF0EA5E9), Color(0xFF2DD4BF)],
  ),
  kuwo(
    id: 'kuwo',
    label: '酷我音乐',
    shortLabel: '酷我',
    tagline: '经典金曲与无损发烧榜',
    brandColor: Color(0xFFFF9800),
    accentGradient: [Color(0xFFF59E0B), Color(0xFFFF6B35)],
  );

  const DiscoveryPlatform({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.tagline,
    required this.brandColor,
    required this.accentGradient,
  });

  final String id;
  final String label;
  final String shortLabel;
  final String tagline;
  final Color brandColor;
  final List<Color> accentGradient;

  static DiscoveryPlatform fromId(String? id) {
    for (final p in DiscoveryPlatform.values) {
      if (p.id == id) return p;
    }
    return DiscoveryPlatform.xiangyue;
  }
}

/// 推荐单曲预览模型（支持直接转为 SongInfo 真实起播与收藏入库）
class DiscoveryTrackPreview {
  const DiscoveryTrackPreview({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.qualityBadge,
    required this.durationLabel,
    required this.reasonTag,
    this.trendLabel,
    this.isTrendUp = true,
    this.onlineSource,
    this.onlineMeta,
    this.coverUri,
    this.durationSeconds = 0,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String qualityBadge;
  final String durationLabel;
  final String reasonTag;
  final String? trendLabel;
  final bool isTrendUp;
  final String? onlineSource;
  final Map<String, dynamic>? onlineMeta;
  final String? coverUri;
  final int durationSeconds;

  SongInfo toSongInfo(AudioQuality defaultQuality) {
    final resolvedSource = (onlineSource != null && onlineSource!.isNotEmpty)
        ? onlineSource!
        : 'tx';
    final dur = durationSeconds > 0
        ? Duration(seconds: durationSeconds)
        : _parseDurationLabel(durationLabel);
    final meta = <String, dynamic>{
      ...?onlineMeta,
      'name': title,
      'title': title,
      'singer': artist,
      'artist': artist,
      if (onlineMeta == null || onlineMeta!.isEmpty) 'noHash': true,
    };
    return SongInfo(
      id: id,
      title: title,
      artist: artist,
      quality: defaultQuality,
      duration: dur,
      initialPosition: Duration.zero,
      lyrics: [
        LyricLine(timestamp: Duration.zero, text: '$title - $artist'),
        const LyricLine(timestamp: Duration(seconds: 5), text: '正在通过享乐在线歌词引擎自动适配歌词...'),
      ],
      formatCode: qualityBadge,
      onlineSource: resolvedSource,
      onlineMeta: meta,
      coverUri: coverUri,
    );
  }

  static Duration _parseDurationLabel(String raw) {
    final parts = raw.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      if (m > 0 || s > 0) return Duration(minutes: m, seconds: s);
    }
    return const Duration(minutes: 3, seconds: 45);
  }
}

/// 猜你喜欢私人雷达数据模型
class GuessYouLikeFeed {
  const GuessYouLikeFeed({
    required this.platform,
    required this.radarTitle,
    required this.matchPercent,
    required this.dnaTags,
    required this.batches,
  });

  final DiscoveryPlatform platform;
  final String radarTitle;
  final int matchPercent;
  final List<String> dnaTags;
  final List<List<DiscoveryTrackPreview>> batches;
}

/// 每日推荐卡片数据模型
class DailyRecommendCard {
  const DailyRecommendCard({
    required this.platform,
    required this.title,
    required this.subtitle,
    required this.trackCount,
    required this.moodNote,
    required this.tracks,
  });

  final DiscoveryPlatform platform;
  final String title;
  final String subtitle;
  final int trackCount;
  final String moodNote;
  final List<DiscoveryTrackPreview> tracks;
}

/// 平台官方排行榜条目模型
class PlatformChartItem {
  const PlatformChartItem({
    required this.id,
    required this.platform,
    required this.name,
    required this.updateFrequency,
    required this.playCountLabel,
    required this.gradientColors,
    required this.topTracks,
  });

  final String id;
  final DiscoveryPlatform platform;
  final String name;
  final String updateFrequency;
  final String playCountLabel;
  final List<Color> gradientColors;
  final List<DiscoveryTrackPreview> topTracks;
}

/// 甄选推荐歌单卡片模型
class CuratedPlaylistCard {
  const CuratedPlaylistCard({
    required this.id,
    required this.platform,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.playCountLabel,
    required this.trackCount,
    required this.gradientColors,
    required this.icon,
    required this.tracks,
  });

  final String id;
  final DiscoveryPlatform platform;
  final String title;
  final String subtitle;
  final String category;
  final String playCountLabel;
  final int trackCount;
  final List<Color> gradientColors;
  final IconData icon;
  final List<DiscoveryTrackPreview> tracks;
}

/// 单个平台的完整推荐广场数据包
class PlatformDiscoveryBundle {
  const PlatformDiscoveryBundle({
    required this.platform,
    required this.guessYouLike,
    required this.dailyRecommend,
    required this.charts,
    required this.playlists,
  });

  final DiscoveryPlatform platform;
  final GuessYouLikeFeed guessYouLike;
  final DailyRecommendCard dailyRecommend;
  final List<PlatformChartItem> charts;
  final List<CuratedPlaylistCard> playlists;
}

/// 享乐沉浸流：6 大智能播放模式（严格按 2×3 网格排布）
enum VibePlayMode {
  familiar(
    id: 'familiar',
    label: '熟悉模式',
    shortLabel: '熟悉',
    subtitle: '常听挚爱回响 · 稳稳命中你的舒适区',
    icon: Icons.favorite_border_rounded,
    accentColor: Color(0xFF34D399),
  ),
  explore(
    id: 'explore',
    label: '探索模式',
    shortLabel: '探索',
    subtitle: '挖掘小众宝藏 · 遇见未曾听过的好声音',
    icon: Icons.explore_rounded,
    accentColor: Color(0xFF38BDF8),
  ),
  resonance(
    id: 'resonance',
    label: '情绪同频',
    shortLabel: '同频',
    subtitle: '跟随当前悲欢离合 · 情绪无缝衔接',
    icon: Icons.auto_awesome_rounded,
    accentColor: Color(0xFFC084FC),
  ),
  trending(
    id: 'trending',
    label: '热歌漫游',
    shortLabel: '热歌',
    subtitle: '全网潮流节拍 · 实时捕捉热门旋律',
    icon: Icons.local_fire_department_rounded,
    accentColor: Color(0xFFFB923C),
  ),
  audiophile(
    id: 'audiophile',
    label: '母带臻享',
    shortLabel: '母带',
    subtitle: 'Hi-Res 24bit 声场 · 发烧级无损纯享',
    icon: Icons.high_quality_rounded,
    accentColor: Color(0xFFFBBF24),
  ),
  deepNight(
    id: 'deepNight',
    label: '深夜电台',
    shortLabel: '深夜',
    subtitle: '低频纯享助眠 · 温柔陪伴晚安时刻',
    icon: Icons.nightlight_round,
    accentColor: Color(0xFF818CF8),
  );

  const VibePlayMode({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  final String id;
  final String label;
  final String shortLabel;
  final String subtitle;
  final IconData icon;
  final Color accentColor;

  static VibePlayMode fromId(String? id) {
    for (final m in VibePlayMode.values) {
      if (m.id == id) return m;
    }
    return VibePlayMode.familiar;
  }
}

/// 汽水式沉浸流单曲卡片数据模型
class VibeFlowTrackItem {
  const VibeFlowTrackItem({
    required this.id,
    required this.title,
    required this.artist,
    required this.qualityLabel,
    required this.bpmLabel,
    required this.tags,
    required this.lyricPrimary,
    required this.lyricSecondary,
    required this.hotComment,
    required this.hotCommentAuthor,
    required this.likeCount,
    required this.commentCount,
    required this.bgGradient,
    required this.vinylAccent,
    required this.mode,
    this.trackPreview,
  });

  final String id;
  final String title;
  final String artist;
  final String qualityLabel;
  final String bpmLabel;
  final List<String> tags;
  final String lyricPrimary;
  final String lyricSecondary;
  final String hotComment;
  final String hotCommentAuthor;
  final int likeCount;
  final int commentCount;
  final List<Color> bgGradient;
  final Color vinylAccent;
  final VibePlayMode mode;
  final DiscoveryTrackPreview? trackPreview;

  SongInfo toSongInfo(AudioQuality defaultQuality) {
    if (trackPreview != null) {
      return trackPreview!.toSongInfo(defaultQuality);
    }
    return SongInfo(
      id: id,
      title: title,
      artist: artist,
      quality: defaultQuality,
      duration: const Duration(minutes: 3, seconds: 48),
      initialPosition: Duration.zero,
      lyrics: [
        LyricLine(timestamp: Duration.zero, text: lyricPrimary),
        LyricLine(timestamp: const Duration(seconds: 12), text: lyricSecondary),
      ],
      formatCode: qualityLabel,
      onlineSource: 'tx',
      onlineMeta: {
        'noHash': true,
        'name': title,
        'title': title,
        'singer': artist,
        'artist': artist,
      },
    );
  }
}

/// 专业多维歌曲分类条目
class MusicCategoryTile {
  const MusicCategoryTile({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.colors,
  });

  final String id;
  final String label;
  final String subtitle;
  final IconData icon;
  final List<Color> colors;
}

/// 歌曲分类维度分组
class MusicCategoryGroup {
  const MusicCategoryGroup({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.tiles,
  });

  final String id;
  final String title;
  final String subtitle;
  final List<MusicCategoryTile> tiles;
}

/// UI 预览阶段内置跨平台推荐与汽水沉浸流数据包（后续无缝替换为真实接口）
class DiscoveryUiRepository {
  DiscoveryUiRepository._();

  static const List<String> playlistCategories = [
    '全部',
    'Hi-Res 无损',
    '华语流行',
    '深夜治愈',
    '律动电音',
    '经典怀旧',
  ];

  static const List<String> spatialEqPresets = [
    '纯净直通',
    '汽水律动低音',
    '清澈人声',
    '复古黑胶',
  ];

  static const List<String> sleepTimerOptions = [
    '关闭',
    '15 分钟',
    '30 分钟',
    '45 分钟',
    '播完当前',
  ];

  static PlatformDiscoveryBundle bundleFor(DiscoveryPlatform platform) {
    switch (platform) {
      case DiscoveryPlatform.xiangyue:
        return _xiangyueBundle;
      case DiscoveryPlatform.netease:
        return _neteaseBundle;
      case DiscoveryPlatform.qqmusic:
        return _qqmusicBundle;
      case DiscoveryPlatform.kugou:
        return _kugouBundle;
      case DiscoveryPlatform.qishui:
        return _qishuiBundle;
      case DiscoveryPlatform.kuwo:
        return _kuwoBundle;
    }
  }

  static final PlatformDiscoveryBundle _xiangyueBundle = PlatformDiscoveryBundle(
    platform: DiscoveryPlatform.xiangyue,
    guessYouLike: const GuessYouLikeFeed(
      platform: DiscoveryPlatform.xiangyue,
      radarTitle: '享乐 · 情绪融合私人雷达',
      matchPercent: 98,
      dnaTags: ['治愈女声', 'Hi-Res 母带', '轻快民谣'],
      batches: [
        [
          DiscoveryTrackPreview(
            id: 'xy_g_1',
            title: '晴空微风 (24bit Master)',
            artist: '苏见晴',
            album: '夏日晨曦',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:54',
            reasonTag: '与你常听的治愈系高度契合',
          ),
          DiscoveryTrackPreview(
            id: 'xy_g_2',
            title: '云端漫游指南',
            artist: '林澈 / 晚风乐队',
            album: '蔚蓝频段',
            qualityBadge: 'SQ',
            durationLabel: '04:12',
            reasonTag: '无损声场推荐',
          ),
          DiscoveryTrackPreview(
            id: 'xy_g_3',
            title: '夜航星轨',
            artist: '陈屿',
            album: '凌晨两点的电台',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:46',
            reasonTag: '深夜同频高赞',
          ),
        ],
        [
          DiscoveryTrackPreview(
            id: 'xy_g_4',
            title: '落日橘子海',
            artist: '白屿眠',
            album: '海岸线来信',
            qualityBadge: 'SQ',
            durationLabel: '03:38',
            reasonTag: '换一批 · 温暖治愈',
          ),
          DiscoveryTrackPreview(
            id: 'xy_g_5',
            title: '霓虹雨滴 (Acoustic)',
            artist: '周予安',
            album: '城市微光',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:05',
            reasonTag: '发烧人声臻选',
          ),
          DiscoveryTrackPreview(
            id: 'xy_g_6',
            title: '风吹过稻田的下午',
            artist: '青禾',
            album: '仲夏备忘录',
            qualityBadge: 'HQ',
            durationLabel: '03:29',
            reasonTag: '轻快通勤必听',
          ),
        ],
      ],
    ),
    dailyRecommend: const DailyRecommendCard(
      platform: DiscoveryPlatform.xiangyue,
      title: '享乐每日无损 30 首',
      subtitle: '融合 5 平台听歌轨迹 · 每日 06:00 焕新',
      trackCount: 30,
      moodNote: '今日主调：治愈晴空 · 轻盈明澈',
      tracks: [
        DiscoveryTrackPreview(
          id: 'xy_d_1',
          title: '终会与你同行',
          artist: '白挺',
          album: '同行时光',
          qualityBadge: 'Hi-Res',
          durationLabel: '03:44',
          reasonTag: '今日首推 · 情绪共鸣',
        ),
        DiscoveryTrackPreview(
          id: 'xy_d_2',
          title: '一路之下 (Live Master)',
          artist: '张杰',
          album: '未·LIVE',
          qualityBadge: 'Hi-Res',
          durationLabel: '03:58',
          reasonTag: '高解析现场母带',
        ),
        DiscoveryTrackPreview(
          id: 'xy_d_3',
          title: '海风吹过的站台',
          artist: '鹿先森',
          album: '春风十里',
          qualityBadge: 'SQ',
          durationLabel: '04:18',
          reasonTag: '相似收藏延伸',
        ),
        DiscoveryTrackPreview(
          id: 'xy_d_4',
          title: '星河叹 (无损版)',
          artist: '黄龄',
          album: '醉月集',
          qualityBadge: 'SQ',
          durationLabel: '03:52',
          reasonTag: '国风高人气',
        ),
      ],
    ),
    charts: const [
      PlatformChartItem(
        id: 'xy_chart_1',
        platform: DiscoveryPlatform.xiangyue,
        name: '全网无损热歌榜',
        updateFrequency: '每日更新',
        playCountLabel: '1842万',
        gradientColors: [Color(0xFF00C83C), Color(0xFF0F9D58)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'xy_c1_1',
            title: '一路之下',
            artist: '张杰',
            album: '未·LIVE',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:58',
            reasonTag: '全网热播',
            trendLabel: '▲ 3',
          ),
          DiscoveryTrackPreview(
            id: 'xy_c1_2',
            title: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            qualityBadge: 'SQ',
            durationLabel: '04:29',
            reasonTag: '常青神曲',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'xy_c1_3',
            title: '若把你',
            artist: 'Kirsty刘瑾睿',
            album: '若把你',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:51',
            reasonTag: '飙升热曲',
            trendLabel: 'NEW',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'xy_chart_2',
        platform: DiscoveryPlatform.xiangyue,
        name: 'Hi-Res 母带发烧榜',
        updateFrequency: '每周更新',
        playCountLabel: '620万',
        gradientColors: [Color(0xFF0EA5E9), Color(0xFF2563EB)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'xy_c2_1',
            title: '渡口 (24bit/96kHz)',
            artist: '蔡琴',
            album: '民歌蔡琴',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:20',
            reasonTag: '试音经典',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'xy_c2_2',
            title: '加州旅馆 (Live 1994)',
            artist: 'Eagles',
            album: 'Hell Freezes Over',
            qualityBadge: 'Hi-Res',
            durationLabel: '07:12',
            reasonTag: '声场标杆',
            trendLabel: '▲ 2',
          ),
          DiscoveryTrackPreview(
            id: 'xy_c2_3',
            title: '偏偏喜欢你 (DSD)',
            artist: '陈百强',
            album: '倾诉',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:32',
            reasonTag: '母带重制',
            trendLabel: '▲ 1',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'xy_chart_3',
        platform: DiscoveryPlatform.xiangyue,
        name: '深夜治愈情绪榜',
        updateFrequency: '每日更新',
        playCountLabel: '915万',
        gradientColors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'xy_c3_1',
            title: '晚安',
            artist: '颜人中',
            album: '失眠症候群',
            qualityBadge: 'SQ',
            durationLabel: '04:02',
            reasonTag: '深夜必听',
            trendLabel: '▲ 4',
          ),
          DiscoveryTrackPreview(
            id: 'xy_c3_2',
            title: '慢慢喜欢你',
            artist: '莫文蔚',
            album: '我们在中场相遇',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:40',
            reasonTag: '温柔陪伴',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'xy_c3_3',
            title: '理想三旬',
            artist: '陈鸿宇',
            album: '浓烟下的诗歌电台',
            qualityBadge: 'SQ',
            durationLabel: '03:34',
            reasonTag: '民谣治愈',
            trendLabel: '▲ 2',
          ),
        ],
      ),
    ],
    playlists: const [
      CuratedPlaylistCard(
        id: 'xy_pl_1',
        platform: DiscoveryPlatform.xiangyue,
        title: '24bit 母带试音馆 · 耳机党必藏',
        subtitle: '甄选高解析声场与通透人声录音',
        category: 'Hi-Res 无损',
        playCountLabel: '328.5万',
        trackCount: 48,
        gradientColors: [Color(0xFF0F766E), Color(0xFF14B8A6)],
        icon: Icons.high_quality_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'xy_pl1_1',
            title: '渡口 (24bit Master)',
            artist: '蔡琴',
            album: '民歌蔡琴',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:20',
            reasonTag: '低频下潜试音',
          ),
          DiscoveryTrackPreview(
            id: 'xy_pl1_2',
            title: '月半小夜曲 (Hi-Res)',
            artist: '李克勤',
            album: '演奏厅',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:53',
            reasonTag: '弦乐空间感',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'xy_pl_2',
        platform: DiscoveryPlatform.xiangyue,
        title: '凌晨两点 · 城市霓虹温柔治愈',
        subtitle: '把喧嚣留在窗外，只剩耳机里的星光',
        category: '深夜治愈',
        playCountLabel: '214.0万',
        trackCount: 36,
        gradientColors: [Color(0xFF312E81), Color(0xFF6366F1)],
        icon: Icons.nights_stay_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'xy_pl2_1',
            title: '失眠飞行',
            artist: '接个吻，开一枪',
            album: '失眠飞行',
            qualityBadge: 'SQ',
            durationLabel: '03:18',
            reasonTag: '微醺节奏',
          ),
          DiscoveryTrackPreview(
            id: 'xy_pl2_2',
            title: '凄美地',
            artist: '郭顶',
            album: '飞行器的执行周期',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:10',
            reasonTag: '深夜口碑神专',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'xy_pl_3',
        platform: DiscoveryPlatform.xiangyue,
        title: '华语神仙合唱 · 前奏一响即沦陷',
        subtitle: '那些刻进青春里的经典对唱与旋律',
        category: '华语流行',
        playCountLabel: '512.8万',
        trackCount: 52,
        gradientColors: [Color(0xFFD97706), Color(0xFFF59E0B)],
        icon: Icons.music_note_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'xy_pl3_1',
            title: '珊瑚海',
            artist: '周杰伦 / 梁心颐',
            album: '十一月的萧邦',
            qualityBadge: 'SQ',
            durationLabel: '04:16',
            reasonTag: '青春回忆杀',
          ),
          DiscoveryTrackPreview(
            id: 'xy_pl3_2',
            title: '私奔到月球',
            artist: '五月天 / 陈绮贞',
            album: '离开地球表面',
            qualityBadge: 'SQ',
            durationLabel: '03:49',
            reasonTag: '浪漫对唱',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'xy_pl_4',
        platform: DiscoveryPlatform.xiangyue,
        title: '极光律动 · 夜间驾驶与燃脂电音',
        subtitle: '高能鼓点与清透 Synthwave 节拍',
        category: '律动电音',
        playCountLabel: '189.3万',
        trackCount: 40,
        gradientColors: [Color(0xFF0284C7), Color(0xFF06B6D4)],
        icon: Icons.bolt_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'xy_pl4_1',
            title: 'Midsummer (PHONK)',
            artist: '龙井茶',
            album: 'PHONK NIGHT',
            qualityBadge: 'SQ',
            durationLabel: '02:05',
            reasonTag: '高燃节拍',
          ),
          DiscoveryTrackPreview(
            id: 'xy_pl4_2',
            title: 'Faded (Instrumental Mix)',
            artist: 'Alan Walker',
            album: 'Different World',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:32',
            reasonTag: '电音经典',
          ),
        ],
      ),
    ],
  );

  static final PlatformDiscoveryBundle _neteaseBundle = PlatformDiscoveryBundle(
    platform: DiscoveryPlatform.netease,
    guessYouLike: const GuessYouLikeFeed(
      platform: DiscoveryPlatform.netease,
      radarTitle: '网易云 · 云村私人雷达',
      matchPercent: 96,
      dnaTags: ['独立民谣', '华语热评', '复古浪漫'],
      batches: [
        [
          DiscoveryTrackPreview(
            id: 'wy_g_1',
            title: '水星记',
            artist: '郭顶',
            album: '飞行器的执行周期',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:25',
            reasonTag: '云村 999+ 热评经典',
          ),
          DiscoveryTrackPreview(
            id: 'wy_g_2',
            title: '漠河舞厅',
            artist: '柳爽',
            album: '1st.星球',
            qualityBadge: 'SQ',
            durationLabel: '05:04',
            reasonTag: '根据你的民谣收藏推荐',
          ),
          DiscoveryTrackPreview(
            id: 'wy_g_3',
            title: '虚拟',
            artist: '陈粒',
            album: '小梦大半',
            qualityBadge: 'SQ',
            durationLabel: '04:00',
            reasonTag: '相似曲风高契合',
          ),
        ],
        [
          DiscoveryTrackPreview(
            id: 'wy_g_4',
            title: '山海',
            artist: '草东没有派对',
            album: '丑奴儿',
            qualityBadge: 'SQ',
            durationLabel: '04:11',
            reasonTag: '换一批 · 独立摇滚',
          ),
          DiscoveryTrackPreview(
            id: 'wy_g_5',
            title: '海底',
            artist: '一支榴莲',
            album: '海底',
            qualityBadge: 'HQ',
            durationLabel: '04:16',
            reasonTag: '深夜情绪共鸣',
          ),
          DiscoveryTrackPreview(
            id: 'wy_g_6',
            title: '想去海边',
            artist: '夏日入侵企画',
            album: '想去海边',
            qualityBadge: 'SQ',
            durationLabel: '04:20',
            reasonTag: '夏日治愈乐队',
          ),
        ],
      ],
    ),
    dailyRecommend: const DailyRecommendCard(
      platform: DiscoveryPlatform.netease,
      title: '网易云 · 每日推荐 30 首',
      subtitle: '根据你的云村口味生成 · 每日 6:00 更新',
      trackCount: 30,
      moodNote: '今日云村暗号：把温柔藏进旋律里',
      tracks: [
        DiscoveryTrackPreview(
          id: 'wy_d_1',
          title: '红豆',
          artist: '王菲',
          album: '唱游',
          qualityBadge: 'Hi-Res',
          durationLabel: '04:15',
          reasonTag: '超 82% 同好单曲循环',
        ),
        DiscoveryTrackPreview(
          id: 'wy_d_2',
          title: '安和桥',
          artist: '宋冬野',
          album: '安和桥北',
          qualityBadge: 'SQ',
          durationLabel: '04:10',
          reasonTag: '民谣宝藏推荐',
        ),
        DiscoveryTrackPreview(
          id: 'wy_d_3',
          title: '玫瑰少年',
          artist: '五月天',
          album: '玫瑰少年',
          qualityBadge: 'Hi-Res',
          durationLabel: '03:54',
          reasonTag: '今日暖心主打',
        ),
      ],
    ),
    charts: const [
      PlatformChartItem(
        id: 'wy_c_1',
        platform: DiscoveryPlatform.netease,
        name: '网易云飙升榜',
        updateFrequency: '每日更新',
        playCountLabel: '54.2亿',
        gradientColors: [Color(0xFFE60026), Color(0xFFFF6B81)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'wy_c1_1',
            title: '若月亮没来',
            artist: '王宇宙Leto / 乔浚丞',
            album: '若月亮没来',
            qualityBadge: 'SQ',
            durationLabel: '03:36',
            reasonTag: '飙升 312%',
            trendLabel: '▲ 12',
          ),
          DiscoveryTrackPreview(
            id: 'wy_c1_2',
            title: '兰亭序',
            artist: '周杰伦',
            album: '魔杰座',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:13',
            reasonTag: '国风回潮',
            trendLabel: '▲ 5',
          ),
          DiscoveryTrackPreview(
            id: 'wy_c1_3',
            title: '悬溺',
            artist: '葛东琪',
            album: '第二街区',
            qualityBadge: 'SQ',
            durationLabel: '03:17',
            reasonTag: '热评破十万',
            trendLabel: 'NEW',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'wy_c_2',
        platform: DiscoveryPlatform.netease,
        name: '网易云热歌榜',
        updateFrequency: '每周四更新',
        playCountLabel: '89.1亿',
        gradientColors: [Color(0xFFBE123C), Color(0xFFF43F5E)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'wy_c2_1',
            title: '起风了',
            artist: '买辣椒也用券',
            album: '起风了',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:25',
            reasonTag: '云村殿堂',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'wy_c2_2',
            title: '十年',
            artist: '陈奕迅',
            album: '黑白灰',
            qualityBadge: 'SQ',
            durationLabel: '03:25',
            reasonTag: '粤国双绝',
            trendLabel: '▲ 1',
          ),
          DiscoveryTrackPreview(
            id: 'wy_c2_3',
            title: '富士山下',
            artist: '陈奕迅',
            album: 'What\'s Going On...?',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:19',
            reasonTag: '高赞神曲',
            trendLabel: '━',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'wy_c_3',
        platform: DiscoveryPlatform.netease,
        name: '云村原创榜',
        updateFrequency: '每周四更新',
        playCountLabel: '16.8亿',
        gradientColors: [Color(0xFF9F1239), Color(0xFFFB7185)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'wy_c3_1',
            title: '春日游',
            artist: '棱镜乐队',
            album: '春日游',
            qualityBadge: 'SQ',
            durationLabel: '04:08',
            reasonTag: '新锐原创',
            trendLabel: 'NEW',
          ),
          DiscoveryTrackPreview(
            id: 'wy_c3_2',
            title: '晚风告白',
            artist: '房东的猫',
            album: '世界/青年',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:49',
            reasonTag: '治愈民谣',
            trendLabel: '▲ 3',
          ),
          DiscoveryTrackPreview(
            id: 'wy_c3_3',
            title: '星尘信号',
            artist: '回春丹',
            album: '星尘',
            qualityBadge: 'SQ',
            durationLabel: '03:55',
            reasonTag: '乐队新作',
            trendLabel: '▲ 2',
          ),
        ],
      ),
    ],
    playlists: const [
      CuratedPlaylistCard(
        id: 'wy_pl_1',
        platform: DiscoveryPlatform.netease,
        title: '云村 999+ 乐评 · 句句直击心底',
        subtitle: '网易云高赞评论区精选华语抒情',
        category: '深夜治愈',
        playCountLabel: '1420万',
        trackCount: 60,
        gradientColors: [Color(0xFFDC2626), Color(0xFFFB7185)],
        icon: Icons.chat_bubble_outline_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'wy_pl1_1',
            title: '水星记',
            artist: '郭顶',
            album: '飞行器的执行周期',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:25',
            reasonTag: '经典热评',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'wy_pl_2',
        platform: DiscoveryPlatform.netease,
        title: '独立乐队计划 · 温柔与热烈并存',
        subtitle: '告五人 / 落日飞车 / 房东的猫精选',
        category: '华语流行',
        playCountLabel: '642万',
        trackCount: 42,
        gradientColors: [Color(0xFFEA580C), Color(0xFFF97316)],
        icon: Icons.album_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'wy_pl2_1',
            title: '披星戴月的想你',
            artist: '告五人',
            album: '我肯定在几百年前就说过爱你',
            qualityBadge: 'SQ',
            durationLabel: '05:45',
            reasonTag: '乐队主打',
          ),
        ],
      ),
    ],
  );

  static final PlatformDiscoveryBundle _qqmusicBundle = PlatformDiscoveryBundle(
    platform: DiscoveryPlatform.qqmusic,
    guessYouLike: const GuessYouLikeFeed(
      platform: DiscoveryPlatform.qqmusic,
      radarTitle: 'QQ音乐 · 猜你喜欢个性电台',
      matchPercent: 97,
      dnaTags: ['周杰伦经典', '臻品全景声', '都市 R&B'],
      batches: [
        [
          DiscoveryTrackPreview(
            id: 'qq_g_1',
            title: '夜曲',
            artist: '周杰伦',
            album: '十一月的萧邦',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:46',
            reasonTag: 'QQ 臻品母带推荐',
          ),
          DiscoveryTrackPreview(
            id: 'qq_g_2',
            title: '修炼爱情',
            artist: '林俊杰',
            album: '因你而在',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:47',
            reasonTag: '高人气抒情',
          ),
          DiscoveryTrackPreview(
            id: 'qq_g_3',
            title: '光年之外',
            artist: 'G.E.M.邓紫棋',
            album: '光年之外',
            qualityBadge: 'SQ',
            durationLabel: '03:55',
            reasonTag: '爆发力女声',
          ),
        ],
        [
          DiscoveryTrackPreview(
            id: 'qq_g_4',
            title: '七里香',
            artist: '周杰伦',
            album: '七里香',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:59',
            reasonTag: '换一批 · 夏日经典',
          ),
          DiscoveryTrackPreview(
            id: 'qq_g_5',
            title: '江南',
            artist: '林俊杰',
            album: '第二天堂',
            qualityBadge: 'SQ',
            durationLabel: '04:28',
            reasonTag: '华语金曲',
          ),
          DiscoveryTrackPreview(
            id: 'qq_g_6',
            title: '泡沫',
            artist: 'G.E.M.邓紫棋',
            album: 'Xposed',
            qualityBadge: 'SQ',
            durationLabel: '04:18',
            reasonTag: '情绪飙歌',
          ),
        ],
      ],
    ),
    dailyRecommend: const DailyRecommendCard(
      platform: DiscoveryPlatform.qqmusic,
      title: 'QQ音乐 · 每日 30 首臻品推荐',
      subtitle: '结合收藏与最近播放 · 每日 06:00 刷新',
      trackCount: 30,
      moodNote: '今日推荐：华语黄金年代 × 臻品母带',
      tracks: [
        DiscoveryTrackPreview(
          id: 'qq_d_1',
          title: '稻香',
          artist: '周杰伦',
          album: '魔杰座',
          qualityBadge: 'Hi-Res',
          durationLabel: '03:43',
          reasonTag: '元气治愈首推',
        ),
        DiscoveryTrackPreview(
          id: 'qq_d_2',
          title: '不为谁而作的歌',
          artist: '林俊杰',
          album: '和自己对话',
          qualityBadge: 'Hi-Res',
          durationLabel: '04:25',
          reasonTag: '人头录音母带',
        ),
      ],
    ),
    charts: const [
      PlatformChartItem(
        id: 'qq_c_1',
        platform: DiscoveryPlatform.qqmusic,
        name: '巅峰飙升榜',
        updateFrequency: '每日更新',
        playCountLabel: '38.4亿',
        gradientColors: [Color(0xFF00B853), Color(0xFF10B981)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'qq_c1_1',
            title: '一路生花',
            artist: '温奕心',
            album: '一路生花',
            qualityBadge: 'SQ',
            durationLabel: '04:16',
            reasonTag: '热度飙升',
            trendLabel: '▲ 8',
          ),
          DiscoveryTrackPreview(
            id: 'qq_c1_2',
            title: '反方向的钟',
            artist: '周杰伦',
            album: 'Jay',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:17',
            reasonTag: '经典回榜',
            trendLabel: '▲ 4',
          ),
          DiscoveryTrackPreview(
            id: 'qq_c1_3',
            title: '如愿',
            artist: '王菲',
            album: '如愿',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:25',
            reasonTag: '电影金曲',
            trendLabel: '━',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'qq_c_2',
        platform: DiscoveryPlatform.qqmusic,
        name: '巅峰热歌榜',
        updateFrequency: '每周更新',
        playCountLabel: '62.7亿',
        gradientColors: [Color(0xFF059669), Color(0xFF14B8A6)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'qq_c2_1',
            title: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:29',
            reasonTag: '霸榜常青',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'qq_c2_2',
            title: '青花瓷',
            artist: '周杰伦',
            album: '我很忙',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:59',
            reasonTag: '国风天花板',
            trendLabel: '▲ 1',
          ),
          DiscoveryTrackPreview(
            id: 'qq_c2_3',
            title: '孤勇者',
            artist: '陈奕迅',
            album: '孤勇者',
            qualityBadge: 'SQ',
            durationLabel: '04:16',
            reasonTag: '全民热曲',
            trendLabel: '━',
          ),
        ],
      ),
    ],
    playlists: const [
      CuratedPlaylistCard(
        id: 'qq_pl_1',
        platform: DiscoveryPlatform.qqmusic,
        title: '华语乐坛巅峰 · 2000-2015 黄金单曲',
        subtitle: '周杰伦 / 林俊杰 / 陶喆 / 王力宏无损合集',
        category: '经典怀旧',
        playCountLabel: '2380万',
        trackCount: 80,
        gradientColors: [Color(0xFF059669), Color(0xFF34D399)],
        icon: Icons.star_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'qq_pl1_1',
            title: '就是爱你',
            artist: '陶喆',
            album: '太平盛世',
            qualityBadge: 'SQ',
            durationLabel: '04:22',
            reasonTag: 'R&B 经典',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'qq_pl_2',
        platform: DiscoveryPlatform.qqmusic,
        title: '臻品全景声 · 沉浸式高解析精选',
        subtitle: '专为头戴耳机与 DAC 打造的声场歌单',
        category: 'Hi-Res 无损',
        playCountLabel: '876万',
        trackCount: 45,
        gradientColors: [Color(0xFF0284C7), Color(0xFF38BDF8)],
        icon: Icons.surround_sound_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'qq_pl2_1',
            title: '光年之外 (Master)',
            artist: 'G.E.M.邓紫棋',
            album: '光年之外',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:55',
            reasonTag: '全景声母带',
          ),
        ],
      ),
    ],
  );

  static final PlatformDiscoveryBundle _kugouBundle = PlatformDiscoveryBundle(
    platform: DiscoveryPlatform.kugou,
    guessYouLike: const GuessYouLikeFeed(
      platform: DiscoveryPlatform.kugou,
      radarTitle: '酷狗 · 猜你喜欢声学雷达',
      matchPercent: 95,
      dnaTags: ['酷狗 TOP500', '车载低音', '怀旧金曲'],
      batches: [
        [
          DiscoveryTrackPreview(
            id: 'kg_g_1',
            title: '白月光与朱砂痣',
            artist: '大籽',
            album: '白月光与朱砂痣',
            qualityBadge: 'SQ',
            durationLabel: '03:26',
            reasonTag: '酷狗亿级播放',
          ),
          DiscoveryTrackPreview(
            id: 'kg_g_2',
            title: '绿色',
            artist: '陈雪凝',
            album: '绿色',
            qualityBadge: 'SQ',
            durationLabel: '04:29',
            reasonTag: '治愈抒情热单',
          ),
          DiscoveryTrackPreview(
            id: 'kg_g_3',
            title: '没有理想何必远方',
            artist: '雨宗林',
            album: '没有理想何必远方',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:41',
            reasonTag: '高音质推荐',
          ),
        ],
        [
          DiscoveryTrackPreview(
            id: 'kg_g_4',
            title: '踏山河',
            artist: '是七叔呢',
            album: '踏山河',
            qualityBadge: 'SQ',
            durationLabel: '03:30',
            reasonTag: '换一批 · 国风燃曲',
          ),
          DiscoveryTrackPreview(
            id: 'kg_g_5',
            title: '海阔天空',
            artist: 'Beyond',
            album: '乐与怒',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:26',
            reasonTag: '粤语永恒经典',
          ),
          DiscoveryTrackPreview(
            id: 'kg_g_6',
            title: '后来',
            artist: '刘若英',
            album: '我等你',
            qualityBadge: 'SQ',
            durationLabel: '05:41',
            reasonTag: '怀旧必听',
          ),
        ],
      ],
    ),
    dailyRecommend: const DailyRecommendCard(
      platform: DiscoveryPlatform.kugou,
      title: '酷狗 · 每日推荐专属歌单',
      subtitle: '同步酷狗听歌基因 · 每日定时更新',
      trackCount: 30,
      moodNote: '今日节奏：怀旧金曲 × 蝰蛇无损',
      tracks: [
        DiscoveryTrackPreview(
          id: 'kg_d_1',
          title: '海阔天空',
          artist: 'Beyond',
          album: '乐与怒',
          qualityBadge: 'Hi-Res',
          durationLabel: '05:26',
          reasonTag: '经典殿堂',
        ),
      ],
    ),
    charts: const [
      PlatformChartItem(
        id: 'kg_c_1',
        platform: DiscoveryPlatform.kugou,
        name: '酷狗 TOP500',
        updateFrequency: '每日更新',
        playCountLabel: '96.5亿',
        gradientColors: [Color(0xFF008CFF), Color(0xFF2563EB)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'kg_c1_1',
            title: '苹果香',
            artist: '狼戈',
            album: '苹果香',
            qualityBadge: 'SQ',
            durationLabel: '04:12',
            reasonTag: '霸榜热门',
            trendLabel: '▲ 2',
          ),
          DiscoveryTrackPreview(
            id: 'kg_c1_2',
            title: '诺言',
            artist: '郭有才',
            album: '诺言',
            qualityBadge: 'HQ',
            durationLabel: '03:45',
            reasonTag: '翻唱飙升',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'kg_c1_3',
            title: '青花',
            artist: '周传雄',
            album: '蓝色土耳其',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:56',
            reasonTag: '经典回暖',
            trendLabel: '▲ 3',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'kg_c_2',
        platform: DiscoveryPlatform.kugou,
        name: '酷狗飙升榜',
        updateFrequency: '每日更新',
        playCountLabel: '41.3亿',
        gradientColors: [Color(0xFF0284C7), Color(0xFF38BDF8)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'kg_c2_1',
            title: '春庭雪',
            artist: '等什么君',
            album: '春庭雪',
            qualityBadge: 'SQ',
            durationLabel: '03:54',
            reasonTag: '国风飙升',
            trendLabel: '▲ 9',
          ),
          DiscoveryTrackPreview(
            id: 'kg_c2_2',
            title: '奢香夫人',
            artist: '凤凰传奇',
            album: '最炫民族风',
            qualityBadge: 'SQ',
            durationLabel: '04:19',
            reasonTag: '全场大合唱',
            trendLabel: '▲ 4',
          ),
          DiscoveryTrackPreview(
            id: 'kg_c2_3',
            title: '蓝莲花',
            artist: '许巍',
            album: '时光·漫步',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:31',
            reasonTag: '公路摇滚',
            trendLabel: 'NEW',
          ),
        ],
      ),
    ],
    playlists: const [
      CuratedPlaylistCard(
        id: 'kg_pl_1',
        platform: DiscoveryPlatform.kugou,
        title: '高速巡航 · 车载无损低音重击',
        subtitle: '蝰蛇声学调校，越听越上头的公路歌单',
        category: '律动电音',
        playCountLabel: '1850万',
        trackCount: 65,
        gradientColors: [Color(0xFF1D4ED8), Color(0xFF0EA5E9)],
        icon: Icons.directions_car_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'kg_pl1_1',
            title: 'The day before (Remix)',
            artist: 'Robert Cristian',
            album: 'Club Mix',
            qualityBadge: 'Hi-Res',
            durationLabel: '02:23',
            reasonTag: '车载律动',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'kg_pl_2',
        platform: DiscoveryPlatform.kugou,
        title: '粤语怀旧金曲 · 港乐不老传说',
        subtitle: '张学友 / 陈慧娴 / Beyond 经典母带',
        category: '经典怀旧',
        playCountLabel: '2940万',
        trackCount: 70,
        gradientColors: [Color(0xFF0369A1), Color(0xFF0284C7)],
        icon: Icons.radio_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'kg_pl2_1',
            title: '千千阙歌',
            artist: '陈慧娴',
            album: '永远是你的朋友',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:58',
            reasonTag: '港乐必听',
          ),
        ],
      ),
    ],
  );

  static final PlatformDiscoveryBundle _qishuiBundle = PlatformDiscoveryBundle(
    platform: DiscoveryPlatform.qishui,
    guessYouLike: const GuessYouLikeFeed(
      platform: DiscoveryPlatform.qishui,
      radarTitle: '汽水音乐 · 律动发现流',
      matchPercent: 99,
      dnaTags: ['抖音爆款', '副歌直击', '微醺电子'],
      batches: [
        [
          DiscoveryTrackPreview(
            id: 'qs_g_1',
            title: '晚风作酒',
            artist: 'L(桃籽)',
            album: '晚风作酒',
            qualityBadge: 'SQ',
            durationLabel: '03:12',
            reasonTag: '汽水副歌高能片段',
          ),
          DiscoveryTrackPreview(
            id: 'qs_g_2',
            title: '海市蜃楼',
            artist: '三叔说',
            album: '海市蜃楼',
            qualityBadge: 'HQ',
            durationLabel: '03:28',
            reasonTag: '抖音百万同款 BGM',
          ),
          DiscoveryTrackPreview(
            id: 'qs_g_3',
            title: '落日与晚风',
            artist: 'IN-K / 王忻辰',
            album: '落日与晚风',
            qualityBadge: 'SQ',
            durationLabel: '03:19',
            reasonTag: '氛围感拉满',
          ),
        ],
        [
          DiscoveryTrackPreview(
            id: 'qs_g_4',
            title: '星辰大海',
            artist: '黄霄雲',
            album: '星辰大海',
            qualityBadge: 'Hi-Res',
            durationLabel: '03:27',
            reasonTag: '换一批 · 燃情高音',
          ),
          DiscoveryTrackPreview(
            id: 'qs_g_5',
            title: '清空',
            artist: '王忻辰 / 苏星婕',
            album: '清空',
            qualityBadge: 'SQ',
            durationLabel: '03:02',
            reasonTag: '汽水热推',
          ),
          DiscoveryTrackPreview(
            id: 'qs_g_6',
            title: '偏向',
            artist: '陈子晴',
            album: '偏向',
            qualityBadge: 'HQ',
            durationLabel: '03:41',
            reasonTag: '治愈抒情',
          ),
        ],
      ],
    ),
    dailyRecommend: const DailyRecommendCard(
      platform: DiscoveryPlatform.qishui,
      title: '汽水 · 每日气泡推荐 30 首',
      subtitle: '实时同步抖音收藏与热歌趋势',
      trackCount: 30,
      moodNote: '今日气泡：清爽律动 · 沉浸上头',
      tracks: [
        DiscoveryTrackPreview(id: 'qs_d_1', title: '星辰大海', artist: '黄霄雲', album: '星辰大海', qualityBadge: 'Hi-Res', durationLabel: '03:27', reasonTag: '今日气泡首推'),
        DiscoveryTrackPreview(id: 'qs_d_2', title: '晚风作酒', artist: 'L(桃籽)', album: '晚风作酒', qualityBadge: 'SQ', durationLabel: '03:12', reasonTag: '汽水副歌高能片段'),
        DiscoveryTrackPreview(id: 'qs_d_3', title: '海市蜃楼', artist: '三叔说', album: '海市蜃楼', qualityBadge: 'HQ', durationLabel: '03:28', reasonTag: '抖音百万同款 BGM'),
        DiscoveryTrackPreview(id: 'qs_d_4', title: '落日与晚风', artist: 'IN-K / 王忻辰', album: '落日与晚风', qualityBadge: 'SQ', durationLabel: '03:19', reasonTag: '氛围感拉满'),
        DiscoveryTrackPreview(id: 'qs_d_5', title: '清空', artist: '王忻辰 / 苏星婕', album: '清空', qualityBadge: 'SQ', durationLabel: '03:02', reasonTag: '汽水热推'),
        DiscoveryTrackPreview(id: 'qs_d_6', title: '偏向', artist: '陈子晴', album: '偏向', qualityBadge: 'HQ', durationLabel: '03:41', reasonTag: '治愈抒情'),
        DiscoveryTrackPreview(id: 'qs_d_7', title: '若把你', artist: 'Kirsty刘瑾睿', album: '若把你', qualityBadge: 'SQ', durationLabel: '03:54', reasonTag: '汽水热歌榜 Top1'),
        DiscoveryTrackPreview(id: 'qs_d_8', title: '指纹', artist: '杜宣达', album: '指纹', qualityBadge: 'SQ', durationLabel: '03:48', reasonTag: '深夜单曲循环'),
        DiscoveryTrackPreview(id: 'qs_d_9', title: '罗生门(Follow)', artist: '梨冻紧 / Wiz_H张子豪', album: '罗生门', qualityBadge: 'Hi-Res', durationLabel: '04:03', reasonTag: '高燃节奏推荐'),
        DiscoveryTrackPreview(id: 'qs_d_10', title: '精卫', artist: '30年前，50年后', album: '精卫', qualityBadge: 'SQ', durationLabel: '03:24', reasonTag: '汽水收藏飙升'),
        DiscoveryTrackPreview(id: 'qs_d_11', title: '悬溺', artist: '葛东琪', album: '第二街区', qualityBadge: 'Hi-Res', durationLabel: '03:17', reasonTag: '抖音神曲必听'),
        DiscoveryTrackPreview(id: 'qs_d_12', title: '唯一', artist: '告五人', album: '运气来得若有似无', qualityBadge: 'SQ', durationLabel: '04:30', reasonTag: '温柔民谣摇滚'),
        DiscoveryTrackPreview(id: 'qs_d_13', title: '给你一瓶魔法药水', artist: '告五人', album: '给你一瓶魔法药水', qualityBadge: 'SQ', durationLabel: '04:12', reasonTag: '轻快微醺气泡'),
        DiscoveryTrackPreview(id: 'qs_d_14', title: '爱人错过', artist: '告五人', album: '肯定就是你', qualityBadge: 'SQ', durationLabel: '04:52', reasonTag: '副歌直击'),
        DiscoveryTrackPreview(id: 'qs_d_15', title: '如果可以', artist: '韦礼安', album: '如果可以', qualityBadge: 'Hi-Res', durationLabel: '04:34', reasonTag: '热映OST精选'),
        DiscoveryTrackPreview(id: 'qs_d_16', title: '孤勇者', artist: '陈奕迅', album: '孤勇者', qualityBadge: 'Hi-Res', durationLabel: '04:16', reasonTag: '全民热播'),
        DiscoveryTrackPreview(id: 'qs_d_17', title: '起风了', artist: '买辣椒也用券', album: '起风了', qualityBadge: 'SQ', durationLabel: '05:25', reasonTag: '青春回忆杀'),
        DiscoveryTrackPreview(id: 'qs_d_18', title: '海底', artist: '一支榴莲', album: '海底', qualityBadge: 'SQ', durationLabel: '04:16', reasonTag: '情绪共鸣'),
        DiscoveryTrackPreview(id: 'qs_d_19', title: '漠河舞厅', artist: '柳爽', album: '漠河舞厅', qualityBadge: 'SQ', durationLabel: '05:04', reasonTag: '故事感民谣'),
        DiscoveryTrackPreview(id: 'qs_d_20', title: '想去海边', artist: '夏日入侵企画', album: '想去海边', qualityBadge: 'SQ', durationLabel: '03:49', reasonTag: '夏日清爽律动'),
        DiscoveryTrackPreview(id: 'qs_d_21', title: '特别的人', artist: '方大同', album: '危险世界', qualityBadge: 'Hi-Res', durationLabel: '04:19', reasonTag: 'R&B 灵魂质感'),
        DiscoveryTrackPreview(id: 'qs_d_22', title: '晴天', artist: '周杰伦', album: '叶惠美', qualityBadge: 'Hi-Res', durationLabel: '04:29', reasonTag: '经典循环'),
        DiscoveryTrackPreview(id: 'qs_d_23', title: '稻香', artist: '周杰伦', album: '魔杰座', qualityBadge: 'Hi-Res', durationLabel: '03:43', reasonTag: '治愈好心情'),
        DiscoveryTrackPreview(id: 'qs_d_24', title: '光年之外', artist: 'G.E.M.邓紫棋', album: '光年之外', qualityBadge: 'Hi-Res', durationLabel: '03:55', reasonTag: '高能副歌'),
        DiscoveryTrackPreview(id: 'qs_d_25', title: '泡沫', artist: 'G.E.M.邓紫棋', album: 'Xposed', qualityBadge: 'SQ', durationLabel: '04:18', reasonTag: '情感爆发'),
        DiscoveryTrackPreview(id: 'qs_d_26', title: '小城夏天', artist: 'LBI利比', album: '小城夏天', qualityBadge: 'SQ', durationLabel: '03:05', reasonTag: '汽水夏日爆款'),
        DiscoveryTrackPreview(id: 'qs_d_27', title: '可能', artist: '程响', album: '可能', qualityBadge: 'SQ', durationLabel: '03:45', reasonTag: '抖音热歌推荐'),
        DiscoveryTrackPreview(id: 'qs_d_28', title: '奢香夫人', artist: '凤凰传奇', album: '最炫民族风', qualityBadge: 'SQ', durationLabel: '04:21', reasonTag: '节奏上头'),
        DiscoveryTrackPreview(id: 'qs_d_29', title: '向云端', artist: '小霞 / 海洋Bo', album: '向云端', qualityBadge: 'Hi-Res', durationLabel: '04:11', reasonTag: '治愈旅途'),
        DiscoveryTrackPreview(id: 'qs_d_30', title: '富士山下', artist: '陈奕迅', album: 'What\'s Going On...?', qualityBadge: 'Hi-Res', durationLabel: '04:19', reasonTag: '粤语经典收尾'),
      ],
    ),
    charts: const [
      PlatformChartItem(
        id: 'qs_c_1',
        platform: DiscoveryPlatform.qishui,
        name: '汽水热歌榜',
        updateFrequency: '每小时更新',
        playCountLabel: '22.6亿',
        gradientColors: [Color(0xFF0EA5E9), Color(0xFF14B8A6)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'qs_c1_1',
            title: '若把你 (Remix)',
            artist: 'DJHZ',
            album: '汽水电音特辑',
            qualityBadge: 'HQ',
            durationLabel: '01:09',
            reasonTag: '抖音热榜 Top1',
            trendLabel: '▲ 15',
          ),
          DiscoveryTrackPreview(
            id: 'qs_c1_2',
            title: '把回忆拼好给你',
            artist: '王贰浪',
            album: '把回忆拼好给你',
            qualityBadge: 'SQ',
            durationLabel: '06:21',
            reasonTag: '深夜必刷',
            trendLabel: '▲ 3',
          ),
          DiscoveryTrackPreview(
            id: 'qs_c1_3',
            title: '云烟成雨',
            artist: '房东的猫',
            album: '云烟成雨',
            qualityBadge: 'SQ',
            durationLabel: '04:00',
            reasonTag: '治愈常青',
            trendLabel: '━',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'qs_c_2',
        platform: DiscoveryPlatform.qishui,
        name: '抖音神曲飙升榜',
        updateFrequency: '实时更新',
        playCountLabel: '18.9亿',
        gradientColors: [Color(0xFF06B6D4), Color(0xFF6366F1)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'qs_c2_1',
            title: '夏天的风',
            artist: '火羊瞌睡了',
            album: '夏天的风',
            qualityBadge: 'SQ',
            durationLabel: '03:38',
            reasonTag: '夏日 BGM',
            trendLabel: 'NEW',
          ),
          DiscoveryTrackPreview(
            id: 'qs_c2_2',
            title: '失眠播报',
            artist: '林渝植',
            album: '失眠播报',
            qualityBadge: 'HQ',
            durationLabel: '03:15',
            reasonTag: '律动新锐',
            trendLabel: '▲ 6',
          ),
          DiscoveryTrackPreview(
            id: 'qs_c2_3',
            title: '轻风',
            artist: '陈粒',
            album: '轻风',
            qualityBadge: 'SQ',
            durationLabel: '03:49',
            reasonTag: '轻快治愈',
            trendLabel: '▲ 2',
          ),
        ],
      ),
    ],
    playlists: const [
      CuratedPlaylistCard(
        id: 'qs_pl_1',
        platform: DiscoveryPlatform.qishui,
        title: '汽水气泡电台 · 刷到停不下来的副歌',
        subtitle: '高能副歌直切，瞬间点亮好心情',
        category: '律动电音',
        playCountLabel: '980万',
        trackCount: 50,
        gradientColors: [Color(0xFF0891B2), Color(0xFF2DD4BF)],
        icon: Icons.bubble_chart_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'qs_pl1_1',
            title: '晚风作酒',
            artist: 'L(桃籽)',
            album: '晚风作酒',
            qualityBadge: 'SQ',
            durationLabel: '03:12',
            reasonTag: '汽水精选',
          ),
        ],
      ),
      CuratedPlaylistCard(
        id: 'qs_pl_2',
        platform: DiscoveryPlatform.qishui,
        title: '下班通勤 · 15 分钟耳机减压舱',
        subtitle: '松弛感 R&B 与轻快 CityPop',
        category: '深夜治愈',
        playCountLabel: '540万',
        trackCount: 32,
        gradientColors: [Color(0xFF0284C7), Color(0xFF818CF8)],
        icon: Icons.headphones_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'qs_pl2_1',
            title: '落日与晚风',
            artist: 'IN-K',
            album: '落日与晚风',
            qualityBadge: 'SQ',
            durationLabel: '03:19',
            reasonTag: '松弛感满分',
          ),
        ],
      ),
    ],
  );

  static final PlatformDiscoveryBundle _kuwoBundle = PlatformDiscoveryBundle(
    platform: DiscoveryPlatform.kuwo,
    guessYouLike: const GuessYouLikeFeed(
      platform: DiscoveryPlatform.kuwo,
      radarTitle: '酷我 · 猜你喜欢金曲雷达',
      matchPercent: 94,
      dnaTags: ['黑胶怀旧', '发烧人声', '经典影视'],
      batches: [
        [
          DiscoveryTrackPreview(
            id: 'kw_g_1',
            title: '平凡之路',
            artist: '朴树',
            album: '猎户星座',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:01',
            reasonTag: '酷我发烧无损推荐',
          ),
          DiscoveryTrackPreview(
            id: 'kw_g_2',
            title: '光辉岁月',
            artist: 'Beyond',
            album: '命运派对',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:00',
            reasonTag: '永恒摇滚经典',
          ),
          DiscoveryTrackPreview(
            id: 'kw_g_3',
            title: '味道',
            artist: '辛晓琪',
            album: '味道',
            qualityBadge: 'SQ',
            durationLabel: '03:56',
            reasonTag: '发烧女声',
          ),
        ],
        [
          DiscoveryTrackPreview(
            id: 'kw_g_4',
            title: '同桌的你',
            artist: '老狼',
            album: '恋恋风尘',
            qualityBadge: 'SQ',
            durationLabel: '03:45',
            reasonTag: '换一批 · 校园民谣',
          ),
          DiscoveryTrackPreview(
            id: 'kw_g_5',
            title: '一生所爱',
            artist: '卢冠廷',
            album: '大话西游 OST',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:33',
            reasonTag: '影视原声巅峰',
          ),
          DiscoveryTrackPreview(
            id: 'kw_g_6',
            title: '挪威的森林',
            artist: '伍佰 & China Blue',
            album: '爱情的尽头',
            qualityBadge: 'SQ',
            durationLabel: '06:31',
            reasonTag: '华语摇滚',
          ),
        ],
      ],
    ),
    dailyRecommend: const DailyRecommendCard(
      platform: DiscoveryPlatform.kuwo,
      title: '酷我 · 每日精选无损 30 首',
      subtitle: '精选母带级金曲与每日新声',
      trackCount: 30,
      moodNote: '今日推荐：经典回响 · 温润耐听',
      tracks: [
        DiscoveryTrackPreview(
          id: 'kw_d_1',
          title: '平凡之路',
          artist: '朴树',
          album: '猎户星座',
          qualityBadge: 'Hi-Res',
          durationLabel: '05:01',
          reasonTag: '每日首推',
        ),
      ],
    ),
    charts: const [
      PlatformChartItem(
        id: 'kw_c_1',
        platform: DiscoveryPlatform.kuwo,
        name: '酷我热歌榜',
        updateFrequency: '每日更新',
        playCountLabel: '31.5亿',
        gradientColors: [Color(0xFFF59E0B), Color(0xFFEA580C)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'kw_c1_1',
            title: '孤身',
            artist: '徐秉龙',
            album: '孤身',
            qualityBadge: 'SQ',
            durationLabel: '03:35',
            reasonTag: '高热度抒情',
            trendLabel: '▲ 3',
          ),
          DiscoveryTrackPreview(
            id: 'kw_c1_2',
            title: '叹云兮',
            artist: '鞠婧祎',
            album: '芸汐传 OST',
            qualityBadge: 'SQ',
            durationLabel: '04:40',
            reasonTag: '古风影视',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'kw_c1_3',
            title: '体面',
            artist: '于文文',
            album: '体面',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:42',
            reasonTag: '经典情歌',
            trendLabel: '▲ 1',
          ),
        ],
      ),
      PlatformChartItem(
        id: 'kw_c_2',
        platform: DiscoveryPlatform.kuwo,
        name: '酷我怀旧金曲榜',
        updateFrequency: '每周更新',
        playCountLabel: '24.8亿',
        gradientColors: [Color(0xFFD97706), Color(0xFFB45309)],
        topTracks: [
          DiscoveryTrackPreview(
            id: 'kw_c2_1',
            title: '吻别',
            artist: '张学友',
            album: '吻别',
            qualityBadge: 'Hi-Res',
            durationLabel: '05:04',
            reasonTag: '华语传奇',
            trendLabel: '━',
          ),
          DiscoveryTrackPreview(
            id: 'kw_c2_2',
            title: '突然的自我',
            artist: '伍佰',
            album: '浪人情歌',
            qualityBadge: 'SQ',
            durationLabel: '03:35',
            reasonTag: 'KTV 必点',
            trendLabel: '▲ 2',
          ),
          DiscoveryTrackPreview(
            id: 'kw_c2_3',
            title: '红日',
            artist: '李克勤',
            album: '红日',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:47',
            reasonTag: '励志粤语',
            trendLabel: '━',
          ),
        ],
      ),
    ],
    playlists: const [
      CuratedPlaylistCard(
        id: 'kw_pl_1',
        platform: DiscoveryPlatform.kuwo,
        title: '经典影视原声 · 一秒入戏的旋律',
        subtitle: '大话西游 / 仙剑 / 港片金曲无损珍藏',
        category: '经典怀旧',
        playCountLabel: '1620万',
        trackCount: 55,
        gradientColors: [Color(0xFFD97706), Color(0xFFFB923C)],
        icon: Icons.movie_filter_rounded,
        tracks: [
          DiscoveryTrackPreview(
            id: 'kw_pl1_1',
            title: '一生所爱',
            artist: '卢冠廷',
            album: '大话西游 OST',
            qualityBadge: 'Hi-Res',
            durationLabel: '04:33',
            reasonTag: '影视封神',
          ),
        ],
      ),
    ],
  );

  /// 汽水音乐风侧滑界面：沉浸式上下滑歌曲流示例数据
  static const List<VibeFlowTrackItem> vibeFlowTracks = [
    VibeFlowTrackItem(
      id: 'vibe_1',
      title: '晴空微风 (Master)',
      artist: '苏见晴',
      qualityLabel: 'Hi-Res 24bit',
      bpmLabel: '96 BPM · 治愈',
      tags: ['#治愈晴空', '#熟悉模式', '#母带直出'],
      lyricPrimary: '微风穿过城市的清晨 带着清澈透明的光',
      lyricSecondary: '把所有疲惫都留在云朵之上',
      hotComment: '前奏钢琴一出来整个人就安静下来了，戴上耳机像坐在海边看日出。',
      hotCommentAuthor: '云端听风者',
      likeCount: 12840,
      commentCount: 946,
      bgGradient: [Color(0xFF0E2A38), Color(0xFF14424E), Color(0xFF0A1926)],
      vinylAccent: Color(0xFF34D399),
      mode: VibePlayMode.familiar,
    ),
    VibeFlowTrackItem(
      id: 'vibe_2',
      title: '凌晨两点的霓虹海',
      artist: '白屿眠 / 晚风电台',
      qualityLabel: 'SQ FLAC',
      bpmLabel: '108 BPM · 律动',
      tags: ['#探索模式', '#CityPop', '#微醺夜色'],
      lyricPrimary: '穿过立交桥的晚风 在车窗写下银河',
      lyricSecondary: '今夜不赶时间 只管跟着节拍漫游',
      hotComment: '汽水味十足的都市律动，下班戴上降噪耳机听这首太解压了！',
      hotCommentAuthor: '夜航飞行员',
      likeCount: 8920,
      commentCount: 612,
      bgGradient: [Color(0xFF181C3A), Color(0xFF28245C), Color(0xFF0D1126)],
      vinylAccent: Color(0xFF38BDF8),
      mode: VibePlayMode.explore,
    ),
    VibeFlowTrackItem(
      id: 'vibe_3',
      title: '终会与你同行',
      artist: '白挺',
      qualityLabel: 'Hi-Res 24bit',
      bpmLabel: '88 BPM · 暖心',
      tags: ['#情绪同频', '#悲欢离合', '#温暖相伴'],
      lyricPrimary: '山风吹耳过 这条路多曲折',
      lyricSecondary: '别怕黑夜漫长 终会与你温暖重逢',
      hotComment: '情绪分析切到「合」的时候，左下角小人眼睛弯起来那一瞬间真的被治愈了。',
      hotCommentAuthor: '享乐初遇',
      likeCount: 24510,
      commentCount: 1830,
      bgGradient: [Color(0xFF261C38), Color(0xFF42274D), Color(0xFF141122)],
      vinylAccent: Color(0xFFC084FC),
      mode: VibePlayMode.resonance,
    ),
    VibeFlowTrackItem(
      id: 'vibe_4',
      title: 'Midsummer (PHONK Mix)',
      artist: '龙井茶',
      qualityLabel: 'SQ 无损',
      bpmLabel: '128 BPM · 燃动',
      tags: ['#热歌漫游', '#极光律动', '#高能鼓点'],
      lyricPrimary: '心跳与低音炮共振 点燃仲夏夜的极光',
      lyricSecondary: '每一帧节拍都在空气里炸裂开来',
      hotComment: '健身房和夜跑直接循环十遍，低频弹性太爽了！',
      hotCommentAuthor: '节拍捕手',
      likeCount: 19300,
      commentCount: 1125,
      bgGradient: [Color(0xFF2B181A), Color(0xFF4E2420), Color(0xFF160E12)],
      vinylAccent: Color(0xFFFB923C),
      mode: VibePlayMode.trending,
    ),
    VibeFlowTrackItem(
      id: 'vibe_5',
      title: '雨落玻璃窗 (Lo-Fi Piano)',
      artist: '空灵星云计划',
      qualityLabel: 'Hi-Res 96kHz',
      bpmLabel: '72 BPM · 助眠',
      tags: ['#深夜电台', '#纯音助眠', '#雨声白噪'],
      lyricPrimary: '细雨轻敲窗棂 温柔安放一整晚的思绪',
      lyricSecondary: '伴随轻微黑胶底噪 缓缓进入好梦',
      hotComment: '配合 30 分钟睡眠定时渐弱停播，每晚都是听着这首入睡的。',
      hotCommentAuthor: '晚安失眠星',
      likeCount: 15480,
      commentCount: 804,
      bgGradient: [Color(0xFF10192E), Color(0xFF1E2D52), Color(0xFF0A1020)],
      vinylAccent: Color(0xFF818CF8),
      mode: VibePlayMode.deepNight,
    ),
  ];

  /// 侧滑界面：四大专业多维歌曲分类导航
  static const List<MusicCategoryGroup> categoryGroups = [
    MusicCategoryGroup(
      id: 'mood',
      title: '情绪磁场',
      subtitle: '联动享乐情绪引擎，一键直达同频氛围',
      tiles: [
        MusicCategoryTile(
          id: 'mood_healing',
          label: '治愈晴空',
          subtitle: '轻盈放松',
          icon: Icons.wb_sunny_rounded,
          colors: [Color(0xFF10B981), Color(0xFF14B8A6)],
        ),
        MusicCategoryTile(
          id: 'mood_joy',
          label: '元气暖阳',
          subtitle: '明快雀跃',
          icon: Icons.sentiment_very_satisfied_rounded,
          colors: [Color(0xFFF59E0B), Color(0xFFFB923C)],
        ),
        MusicCategoryTile(
          id: 'mood_romantic',
          label: '微醺浪漫',
          subtitle: '心动细腻',
          icon: Icons.favorite_rounded,
          colors: [Color(0xFFEC4899), Color(0xFFF472B6)],
        ),
        MusicCategoryTile(
          id: 'mood_rain',
          label: '静谧雨夜',
          subtitle: '深邃抒情',
          icon: Icons.water_drop_rounded,
          colors: [Color(0xFF3B82F6), Color(0xFF6366F1)],
        ),
      ],
    ),
    MusicCategoryGroup(
      id: 'scene',
      title: '场景电台',
      subtitle: '汽水式场景伴听，打开即享好氛围',
      tiles: [
        MusicCategoryTile(
          id: 'scene_commute',
          label: '通勤路上',
          subtitle: '节奏轻快',
          icon: Icons.train_rounded,
          colors: [Color(0xFF0EA5E9), Color(0xFF38BDF8)],
        ),
        MusicCategoryTile(
          id: 'scene_focus',
          label: '专注码字',
          subtitle: 'Lo-Fi 纯音',
          icon: Icons.laptop_mac_rounded,
          colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
        ),
        MusicCategoryTile(
          id: 'scene_workout',
          label: '运动暴汗',
          subtitle: '128+ BPM',
          icon: Icons.fitness_center_rounded,
          colors: [Color(0xFFEF4444), Color(0xFFF97316)],
        ),
        MusicCategoryTile(
          id: 'scene_sleep',
          label: '睡前晚安',
          subtitle: '助眠渐弱',
          icon: Icons.bedtime_rounded,
          colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
        ),
        MusicCategoryTile(
          id: 'scene_drive',
          label: '驾车巡航',
          subtitle: '公路低音',
          icon: Icons.directions_car_filled_rounded,
          colors: [Color(0xFF0284C7), Color(0xFF2563EB)],
        ),
        MusicCategoryTile(
          id: 'scene_coffee',
          label: '咖啡午后',
          subtitle: '慵懒爵士',
          icon: Icons.coffee_rounded,
          colors: [Color(0xFFB45309), Color(0xFFD97706)],
        ),
      ],
    ),
    MusicCategoryGroup(
      id: 'genre',
      title: '曲风流派',
      subtitle: '多维度流派精准切片',
      tiles: [
        MusicCategoryTile(
          id: 'genre_cpop',
          label: '华语流行',
          subtitle: '经典与新声',
          icon: Icons.music_note_rounded,
          colors: [Color(0xFF059669), Color(0xFF34D399)],
        ),
        MusicCategoryTile(
          id: 'genre_rock',
          label: '独立摇滚',
          subtitle: '乐队现场感',
          icon: Icons.graphic_eq_rounded,
          colors: [Color(0xFFE11D48), Color(0xFFFB7185)],
        ),
        MusicCategoryTile(
          id: 'genre_rnb',
          label: '都市 R&B',
          subtitle: '丝滑转音',
          icon: Icons.headphones_rounded,
          colors: [Color(0xFF7C3AED), Color(0xFFA78BFA)],
        ),
        MusicCategoryTile(
          id: 'genre_edm',
          label: '蒸汽电子',
          subtitle: 'Synthwave',
          icon: Icons.bolt_rounded,
          colors: [Color(0xFF0891B2), Color(0xFF22D3EE)],
        ),
        MusicCategoryTile(
          id: 'genre_folk',
          label: '国风民谣',
          subtitle: '诗意弦音',
          icon: Icons.spa_rounded,
          colors: [Color(0xFF0D9488), Color(0xFF2DD4BF)],
        ),
        MusicCategoryTile(
          id: 'genre_acg',
          label: '动漫 ACG',
          subtitle: '燃向原声',
          icon: Icons.auto_awesome_rounded,
          colors: [Color(0xFFDB2777), Color(0xFFF472B6)],
        ),
      ],
    ),
    MusicCategoryGroup(
      id: 'audiophile',
      title: '发烧声学专区',
      subtitle: '专为无损与高解析设备定制',
      tiles: [
        MusicCategoryTile(
          id: 'audio_hires',
          label: '24bit 母带',
          subtitle: '96/192kHz',
          icon: Icons.high_quality_rounded,
          colors: [Color(0xFFD97706), Color(0xFFF59E0B)],
        ),
        MusicCategoryTile(
          id: 'audio_flac',
          label: '无损 FLAC 馆',
          subtitle: 'CD 级源码',
          icon: Icons.album_rounded,
          colors: [Color(0xFF00C83C), Color(0xFF10B981)],
        ),
        MusicCategoryTile(
          id: 'audio_spatial',
          label: '空间环绕声',
          subtitle: '全景声场',
          icon: Icons.surround_sound_rounded,
          colors: [Color(0xFF2563EB), Color(0xFF38BDF8)],
        ),
        MusicCategoryTile(
          id: 'audio_vocal',
          label: '人声毒药',
          subtitle: '近场试音',
          icon: Icons.mic_rounded,
          colors: [Color(0xFF9333EA), Color(0xFFC084FC)],
        ),
      ],
    ),
  ];
}
