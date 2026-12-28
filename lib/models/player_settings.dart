import 'package:material_ui/material_ui.dart';

import 'gitee_service_models.dart';
import 'mock_music_data.dart';

/// 播放页左下/右下陪伴 IP 角色性别类型
enum IpCharacterRole {
  boy('男孩角色', '温暖少年 · 轻快聆听'),
  girl('女孩角色', '治愈少女 · 灵动相伴');

  const IpCharacterRole(this.label, this.subtitle);

  final String label;
  final String subtitle;

  static IpCharacterRole fromName(String? name) {
    for (final v in IpCharacterRole.values) {
      if (v.name == name) return v;
    }
    return IpCharacterRole.boy;
  }
}

/// 应用视觉主题强调色预设
enum AppThemePreset {
  freshGreen('享乐翠绿', '默认自然绿调', Color(0xFF00C83C)),
  forestPine('森野青松', '沉稳护眼深绿', Color(0xFF0F9D58)),
  skyLake('晴空湖蓝', '清透水润微蓝', Color(0xFF0EA5E9)),
  warmAmber('暖阳琥珀', '温润黑胶暖调', Color(0xFFF59E0B)),
  mistViolet('柔雾紫藤', '夜听微醺柔紫', Color(0xFF8B5CF6));

  const AppThemePreset(this.label, this.subtitle, this.accentColor);

  final String label;
  final String subtitle;
  final Color accentColor;

  static AppThemePreset fromName(String? name) {
    for (final v in AppThemePreset.values) {
      if (v.name == name) return v;
    }
    return AppThemePreset.freshGreen;
  }
}

/// 曲库源类型：公网服务器 / 局域网 NAS / 本地存储路径
enum LibrarySourceType {
  publicServer('公网服务器', 'IP / 域名远程直连'),
  lanNas('局域网 NAS', '内网高速无损挂载'),
  localPath('本地路径', '设备本地无损曲库');

  const LibrarySourceType(this.label, this.subtitle);

  final String label;
  final String subtitle;
}

/// 曲库连接状态
enum SourceConnectionStatus {
  idle('未检测'),
  checking('连接测试中...'),
  connected('已连接'),
  error('连接异常');

  const SourceConnectionStatus(this.label);
  final String label;
}

/// 歌曲曲库源配置模型
class LibrarySource {
  LibrarySource({
    required this.id,
    required this.name,
    required this.type,
    required this.protocol,
    required this.hostOrPath,
    this.port,
    this.remotePath = '/',
    this.username = '',
    this.passwordOrToken = '',
    this.useTls = true,
    this.scanSubfolders = true,
    this.ignoreShortAudio = true,
    this.enabled = true,
    this.trackCount = 0,
    this.latencyMs,
    this.status = SourceConnectionStatus.idle,
  });

  final String id;
  final String name;
  final LibrarySourceType type;

  /// 公网支持：WebDAV / Navidrome / Subsonic / Jellyfin / Emby
  /// 局域网 NAS 支持：SMB3 / SMB2 / WebDAV / NFS / DLNA
  /// 本地支持：Local FS
  final String protocol;

  /// 公网 IP/域名、NAS 局域网 IP/主机名、或本地目录绝对路径
  final String hostOrPath;
  final int? port;
  final String remotePath;
  final String username;
  final String passwordOrToken;
  final bool useTls;
  final bool scanSubfolders;
  final bool ignoreShortAudio;
  bool enabled;
  int trackCount;
  int? latencyMs;
  SourceConnectionStatus status;

  String get displayEndpoint {
    switch (type) {
      case LibrarySourceType.localPath:
        return hostOrPath;
      case LibrarySourceType.publicServer:
        final scheme = useTls ? 'https' : 'http';
        final portStr = port != null ? ':$port' : '';
        return '$scheme://$hostOrPath$portStr$remotePath';
      case LibrarySourceType.lanNas:
        final portStr = port != null ? ':$port' : '';
        return '${protocol.toLowerCase()}://$hostOrPath$portStr$remotePath';
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'protocol': protocol,
    'hostOrPath': hostOrPath,
    'port': port,
    'remotePath': remotePath,
    'username': username,
    'passwordOrToken': passwordOrToken,
    'useTls': useTls,
    'scanSubfolders': scanSubfolders,
    'ignoreShortAudio': ignoreShortAudio,
    'enabled': enabled,
    'trackCount': trackCount,
    'latencyMs': latencyMs,
    'status': status.name,
  };

  factory LibrarySource.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String?;
    final statusName = json['status'] as String?;
    return LibrarySource(
      id:
          (json['id'] as String?) ??
          'src_${DateTime.now().millisecondsSinceEpoch}',
      name: (json['name'] as String?) ?? '未命名曲库',
      type: LibrarySourceType.values.firstWhere(
        (e) => e.name == typeName,
        orElse: () => LibrarySourceType.localPath,
      ),
      protocol: (json['protocol'] as String?) ?? 'Local FS',
      hostOrPath: (json['hostOrPath'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt(),
      remotePath: (json['remotePath'] as String?) ?? '/',
      username: (json['username'] as String?) ?? '',
      passwordOrToken: (json['passwordOrToken'] as String?) ?? '',
      useTls: (json['useTls'] as bool?) ?? true,
      scanSubfolders: (json['scanSubfolders'] as bool?) ?? true,
      ignoreShortAudio: (json['ignoreShortAudio'] as bool?) ?? true,
      enabled: (json['enabled'] as bool?) ?? true,
      trackCount: (json['trackCount'] as num?)?.toInt() ?? 0,
      latencyMs: (json['latencyMs'] as num?)?.toInt(),
      status: SourceConnectionStatus.values.firstWhere(
        (e) => e.name == statusName,
        orElse: () => SourceConnectionStatus.idle,
      ),
    );
  }
}

/// 第三方主流音乐平台账号与曲库导入状态
class ThirdPartyPlatform {
  ThirdPartyPlatform({
    required this.id,
    required this.name,
    required this.englishName,
    required this.brandColor,
    required this.supportedMethods,
    this.isConnected = false,
    this.accountHint = '',
    this.importedCount = 0,
    this.lastSyncLabel = '未导入',
    this.authCookie = '',
    this.authUserId = '',
    this.authToken = '',
    this.authNickname = '',
  });

  final String id;
  final String name;
  final String englishName;
  final Color brandColor;
  final List<String> supportedMethods;
  bool isConnected;
  String accountHint;
  int importedCount;
  String lastSyncLabel;
  String authCookie;
  String authUserId;
  String authToken;
  String authNickname;

  bool get hasLoginSession =>
      authCookie.trim().isNotEmpty || authToken.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'englishName': englishName,
    'brandColor': brandColor.toARGB32(),
    'supportedMethods': supportedMethods,
    'isConnected': isConnected,
    'accountHint': accountHint,
    'importedCount': importedCount,
    'lastSyncLabel': lastSyncLabel,
    'authCookie': authCookie,
    'authUserId': authUserId,
    'authToken': authToken,
    'authNickname': authNickname,
  };

  factory ThirdPartyPlatform.fromJson(Map<String, dynamic> json) =>
      ThirdPartyPlatform(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        englishName: (json['englishName'] as String?) ?? '',
        brandColor: Color((json['brandColor'] as num?)?.toInt() ?? 0xFF00C83C),
        supportedMethods:
            (json['supportedMethods'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
        isConnected: (json['isConnected'] as bool?) ?? false,
        accountHint: (json['accountHint'] as String?) ?? '',
        importedCount: (json['importedCount'] as num?)?.toInt() ?? 0,
        lastSyncLabel: (json['lastSyncLabel'] as String?) ?? '未导入',
        authCookie: (json['authCookie'] as String?) ?? '',
        authUserId: (json['authUserId'] as String?) ?? '',
        authToken: (json['authToken'] as String?) ?? '',
        authNickname: (json['authNickname'] as String?) ?? '',
      );
}

/// 歌词在线自动适配配置
class LyricsAdaptConfig {
  LyricsAdaptConfig({
    this.autoAdaptEnabled = true,
    this.preferEmbeddedFirst = true,
    this.enableBilingualTranslation = true,
    this.enableWordByWordTiming = true,
    this.cacheToLocal = true,
    this.offsetSeconds = 0.0,
    List<String>? enabledSources,
  }) : enabledSources =
           enabledSources ??
           ['内嵌标签 (ID3/FLAC)', '本地同名 .lrc', '网易云歌词库', 'QQ音乐歌词库', 'LRCLIB 开源库'];

  static const List<String> allAvailableSources = [
    '内嵌标签 (ID3/FLAC)',
    '本地同名 .lrc',
    '网易云歌词库',
    'QQ音乐歌词库',
    '酷狗 KRC 词库',
    'LRCLIB 开源库',
  ];

  bool autoAdaptEnabled;
  bool preferEmbeddedFirst;
  bool enableBilingualTranslation;
  bool enableWordByWordTiming;
  bool cacheToLocal;

  /// 歌词时间轴全局偏移（秒），范围 -2.0 ~ +2.0，实时作用于主播放器歌词匹配
  double offsetSeconds;
  List<String> enabledSources;

  Map<String, dynamic> toJson() => {
    'autoAdaptEnabled': autoAdaptEnabled,
    'preferEmbeddedFirst': preferEmbeddedFirst,
    'enableBilingualTranslation': enableBilingualTranslation,
    'enableWordByWordTiming': enableWordByWordTiming,
    'cacheToLocal': cacheToLocal,
    'offsetSeconds': offsetSeconds,
    'enabledSources': enabledSources,
  };

  factory LyricsAdaptConfig.fromJson(Map<String, dynamic> json) =>
      LyricsAdaptConfig(
        autoAdaptEnabled: (json['autoAdaptEnabled'] as bool?) ?? true,
        preferEmbeddedFirst: (json['preferEmbeddedFirst'] as bool?) ?? true,
        enableBilingualTranslation:
            (json['enableBilingualTranslation'] as bool?) ?? true,
        enableWordByWordTiming:
            (json['enableWordByWordTiming'] as bool?) ?? true,
        cacheToLocal: (json['cacheToLocal'] as bool?) ?? true,
        offsetSeconds: (json['offsetSeconds'] as num?)?.toDouble() ?? 0.0,
        enabledSources: (json['enabledSources'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(),
      );
}

/// 音频输出采样率模式
enum OutputSampleRateMode {
  adaptive('自适应源码直通', '按音源原生采样率输出，避免二次重采样'),
  hz48('48 kHz 标准', '通用系统混音器输出'),
  hz96('96 kHz 高解析', 'Hi-Res 高采样率输出'),
  hz192('192 kHz 母带级', '发烧级外置 DAC 推荐');

  const OutputSampleRateMode(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

/// 专业音频引擎与默认播放音质设置
class AudioEngineConfig {
  AudioEngineConfig({
    this.defaultQuality = AudioQuality.standard,
    this.wifiOnlyLossless = false,
    this.usbDacDirectMode = true,
    this.gaplessPlayback = true,
    this.replayGainEnabled = false,
    this.sampleRateMode = OutputSampleRateMode.adaptive,
    this.standardDefaultMigrated = true,
  });

  AudioQuality defaultQuality;
  bool wifiOnlyLossless;
  bool usbDacDirectMode;
  bool gaplessPlayback;
  bool replayGainEnabled;
  OutputSampleRateMode sampleRateMode;
  bool standardDefaultMigrated;

  Map<String, dynamic> toJson() => {
    'defaultQuality': defaultQuality.name,
    'wifiOnlyLossless': wifiOnlyLossless,
    'usbDacDirectMode': usbDacDirectMode,
    'gaplessPlayback': gaplessPlayback,
    'replayGainEnabled': replayGainEnabled,
    'sampleRateMode': sampleRateMode.name,
    'standardDefaultMigrated': true,
  };

  factory AudioEngineConfig.fromJson(Map<String, dynamic> json) {
    // 旧版本默认音质是 hiRes 且持久化后未标记用户手动改过：做一次默认迁移为标准音质；
    // 迁移标记落盘后，用户后续手动选 Hi-Res 不会被反复覆盖。
    final migrated = json['standardDefaultMigrated'] as bool? ?? false;
    final rawQuality = json['defaultQuality'] as String?;
    final effectiveQuality =
        (!migrated && (rawQuality == null || rawQuality == 'hiRes'))
        ? AudioQuality.standard
        : AudioQuality.fromName(rawQuality);
    return AudioEngineConfig(
      defaultQuality: effectiveQuality,
      wifiOnlyLossless: (json['wifiOnlyLossless'] as bool?) ?? false,
      usbDacDirectMode: (json['usbDacDirectMode'] as bool?) ?? true,
      gaplessPlayback: (json['gaplessPlayback'] as bool?) ?? true,
      replayGainEnabled: (json['replayGainEnabled'] as bool?) ?? false,
      sampleRateMode: OutputSampleRateMode.values.firstWhere(
        (e) => e.name == json['sampleRateMode'],
        orElse: () => OutputSampleRateMode.adaptive,
      ),
      standardDefaultMigrated: true,
    );
  }
}

/// 单条下载任务状态
enum DownloadStatus {
  downloading('下载中'),
  completed('已完成'),
  paused('已暂停');

  const DownloadStatus(this.label);
  final String label;
}

class DownloadTask {
  DownloadTask({
    required this.id,
    required this.title,
    required this.artist,
    required this.formatSpec,
    required this.fileSizeLabel,
    this.progress = 0.0,
    this.status = DownloadStatus.downloading,
  });

  final String id;
  final String title;
  final String artist;
  final String formatSpec;
  final String fileSizeLabel;
  double progress;
  DownloadStatus status;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'formatSpec': formatSpec,
    'fileSizeLabel': fileSizeLabel,
    'progress': progress,
    'status': status.name,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) => DownloadTask(
    id: (json['id'] as String?) ?? '',
    title: (json['title'] as String?) ?? '',
    artist: (json['artist'] as String?) ?? '',
    formatSpec: (json['formatSpec'] as String?) ?? '',
    fileSizeLabel: (json['fileSizeLabel'] as String?) ?? '',
    progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
    status: DownloadStatus.values.firstWhere(
      (e) => e.name == json['status'],
      orElse: () => DownloadStatus.completed,
    ),
  );
}

/// 下载管理配置
class DownloadConfig {
  DownloadConfig({
    this.saveDirectory = '/storage/emulated/0/Music/XiangYue/Downloads',
    this.downloadQuality = AudioQuality.hiRes,
    this.maxConcurrent = 3,
    this.wifiOnlyDownload = true,
    this.embedCoverAndLyrics = true,
    this.alwaysAskDownloadPath = true,
    List<DownloadTask>? tasks,
  }) : tasks = tasks ?? [];

  String saveDirectory;
  AudioQuality downloadQuality;
  int maxConcurrent;
  bool wifiOnlyDownload;
  bool embedCoverAndLyrics;

  /// 是否在每次点击下载时弹窗提醒选择目录与音质（设为永久生效后关闭，可在设置中重新开启）
  bool alwaysAskDownloadPath;
  final List<DownloadTask> tasks;

  Map<String, dynamic> toJson() => {
    'saveDirectory': saveDirectory,
    'downloadQuality': downloadQuality.name,
    'maxConcurrent': maxConcurrent,
    'wifiOnlyDownload': wifiOnlyDownload,
    'embedCoverAndLyrics': embedCoverAndLyrics,
    'alwaysAskDownloadPath': alwaysAskDownloadPath,
    'tasks': tasks.map((t) => t.toJson()).toList(),
  };

  factory DownloadConfig.fromJson(Map<String, dynamic> json) => DownloadConfig(
    saveDirectory:
        (json['saveDirectory'] as String?) ??
        '/storage/emulated/0/Music/XiangYue/Downloads',
    downloadQuality: AudioQuality.fromName(json['downloadQuality'] as String?),
    maxConcurrent: (json['maxConcurrent'] as num?)?.toInt() ?? 3,
    wifiOnlyDownload: (json['wifiOnlyDownload'] as bool?) ?? true,
    embedCoverAndLyrics: (json['embedCoverAndLyrics'] as bool?) ?? true,
    alwaysAskDownloadPath: (json['alwaysAskDownloadPath'] as bool?) ?? true,
    tasks: (json['tasks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(DownloadTask.fromJson)
        .toList(),
  );
}

/// 用户自定义歌单模型
class CustomPlaylist {
  CustomPlaylist({
    required this.id,
    required this.name,
    this.description = '',
    List<SongInfo>? tracks,
  }) : tracks = tracks ?? [];

  final String id;
  String name;
  String description;
  final List<SongInfo> tracks;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'tracks': tracks.map((t) => t.toJson()).toList(),
  };

  factory CustomPlaylist.fromJson(Map<String, dynamic> json) => CustomPlaylist(
    id: (json['id'] as String?) ?? '',
    name: (json['name'] as String?) ?? '自定义歌单',
    description: (json['description'] as String?) ?? '',
    tracks: (json['tracks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SongInfo.fromJson)
        .toList(),
  );
}

/// 在线自定义音源仓库连接配置（支持用户自由修改与新增，支持国内加速镜像）
class AudioSourceRepoConfig {
  AudioSourceRepoConfig({
    required this.id,
    required this.name,
    required this.url,
    this.isDefault = false,
    List<String>? mirrorUrls,
  }) : mirrorUrls = mirrorUrls ?? const [];

  final String id;
  String name;
  String url;
  final bool isDefault;
  final List<String> mirrorUrls;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'isDefault': isDefault,
    if (mirrorUrls.isNotEmpty) 'mirrorUrls': mirrorUrls,
  };

  factory AudioSourceRepoConfig.fromJson(Map<String, dynamic> json) =>
      AudioSourceRepoConfig(
        id:
            (json['id'] as String?) ??
            'repo_${DateTime.now().millisecondsSinceEpoch}',
        name: (json['name'] as String?) ?? '自定义音源库',
        url: (json['url'] as String?) ?? '',
        isDefault: (json['isDefault'] as bool?) ?? false,
        mirrorUrls: (json['mirrorUrls'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList(),
      );
}

/// 自定义 JS 音源脚本模型（兼容洛雪 LX Music & MusicFree 插件）
class CustomAudioSource {
  CustomAudioSource({
    required this.id,
    required this.name,
    this.version = '1.0.0',
    this.author = '',
    this.description = '',
    this.sourceUrl = '',
    this.scriptType = 'lx',
    List<String>? supportedPlatforms,
    List<String>? supportedQualities,
    required this.rawScript,
    this.enabled = true,
    this.lastTestStatus = '未测试',
    this.isInvalid = false,
    this.avgLatencyMs,
    this.isBuiltInRepoOrigin = false,
  }) : supportedPlatforms =
           supportedPlatforms ?? const ['wy', 'tx', 'kg', 'kw'],
       supportedQualities =
           supportedQualities ?? const ['128k', '320k', 'flac', 'flac24bit'];

  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final String sourceUrl;

  /// 'lx' (洛雪 globalThis.lx) 或 'musicfree' (CommonJS module.exports)
  final String scriptType;
  final List<String> supportedPlatforms;
  final List<String> supportedQualities;
  final String rawScript;
  bool enabled;
  String lastTestStatus;
  bool isInvalid;
  int? avgLatencyMs;
  bool isBuiltInRepoOrigin;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'author': author,
    'description': description,
    'sourceUrl': sourceUrl,
    'scriptType': scriptType,
    'supportedPlatforms': supportedPlatforms,
    'supportedQualities': supportedQualities,
    'rawScript': rawScript,
    'enabled': enabled,
    'lastTestStatus': lastTestStatus,
    'isInvalid': isInvalid,
    if (avgLatencyMs != null) 'avgLatencyMs': avgLatencyMs,
    'isBuiltInRepoOrigin': isBuiltInRepoOrigin,
  };

  factory CustomAudioSource.fromJson(Map<String, dynamic> json) =>
      CustomAudioSource(
        id:
            (json['id'] as String?) ??
            'js_${DateTime.now().millisecondsSinceEpoch}',
        name: (json['name'] as String?) ?? '自定义 JS 音源',
        version: (json['version'] as String?) ?? '1.0.0',
        author: (json['author'] as String?) ?? '',
        description: (json['description'] as String?) ?? '',
        sourceUrl: (json['sourceUrl'] as String?) ?? '',
        scriptType: (json['scriptType'] as String?) ?? 'lx',
        supportedPlatforms: (json['supportedPlatforms'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(),
        supportedQualities: (json['supportedQualities'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(),
        rawScript: (json['rawScript'] as String?) ?? '',
        enabled: (json['enabled'] as bool?) ?? true,
        lastTestStatus: (json['lastTestStatus'] as String?) ?? '未测试',
        isInvalid: (json['isInvalid'] as bool?) ?? false,
        avgLatencyMs: (json['avgLatencyMs'] as num?)?.toInt(),
        isBuiltInRepoOrigin: (json['isBuiltInRepoOrigin'] as bool?) ?? false,
      );
}

/// 《享乐》全局专业设置总模型
class PlayerSettings {
  PlayerSettings({
    List<LibrarySource>? librarySources,
    List<ThirdPartyPlatform>? platforms,
    LyricsAdaptConfig? lyrics,
    AudioEngineConfig? audio,
    DownloadConfig? download,
    GiteeConfig? gitee,
    List<CustomPlaylist>? customPlaylists,
    List<CustomAudioSource>? customSources,
    List<AudioSourceRepoConfig>? sourceRepos,
    List<String>? deletedBuiltInRepoIds,
    List<String>? invalidSourceUrls,
    this.isBottomLayoutMirrored = false,
    this.useCoverAsBackground = true,
    this.characterRole = IpCharacterRole.boy,
    this.themePreset = AppThemePreset.freshGreen,
    this.globalFixedThemeEnabled = false,
    this.hasRunInitialSourceAutoSetup = false,
    this.enableBubbleAnimation = true,
    String activeLibraryKey = 'src:src_local_default',
    List<String>? activeLibraryKeys,
    this.playlistMultiCombineMode = true,
    List<String>? playlistHiddenLabelKeys,
    List<String>? playlistShownLabelKeys,
  }) : librarySources = librarySources ?? _defaultSources(),
       platforms = platforms ?? _defaultPlatforms(),
       lyrics = lyrics ?? LyricsAdaptConfig(),
       audio = audio ?? AudioEngineConfig(),
       download = download ?? DownloadConfig(),
       gitee = gitee ?? GiteeConfig(),
       customPlaylists = customPlaylists ?? [],
       customSources = customSources ?? [],
       sourceRepos = sourceRepos ?? _defaultSourceRepos(),
       deletedBuiltInRepoIds = deletedBuiltInRepoIds ?? [],
       invalidSourceUrls = invalidSourceUrls ?? [],
       activeLibraryKeys = _normalizeKeys(
         activeLibraryKeys,
         fallback: activeLibraryKey,
       ),
       playlistHiddenLabelKeys = List<String>.from(
         playlistHiddenLabelKeys ?? const [],
       ),
       playlistShownLabelKeys = List<String>.from(
         playlistShownLabelKeys ?? const [],
       );

  final List<LibrarySource> librarySources;
  final List<ThirdPartyPlatform> platforms;
  final LyricsAdaptConfig lyrics;
  final AudioEngineConfig audio;
  final DownloadConfig download;
  final GiteeConfig gitee;
  final List<CustomPlaylist> customPlaylists;
  final List<CustomAudioSource> customSources;
  final List<AudioSourceRepoConfig> sourceRepos;
  final List<String> deletedBuiltInRepoIds;
  final List<String> invalidSourceUrls;
  bool isBottomLayoutMirrored;
  bool useCoverAsBackground;
  IpCharacterRole characterRole;
  AppThemePreset themePreset;

  /// 全局统一主题聚合开关（默认关闭：播放页、侧滑栏与音乐气泡随歌曲情绪自动换色；开启后全局统一采用所选固定主题配色）
  bool globalFixedThemeEnabled;

  /// 是否已执行过首次启动最优多平台音源自动检测下载
  bool hasRunInitialSourceAutoSetup;
  bool enableBubbleAnimation;

  /// 当前正在组合/显示的一个或多个曲库/歌单标识列表（支持单选或多库组合）：
  /// - `fav`：收藏夹（我喜欢的音乐）
  /// - `pl:<playlistId>`：用户自定义歌单
  /// - `plat:<platformId>`：第三方音乐平台导入曲库（酷狗 / QQ / 网易云 / 汽水 / 酷我）
  /// - `src:<sourceId>`：本地路径 / 局域网 NAS / 公网服务器曲库源
  final List<String> activeLibraryKeys;

  /// 播放列表顶部胶囊点击模式：`true` 为多选叠加组合，`false` 为单选排他切换
  bool playlistMultiCombineMode;

  /// 在播放列表标签栏被「假删除」/ 取消勾选的标签 key（只隐藏标签位置显示，绝不删除歌曲数据）
  final List<String> playlistHiddenLabelKeys;

  /// 用户显式勾选要在标签栏显示、但其默认规则不在默认显示集合内的标签 key
  final List<String> playlistShownLabelKeys;

  static List<String> _normalizeKeys(
    List<String>? keys, {
    required String fallback,
  }) {
    final seen = <String>{};
    final out = <String>[];
    if (keys != null) {
      for (final raw in keys) {
        final k = raw.trim();
        if (k.isNotEmpty && seen.add(k)) out.add(k);
      }
    }
    if (out.isEmpty && fallback.trim().isNotEmpty) {
      out.add(fallback.trim());
    }
    return out;
  }

  /// 主曲库标识（兼容单曲库读取；赋新值时切换为仅该单一曲库）
  String get activeLibraryKey => activeLibraryKeys.isNotEmpty
      ? activeLibraryKeys.first
      : 'src:src_local_default';

  set activeLibraryKey(String value) {
    activeLibraryKeys
      ..clear()
      ..add(value);
  }

  bool isLibraryKeySelected(String key) => activeLibraryKeys.contains(key);

  /// 判断当前是否仅选中了本地路径曲库
  bool get isActiveLibraryLocal {
    if (activeLibraryKeys.isEmpty) return false;
    for (final key in activeLibraryKeys) {
      if (!key.startsWith('src:')) return false;
      final sid = key.substring(4);
      final src = librarySources.where((s) => s.id == sid).firstOrNull;
      if (src == null || src.type != LibrarySourceType.localPath) return false;
    }
    return true;
  }

  /// 判断播放列表中的某首歌曲是否需要显示「未下载到本地」提示（本地曲库曲目未落盘时提示，远程/平台曲目不提示）
  bool shouldShowLocalUndownloadedFor(SongInfo song) {
    if (!song.isUndownloadedForLocalLibrary) return false;
    if (isActiveLibraryLocal) return true;
    final sid = song.sourceId;
    if (sid != null && activeLibraryKeys.contains('src:$sid')) {
      final src = librarySources.where((s) => s.id == sid).firstOrNull;
      return src != null && src.type == LibrarySourceType.localPath;
    }
    return false;
  }

  /// 返回单个曲库/歌单 key 的简短可读名称
  String describeLibraryKeyName(String key) {
    if (key == 'temp_queue') return '临时播放歌单';
    if (key == 'fav') return '收藏夹';
    if (key == 'custom:all') return '我的歌单';
    if (key.startsWith('psub:')) {
      final rest = key.substring(5);
      final sep = rest.indexOf(':');
      if (sep > 0) {
        final pid = rest.substring(0, sep);
        var label = rest.substring(sep + 1);
        try {
          label = Uri.decodeComponent(label);
        } catch (_) {}
        String pname = '平台曲库';
        for (final p in platforms) {
          if (p.id == pid) pname = p.name;
        }
        return '$pname · $label';
      }
    }
    if (key.startsWith('pl:')) {
      final id = key.substring(3);
      for (final pl in customPlaylists) {
        if (pl.id == id) return pl.name;
      }
      return '自定义歌单';
    }
    if (key.startsWith('plat:')) {
      final id = key.substring(5);
      for (final p in platforms) {
        if (p.id == id) return p.name;
      }
      return '平台曲库';
    }
    if (key.startsWith('src:')) {
      final id = key.substring(4);
      for (final s in librarySources) {
        if (s.id == id) return s.name;
      }
    }
    return '曲库';
  }

  /// 已被淘汰的失效/低质内置音源库 ID（老版本升级时自动清理，保留用户自定义源）
  static const Set<String> _deprecatedBuiltInRepoIds = {
    'repo_lx_official_list',
    'repo_mf_imwzh',
    'repo_mf_maotoumao_gitee',
  };

  static List<AudioSourceRepoConfig> _defaultSourceRepos() => [
    AudioSourceRepoConfig(
      id: 'repo_lx_77f77',
      name: '洛雪优质无损源 (77f77)',
      url: 'https://77f77.48364836.xyz/lx/?dir=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F',
      isDefault: true,
    ),
    AudioSourceRepoConfig(
      id: 'repo_lx_pdone',
      name: '洛雪全网聚合源 (pdone)',
      url: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/README.md',
      isDefault: true,
      mirrorUrls: const [
        'https://ghfast.top/https://raw.githubusercontent.com/pdone/lx-music-source/main/README.md',
        'https://raw.githubusercontent.com/pdone/lx-music-source/main/README.md',
      ],
    ),
    AudioSourceRepoConfig(
      id: 'repo_mf_hebijunge',
      name: 'MusicFree 全平台精选源 (hebijunge)',
      url: 'https://hebijunge.github.io/musicfree-plugins/plugins.json',
      isDefault: true,
      mirrorUrls: const [
        'https://ghfast.top/https://raw.githubusercontent.com/hebijunge/musicfree-plugins/main/plugins.json',
        'https://gh-proxy.com/https://raw.githubusercontent.com/hebijunge/musicfree-plugins/main/plugins.json',
      ],
    ),
    AudioSourceRepoConfig(
      id: 'repo_mf_nairocy',
      name: 'MusicFree 聚合源 (nairocy)',
      url: 'https://music.nairocy.com/down',
      isDefault: true,
    ),
  ];

  Map<String, dynamic> toJson() => {
    'librarySources': librarySources.map((s) => s.toJson()).toList(),
    'platforms': platforms.map((p) => p.toJson()).toList(),
    'lyrics': lyrics.toJson(),
    'audio': audio.toJson(),
    'download': download.toJson(),
    'gitee': gitee.toJson(),
    'customPlaylists': customPlaylists.map((p) => p.toJson()).toList(),
    'customSources': customSources.map((c) => c.toJson()).toList(),
    'sourceRepos': sourceRepos.map((r) => r.toJson()).toList(),
    'deletedBuiltInRepoIds': deletedBuiltInRepoIds,
    'invalidSourceUrls': invalidSourceUrls,
    'isBottomLayoutMirrored': isBottomLayoutMirrored,
    'useCoverAsBackground': useCoverAsBackground,
    'characterRole': characterRole.name,
    'themePreset': themePreset.name,
    'globalFixedThemeEnabled': globalFixedThemeEnabled,
    'hasRunInitialSourceAutoSetup': hasRunInitialSourceAutoSetup,
    'enableBubbleAnimation': enableBubbleAnimation,
    'activeLibraryKey': activeLibraryKey,
    'activeLibraryKeys': activeLibraryKeys,
    'playlistMultiCombineMode': playlistMultiCombineMode,
    'playlistHiddenLabelKeys': playlistHiddenLabelKeys,
    'playlistShownLabelKeys': playlistShownLabelKeys,
  };

  factory PlayerSettings.fromJson(Map<String, dynamic> json) {
    final rawSources = (json['librarySources'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(LibrarySource.fromJson)
        .toList();
    final rawPlatforms = (json['platforms'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ThirdPartyPlatform.fromJson)
        .toList();
    // 汽水音乐当前仅支持歌单分享链接解析导入
    for (int i = 0; i < rawPlatforms.length; i++) {
      if (rawPlatforms[i].id == 'qishui') {
        rawPlatforms[i] = ThirdPartyPlatform(
          id: rawPlatforms[i].id,
          name: rawPlatforms[i].name,
          englishName: rawPlatforms[i].englishName,
          brandColor: rawPlatforms[i].brandColor,
          supportedMethods: const ['歌单分享链接解析'],
          isConnected: rawPlatforms[i].isConnected,
          accountHint: rawPlatforms[i].accountHint,
          importedCount: rawPlatforms[i].importedCount,
          lastSyncLabel: rawPlatforms[i].lastSyncLabel,
        );
      }
    }
    final rawPlaylists = (json['customPlaylists'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(CustomPlaylist.fromJson)
        .toList();
    final rawCustomSources =
        (json['customSources'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CustomAudioSource.fromJson)
            .toList();
    final deletedRepoIds =
        (json['deletedBuiltInRepoIds'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
    final invalidUrls =
        (json['invalidSourceUrls'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
    final rawRepos = (json['sourceRepos'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AudioSourceRepoConfig.fromJson)
        .toList();
    // 自动剔除已淘汰的失效/低质内置源库，并按最新优选顺序合并内置源库（保留用户手动添加的源与主动删除记录）
    final filteredRawRepos = rawRepos
        .where((r) => !_deprecatedBuiltInRepoIds.contains(r.id))
        .toList();
    final List<AudioSourceRepoConfig>? mergedRepos;
    if (filteredRawRepos.isEmpty && deletedRepoIds.isEmpty) {
      mergedRepos = null;
    } else {
      final defaults = _defaultSourceRepos();
      final defaultById = {for (final d in defaults) d.id: d};
      final userCustomRepos = filteredRawRepos
          .where((r) => !defaultById.containsKey(r.id))
          .toList();
      final keptDefaults = <AudioSourceRepoConfig>[
        for (final def in defaults)
          if (!deletedRepoIds.contains(def.id)) def,
      ];
      mergedRepos = [...keptDefaults, ...userCustomRepos];
    }

    return PlayerSettings(
      librarySources: rawSources.isNotEmpty ? rawSources : null,
      platforms: rawPlatforms.isNotEmpty ? rawPlatforms : null,
      lyrics: json['lyrics'] is Map<String, dynamic>
          ? LyricsAdaptConfig.fromJson(json['lyrics'] as Map<String, dynamic>)
          : null,
      audio: json['audio'] is Map<String, dynamic>
          ? AudioEngineConfig.fromJson(json['audio'] as Map<String, dynamic>)
          : null,
      download: json['download'] is Map<String, dynamic>
          ? DownloadConfig.fromJson(json['download'] as Map<String, dynamic>)
          : null,
      gitee: json['gitee'] is Map<String, dynamic>
          ? GiteeConfig.fromJson(json['gitee'] as Map<String, dynamic>)
          : null,
      customPlaylists: rawPlaylists,
      customSources: rawCustomSources,
      sourceRepos: mergedRepos,
      deletedBuiltInRepoIds: deletedRepoIds,
      invalidSourceUrls: invalidUrls,
      isBottomLayoutMirrored:
          (json['isBottomLayoutMirrored'] as bool?) ?? false,
      useCoverAsBackground: (json['useCoverAsBackground'] as bool?) ?? true,
      characterRole: IpCharacterRole.fromName(json['characterRole'] as String?),
      themePreset: AppThemePreset.fromName(json['themePreset'] as String?),
      globalFixedThemeEnabled:
          (json['globalFixedThemeEnabled'] as bool?) ?? false,
      hasRunInitialSourceAutoSetup:
          (json['hasRunInitialSourceAutoSetup'] as bool?) ?? false,
      enableBubbleAnimation: (json['enableBubbleAnimation'] as bool?) ?? true,
      activeLibraryKey:
          (json['activeLibraryKey'] as String?)?.isNotEmpty == true
          ? (json['activeLibraryKey'] as String)
          : 'src:src_local_default',
      activeLibraryKeys: (json['activeLibraryKeys'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList(),
      playlistMultiCombineMode:
          (json['playlistMultiCombineMode'] as bool?) ?? true,
      playlistHiddenLabelKeys:
          (json['playlistHiddenLabelKeys'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList(),
      playlistShownLabelKeys: (json['playlistShownLabelKeys'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList(),
    );
  }

  static List<LibrarySource> _defaultSources() => [
    LibrarySource(
      id: 'src_local_default',
      name: '本机无损曲库',
      type: LibrarySourceType.localPath,
      protocol: 'Local FS',
      hostOrPath: '/storage/emulated/0/Music',
      enabled: true,
      trackCount: 0,
      status: SourceConnectionStatus.idle,
    ),
    LibrarySource(
      id: 'src_nas_sample',
      name: '家庭群晖 NAS (示例)',
      type: LibrarySourceType.lanNas,
      protocol: 'SMB3',
      hostOrPath: '192.168.5.10',
      port: 445,
      remotePath: '/Music/Lossless',
      username: 'media',
      enabled: false,
      trackCount: 0,
      status: SourceConnectionStatus.idle,
    ),
    LibrarySource(
      id: 'src_public_sample',
      name: '私有 Navidrome 曲库 (示例)',
      type: LibrarySourceType.publicServer,
      protocol: 'Navidrome / Subsonic',
      hostOrPath: 'music.example.com',
      port: 443,
      remotePath: '/rest',
      username: 'xiangyue',
      useTls: true,
      enabled: false,
      trackCount: 0,
      status: SourceConnectionStatus.idle,
    ),
  ];

  static List<ThirdPartyPlatform> _defaultPlatforms() => [
    ThirdPartyPlatform(
      id: 'netease',
      name: '网易云音乐',
      englishName: 'NetEase Cloud Music',
      brandColor: const Color(0xFFE60026),
      supportedMethods: ['账号 UID / 歌单链接', 'Cookie 授权凭证', '歌单 JSON/M3U8'],
    ),
    ThirdPartyPlatform(
      id: 'qqmusic',
      name: 'QQ音乐',
      englishName: 'QQ Music',
      brandColor: const Color(0xFF00C25E),
      supportedMethods: ['QQ号 / 歌单分享链接', 'Cookie 授权凭证', '歌单 JSON/M3U8'],
    ),
    ThirdPartyPlatform(
      id: 'kugou',
      name: '酷狗音乐',
      englishName: 'KuGou Music',
      brandColor: const Color(0xFF008CFF),
      supportedMethods: ['酷狗码 / 歌单链接', '账号授权 Token', '歌单 M3U8/CSV'],
    ),
    ThirdPartyPlatform(
      id: 'qishui',
      name: '汽水音乐',
      englishName: 'Qishui Music',
      brandColor: const Color(0xFF15C5CE),
      supportedMethods: ['歌单分享链接解析'],
    ),
    ThirdPartyPlatform(
      id: 'kuwo',
      name: '酷我音乐',
      englishName: 'KuWo Music',
      brandColor: const Color(0xFFFFA500),
      supportedMethods: ['账号 ID / 歌单链接', 'Cookie 授权凭证', '歌单 M3U8'],
    ),
  ];

  /// 根据平台构建模拟导入的示例无损曲目，便于导入后直接在《享乐》播放列表里试听验证
  static SongInfo buildImportedSampleSong(ThirdPartyPlatform platform) {
    final prefix = platform.name;
    return SongInfo(
      id: 'imported_${platform.id}_${DateTime.now().millisecondsSinceEpoch}',
      title: '$prefix精选 · 晨光漫步 (FLAC)',
      artist: '来自 $prefix 同步歌单',
      quality: AudioQuality.hiRes,
      duration: const Duration(minutes: 3, seconds: 56),
      initialPosition: Duration.zero,
      lyrics: [
        LyricLine(
          timestamp: const Duration(seconds: 0),
          text: '$prefix歌单同步 · 晨光漫步',
        ),
        const LyricLine(
          timestamp: Duration(seconds: 12),
          text: '已通过享乐无损引擎完成歌词在线自动适配',
        ),
        const LyricLine(
          timestamp: Duration(seconds: 26),
          text: '微风穿过城市的清晨带着清澈透明的光',
        ),
        const LyricLine(
          timestamp: Duration(seconds: 40),
          text: '每一个鼓点都在 24bit/96kHz 空间里舒展',
        ),
        const LyricLine(
          timestamp: Duration(seconds: 54),
          text: '把不同平台的珍藏旋律汇入同一片晴空',
        ),
        const LyricLine(
          timestamp: Duration(minutes: 1, seconds: 10),
          text: '云朵缓缓漂浮在耳机两侧柔和回响',
        ),
        const LyricLine(
          timestamp: Duration(minutes: 1, seconds: 26),
          text: '此刻只需要闭上眼睛享受纯粹的声音',
        ),
        const LyricLine(
          timestamp: Duration(minutes: 1, seconds: 44),
          text: '让无损乐章伴随整段旅程轻盈前行',
        ),
      ],
    );
  }
}
