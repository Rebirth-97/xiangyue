import 'dart:convert';
import 'dart:math' as math;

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
    this.desktopLyricsEnabled = false,
    this.desktopLyricsLocked = false,
    this.desktopLyricsFontSize = 18.0,
    this.desktopLyricsDualLine = true,
    this.desktopLyricsStyle = 'mv_dual',
    this.desktopLyricsLineCount = 2,
    this.desktopLyricsWidthPercent = 0.92,
    this.desktopLyricsHeightDp = 0.0,
    this.desktopLyricsHighlightColor = 0xFF3BF58A,
    this.desktopLyricsNormalColor = 0xFFE8F4FF,
    this.desktopLyricsBgColor = 0xFF102036,
    this.desktopLyricsBgOpacity = 0.78,
    this.playerLyricsCustomColorEnabled = false,
    this.playerLyricsHighlightColor = 0xFFFFFFFF,
    this.playerLyricsNormalColor = 0xFFE8F4FF,
    this.fullScreenLyricsBgMode = 'fish',
    this.bluetoothLyricsEnabled = false,
    this.slideLyricsInstantPlay = false,
    List<String>? enabledSources,
  }) : enabledSources =
           enabledSources ??
           [
             '内嵌标签 (ID3/FLAC)',
             '本地同名 .lrc',
             '网易云歌词库',
             'QQ音乐歌词库',
             '酷狗 KRC 词库',
             '酷我歌词库',
             'LRCLIB 开源库',
           ];

  static const List<String> allAvailableSources = [
    '内嵌标签 (ID3/FLAC)',
    '本地同名 .lrc',
    '网易云歌词库',
    'QQ音乐歌词库',
    '酷狗 KRC 词库',
    '酷我歌词库',
    'LRCLIB 开源库',
  ];

  bool autoAdaptEnabled;
  bool preferEmbeddedFirst;
  bool enableBilingualTranslation;
  bool enableWordByWordTiming;
  bool cacheToLocal;

  /// 歌词时间轴全局偏移（秒），范围 -2.0 ~ +2.0，实时作用于主播放器歌词匹配
  double offsetSeconds;
  bool desktopLyricsEnabled;
  bool desktopLyricsLocked;
  double desktopLyricsFontSize;
  bool desktopLyricsDualLine;

  /// 歌词显示样式：'player'（App 播放界面多行居中）| 'mv_dual'（电视 MV 左上/右下双行对角）
  String desktopLyricsStyle;

  /// App 播放界面样式下自定义显示行数（1~5 行）
  int desktopLyricsLineCount;

  /// 桌面悬浮歌词自定义宽度比例（0.55 ~ 1.0）与高度（0 表示自适应，72~280 dp 表示固定高度）
  double desktopLyricsWidthPercent;
  double desktopLyricsHeightDp;

  /// 歌词高亮与非高亮颜色（ARGB 32-bit int）
  int desktopLyricsHighlightColor;
  int desktopLyricsNormalColor;

  /// 桌面悬浮歌词背景色与背景不透明度（0.0 ~ 1.0）
  int desktopLyricsBgColor;
  double desktopLyricsBgOpacity;

  /// App 播放界面歌词独立配色（默认关闭，保留原封面智能自适应纯白/深墨蓝配色）
  bool playerLyricsCustomColorEnabled;
  int playerLyricsHighlightColor;
  int playerLyricsNormalColor;

  /// 完全桌面歌词模式背景特效：'fish'（养鱼模式）| 'aurora'（星河微光）| 'pure'（极简深邃）
  String fullScreenLyricsBgMode;

  bool bluetoothLyricsEnabled;

  /// 播放页歌词滑动实时播放开关：
  /// - 默认 `false`（保持长按歌词滑动预览进度，抬手后才开始播放该句进度）；
  /// - 开启 `true`（类似 QQ 音乐：滑动到哪一句歌词无需抬手直接即时跳转播放该句）。
  bool slideLyricsInstantPlay;
  List<String> enabledSources;

  Map<String, dynamic> toJson() => {
    'autoAdaptEnabled': autoAdaptEnabled,
    'preferEmbeddedFirst': preferEmbeddedFirst,
    'enableBilingualTranslation': enableBilingualTranslation,
    'enableWordByWordTiming': enableWordByWordTiming,
    'cacheToLocal': cacheToLocal,
    'offsetSeconds': offsetSeconds,
    'desktopLyricsEnabled': desktopLyricsEnabled,
    'desktopLyricsLocked': desktopLyricsLocked,
    'desktopLyricsFontSize': desktopLyricsFontSize,
    'desktopLyricsDualLine': desktopLyricsDualLine,
    'desktopLyricsStyle': desktopLyricsStyle,
    'desktopLyricsLineCount': desktopLyricsLineCount,
    'desktopLyricsWidthPercent': desktopLyricsWidthPercent,
    'desktopLyricsHeightDp': desktopLyricsHeightDp,
    'desktopLyricsHighlightColor': desktopLyricsHighlightColor,
    'desktopLyricsNormalColor': desktopLyricsNormalColor,
    'desktopLyricsBgColor': desktopLyricsBgColor,
    'desktopLyricsBgOpacity': desktopLyricsBgOpacity,
    'playerLyricsCustomColorEnabled': playerLyricsCustomColorEnabled,
    'playerLyricsHighlightColor': playerLyricsHighlightColor,
    'playerLyricsNormalColor': playerLyricsNormalColor,
    'fullScreenLyricsBgMode': fullScreenLyricsBgMode,
    'bluetoothLyricsEnabled': bluetoothLyricsEnabled,
    'slideLyricsInstantPlay': slideLyricsInstantPlay,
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
        desktopLyricsEnabled: (json['desktopLyricsEnabled'] as bool?) ?? false,
        desktopLyricsLocked: (json['desktopLyricsLocked'] as bool?) ?? false,
        desktopLyricsFontSize:
            ((json['desktopLyricsFontSize'] as num?)?.toDouble() ?? 18.0)
                .clamp(13.0, 28.0),
        desktopLyricsDualLine: (json['desktopLyricsDualLine'] as bool?) ?? true,
        desktopLyricsStyle:
            (json['desktopLyricsStyle'] as String?) == 'player'
                ? 'player'
                : 'mv_dual',
        desktopLyricsLineCount:
            ((json['desktopLyricsLineCount'] as num?)?.toInt() ?? 2)
                .clamp(1, 5),
        desktopLyricsWidthPercent:
            ((json['desktopLyricsWidthPercent'] as num?)?.toDouble() ?? 0.92)
                .clamp(0.55, 1.0),
        desktopLyricsHeightDp:
            ((json['desktopLyricsHeightDp'] as num?)?.toDouble() ?? 0.0)
                .clamp(0.0, 280.0),
        desktopLyricsHighlightColor:
            (json['desktopLyricsHighlightColor'] as num?)?.toInt() ??
                0xFF3BF58A,
        desktopLyricsNormalColor:
            (json['desktopLyricsNormalColor'] as num?)?.toInt() ?? 0xFFE8F4FF,
        desktopLyricsBgColor:
            (json['desktopLyricsBgColor'] as num?)?.toInt() ?? 0xFF102036,
        desktopLyricsBgOpacity:
            ((json['desktopLyricsBgOpacity'] as num?)?.toDouble() ?? 0.78)
                .clamp(0.0, 1.0),
        playerLyricsCustomColorEnabled:
            (json['playerLyricsCustomColorEnabled'] as bool?) ?? false,
        playerLyricsHighlightColor:
            (json['playerLyricsHighlightColor'] as num?)?.toInt() ?? 0xFFFFFFFF,
        playerLyricsNormalColor:
            (json['playerLyricsNormalColor'] as num?)?.toInt() ?? 0xFFE8F4FF,
        fullScreenLyricsBgMode:
            const {'fish', 'aurora', 'pure'}
                    .contains(json['fullScreenLyricsBgMode'])
                ? (json['fullScreenLyricsBgMode'] as String)
                : 'fish',
        bluetoothLyricsEnabled:
            (json['bluetoothLyricsEnabled'] as bool?) ?? false,
        slideLyricsInstantPlay:
            (json['slideLyricsInstantPlay'] as bool?) ?? false,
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

/// 4 段多段动态压缩（MBC）专业模式
enum MbcMode {
  off('关闭', '无压缩'),
  studioPunch('录音室弹性', '弹性'),
  vocalClarity('人声凝聚', '人声'),
  broadcast('电台饱满', '电台'),
  nightDynamic('深夜动态压缩', '夜听');

  const MbcMode(this.label, this.shortLabel);
  final String label;
  final String shortLabel;

  static MbcMode fromName(String? name) {
    for (final v in MbcMode.values) {
      if (v.name == name) return v;
    }
    return MbcMode.off;
  }
}

/// 空间混响声场预设（对应 Android PresetReverb）
enum ReverbRoomPreset {
  off('关闭', 0),
  smallRoom('小房间', 1),
  mediumRoom('录音棚', 2),
  largeHall('音乐厅', 3),
  plate('板式金属', 4),
  mediumHall('厅堂', 5),
  largeRoom('体育馆', 6);

  const ReverbRoomPreset(this.label, this.nativeCode);
  final String label;
  final int nativeCode;

  static ReverbRoomPreset fromName(String? name) {
    for (final v in ReverbRoomPreset.values) {
      if (v.name == name) return v;
    }
    return ReverbRoomPreset.off;
  }
}

/// 调音预设声学分类（用于调音台分类胶囊导航）
enum AudioFxPresetCategory {
  all('全部', '全系大师声学预设'),
  euphoricVocal('毒声人声', '颅内贴耳 · 唇齿呼吸'),
  flagshipGear('发烧名器', '传奇胆机 · 金砖哈曼'),
  spatialStage('空间声场', '脱塞厅堂 · 微醺耳语'),
  rhythmBass('律动低频', '深海下潜 · 燃曲现场');

  const AudioFxPresetCategory(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

/// 输出设备 / 耳机物理声底匹配（AutoEQ 补偿思想）
enum HeadphoneAcousticProfile {
  referenceFlat('通用原声', '不叠加额外器材物理补偿'),
  harmanIem('入耳有线塞', '哈曼 IE 靶向 · 柔化耳道 7.5kHz 驻波峰'),
  twsAnc('真无线降噪', '削减 TWS 中低频闷感并补足 12kHz+ 极高频空气'),
  balancedArmature('动铁高解析', '补足极低频氛围并柔化 6kHz 金属铁味齿音'),
  openBackOverEar('开放式大耳', '补偿开放式腔体 25~70Hz 极低频自然滚降'),
  phoneSpeaker('手机双扬外放', '保护 <40Hz 冲程、增强 110Hz 体感基频并抑制 3.5kHz 破音共振');

  const HeadphoneAcousticProfile(this.label, this.subtitle);
  final String label;
  final String subtitle;

  static HeadphoneAcousticProfile fromName(String? name) {
    for (final v in HeadphoneAcousticProfile.values) {
      if (v.name == name) return v;
    }
    return HeadphoneAcousticProfile.referenceFlat;
  }

  /// 对应 20 段母带频点的器材声学补偿曲线（dB）
  List<double> get compensation20 => switch (this) {
    HeadphoneAcousticProfile.referenceFlat => const [
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ],
    HeadphoneAcousticProfile.harmanIem => const [
      1.8, 1.6, 1.1, 0.4, -0.5, -0.7, -0.3, 0.0, 0.3, 0.8,
      1.3, 1.1, 0.2, -0.8, -1.2, -0.3, 0.7, 0.9, 0.8, 0.5,
    ],
    HeadphoneAcousticProfile.twsAnc => const [
      0.8, 0.5, -0.2, -0.9, -1.3, -1.0, -0.4, 0.1, 0.5, 0.9,
      1.1, 0.8, 0.2, -0.5, 0.3, 1.0, 1.8, 2.1, 2.0, 1.6,
    ],
    HeadphoneAcousticProfile.balancedArmature => const [
      2.5, 2.2, 1.6, 0.9, 0.5, 0.3, 0.1, 0.0, 0.0, -0.2,
      -0.4, -0.6, -1.1, -1.7, -1.1, -0.3, 0.4, 0.7, 0.8, 0.6,
    ],
    HeadphoneAcousticProfile.openBackOverEar => const [
      3.2, 2.7, 1.9, 1.0, 0.4, 0.0, 0.0, 0.0, 0.0, 0.1,
      0.2, -0.5, -0.8, -0.6, -0.2, 0.3, 0.6, 0.6, 0.5, 0.4,
    ],
    HeadphoneAcousticProfile.phoneSpeaker => const [
      -3.6, -2.2, 0.8, 2.8, 2.5, 1.1, 0.2, 0.0, 0.4, 0.6,
      -0.6, -2.2, -1.6, -0.8, 0.2, 0.8, 1.1, 1.0, 0.6, 0.0,
    ],
  };
}

/// 内置大师声学预设数据模型
class AudioFxPreset {
  const AudioFxPreset({
    required this.id,
    required this.name,
    required this.bandGains,
    this.subtitle = '专业母带级声学曲线',
    this.category = AudioFxPresetCategory.flagshipGear,
    this.isSignature = false,
    this.fineBandGains20,
    this.bassBoost = 0,
    this.virtualizer = 0,
    this.reverbPreset = ReverbRoomPreset.off,
    this.mbcMode = MbcMode.off,
    this.mbcStrength = 0.45,
    this.tubeWarmth = 0.0,
    this.vocalEnhance = 0.0,
    this.toneTilt = 0.0,
    this.deEsser = 0.0,
    this.airExciter = 0.0,
    this.loudnessGainMb = 0,
    this.preAmpDb = 0.0,
  });

  final String id;
  final String name;
  final String subtitle;
  final AudioFxPresetCategory category;
  final bool isSignature;
  final List<double> bandGains;
  final List<double>? fineBandGains20;
  final int bassBoost;
  final int virtualizer;
  final ReverbRoomPreset reverbPreset;
  final MbcMode mbcMode;
  final double mbcStrength;
  final double tubeWarmth;
  final double vocalEnhance;
  final double toneTilt;
  final double deEsser;
  final double airExciter;
  final int loudnessGainMb;
  final double preAmpDb;
}

/// 24 套专业大师与殿堂级「听怀孕」发烧声学预设
class AudioFxPresets {
  AudioFxPresets._();

  static const List<AudioFxPreset> all = [
    AudioFxPreset(
      id: 'flat',
      name: '原声直出',
      subtitle: '0dB 线性无损直通 · 还原录音母带本色',
      category: AudioFxPresetCategory.flagshipGear,
      bandGains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ),

    // ===== 8 款殿堂级「让耳朵听怀孕」发烧特调预设 =====
    AudioFxPreset(
      id: 'euphoric_female',
      name: '颅内女毒 · 贴耳呼吸',
      subtitle: '贴耳唇齿换气 · 6.3kHz动态柔齿音 + 12.5kHz丝绸气声',
      category: AudioFxPresetCategory.euphoricVocal,
      isSignature: true,
      bandGains: [-0.5, 0.5, 0.0, -1.0, 0.8, 2.4, 3.4, 2.2, 1.2, 3.2],
      fineBandGains20: [
        -0.8, -0.2, 0.6, 0.5, -0.4, -1.1, -0.2, 0.9, 2.1, 2.9,
        3.5, 2.8, 1.4, -1.6, 0.8, 2.0, 3.3, 3.5, 3.1, 2.4,
      ],
      virtualizer: 160,
      mbcMode: MbcMode.vocalClarity,
      mbcStrength: 0.38,
      tubeWarmth: 0.22,
      vocalEnhance: 0.44,
      toneTilt: 0.14,
      deEsser: 0.64,
      airExciter: 0.58,
    ),
    AudioFxPreset(
      id: 'cello_baritone',
      name: '大提琴男低音 · 磁性胸腔',
      subtitle: '醇厚喉音与胸腔共鸣 · 68%偶次谐波胆味 · 深夜耳畔低语',
      category: AudioFxPresetCategory.euphoricVocal,
      isSignature: true,
      bandGains: [1.5, 2.6, 3.2, 1.8, 0.4, 1.4, 2.0, 1.0, 0.5, 1.4],
      fineBandGains20: [
        1.2, 2.0, 2.7, 3.3, 2.8, 1.6, -0.4, 0.6, 1.5, 2.1,
        1.9, 1.2, 0.4, -1.2, 0.4, 1.0, 1.5, 1.4, 1.2, 0.8,
      ],
      bassBoost: 140,
      virtualizer: 140,
      mbcMode: MbcMode.vocalClarity,
      mbcStrength: 0.35,
      tubeWarmth: 0.68,
      vocalEnhance: 0.32,
      toneTilt: -0.14,
      deEsser: 0.46,
      airExciter: 0.28,
    ),
    AudioFxPreset(
      id: 'western_300b',
      name: '300B 黄金胆机 · 黑胶毒声',
      subtitle: '西电 300B 直热三极管偶次谐波 · 温润蓬松黄金年代模拟味',
      category: AudioFxPresetCategory.flagshipGear,
      isSignature: true,
      bandGains: [1.4, 2.5, 3.0, 2.0, 1.0, 0.6, 0.4, -0.4, 0.8, 1.4],
      fineBandGains20: [
        1.0, 1.8, 2.6, 3.1, 2.6, 1.9, 1.2, 0.9, 0.7, 0.6,
        0.4, -0.2, -0.6, -1.1, 0.3, 0.9, 1.4, 1.3, 1.0, 0.5,
      ],
      reverbPreset: ReverbRoomPreset.smallRoom,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.28,
      tubeWarmth: 0.85,
      vocalEnhance: 0.16,
      toneTilt: -0.20,
      deEsser: 0.50,
      airExciter: 0.24,
    ),
    AudioFxPreset(
      id: 'harman_ie2019',
      name: '哈曼曲线 2019 · 参考级',
      subtitle: '哈曼声学实验室双耳黄金靶向曲线 · 超低频下潜与耳廓增益平衡',
      category: AudioFxPresetCategory.flagshipGear,
      isSignature: true,
      bandGains: [4.2, 3.4, 1.2, -0.6, 0.0, 1.2, 2.8, 2.2, 1.0, 1.8],
      fineBandGains20: [
        4.4, 4.0, 3.2, 1.8, 0.4, -0.7, -0.4, 0.1, 1.0, 2.0,
        2.9, 2.7, 1.5, -0.8, 0.8, 1.4, 1.9, 1.8, 1.5, 1.0,
      ],
      bassBoost: 180,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.24,
      deEsser: 0.36,
      airExciter: 0.32,
    ),
    AudioFxPreset(
      id: 'sony_wm1zm2',
      name: '流金醇音 · 旗舰金砖味',
      subtitle: '微暖厚密中下盘 + 顺滑流金泛音延展 · 华语流行杂食百搭',
      category: AudioFxPresetCategory.flagshipGear,
      isSignature: true,
      bandGains: [2.2, 2.6, 1.8, 0.6, 0.4, 1.4, 2.2, 1.8, 2.0, 2.4],
      fineBandGains20: [
        2.0, 2.4, 2.7, 2.1, 1.3, 0.5, 0.3, 0.7, 1.4, 2.0,
        2.3, 2.0, 1.4, -0.6, 1.5, 2.1, 2.5, 2.4, 2.2, 1.8,
      ],
      bassBoost: 160,
      virtualizer: 150,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.32,
      tubeWarmth: 0.46,
      vocalEnhance: 0.20,
      deEsser: 0.42,
      airExciter: 0.42,
    ),
    AudioFxPreset(
      id: 'berlin_golden_hall',
      name: '柏林金厅 · 头外脱塞声场',
      subtitle: '消除耳机头中效应 · 厅堂堂音与极高频泛音纵深延展',
      category: AudioFxPresetCategory.spatialStage,
      isSignature: true,
      bandGains: [2.4, 1.8, 0.8, -0.4, -0.4, 0.4, 1.4, 2.2, 3.0, 3.6],
      virtualizer: 540,
      reverbPreset: ReverbRoomPreset.mediumHall,
      toneTilt: 0.14,
      deEsser: 0.28,
      airExciter: 0.52,
    ),
    AudioFxPreset(
      id: 'burmester_3d',
      name: '柏林之声 · 3D 高阶环绕',
      subtitle: '德系精密透明厅堂声底 · 极高频空气光泽与立体纵深包围',
      category: AudioFxPresetCategory.flagshipGear,
      isSignature: true,
      bandGains: [2.2, 2.0, 0.6, -0.8, -0.2, 0.8, 1.8, 2.4, 3.0, 3.4],
      fineBandGains20: [
        2.0, 2.3, 2.0, 1.2, 0.2, -0.9, -0.6, 0.0, 0.8, 1.4,
        1.9, 2.2, 2.0, -0.6, 2.2, 2.8, 3.4, 3.3, 3.0, 2.4,
      ],
      bassBoost: 180,
      virtualizer: 480,
      reverbPreset: ReverbRoomPreset.mediumRoom,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.26,
      tubeWarmth: 0.18,
      vocalEnhance: 0.22,
      toneTilt: 0.12,
      deEsser: 0.36,
      airExciter: 0.56,
    ),
    AudioFxPreset(
      id: 'viper_clarity',
      name: '蝰蛇 V4A · 经典毒声',
      subtitle: '复刻蝰蛇动态低频下潜 + 偶次电子管暖声 + 凌厉清晰解析',
      category: AudioFxPresetCategory.flagshipGear,
      isSignature: true,
      bandGains: [4.6, 3.8, 1.8, -1.2, 0.2, 1.6, 2.6, 2.4, 2.2, 2.8],
      fineBandGains20: [
        4.8, 4.4, 3.6, 2.2, 0.6, -1.3, -0.7, 0.4, 1.5, 2.2,
        2.7, 2.5, 1.8, -1.0, 1.8, 2.4, 2.9, 2.8, 2.5, 2.0,
      ],
      bassBoost: 360,
      virtualizer: 340,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.44,
      tubeWarmth: 0.48,
      vocalEnhance: 0.28,
      deEsser: 0.48,
      airExciter: 0.44,
    ),
    AudioFxPreset(
      id: 'dolby_atmos',
      name: '杜比全景声 · 360° 空间沉浸',
      subtitle: '影院级宽阔三维声场 + 对白人声精准凝聚 + 均衡全景动态',
      category: AudioFxPresetCategory.spatialStage,
      isSignature: true,
      bandGains: [3.6, 2.8, 1.2, -0.6, 0.4, 1.8, 2.4, 2.6, 2.8, 2.6],
      fineBandGains20: [
        3.8, 3.4, 2.6, 1.5, 0.3, -0.7, -0.2, 0.6, 1.7, 2.2,
        2.5, 2.6, 2.2, -0.4, 2.4, 2.8, 2.9, 2.7, 2.4, 1.8,
      ],
      bassBoost: 320,
      virtualizer: 680,
      reverbPreset: ReverbRoomPreset.mediumHall,
      mbcMode: MbcMode.broadcast,
      mbcStrength: 0.38,
      vocalEnhance: 0.30,
      toneTilt: 0.08,
      deEsser: 0.34,
      airExciter: 0.40,
    ),
    AudioFxPreset(
      id: 'harman_kardon',
      name: '哈曼卡顿 · 澎湃包围',
      subtitle: '温润厚实中低频弹性包围 + 顺滑耐听高频延展 · 车载/音箱皆宜',
      category: AudioFxPresetCategory.rhythmBass,
      isSignature: true,
      bandGains: [4.8, 4.2, 2.2, -0.8, 0.2, 1.2, 2.2, 2.0, 1.8, 2.2],
      fineBandGains20: [
        5.0, 4.6, 3.9, 2.6, 1.0, -0.9, -0.4, 0.4, 1.2, 1.8,
        2.3, 2.1, 1.5, -0.8, 1.5, 2.0, 2.3, 2.2, 2.0, 1.4,
      ],
      bassBoost: 340,
      virtualizer: 280,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.40,
      tubeWarmth: 0.36,
      vocalEnhance: 0.18,
      deEsser: 0.40,
      airExciter: 0.34,
    ),
    AudioFxPreset(
      id: 'asmr_velvet',
      name: 'ASMR 绒毛耳语 · 深夜微醺',
      subtitle: '极近场微动态呼吸与琴弦摩擦托举 · 72%深度柔齿音久听零疲劳',
      category: AudioFxPresetCategory.spatialStage,
      isSignature: true,
      bandGains: [1.8, 2.0, 1.4, 0.6, 0.4, 1.0, 1.6, 0.4, 1.2, 2.2],
      fineBandGains20: [
        1.6, 1.9, 2.1, 1.7, 1.1, 0.6, 0.3, 0.6, 1.1, 1.6,
        1.7, 1.0, -0.2, -1.8, 0.5, 1.4, 2.2, 2.3, 2.0, 1.5,
      ],
      virtualizer: 210,
      mbcMode: MbcMode.nightDynamic,
      mbcStrength: 0.48,
      tubeWarmth: 0.38,
      vocalEnhance: 0.26,
      toneTilt: -0.08,
      deEsser: 0.72,
      airExciter: 0.46,
      loudnessGainMb: 180,
    ),
    AudioFxPreset(
      id: 'devialet_abyss',
      name: '深海潜艇 · 帝瓦雷弹性低频',
      subtitle: '31~62Hz 胸口极低频下潜 · 主动挖空 220Hz 浑浊区清透不轰头',
      category: AudioFxPresetCategory.rhythmBass,
      isSignature: true,
      bandGains: [6.2, 5.4, 2.2, -1.6, -0.8, 0.6, 1.8, 2.2, 2.4, 2.0],
      fineBandGains20: [
        6.4, 6.0, 5.2, 3.4, 0.8, -1.7, -1.2, -0.4, 0.6, 1.4,
        2.0, 2.2, 1.8, -0.5, 2.0, 2.4, 2.3, 2.1, 1.9, 1.5,
      ],
      bassBoost: 460,
      virtualizer: 240,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.52,
      deEsser: 0.34,
      airExciter: 0.36,
    ),

    // ===== 15 款经典场景大师预设 =====
    AudioFxPreset(
      id: 'pop_vocal',
      name: '流行人声',
      subtitle: '华语/欧美流行黄金人声结像 · 律动均衡',
      category: AudioFxPresetCategory.euphoricVocal,
      bandGains: [1.5, 2.0, 1.0, 0.0, 0.5, 2.0, 3.0, 2.5, 1.5, 1.0],
      bassBoost: 150,
      virtualizer: 180,
      mbcMode: MbcMode.vocalClarity,
      mbcStrength: 0.35,
      vocalEnhance: 0.25,
      deEsser: 0.32,
      airExciter: 0.22,
    ),
    AudioFxPreset(
      id: 'clear_female',
      name: '清澈女声',
      subtitle: '空灵清亮高音穿透 · 柔化高频毛刺',
      category: AudioFxPresetCategory.euphoricVocal,
      bandGains: [-1.0, -0.5, 0.0, 0.5, 1.5, 2.5, 3.5, 3.0, 2.5, 2.0],
      virtualizer: 220,
      mbcMode: MbcMode.vocalClarity,
      mbcStrength: 0.4,
      vocalEnhance: 0.45,
      toneTilt: 0.25,
      deEsser: 0.52,
      airExciter: 0.38,
    ),
    AudioFxPreset(
      id: 'podcast_voice',
      name: '人声播客',
      subtitle: '滤除低频环境轰鸣 · 对白字字清晰',
      category: AudioFxPresetCategory.euphoricVocal,
      bandGains: [-3.5, -2.5, -0.5, 1.0, 2.5, 3.5, 3.0, 1.5, -0.5, -1.5],
      mbcMode: MbcMode.vocalClarity,
      mbcStrength: 0.65,
      vocalEnhance: 0.55,
      deEsser: 0.45,
    ),
    AudioFxPreset(
      id: 'tube_warm',
      name: '胆机暖声',
      subtitle: '经典电子管暖厚包络 · 消除数码冷硬感',
      category: AudioFxPresetCategory.flagshipGear,
      bandGains: [1.0, 2.0, 2.5, 1.5, 0.5, 0.0, -0.5, -0.5, 1.0, 1.5],
      tubeWarmth: 0.72,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.3,
      toneTilt: -0.18,
      deEsser: 0.35,
    ),
    AudioFxPreset(
      id: 'hifi_monitor',
      name: '发烧监听',
      subtitle: '录音室近场监听微空气延展 · 高解析还原',
      category: AudioFxPresetCategory.flagshipGear,
      bandGains: [0.5, 0.5, 0.0, 0.0, 0.0, 0.0, 0.5, 1.0, 1.5, 1.5],
      virtualizer: 120,
      toneTilt: 0.08,
      airExciter: 0.20,
    ),
    AudioFxPreset(
      id: 'jazz_blues',
      name: '爵士蓝调',
      subtitle: '小俱乐部木质残响 · 萨克斯与贝斯温润质感',
      category: AudioFxPresetCategory.flagshipGear,
      bandGains: [2.5, 2.0, 1.5, 1.0, -0.5, 0.5, 1.5, 2.0, 2.0, 1.5],
      reverbPreset: ReverbRoomPreset.smallRoom,
      tubeWarmth: 0.42,
      virtualizer: 240,
      deEsser: 0.28,
    ),
    AudioFxPreset(
      id: 'classical',
      name: '古典交响',
      subtitle: '宽阔音乐厅声场定位 · 弦乐泛音细腻华丽',
      category: AudioFxPresetCategory.spatialStage,
      bandGains: [1.5, 1.0, 0.5, 0.0, -0.5, 0.0, 1.0, 2.0, 3.0, 3.5],
      virtualizer: 520,
      reverbPreset: ReverbRoomPreset.mediumHall,
      toneTilt: 0.15,
      airExciter: 0.35,
    ),
    AudioFxPreset(
      id: 'cinema_wide',
      name: '影院全景',
      subtitle: '360° 宽银幕全景环绕与震撼低频氛围',
      category: AudioFxPresetCategory.spatialStage,
      bandGains: [5.0, 3.5, 1.5, -0.5, 0.0, 1.5, 2.0, 2.5, 2.5, 2.0],
      bassBoost: 480,
      virtualizer: 780,
      reverbPreset: ReverbRoomPreset.largeRoom,
      mbcMode: MbcMode.broadcast,
      mbcStrength: 0.42,
      deEsser: 0.25,
    ),
    AudioFxPreset(
      id: 'deep_night',
      name: '深夜助眠',
      subtitle: '柔滑暗调高频滚降 + 夜间等响轻柔动态',
      category: AudioFxPresetCategory.spatialStage,
      bandGains: [2.0, 1.5, 1.0, 0.5, 0.0, -0.5, -1.5, -2.5, -3.0, -3.5],
      mbcMode: MbcMode.nightDynamic,
      mbcStrength: 0.55,
      loudnessGainMb: 220,
      toneTilt: -0.35,
      deEsser: 0.50,
    ),
    AudioFxPreset(
      id: 'soft_ear',
      name: '柔和护耳',
      subtitle: '抑制中高频刺激度 · 长时间办公阅读伴侣',
      category: AudioFxPresetCategory.spatialStage,
      bandGains: [1.0, 1.0, 0.5, 0.0, 0.0, -0.5, -1.5, -2.0, -2.5, -3.0],
      tubeWarmth: 0.28,
      mbcMode: MbcMode.nightDynamic,
      mbcStrength: 0.35,
      toneTilt: -0.25,
      deEsser: 0.55,
    ),
    AudioFxPreset(
      id: 'bass_cannon',
      name: '重低音炮',
      subtitle: '强劲鼓点拳拳到肉 · 零削波弹性防破音',
      category: AudioFxPresetCategory.rhythmBass,
      bandGains: [6.0, 5.0, 3.0, 0.5, -0.5, 0.0, 0.5, 1.0, 1.5, 1.0],
      bassBoost: 550,
      preAmpDb: -0.5,
      virtualizer: 200,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.55,
      toneTilt: -0.2,
    ),
    AudioFxPreset(
      id: 'rock_live',
      name: '摇滚现场',
      subtitle: '失真电吉他凌厉瞬态 + 现场场馆残响冲击',
      category: AudioFxPresetCategory.rhythmBass,
      bandGains: [4.5, 3.5, 1.5, -1.0, -1.5, 0.5, 2.5, 3.5, 4.0, 3.0],
      bassBoost: 420,
      virtualizer: 380,
      reverbPreset: ReverbRoomPreset.largeHall,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.55,
      deEsser: 0.30,
    ),
    AudioFxPreset(
      id: 'edm_club',
      name: '电子舞曲',
      subtitle: '俱乐部重拍下潜与高能立体声电子合成器',
      category: AudioFxPresetCategory.rhythmBass,
      bandGains: [5.5, 4.0, 1.5, -1.0, -1.5, 0.0, 2.0, 3.0, 4.0, 3.5],
      bassBoost: 500,
      preAmpDb: -0.5,
      virtualizer: 550,
      mbcMode: MbcMode.broadcast,
      mbcStrength: 0.48,
      deEsser: 0.28,
      airExciter: 0.30,
    ),
    AudioFxPreset(
      id: 'car_punch',
      name: '车载震撼',
      subtitle: '抵消胎噪路噪 · 强化座舱中低频包裹与高音穿透',
      category: AudioFxPresetCategory.rhythmBass,
      bandGains: [5.0, 4.0, 2.0, 0.5, 0.0, 1.5, 2.5, 2.5, 2.5, 1.5],
      bassBoost: 480,
      preAmpDb: -0.5,
      virtualizer: 340,
      mbcMode: MbcMode.broadcast,
      mbcStrength: 0.50,
      deEsser: 0.25,
    ),
    AudioFxPreset(
      id: 'acg_bright',
      name: 'ACG 燃曲',
      subtitle: '快节奏鼓点分离度 + 燃系高频女声通透亮丽',
      category: AudioFxPresetCategory.rhythmBass,
      bandGains: [3.0, 2.5, 1.0, -0.5, 0.0, 1.5, 3.0, 4.0, 3.5, 2.5],
      bassBoost: 300,
      virtualizer: 360,
      mbcMode: MbcMode.studioPunch,
      mbcStrength: 0.45,
      toneTilt: 0.2,
      deEsser: 0.45,
      airExciter: 0.36,
    ),
  ];

  static AudioFxPreset? byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// 用户保存的自定义均衡器预设
class CustomEqPreset {
  CustomEqPreset({
    required this.id,
    required this.name,
    required List<double> bandGains,
    List<double>? fineBandGains20,
    this.useFine20Bands = false,
    this.bassBoost = 0,
    this.virtualizer = 0,
    this.reverbPreset = ReverbRoomPreset.off,
    this.mbcMode = MbcMode.off,
    this.mbcStrength = 0.45,
    this.tubeWarmth = 0.0,
    this.vocalEnhance = 0.0,
    this.toneTilt = 0.0,
    this.deEsser = 0.0,
    this.airExciter = 0.0,
    this.acousticProfile = HeadphoneAcousticProfile.referenceFlat,
    this.loudnessGainMb = 0,
    this.preAmpDb = 0.0,
    this.limiterEnabled = true,
    this.limiterThresholdDb = -2.0,
    this.channelBalance = 0.0,
    this.playbackSpeed = 1.0,
    this.pitchSemitones = 0.0,
  }) : bandGains = List<double>.generate(
         10,
         (i) => i < bandGains.length ? bandGains[i].clamp(-12.0, 12.0) : 0.0,
       ),
       fineBandGains20 = (fineBandGains20 != null && fineBandGains20.length == 20)
           ? List<double>.generate(
               20,
               (i) => fineBandGains20[i].clamp(-12.0, 12.0),
             )
           : AudioFxConfig.interpolate10To20(bandGains);

  final String id;
  final String name;
  final List<double> bandGains;
  final List<double> fineBandGains20;
  final bool useFine20Bands;
  final int bassBoost;
  final int virtualizer;
  final ReverbRoomPreset reverbPreset;
  final MbcMode mbcMode;
  final double mbcStrength;
  final double tubeWarmth;
  final double vocalEnhance;
  final double toneTilt;
  final double deEsser;
  final double airExciter;
  final HeadphoneAcousticProfile acousticProfile;
  final int loudnessGainMb;
  final double preAmpDb;
  final bool limiterEnabled;
  final double limiterThresholdDb;
  final double channelBalance;
  final double playbackSpeed;
  final double pitchSemitones;

  static double _round2(double v) => (v * 100.0).round() / 100.0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'bandGains': bandGains,
    'fineBandGains20': fineBandGains20,
    'useFine20Bands': useFine20Bands,
    'bassBoost': bassBoost,
    'virtualizer': virtualizer,
    'reverbPreset': reverbPreset.name,
    'mbcMode': mbcMode.name,
    'mbcStrength': mbcStrength,
    'tubeWarmth': tubeWarmth,
    'vocalEnhance': vocalEnhance,
    'toneTilt': toneTilt,
    'deEsser': deEsser,
    'airExciter': airExciter,
    'acousticProfile': acousticProfile.name,
    'loudnessGainMb': loudnessGainMb,
    'preAmpDb': preAmpDb,
    'limiterEnabled': limiterEnabled,
    'limiterThresholdDb': _round2(limiterThresholdDb),
    'channelBalance': _round2(channelBalance),
    'playbackSpeed': _round2(playbackSpeed),
    'pitchSemitones': _round2(pitchSemitones),
  };

  factory CustomEqPreset.fromJson(Map<String, dynamic> json) => CustomEqPreset(
    id: (json['id'] as String?) ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
    name: (json['name'] as String?) ?? '自定义预设',
    bandGains: (json['bandGains'] as List<dynamic>? ?? const [])
        .map((e) => (e as num).toDouble())
        .toList(),
    fineBandGains20: (json['fineBandGains20'] as List<dynamic>?)
        ?.map((e) => (e as num).toDouble())
        .toList(),
    useFine20Bands: (json['useFine20Bands'] as bool?) ?? false,
    bassBoost: (json['bassBoost'] as num?)?.toInt() ?? 0,
    virtualizer: (json['virtualizer'] as num?)?.toInt() ?? 0,
    reverbPreset: ReverbRoomPreset.fromName(json['reverbPreset'] as String?),
    mbcMode: MbcMode.fromName(json['mbcMode'] as String?),
    mbcStrength: (json['mbcStrength'] as num?)?.toDouble() ?? 0.45,
    tubeWarmth: (json['tubeWarmth'] as num?)?.toDouble() ?? 0.0,
    vocalEnhance: (json['vocalEnhance'] as num?)?.toDouble() ?? 0.0,
    toneTilt: (json['toneTilt'] as num?)?.toDouble() ?? 0.0,
    deEsser: (json['deEsser'] as num?)?.toDouble() ?? 0.0,
    airExciter: (json['airExciter'] as num?)?.toDouble() ?? 0.0,
    acousticProfile: HeadphoneAcousticProfile.fromName(
      json['acousticProfile'] as String?,
    ),
    loudnessGainMb: (json['loudnessGainMb'] as num?)?.toInt() ?? 0,
    preAmpDb: (json['preAmpDb'] as num?)?.toDouble() ?? 0.0,
    limiterEnabled: (json['limiterEnabled'] as bool?) ?? true,
    limiterThresholdDb: ((json['limiterThresholdDb'] as num?)?.toDouble() ?? -2.0).clamp(-6.0, -0.5),
    channelBalance: ((json['channelBalance'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
    playbackSpeed: ((json['playbackSpeed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
    pitchSemitones: ((json['pitchSemitones'] as num?)?.toDouble() ?? 0.0).clamp(-6.0, 6.0),
  );
}

/// 专业音频 DSP 音效与均衡器全局配置（支持 10 段标准 / 20 段母带双模精调、动态去齿音、空气激励、器材声底匹配与口令分享）
class AudioFxConfig {
  AudioFxConfig({
    this.enabled = false,
    this.presetId = 'flat',
    this.presetName = '原声直出',
    List<double>? bandGains,
    List<double>? fineBandGains20,
    this.useFine20Bands = false,
    this.master20BandMode = false,
    this.bassBoost = 0,
    this.virtualizer = 0,
    this.reverbPreset = ReverbRoomPreset.off,
    this.loudnessGainMb = 0,
    this.preAmpDb = 0.0,
    this.limiterEnabled = true,
    this.limiterThresholdDb = -2.0,
    this.channelBalance = 0.0,
    this.mbcMode = MbcMode.off,
    this.mbcStrength = 0.45,
    this.tubeWarmth = 0.0,
    this.vocalEnhance = 0.0,
    this.toneTilt = 0.0,
    this.deEsser = 0.0,
    this.airExciter = 0.0,
    this.acousticProfile = HeadphoneAcousticProfile.referenceFlat,
    this.playbackSpeed = 1.0,
    this.pitchSemitones = 0.0,
    List<CustomEqPreset>? customPresets,
  }) : bandGains = List<double>.generate(
         10,
         (i) => (bandGains != null && i < bandGains.length)
             ? bandGains[i].clamp(-12.0, 12.0)
             : 0.0,
       ),
       fineBandGains20 = (fineBandGains20 != null && fineBandGains20.length == 20)
           ? List<double>.generate(
               20,
               (i) => fineBandGains20[i].clamp(-12.0, 12.0),
             )
           : interpolate10To20(bandGains ?? const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
       customPresets = customPresets ?? [];

  static const List<double> eq10Freqs = [
    31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000,
  ];
  static const List<double> eq20Freqs = [
    25, 40, 63, 100, 160, 250, 400, 630, 1000, 1600,
    2500, 3500, 5000, 6300, 8000, 10000, 12500, 14500, 16500, 19000,
  ];
  static const List<String> eq20Labels = [
    '25', '40', '63', '100', '160', '250', '400', '630', '1k', '1.6k',
    '2.5k', '3.5k', '5k', '6.3k', '8k', '10k', '12.5k', '14.5k', '16.5k', '19k',
  ];

  bool enabled;
  String presetId;
  String presetName;
  final List<double> bandGains;
  final List<double> fineBandGains20;
  bool useFine20Bands;
  bool master20BandMode;
  int bassBoost;
  int virtualizer;
  ReverbRoomPreset reverbPreset;
  int loudnessGainMb;
  double preAmpDb;
  bool limiterEnabled;
  double limiterThresholdDb;
  double channelBalance;
  MbcMode mbcMode;
  double mbcStrength;
  double tubeWarmth;
  double vocalEnhance;
  double toneTilt;
  double deEsser;
  double airExciter;
  HeadphoneAcousticProfile acousticProfile;
  double playbackSpeed;
  double pitchSemitones;
  final List<CustomEqPreset> customPresets;

  /// 对数频率轴平滑插值：10 段 -> 20 段
  static List<double> interpolate10To20(List<double> g10) {
    double sampleAt(double hz) {
      if (g10.isEmpty) return 0.0;
      if (hz <= eq10Freqs.first) return g10.first.clamp(-12.0, 12.0);
      if (hz >= eq10Freqs.last) {
        return (g10.length >= 10 ? g10[9] : g10.last).clamp(-12.0, 12.0);
      }
      final logHz = math.log(hz);
      for (int i = 0; i < eq10Freqs.length - 1; i++) {
        final f0 = eq10Freqs[i];
        final f1 = eq10Freqs[i + 1];
        if (hz >= f0 && hz <= f1) {
          final t = (logHz - math.log(f0)) / (math.log(f1) - math.log(f0));
          final v0 = i < g10.length ? g10[i] : 0.0;
          final v1 = (i + 1) < g10.length ? g10[i + 1] : 0.0;
          return (v0 + (v1 - v0) * t).clamp(-12.0, 12.0);
        }
      }
      return 0.0;
    }

    return List<double>.generate(
      20,
      (i) => ((sampleAt(eq20Freqs[i]) * 10).round() / 10.0).clamp(-12.0, 12.0),
    );
  }

  /// 对数频率轴平滑重采样：20 段 -> 10 段
  static List<double> interpolate20To10(List<double> g20) {
    double sampleAt(double hz) {
      if (g20.isEmpty) return 0.0;
      if (hz <= eq20Freqs.first) return g20.first.clamp(-12.0, 12.0);
      if (hz >= eq20Freqs.last) {
        return (g20.length >= 20 ? g20[19] : g20.last).clamp(-12.0, 12.0);
      }
      final logHz = math.log(hz);
      for (int i = 0; i < eq20Freqs.length - 1; i++) {
        final f0 = eq20Freqs[i];
        final f1 = eq20Freqs[i + 1];
        if (hz >= f0 && hz <= f1) {
          final t = (logHz - math.log(f0)) / (math.log(f1) - math.log(f0));
          final v0 = i < g20.length ? g20[i] : 0.0;
          final v1 = (i + 1) < g20.length ? g20[i + 1] : 0.0;
          return (v0 + (v1 - v0) * t).clamp(-12.0, 12.0);
        }
      }
      return 0.0;
    }

    return List<double>.generate(
      10,
      (i) => ((sampleAt(eq10Freqs[i]) * 2).round() / 2.0).clamp(-12.0, 12.0),
    );
  }

  void syncFine20From10() {
    final mapped = interpolate10To20(bandGains);
    for (int i = 0; i < 20; i++) {
      fineBandGains20[i] = mapped[i];
    }
    useFine20Bands = false;
  }

  void sync10FromFine20() {
    final mapped = interpolate20To10(fineBandGains20);
    for (int i = 0; i < 10; i++) {
      bandGains[i] = mapped[i];
    }
    useFine20Bands = true;
  }

  List<double> get effective20Bands =>
      useFine20Bands ? List<double>.from(fineBandGains20) : interpolate10To20(bandGains);

  /// 实时计算综合声学频响包络（20 点，叠加 EQ + 极低频下潜 + 空气泛音激励 + 齿音静态柔化 + 胆机/人声/倾角 + 器材声底补偿）
  List<double> computeCompositeResponse20() {
    final base = effective20Bands;
    final comp = acousticProfile.compensation20;
    final bassNorm = (bassBoost / 1000.0).clamp(0.0, 1.0);
    final existingLow = math.max(0.0, (base[1] + base[2]) * 0.5);
    final bassScale = 1.0 - (existingLow / 9.5).clamp(0.0, 0.68);
    final loudNorm = (loudnessGainMb / 1000.0).clamp(0.0, 1.0);
    final air = airExciter.clamp(0.0, 1.0);
    final deEss = deEsser.clamp(0.0, 1.0);

    return List<double>.generate(20, (i) {
      final hz = eq20Freqs[i];
      double v = base[i] + comp[i];
      if (hz <= 45) {
        v += 3.6 * bassNorm * bassScale;
      } else if (hz <= 80) {
        v += 3.0 * bassNorm * bassScale;
      } else if (hz <= 140) {
        v += 1.3 * bassNorm * bassScale;
      } else if (hz >= 200 && hz <= 300) {
        v -= 0.45 * bassNorm;
      }
      if (hz >= 5500 && hz <= 7200) {
        v -= (0.55 * air + 1.15 * deEss);
      } else if (hz >= 9500 && hz < 12000) {
        v += 1.3 * air;
      } else if (hz >= 12000 && hz <= 17000) {
        v += 2.9 * air;
      } else if (hz > 17000) {
        v += 2.2 * air;
      }
      if (hz <= 80) {
        v += 1.4 * loudNorm;
      } else if (hz >= 10000) {
        v += 1.1 * loudNorm;
      }
      if (hz <= 120) {
        v += -toneTilt * 2.1 + tubeWarmth * 0.85;
      } else if (hz <= 480) {
        v += tubeWarmth * 1.9 - toneTilt * 1.05 - math.max(0.0, vocalEnhance) * 0.75;
      } else if (hz <= 4200) {
        v += vocalEnhance * 2.7 + tubeWarmth * 0.3;
      } else {
        v += toneTilt * 2.2 + tubeWarmth * 0.85 + vocalEnhance * 0.45;
      }
      return v.clamp(-15.0, 15.0);
    });
  }

  /// 估算底层母带零削波引擎自动预留的净峰值保护余量（负数 dB，例如 -1.4 表示峰值严格限制在 -1.4 dBFS 以下）
  double estimateNetSafetyCeilingDb() {
    if (!enabled) return 0.0;
    final curve = computeCompositeResponse20();
    double maxBoost = 0.0;
    for (final g in curve) {
      if (g > maxBoost) maxBoost = g;
    }
    double margin = maxBoost > 0.05
        ? 0.85 + (maxBoost * 0.07).clamp(0.0, 0.80)
        : (tubeWarmth > 0.02 || vocalEnhance.abs() > 0.02 || toneTilt.abs() > 0.02
              ? 0.45
              : 0.35);
    if (limiterEnabled) {
      margin += 0.35;
      if (preAmpDb > 0) {
        margin -= math.min(preAmpDb * 0.35, margin * 0.45);
      } else {
        margin += (-preAmpDb);
      }
      return -margin.clamp(0.35, 14.0);
    }
    return (preAmpDb * 0.5 - maxBoost * 0.2).clamp(-6.0, 3.0);
  }

  void applyPreset(AudioFxPreset preset) {
    enabled = preset.id != 'flat';
    presetId = preset.id;
    presetName = preset.name;
    for (int i = 0; i < 10; i++) {
      bandGains[i] = i < preset.bandGains.length ? preset.bandGains[i] : 0.0;
    }
    if (preset.fineBandGains20 != null && preset.fineBandGains20!.length == 20) {
      for (int i = 0; i < 20; i++) {
        fineBandGains20[i] = preset.fineBandGains20![i].clamp(-12.0, 12.0);
      }
      useFine20Bands = true;
    } else {
      syncFine20From10();
    }
    bassBoost = preset.bassBoost;
    virtualizer = preset.virtualizer;
    reverbPreset = preset.reverbPreset;
    mbcMode = preset.mbcMode;
    mbcStrength = preset.mbcStrength;
    tubeWarmth = preset.tubeWarmth;
    vocalEnhance = preset.vocalEnhance;
    toneTilt = preset.toneTilt;
    deEsser = preset.deEsser;
    airExciter = preset.airExciter;
    loudnessGainMb = preset.loudnessGainMb;
    preAmpDb = preset.preAmpDb;
  }

  String get correspondingSpatialPresetName => switch (presetId) {
    'flat' => !enabled ? '纯净直通' : '',
    'devialet_abyss' => enabled ? '汽水律动低音' : '',
    'euphoric_female' => enabled ? '清澈人声' : '',
    'western_300b' => enabled ? '复古黑胶' : '',
    _ => !enabled ? '纯净直通' : '',
  };

  /// 根据当前歌曲情绪（SongMood）智能推荐最匹配的内置大师声学预设 ID
  static String recommendedPresetIdForMood(String moodName) => switch (moodName) {
    'healing' => 'euphoric_female',
    'joyful' => 'sony_wm1zm2',
    'energetic' => 'devialet_abyss',
    'melancholic' => 'cello_baritone',
    'romantic' => 'western_300b',
    'ethereal' => 'asmr_velvet',
    'serene' => 'asmr_velvet',
    'epic' => 'dolby_atmos',
    _ => 'sony_wm1zm2',
  };

  void applySpatialPresetByName(String spatialName) {
    final targetId = switch (spatialName) {
      '纯净直通' => 'flat',
      '汽水律动低音' => 'devialet_abyss',
      '清澈人声' => 'euphoric_female',
      '复古黑胶' => 'western_300b',
      _ => 'flat',
    };
    final p = AudioFxPresets.byId(targetId) ?? AudioFxPresets.all.first;
    applyPreset(p);
  }

  void resetToFlat() {
    applyPreset(AudioFxPresets.all.first);
    enabled = false;
    acousticProfile = HeadphoneAcousticProfile.referenceFlat;
    channelBalance = 0.0;
    limiterEnabled = true;
    limiterThresholdDb = -2.0;
    playbackSpeed = 1.0;
    pitchSemitones = 0.0;
  }

  /// 生成可一键复制分享给好友的紧凑调音口令（`XYEQ://v2.<base64Url>`）
  String encodeShareCode({String? customTitle}) {
    double r1(double v) => (v * 10).round() / 10.0;
    double r2(double v) => (v * 100).round() / 100.0;
    final map = <String, dynamic>{
      'n': (customTitle ?? presetName).trim().isEmpty ? '享乐特调' : (customTitle ?? presetName).trim(),
      if (useFine20Bands)
        'f': fineBandGains20.map(r1).toList()
      else
        'g': bandGains.map(r1).toList(),
      if (bassBoost != 0) 'bb': bassBoost,
      if (virtualizer != 0) 'vz': virtualizer,
      if (reverbPreset != ReverbRoomPreset.off) 'rv': reverbPreset.name,
      if (mbcMode != MbcMode.off) 'mm': mbcMode.name,
      if (mbcMode != MbcMode.off) 'ms': r2(mbcStrength),
      if (tubeWarmth.abs() > 0.01) 'tw': r2(tubeWarmth),
      if (vocalEnhance.abs() > 0.01) 've': r2(vocalEnhance),
      if (toneTilt.abs() > 0.01) 'tt': r2(toneTilt),
      if (deEsser.abs() > 0.01) 'de': r2(deEsser),
      if (airExciter.abs() > 0.01) 'ae': r2(airExciter),
      if (acousticProfile != HeadphoneAcousticProfile.referenceFlat)
        'ap': acousticProfile.name,
      if (loudnessGainMb != 0) 'ld': loudnessGainMb,
      if (preAmpDb.abs() > 0.05) 'pa': r1(preAmpDb),
      if (!limiterEnabled) 'le': false,
      if ((limiterThresholdDb - (-2.0)).abs() > 0.05) 'lt': r1(limiterThresholdDb),
      if (channelBalance.abs() > 0.02) 'cb': r2(channelBalance),
      if ((playbackSpeed - 1.0).abs() > 0.02) 'sp': r2(playbackSpeed),
      if (pitchSemitones.abs() > 0.05) 'pt': r1(pitchSemitones),
    };
    final encoded = base64Url.encode(utf8.encode(jsonEncode(map))).replaceAll('=', '');
    return 'XYEQ://v2.$encoded';
  }

  /// 解析并导入 `XYEQ://v2....` 调音口令（支持从整段分享文案中自动提取）
  bool tryImportShareCode(String rawText, {bool saveToCustomPresets = true}) {
    final match = RegExp(r'XYEQ://v2\.([A-Za-z0-9_\-]+)').firstMatch(rawText);
    if (match == null) return false;
    try {
      var b64 = match.group(1)!;
      while (b64.length % 4 != 0) {
        b64 += '=';
      }
      final jsonStr = utf8.decode(base64Url.decode(b64));
      final obj = jsonDecode(jsonStr);
      if (obj is! Map<String, dynamic>) return false;

      final rawName = (obj['n'] as String?)?.trim() ?? '导入调音';
      final safeName = rawName.length > 16 ? rawName.substring(0, 16) : rawName;
      final fList = (obj['f'] as List<dynamic>?)
          ?.map((e) => (e as num).toDouble().clamp(-12.0, 12.0))
          .toList();
      final gList = (obj['g'] as List<dynamic>?)
          ?.map((e) => (e as num).toDouble().clamp(-12.0, 12.0))
          .toList();
      if ((fList == null || fList.length != 20) && (gList == null || gList.isEmpty)) {
        return false;
      }

      if (fList != null && fList.length == 20) {
        for (int i = 0; i < 20; i++) {
          fineBandGains20[i] = fList[i];
        }
        sync10FromFine20();
      } else {
        for (int i = 0; i < 10; i++) {
          bandGains[i] = i < gList!.length ? gList[i] : 0.0;
        }
        syncFine20From10();
      }

      bassBoost = ((obj['bb'] as num?)?.toInt() ?? 0).clamp(0, 1000);
      virtualizer = ((obj['vz'] as num?)?.toInt() ?? 0).clamp(0, 1000);
      reverbPreset = ReverbRoomPreset.fromName(obj['rv'] as String?);
      mbcMode = MbcMode.fromName(obj['mm'] as String?);
      mbcStrength = ((obj['ms'] as num?)?.toDouble() ?? 0.45).clamp(0.0, 1.0);
      tubeWarmth = ((obj['tw'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      vocalEnhance = ((obj['ve'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0);
      toneTilt = ((obj['tt'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0);
      deEsser = ((obj['de'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      airExciter = ((obj['ae'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      acousticProfile = HeadphoneAcousticProfile.fromName(obj['ap'] as String?);
      loudnessGainMb = ((obj['ld'] as num?)?.toInt() ?? 0).clamp(0, 1000);
      preAmpDb = ((obj['pa'] as num?)?.toDouble() ?? 0.0).clamp(-12.0, 6.0);
      limiterEnabled = (obj['le'] as bool?) ?? true;
      limiterThresholdDb = ((obj['lt'] as num?)?.toDouble() ?? -2.0).clamp(-6.0, -0.5);
      channelBalance = ((obj['cb'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0);
      playbackSpeed = ((obj['sp'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0);
      pitchSemitones = ((obj['pt'] as num?)?.toDouble() ?? 0.0).clamp(-6.0, 6.0);
      enabled = true;

      if (saveToCustomPresets) {
        final id = 'custom_${DateTime.now().millisecondsSinceEpoch}';
        final cp = CustomEqPreset(
          id: id,
          name: safeName,
          bandGains: List<double>.from(bandGains),
          fineBandGains20: List<double>.from(fineBandGains20),
          useFine20Bands: useFine20Bands,
          bassBoost: bassBoost,
          virtualizer: virtualizer,
          reverbPreset: reverbPreset,
          mbcMode: mbcMode,
          mbcStrength: mbcStrength,
          tubeWarmth: tubeWarmth,
          vocalEnhance: vocalEnhance,
          toneTilt: toneTilt,
          deEsser: deEsser,
          airExciter: airExciter,
          acousticProfile: acousticProfile,
          loudnessGainMb: loudnessGainMb,
          preAmpDb: preAmpDb,
          limiterEnabled: limiterEnabled,
          limiterThresholdDb: limiterThresholdDb,
          channelBalance: channelBalance,
          playbackSpeed: playbackSpeed,
          pitchSemitones: pitchSemitones,
        );
        customPresets.removeWhere((e) => e.name == safeName);
        customPresets.insert(0, cp);
        presetId = id;
        presetName = safeName;
      } else {
        presetId = 'custom';
        presetName = safeName;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> toNativePayload({bool bypass = false}) => {
    'enabled': enabled,
    'bypass': bypass,
    'bandGains': bandGains,
    'fineBandGains20': effective20Bands,
    'preAmpDb': preAmpDb,
    'limiterEnabled': limiterEnabled,
    'limiterThresholdDb': limiterThresholdDb,
    'channelBalance': channelBalance,
    'mbcMode': mbcMode.name,
    'mbcStrength': mbcStrength,
    'tubeWarmth': tubeWarmth,
    'vocalEnhance': vocalEnhance,
    'toneTilt': toneTilt,
    'deEsser': deEsser,
    'airExciter': airExciter,
    'acousticProfile': acousticProfile.name,
    'acousticComp20': acousticProfile.compensation20,
    'bassBoost': bassBoost,
    'virtualizer': virtualizer,
    'reverbPreset': reverbPreset.nativeCode,
    'loudnessGainMb': loudnessGainMb,
  };

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'presetId': presetId,
    'presetName': presetName,
    'bandGains': bandGains,
    'fineBandGains20': fineBandGains20,
    'useFine20Bands': useFine20Bands,
    'master20BandMode': master20BandMode,
    'bassBoost': bassBoost,
    'virtualizer': virtualizer,
    'reverbPreset': reverbPreset.name,
    'loudnessGainMb': loudnessGainMb,
    'preAmpDb': preAmpDb,
    'limiterEnabled': limiterEnabled,
    'limiterThresholdDb': limiterThresholdDb,
    'channelBalance': channelBalance,
    'mbcMode': mbcMode.name,
    'mbcStrength': mbcStrength,
    'tubeWarmth': tubeWarmth,
    'vocalEnhance': vocalEnhance,
    'toneTilt': toneTilt,
    'deEsser': deEsser,
    'airExciter': airExciter,
    'acousticProfile': acousticProfile.name,
    'playbackSpeed': playbackSpeed,
    'pitchSemitones': pitchSemitones,
    'customPresets': customPresets.map((e) => e.toJson()).toList(),
  };

  factory AudioFxConfig.fromJson(Map<String, dynamic> json) => AudioFxConfig(
    enabled: (json['enabled'] as bool?) ?? false,
    presetId: (json['presetId'] as String?) ?? 'flat',
    presetName: (json['presetName'] as String?) ?? '原声直出',
    bandGains: (json['bandGains'] as List<dynamic>? ?? const [])
        .map((e) => (e as num).toDouble())
        .toList(),
    fineBandGains20: (json['fineBandGains20'] as List<dynamic>?)
        ?.map((e) => (e as num).toDouble())
        .toList(),
    useFine20Bands: (json['useFine20Bands'] as bool?) ?? false,
    master20BandMode: (json['master20BandMode'] as bool?) ?? false,
    bassBoost: (json['bassBoost'] as num?)?.toInt() ?? 0,
    virtualizer: (json['virtualizer'] as num?)?.toInt() ?? 0,
    reverbPreset: ReverbRoomPreset.fromName(json['reverbPreset'] as String?),
    loudnessGainMb: (json['loudnessGainMb'] as num?)?.toInt() ?? 0,
    preAmpDb: (json['preAmpDb'] as num?)?.toDouble() ?? 0.0,
    limiterEnabled: (json['limiterEnabled'] as bool?) ?? true,
    limiterThresholdDb: (json['limiterThresholdDb'] as num?)?.toDouble() ?? -2.0,
    channelBalance: (json['channelBalance'] as num?)?.toDouble() ?? 0.0,
    mbcMode: MbcMode.fromName(json['mbcMode'] as String?),
    mbcStrength: (json['mbcStrength'] as num?)?.toDouble() ?? 0.45,
    tubeWarmth: (json['tubeWarmth'] as num?)?.toDouble() ?? 0.0,
    vocalEnhance: (json['vocalEnhance'] as num?)?.toDouble() ?? 0.0,
    toneTilt: (json['toneTilt'] as num?)?.toDouble() ?? 0.0,
    deEsser: (json['deEsser'] as num?)?.toDouble() ?? 0.0,
    airExciter: (json['airExciter'] as num?)?.toDouble() ?? 0.0,
    acousticProfile: HeadphoneAcousticProfile.fromName(
      json['acousticProfile'] as String?,
    ),
    playbackSpeed: (json['playbackSpeed'] as num?)?.toDouble() ?? 1.0,
    pitchSemitones: (json['pitchSemitones'] as num?)?.toDouble() ?? 0.0,
    customPresets: (json['customPresets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(CustomEqPreset.fromJson)
        .toList(),
  );
}

/// 专业音频引擎与默认播放音质设置
class AudioEngineConfig {
  AudioEngineConfig({
    this.defaultQuality = AudioQuality.standard,
    this.wifiOnlyLossless = false,
    this.usbDacDirectMode = true,
    this.usbDacBypassDsp = true,
    this.usbDacAutoPauseOnUnplug = true,
    this.preferredUsbDacId,
    this.gaplessPlayback = true,
    this.replayGainEnabled = true,
    this.allowMixWithOthers = true,
    this.skipSilenceEnabled = true,
    double silenceGapSeconds = 1.5,
    int silenceThresholdDb = -45,
    this.sampleRateMode = OutputSampleRateMode.adaptive,
    this.standardDefaultMigrated = true,
    AudioFxConfig? fx,
  }) : silenceGapSeconds = silenceGapSeconds.clamp(0.5, 3.0).toDouble(),
       silenceThresholdDb = silenceThresholdDb.clamp(-60, -25),
       fx = fx ?? AudioFxConfig();

  AudioQuality defaultQuality;
  bool wifiOnlyLossless;
  bool usbDacDirectMode;

  /// USB 独占直通时旁路内置音效与 16-bit 处理器，保证 Bit-Perfect 位完美输出
  bool usbDacBypassDsp;

  /// 拔出外置 USB DAC 时自动暂停播放，防止外放突然出声
  bool usbDacAutoPauseOnUnplug;

  /// 首选外置 USB DAC 设备 ID（为空时自动匹配支持 Bit-Perfect 的设备）
  String? preferredUsbDacId;
  bool gaplessPlayback;
  bool replayGainEnabled;

  /// 允许与其他应用同时播放（不抢占系统音频焦点，也不因其他应用发声而自动暂停）
  bool allowMixWithOthers;

  /// 智能跳过片头片尾静音开关（类似剧集跳过片头片尾，自动裁剪超长静音并保留自然呼吸间隔）
  bool skipSilenceEnabled;

  /// 片头/片尾有效音频与静音之间保留的呼吸间隔（0.5 ~ 3.0 秒，默认 1.5 秒）
  double silenceGapSeconds;

  /// 静音判定灵敏度阈值（dBFS：-52 柔和 / -45 标准 / -38 激进）
  int silenceThresholdDb;
  OutputSampleRateMode sampleRateMode;
  bool standardDefaultMigrated;
  final AudioFxConfig fx;

  Map<String, dynamic> toJson() => {
    'defaultQuality': defaultQuality.name,
    'wifiOnlyLossless': wifiOnlyLossless,
    'usbDacDirectMode': usbDacDirectMode,
    'usbDacBypassDsp': usbDacBypassDsp,
    'usbDacAutoPauseOnUnplug': usbDacAutoPauseOnUnplug,
    'preferredUsbDacId': preferredUsbDacId,
    'gaplessPlayback': gaplessPlayback,
    'replayGainEnabled': replayGainEnabled,
    'allowMixWithOthers': allowMixWithOthers,
    'skipSilenceEnabled': skipSilenceEnabled,
    'silenceGapSeconds': silenceGapSeconds,
    'silenceThresholdDb': silenceThresholdDb,
    'sampleRateMode': sampleRateMode.name,
    'standardDefaultMigrated': true,
    'fx': fx.toJson(),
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
      usbDacBypassDsp: (json['usbDacBypassDsp'] as bool?) ?? true,
      usbDacAutoPauseOnUnplug:
          (json['usbDacAutoPauseOnUnplug'] as bool?) ?? true,
      preferredUsbDacId: json['preferredUsbDacId'] as String?,
      gaplessPlayback: (json['gaplessPlayback'] as bool?) ?? true,
      replayGainEnabled: (json['replayGainEnabled'] as bool?) ?? true,
      allowMixWithOthers: (json['allowMixWithOthers'] as bool?) ?? true,
      skipSilenceEnabled: (json['skipSilenceEnabled'] as bool?) ?? true,
      silenceGapSeconds:
          ((json['silenceGapSeconds'] as num?)?.toDouble() ?? 1.5).clamp(
            0.5,
            3.0,
          ),
      silenceThresholdDb:
          ((json['silenceThresholdDb'] as num?)?.toInt() ?? -45).clamp(
            -60,
            -25,
          ),
      sampleRateMode: OutputSampleRateMode.values.firstWhere(
        (e) => e.name == json['sampleRateMode'],
        orElse: () => OutputSampleRateMode.adaptive,
      ),
      standardDefaultMigrated: true,
      fx: json['fx'] is Map<String, dynamic>
          ? AudioFxConfig.fromJson(json['fx'] as Map<String, dynamic>)
          : null,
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
    this.playbackCacheEnabled = true,
    this.nextTrackPreloadEnabled = true,
    this.preloadTriggerPercent = 50,
    this.preloadCachePercent = 50,
    List<DownloadTask>? tasks,
  }) : tasks = tasks ?? [];

  String saveDirectory;
  AudioQuality downloadQuality;
  int maxConcurrent;
  bool wifiOnlyDownload;
  bool embedCoverAndLyrics;

  /// 是否在每次点击下载时弹窗提醒选择目录与音质（设为永久生效后关闭，可在设置中重新开启）
  bool alwaysAskDownloadPath;

  /// 主开关：是否永久缓存所有播放过的网络/NAS 曲目到本地（开启时播完不清理；关闭时仅保留已缓存旧歌，子开关临时预缓冲播完自动清空）
  bool playbackCacheEnabled;

  /// 子开关：是否开启切歌预加载缓存（独立于主开关，播放到触发阈值后自动预缓存下一首，实现无缝切歌）
  bool nextTrackPreloadEnabled;

  /// 触发预加载下一首的当前歌曲播放进度阈值（30~80%，默认 50%）
  int preloadTriggerPercent;

  /// 下一首预先缓存的音频字节比例阈值（30~100%，默认 50%，切歌后边播边续传剩余部分）
  int preloadCachePercent;
  final List<DownloadTask> tasks;

  Map<String, dynamic> toJson() => {
    'saveDirectory': saveDirectory,
    'downloadQuality': downloadQuality.name,
    'maxConcurrent': maxConcurrent,
    'wifiOnlyDownload': wifiOnlyDownload,
    'embedCoverAndLyrics': embedCoverAndLyrics,
    'alwaysAskDownloadPath': alwaysAskDownloadPath,
    'playbackCacheEnabled': playbackCacheEnabled,
    'nextTrackPreloadEnabled': nextTrackPreloadEnabled,
    'preloadTriggerPercent': preloadTriggerPercent,
    'preloadCachePercent': preloadCachePercent,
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
    playbackCacheEnabled: (json['playbackCacheEnabled'] as bool?) ?? true,
    nextTrackPreloadEnabled: (json['nextTrackPreloadEnabled'] as bool?) ?? true,
    preloadTriggerPercent:
        ((json['preloadTriggerPercent'] as num?)?.toInt() ?? 50).clamp(30, 80),
    preloadCachePercent:
        ((json['preloadCachePercent'] as num?)?.toInt() ?? 50).clamp(30, 100),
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
    this.isFolder = false,
    List<SongInfo>? tracks,
  }) : tracks = tracks ?? [];

  final String id;
  String name;
  String description;
  bool isFolder;
  final List<SongInfo> tracks;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    if (isFolder) 'isFolder': true,
    'tracks': tracks.map((t) => t.toJson()).toList(),
  };

  factory CustomPlaylist.fromJson(Map<String, dynamic> json) => CustomPlaylist(
    id: (json['id'] as String?) ?? '',
    name: (json['name'] as String?) ?? '自定义歌单',
    description: (json['description'] as String?) ?? '',
    isFolder: (json['isFolder'] as bool?) ?? false,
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
    this.isPinned = false,
    Map<String, String>? platformHealthBadges,
  }) : supportedPlatforms =
           supportedPlatforms ?? const ['wy', 'tx', 'kg', 'kw'],
       supportedQualities =
           supportedQualities ?? const ['128k', '320k', 'flac', 'flac24bit'],
       platformHealthBadges = Map<String, String>.from(
         platformHealthBadges ?? const {},
       );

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

  /// 是否置顶优先调度（置顶源在未熔断时优先进入并发竞速梯队并展示在列表最上方）
  bool isPinned;

  /// 最近一次全平台体检结果徽章（key: tx/wy/kg/kw, value: 例如 'SQ · 180ms' 或 '×'）
  final Map<String, String> platformHealthBadges;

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
    if (isPinned) 'isPinned': isPinned,
    if (platformHealthBadges.isNotEmpty)
      'platformHealthBadges': platformHealthBadges,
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
        isPinned: (json['isPinned'] as bool?) ?? false,
        platformHealthBadges: (json['platformHealthBadges'] as Map?)?.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        ),
      );
}

/// 律动空间与全站智能推荐个性化画像记忆配置（全链路持久化 + 备份恢复）
class DiscoveryTastePreferenceConfig {
  DiscoveryTastePreferenceConfig({
    double exploreBalance = 0.42,
    this.lastVibeModeId = 'familiar',
    this.lastSpatialEqPreset = '纯净直通',
    this.lastDiscoveryPlatformId = 'xiangyue',
    this.onlyUnheardInDiscovery = false,
    int trackCooldownHours = 24,
    this.quickSkipBlacklistEnabled = true,
    int quickSkipBlacklistSeconds = quickSkipBlacklistThresholdSeconds,
    this.totalCompletedCount = 0,
    this.totalQuickSkipCount = 0,
    List<String>? dislikedSongIds,
    List<String>? dislikedTrackKeys,
    Map<String, int>? dislikedArtistCounts,
    Map<String, double>? artistAffinityBoosts,
    Map<String, double>? categoryAffinityScores,
    List<String>? recentCategoryIds,
    Map<String, int>? trackLastPlayedAtMs,
    List<Map<String, dynamic>>? recentBehaviorEvents,
  }) : exploreBalance = exploreBalance.clamp(0.0, 1.0).toDouble(),
       trackCooldownHours = trackCooldownHours.clamp(0, 168),
       quickSkipBlacklistSeconds = quickSkipBlacklistSeconds.clamp(5, 120),
       dislikedSongIds = List<String>.from(dislikedSongIds ?? const []),
       dislikedTrackKeys = List<String>.from(dislikedTrackKeys ?? const []),
       dislikedArtistCounts = Map<String, int>.from(
         dislikedArtistCounts ?? const {},
       ),
       artistAffinityBoosts = Map<String, double>.from(
         artistAffinityBoosts ?? const {},
       ),
       categoryAffinityScores = Map<String, double>.from(
         categoryAffinityScores ?? const {},
       ),
       recentCategoryIds = List<String>.from(recentCategoryIds ?? const []),
       trackLastPlayedAtMs = Map<String, int>.from(
         trackLastPlayedAtMs ?? const {},
       ),
       recentBehaviorEvents = [
         for (final e in recentBehaviorEvents ?? const <Map<String, dynamic>>[])
           Map<String, dynamic>.from(e),
       ];

  /// 0.0 = 极度熟悉（100% 熟悉舒适区），1.0 = 极度探索（100% 探索新声）
  double exploreBalance;

  /// 上次选中的享乐沉浸播放模式 ID（如 familiar / explore / resonance / trending / audiophile / deepNight）
  String lastVibeModeId;

  /// 上次选中的空间听感 EQ 预设名称
  String lastSpatialEqPreset;

  /// 上次在双击《享乐 · 发现推荐》广场中主动选中的音乐平台 ID
  String lastDiscoveryPlatformId;

  /// 在发现推荐广场「猜你喜欢」中是否优先只展示尚未收藏/常听的未听新声
  bool onlyUnheardInDiscovery;

  /// 单曲听完后的防复推冷却时长（小时）：0=关闭，默认 24 小时内不再重复推荐同一首歌
  int trackCooldownHours;

  /// 是否开启「快切自动加入不推荐黑名单」（默认开启）
  bool quickSkipBlacklistEnabled;

  /// 快切自动拉黑的时长阈值（秒）：默认 30 秒，允许范围 5–120 秒
  int quickSkipBlacklistSeconds;

  /// 单曲上次完播/深度聆听的毫秒时间戳（key 为 `title_lower|artist_lower`）
  final Map<String, int> trackLastPlayedAtMs;

  /// 累计完整播放次数（用于真实完播率/跳过率算法指标）
  int totalCompletedCount;

  /// 累计 20 秒内快切跳过次数（隐式弱负反馈指标）
  int totalQuickSkipCount;

  /// 三时间窗口（短期24h / 中期7d / 长期90d）动态兴趣行为事件流（最多保留 300 条）
  /// 每条结构: `{'ts': int, 'artist': String, 'mood': String, 'type': String, 'w': double}`
  final List<Map<String, dynamic>> recentBehaviorEvents;

  int get completionRatePercent {
    final total = totalCompletedCount + totalQuickSkipCount;
    if (total <= 0) return 0;
    return ((totalCompletedCount / total) * 100).round().clamp(0, 100);
  }

  int get quickSkipRatePercent {
    final total = totalCompletedCount + totalQuickSkipCount;
    if (total <= 0) return 0;
    return ((totalQuickSkipCount / total) * 100).round().clamp(0, 100);
  }

  /// 用户左滑丢弃 / 标记不喜欢的歌曲 ID 黑名单（永久不再推荐）
  final List<String> dislikedSongIds;

  /// 用户左滑丢弃 / 标记不喜欢的规范化曲目键（`title_lower|artist_lower`），跨平台防复推
  final List<String> dislikedTrackKeys;

  /// 歌手被标记不喜欢/快切的累计负反馈次数（用于同歌手降权与屏蔽）
  final Map<String, int> dislikedArtistCounts;

  /// 用户完播、收藏、主动点播积累的歌手正向亲和加分（key 为小写主歌手名）
  final Map<String, double> artistAffinityBoosts;

  /// 用户点击与聆听分类卡片积累的分类偏好权重（key 为 MusicCategoryTile.id）
  final Map<String, double> categoryAffinityScores;

  /// 最近探索过的分类 ID 列表（最新在前，最多保留 12 个）
  final List<String> recentCategoryIds;

  static String normalizeTrackKey(String title, String artist) =>
      '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

  static List<String> splitArtistKeys(String rawArtist) {
    final parts = rawArtist.split(
      RegExp(r'\s*/\s*|、|,|，|&|\s+feat\.?\s+', caseSensitive: false),
    );
    final out = <String>[];
    for (final p in parts) {
      final clean = p.trim().toLowerCase();
      if (clean.isEmpty || clean == '未知歌手' || clean == 'unknown') continue;
      if (!out.contains(clean)) out.add(clean);
    }
    return out;
  }

  /// 已屏蔽不喜欢的唯一歌曲总数
  int get dislikedTrackCount =>
      math.max(dislikedTrackKeys.length, dislikedSongIds.length);

  /// 判断某首歌曲是否已被用户左滑丢弃拉黑（支持 ID 或 歌名+歌手 跨平台双重拦截）
  bool isTrackDisliked({String? id, required String title, required String artist}) {
    if (id != null && id.isNotEmpty && dislikedSongIds.contains(id)) {
      return true;
    }
    final key = normalizeTrackKey(title, artist);
    if (key != '|' && dislikedTrackKeys.contains(key)) {
      return true;
    }
    return false;
  }

  /// 记录用户左滑丢弃不喜欢某首歌曲（永久黑名单 + 歌手负反馈降权）
  void recordDislikedTrack({
    required String id,
    required String title,
    required String artist,
  }) {
    if (id.trim().isNotEmpty && !dislikedSongIds.contains(id.trim())) {
      dislikedSongIds.insert(0, id.trim());
      if (dislikedSongIds.length > 1500) {
        dislikedSongIds.removeRange(1500, dislikedSongIds.length);
      }
    }
    final key = normalizeTrackKey(title, artist);
    if (key != '|' && !dislikedTrackKeys.contains(key)) {
      dislikedTrackKeys.insert(0, key);
      if (dislikedTrackKeys.length > 1500) {
        dislikedTrackKeys.removeRange(1500, dislikedTrackKeys.length);
      }
    }
    for (final ak in splitArtistKeys(artist)) {
      dislikedArtistCounts[ak] = (dislikedArtistCounts[ak] ?? 0) + 1;
      if (artistAffinityBoosts.containsKey(ak)) {
        final next = (artistAffinityBoosts[ak]! - 1.5);
        if (next <= 0.1) {
          artistAffinityBoosts.remove(ak);
        } else {
          artistAffinityBoosts[ak] = next;
        }
      }
    }
  }

  /// 撤销刚丢弃的不喜欢歌曲（支持用户误滑后悔恢复）
  void undoDislikedTrack({
    required String id,
    required String title,
    required String artist,
  }) {
    dislikedSongIds.remove(id.trim());
    dislikedTrackKeys.remove(normalizeTrackKey(title, artist));
    for (final ak in splitArtistKeys(artist)) {
      final cur = dislikedArtistCounts[ak] ?? 0;
      if (cur <= 1) {
        dislikedArtistCounts.remove(ak);
      } else {
        dislikedArtistCounts[ak] = cur - 1;
      }
    }
  }

  /// 记录单曲完播或深度聆听时间，用于「听完后 N 小时内不再重复推荐」冷却保护
  void recordTrackPlayed({
    required String title,
    required String artist,
    DateTime? now,
  }) {
    final key = normalizeTrackKey(title, artist);
    if (key == '|') return;
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    trackLastPlayedAtMs[key] = ts;
    if (trackLastPlayedAtMs.length > 800) {
      final entries = trackLastPlayedAtMs.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      trackLastPlayedAtMs
        ..clear()
        ..addEntries(entries.take(640));
    }
  }

  /// 判断单曲当前是否处于「听完冷却期」内（默认 24 小时内不再重复推荐）
  bool isTrackInCooldown({
    required String title,
    required String artist,
    DateTime? now,
  }) {
    if (trackCooldownHours <= 0) return false;
    final key = normalizeTrackKey(title, artist);
    final lastMs = trackLastPlayedAtMs[key];
    if (lastMs == null) return false;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final cooldownMs = trackCooldownHours * 3600 * 1000;
    return nowMs >= lastMs && (nowMs - lastMs) < cooldownMs;
  }

  /// 返回单曲上次播放时间戳（毫秒，未记录返回 0）
  int lastPlayedTimestampMs({required String title, required String artist}) {
    return trackLastPlayedAtMs[normalizeTrackKey(title, artist)] ?? 0;
  }

  /// 当前仍处于冷却保护期内的歌曲总数
  int activeCooldownCount({DateTime? now}) {
    if (trackCooldownHours <= 0 || trackLastPlayedAtMs.isEmpty) return 0;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final cooldownMs = trackCooldownHours * 3600 * 1000;
    int count = 0;
    for (final ts in trackLastPlayedAtMs.values) {
      if (nowMs >= ts && (nowMs - ts) < cooldownMs) {
        count++;
      }
    }
    return count;
  }

  /// 清空所有听歌冷却记录（立即恢复全部曲目可被推荐）
  void clearCooldownHistory() {
    trackLastPlayedAtMs.clear();
  }

  void _appendBehaviorEvent({
    required String artist,
    required String type,
    required double weight,
    String? mood,
    DateTime? now,
  }) {
    final primary = splitArtistKeys(artist);
    final artistKey = primary.isNotEmpty ? primary.first : artist.trim().toLowerCase();
    final moodKey = (mood ?? '').trim().toLowerCase();
    if (artistKey.isEmpty && moodKey.isEmpty) return;
    recentBehaviorEvents.insert(0, <String, dynamic>{
      'ts': (now ?? DateTime.now()).millisecondsSinceEpoch,
      'artist': artistKey,
      'mood': moodKey,
      'type': type,
      'w': weight,
    });
    if (recentBehaviorEvents.length > 300) {
      recentBehaviorEvents.removeRange(300, recentBehaviorEvents.length);
    }
  }

  /// 三时间窗口（短期 ≤24h ×1.8 / 中期 1~7d ×1.0 / 长期 7~90d ×0.55）动态兴趣亲和度
  /// 短期连续听同类风格时快速响应提权，同时受上限约束绝不冲垮长期收藏画像
  double dynamicWindowAffinity({
    required String artist,
    String? mood,
    DateTime? now,
  }) {
    if (recentBehaviorEvents.isEmpty) return 0.0;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    const h24 = 24 * 3600 * 1000;
    const d7 = 7 * h24;
    const d90 = 90 * h24;
    final artistKeys = splitArtistKeys(artist).toSet();
    final moodKey = (mood ?? '').trim().toLowerCase();

    double shortTerm = 0.0;
    double midTerm = 0.0;
    double longTerm = 0.0;

    for (final ev in recentBehaviorEvents) {
      final ts = (ev['ts'] as num?)?.toInt() ?? 0;
      if (ts <= 0 || nowMs < ts) continue;
      final age = nowMs - ts;
      if (age > d90) continue;

      final evArtist = (ev['artist'] as String?) ?? '';
      final evMood = (ev['mood'] as String?) ?? '';
      final w = (ev['w'] as num?)?.toDouble() ?? 0.0;

      double match = 0.0;
      if (evArtist.isNotEmpty && artistKeys.contains(evArtist)) {
        match += 1.0;
      }
      if (moodKey.isNotEmpty && evMood.isNotEmpty && evMood == moodKey) {
        match += 0.45;
      }
      if (match == 0.0) continue;

      final delta = w * match;
      if (age <= h24) {
        shortTerm += delta * 1.8;
      } else if (age <= d7) {
        midTerm += delta * 1.0;
      } else {
        longTerm += delta * 0.55;
      }
    }

    return shortTerm.clamp(-14.0, 18.0) +
        midTerm.clamp(-12.0, 14.0) +
        longTerm.clamp(-10.0, 12.0);
  }

  /// 最近 24 小时短期兴趣升温摘要（用于算法分析面板实时呈现）
  String shortTermDriftSummary({DateTime? now}) {
    if (recentBehaviorEvents.isEmpty) return '暂无短期漂移';
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    const h24 = 24 * 3600 * 1000;
    final moodScores = <String, double>{};
    final artistScores = <String, double>{};
    for (final ev in recentBehaviorEvents) {
      final ts = (ev['ts'] as num?)?.toInt() ?? 0;
      if (ts <= 0 || nowMs < ts || (nowMs - ts) > h24) continue;
      final w = (ev['w'] as num?)?.toDouble() ?? 0.0;
      if (w <= 0) continue;
      final m = (ev['mood'] as String?) ?? '';
      final a = (ev['artist'] as String?) ?? '';
      if (m.isNotEmpty) moodScores[m] = (moodScores[m] ?? 0.0) + w;
      if (a.isNotEmpty) artistScores[a] = (artistScores[a] ?? 0.0) + w;
    }
    if (artistScores.isEmpty && moodScores.isEmpty) return '24h 平稳聆听';
    final topA = artistScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (topA.isNotEmpty) {
      return '24h 升温 · ${topA.first.key}';
    }
    final topM = moodScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return '24h 情绪偏爱 · ${topM.first.key}';
  }

  /// 记录用户完播 / 深度聆听 / 收藏带来的正向歌手亲和度成长
  void recordPositiveListen({
    required String artist,
    double boost = 1.0,
    String? activeCategoryId,
    String? mood,
    bool isCompletion = false,
    DateTime? now,
  }) {
    if (isCompletion) {
      totalCompletedCount++;
    }
    for (final ak in splitArtistKeys(artist)) {
      final next = ((artistAffinityBoosts[ak] ?? 0.0) + boost).clamp(0.0, 60.0);
      artistAffinityBoosts[ak] = next.toDouble();
    }
    if (artistAffinityBoosts.length > 300) {
      final entries = artistAffinityBoosts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      artistAffinityBoosts
        ..clear()
        ..addEntries(entries.take(240));
    }
    if (activeCategoryId != null && activeCategoryId.isNotEmpty) {
      recordCategoryEngagement(activeCategoryId, delta: boost * 0.6);
    }
    _appendBehaviorEvent(
      artist: artist,
      type: isCompletion ? 'complete' : 'positive',
      weight: boost * 2.2,
      mood: mood,
      now: now,
    );
  }

  /// 30 秒内手动切歌即视为不喜欢并计入不推荐黑名单的默认时长阈值（秒）
  static const int quickSkipBlacklistThresholdSeconds = 30;

  /// 判断本次手动切歌是否应将当前曲目计入不推荐黑名单：
  /// - 仅在 [enabled] 为 true 且播放进度小于 [thresholdSeconds] 时命中；
  /// - 非推荐歌单可开启 [requireMinPlaySeconds] 防止 0–1 秒连续连点找歌误伤；
  /// - 短音频若已听满 65% 则视为完听不误拉黑。
  static bool shouldBlacklistOnQuickSkip({
    required Duration position,
    Duration totalDuration = Duration.zero,
    bool enabled = true,
    int thresholdSeconds = quickSkipBlacklistThresholdSeconds,
    bool requireMinPlaySeconds = false,
  }) {
    if (!enabled || thresholdSeconds <= 0) return false;
    final posSec = position.inSeconds;
    if (posSec >= thresholdSeconds) return false;
    if (requireMinPlaySeconds && posSec < 2) return false;
    final totalSec = totalDuration.inSeconds;
    if (totalSec > 0 &&
        totalSec <= thresholdSeconds + 15 &&
        posSec / totalSec >= 0.65) {
      return false;
    }
    return true;
  }

  /// 按当前用户配置的开关与秒数阈值判断本次快切是否应自动拉黑
  bool shouldBlacklistQuickSkipFor({
    required Duration position,
    Duration totalDuration = Duration.zero,
    bool requireMinPlaySeconds = false,
  }) {
    return shouldBlacklistOnQuickSkip(
      position: position,
      totalDuration: totalDuration,
      enabled: quickSkipBlacklistEnabled,
      thresholdSeconds: quickSkipBlacklistSeconds,
      requireMinPlaySeconds: requireMinPlaySeconds,
    );
  }

  /// 记录用户快切跳过（支持将 30 秒内切歌同步计入不推荐黑名单，并收敛歌手过热权重、计入跳过率）
  void recordQuickSkip({
    required String artist,
    String? mood,
    DateTime? now,
    String? trackId,
    String? title,
    bool blacklistTrack = false,
  }) {
    totalQuickSkipCount++;
    if (blacklistTrack &&
        ((trackId != null && trackId.trim().isNotEmpty) ||
            (title != null && title.trim().isNotEmpty))) {
      recordDislikedTrack(
        id: trackId ?? '',
        title: title ?? '',
        artist: artist,
      );
    }
    for (final ak in splitArtistKeys(artist)) {
      if (artistAffinityBoosts.containsKey(ak)) {
        final next = artistAffinityBoosts[ak]! - 0.35;
        if (next <= 0.1) {
          artistAffinityBoosts.remove(ak);
        } else {
          artistAffinityBoosts[ak] = next;
        }
      }
    }
    _appendBehaviorEvent(
      artist: artist,
      type: 'skip',
      weight: -1.8,
      mood: mood,
      now: now,
    );
  }

  /// 记录分类卡片点击与深度探索偏好
  void recordCategoryEngagement(String categoryId, {double delta = 1.5}) {
    final cid = categoryId.trim();
    if (cid.isEmpty) return;
    categoryAffinityScores[cid] =
        ((categoryAffinityScores[cid] ?? 0.0) + delta).clamp(0.0, 100.0).toDouble();
    recentCategoryIds.remove(cid);
    recentCategoryIds.insert(0, cid);
    if (recentCategoryIds.length > 12) {
      recentCategoryIds.removeRange(12, recentCategoryIds.length);
    }
  }

  /// 计算指定歌手的综合隐式反馈修正分（正反馈加分 - 负反馈扣分）
  double artistFeedbackScore(String artist) {
    double score = 0.0;
    for (final ak in splitArtistKeys(artist)) {
      score += (artistAffinityBoosts[ak] ?? 0.0) * 3.2;
      final dislikes = dislikedArtistCounts[ak] ?? 0;
      if (dislikes > 0) {
        score -= dislikes >= 3 ? 36.0 + dislikes * 6.0 : dislikes * 11.0;
      }
    }
    return score;
  }

  /// 返回按偏好得分降序排列的 Top 分类 ID
  List<String> topCategoryIds({int limit = 4}) {
    final entries = categoryAffinityScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final out = <String>[
      for (final e in entries)
        if (e.value > 0) e.key,
    ];
    for (final r in recentCategoryIds) {
      if (!out.contains(r)) out.add(r);
    }
    return out.take(limit).toList(growable: false);
  }

  Map<String, dynamic> toJson() => {
    'exploreBalance': exploreBalance,
    'lastVibeModeId': lastVibeModeId,
    'lastSpatialEqPreset': lastSpatialEqPreset,
    'lastDiscoveryPlatformId': lastDiscoveryPlatformId,
    'onlyUnheardInDiscovery': onlyUnheardInDiscovery,
    'trackCooldownHours': trackCooldownHours,
    'quickSkipBlacklistEnabled': quickSkipBlacklistEnabled,
    'quickSkipBlacklistSeconds': quickSkipBlacklistSeconds,
    'totalCompletedCount': totalCompletedCount,
    'totalQuickSkipCount': totalQuickSkipCount,
    'dislikedSongIds': dislikedSongIds,
    'dislikedTrackKeys': dislikedTrackKeys,
    'dislikedArtistCounts': dislikedArtistCounts,
    'artistAffinityBoosts': artistAffinityBoosts,
    'categoryAffinityScores': categoryAffinityScores,
    'recentCategoryIds': recentCategoryIds,
    'trackLastPlayedAtMs': trackLastPlayedAtMs,
    'recentBehaviorEvents': recentBehaviorEvents,
  };

  factory DiscoveryTastePreferenceConfig.fromJson(Map<String, dynamic> json) {
    final rawDislikedArtists = <String, int>{};
    if (json['dislikedArtistCounts'] is Map) {
      (json['dislikedArtistCounts'] as Map).forEach((k, v) {
        final c = (v as num?)?.toInt() ?? 0;
        if (c > 0) rawDislikedArtists[k.toString()] = c;
      });
    }
    final rawBoosts = <String, double>{};
    if (json['artistAffinityBoosts'] is Map) {
      (json['artistAffinityBoosts'] as Map).forEach((k, v) {
        final d = (v as num?)?.toDouble() ?? 0.0;
        if (d > 0) rawBoosts[k.toString()] = d;
      });
    }
    final rawCatScores = <String, double>{};
    if (json['categoryAffinityScores'] is Map) {
      (json['categoryAffinityScores'] as Map).forEach((k, v) {
        final d = (v as num?)?.toDouble() ?? 0.0;
        if (d > 0) rawCatScores[k.toString()] = d;
      });
    }
    final rawLastPlayed = <String, int>{};
    if (json['trackLastPlayedAtMs'] is Map) {
      (json['trackLastPlayedAtMs'] as Map).forEach((k, v) {
        final ts = (v as num?)?.toInt() ?? 0;
        if (ts > 0) rawLastPlayed[k.toString()] = ts;
      });
    }
    return DiscoveryTastePreferenceConfig(
      exploreBalance: ((json['exploreBalance'] as num?)?.toDouble() ?? 0.42)
          .clamp(0.0, 1.0),
      lastVibeModeId: (json['lastVibeModeId'] as String?) ?? 'familiar',
      lastSpatialEqPreset:
          (json['lastSpatialEqPreset'] as String?) ?? '纯净直通',
      lastDiscoveryPlatformId:
          (json['lastDiscoveryPlatformId'] as String?) ?? 'xiangyue',
      onlyUnheardInDiscovery:
          (json['onlyUnheardInDiscovery'] as bool?) ?? false,
      trackCooldownHours:
          ((json['trackCooldownHours'] as num?)?.toInt() ?? 24).clamp(0, 168),
      quickSkipBlacklistEnabled:
          (json['quickSkipBlacklistEnabled'] as bool?) ?? true,
      quickSkipBlacklistSeconds:
          ((json['quickSkipBlacklistSeconds'] as num?)?.toInt() ??
                  quickSkipBlacklistThresholdSeconds)
              .clamp(5, 120),
      totalCompletedCount:
          ((json['totalCompletedCount'] as num?)?.toInt() ?? 0).clamp(0, 999999),
      totalQuickSkipCount:
          ((json['totalQuickSkipCount'] as num?)?.toInt() ?? 0).clamp(0, 999999),
      dislikedSongIds: (json['dislikedSongIds'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      dislikedTrackKeys:
          (json['dislikedTrackKeys'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList(),
      dislikedArtistCounts: rawDislikedArtists,
      artistAffinityBoosts: rawBoosts,
      categoryAffinityScores: rawCatScores,
      recentCategoryIds:
          (json['recentCategoryIds'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList(),
      trackLastPlayedAtMs: rawLastPlayed,
      recentBehaviorEvents: (json['recentBehaviorEvents'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .take(300)
          .toList(),
    );
  }
}

/// 长时间未播放自动触发的后台策略
enum IdleAutoAction {
  releaseBackground,
  exitApp;

  String get label => switch (this) {
    IdleAutoAction.releaseBackground => '仅释放后台（推荐）',
    IdleAutoAction.exitApp => '释放后台并退出 App',
  };

  static IdleAutoAction fromName(String? raw) {
    if (raw == IdleAutoAction.exitApp.name) {
      return IdleAutoAction.exitApp;
    }
    return IdleAutoAction.releaseBackground;
  }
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
    this.lastFullSourceCheckupAtMs = 0,
    this.lastOnlineRepoProbeAtMs = 0,
    this.enableBubbleAnimation = true,
    this.customFontFilePath = '',
    this.customFontDisplayName = '',
    this.customPlayerBgImagePath = '',
    this.customPlayerBgBlur = 1.6,
    this.customPlayerBgDim = 0.14,
    this.customComponentBgImagePath = '',
    this.customComponentBgOpacity = 0.34,
    this.customSettingsBgImagePath = '',
    this.customSettingsBgOpacity = 0.22,
    this.sideDrawerPlayPromptEnabled = true,
    this.idleAutoReleaseEnabled = false,
    int idleAutoReleaseMinutes = 30,
    this.idleAutoAction = IdleAutoAction.releaseBackground,
    this.appIconPresetId = 'default',
    this.customAppIconImagePath = '',
    this.customAppIconLabel = '享乐',
    String activeLibraryKey = 'src:src_local_default',
    List<String>? activeLibraryKeys,
    this.playlistMultiCombineMode = true,
    List<String>? playlistHiddenLabelKeys,
    List<String>? playlistShownLabelKeys,
    DiscoveryTastePreferenceConfig? discoveryPreference,
  }) : idleAutoReleaseMinutes = idleAutoReleaseMinutes.clamp(5, 240),
       librarySources = librarySources ?? _defaultSources(),
       platforms = platforms ?? _defaultPlatforms(),
       lyrics = lyrics ?? LyricsAdaptConfig(),
       audio = audio ?? AudioEngineConfig(),
       download = download ?? DownloadConfig(),
       gitee = gitee ?? GiteeConfig(),
       discoveryPreference =
           discoveryPreference ?? DiscoveryTastePreferenceConfig(),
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
  final DiscoveryTastePreferenceConfig discoveryPreference;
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

  /// 上次全量音源（内置 + 自定义）全平台有效性自动巡检的毫秒时间戳（用于每 24 小时自动巡检与最优置顶）
  int lastFullSourceCheckupAtMs;

  /// 上次在线音源仓库只读探测的毫秒时间戳（用于每 24 小时后台发现未安装优质源并展示提示）
  int lastOnlineRepoProbeAtMs;
  bool enableBubbleAnimation;

  /// 全局自定义本地字体文件路径与显示名（空字符串代表使用系统默认字体）
  String customFontFilePath;
  String customFontDisplayName;

  /// 播放主界面自定义背景壁纸路径、模糊度（0~16）与柔和暗化遮罩（0~0.65）
  String customPlayerBgImagePath;
  double customPlayerBgBlur;
  double customPlayerBgDim;

  /// 底部异型操控岛与陪伴角色区自定义组件背景纹理图路径与不透明度（0.08~0.85）
  String customComponentBgImagePath;
  double customComponentBgOpacity;

  /// 设置中心与弹窗面板自定义背景图片路径与不透明度（0.06~0.55）
  String customSettingsBgImagePath;
  double customSettingsBgOpacity;

  /// 展开侧滑「律动空间」且当前播放非律动空间曲目时，是否弹窗询问切换播放（默认 true；勾选不再提示后置 false，可在设置中重新开启）
  bool sideDrawerPlayPromptEnabled;

  /// 是否开启「长时间未播放自动释放后台 / 退出 App」（默认关闭）
  bool idleAutoReleaseEnabled;

  /// 长时间未播放自动触发时长（分钟）：默认 30 分钟，范围 5–240 分钟
  int idleAutoReleaseMinutes;

  /// 长时间未播放到期后的动作：仅释放后台前台服务 或 直接退出 App
  IdleAutoAction idleAutoAction;

  /// 自定义本 App 桌面图标预设 ID（default / emerald / obsidian / sunset / pure_white）及相册自定义快捷图标配置
  String appIconPresetId;
  String customAppIconImagePath;
  String customAppIconLabel;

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
      url: 'https://77f77.48364836.xyz/lx/?dir=V270101%2F%E4%BC%98%E8%B4%A8%2F',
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
    'discoveryPreference': discoveryPreference.toJson(),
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
    'lastFullSourceCheckupAtMs': lastFullSourceCheckupAtMs,
    'lastOnlineRepoProbeAtMs': lastOnlineRepoProbeAtMs,
    'enableBubbleAnimation': enableBubbleAnimation,
    'customFontFilePath': customFontFilePath,
    'customFontDisplayName': customFontDisplayName,
    'customPlayerBgImagePath': customPlayerBgImagePath,
    'customPlayerBgBlur': customPlayerBgBlur,
    'customPlayerBgDim': customPlayerBgDim,
    'customComponentBgImagePath': customComponentBgImagePath,
    'customComponentBgOpacity': customComponentBgOpacity,
    'customSettingsBgImagePath': customSettingsBgImagePath,
    'customSettingsBgOpacity': customSettingsBgOpacity,
    'sideDrawerPlayPromptEnabled': sideDrawerPlayPromptEnabled,
    'idleAutoReleaseEnabled': idleAutoReleaseEnabled,
    'idleAutoReleaseMinutes': idleAutoReleaseMinutes,
    'idleAutoAction': idleAutoAction.name,
    'appIconPresetId': appIconPresetId,
    'customAppIconImagePath': customAppIconImagePath,
    'customAppIconLabel': customAppIconLabel,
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
      discoveryPreference: json['discoveryPreference'] is Map<String, dynamic>
          ? DiscoveryTastePreferenceConfig.fromJson(
              json['discoveryPreference'] as Map<String, dynamic>,
            )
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
      lastFullSourceCheckupAtMs:
          ((json['lastFullSourceCheckupAtMs'] as num?)?.toInt() ?? 0)
              .clamp(0, 1 << 62),
      lastOnlineRepoProbeAtMs:
          ((json['lastOnlineRepoProbeAtMs'] as num?)?.toInt() ?? 0)
              .clamp(0, 1 << 62),
      enableBubbleAnimation: (json['enableBubbleAnimation'] as bool?) ?? true,
      customFontFilePath: (json['customFontFilePath'] as String?) ?? '',
      customFontDisplayName: (json['customFontDisplayName'] as String?) ?? '',
      customPlayerBgImagePath:
          (json['customPlayerBgImagePath'] as String?) ?? '',
      customPlayerBgBlur:
          ((json['customPlayerBgBlur'] as num?)?.toDouble() ?? 1.6)
              .clamp(0.0, 16.0),
      customPlayerBgDim:
          ((json['customPlayerBgDim'] as num?)?.toDouble() ?? 0.14)
              .clamp(0.0, 0.65),
      customComponentBgImagePath:
          (json['customComponentBgImagePath'] as String?) ?? '',
      customComponentBgOpacity:
          ((json['customComponentBgOpacity'] as num?)?.toDouble() ?? 0.34)
              .clamp(0.08, 0.85),
      customSettingsBgImagePath:
          (json['customSettingsBgImagePath'] as String?) ?? '',
      customSettingsBgOpacity:
          ((json['customSettingsBgOpacity'] as num?)?.toDouble() ?? 0.22)
              .clamp(0.06, 0.55),
      sideDrawerPlayPromptEnabled:
          (json['sideDrawerPlayPromptEnabled'] as bool?) ?? true,
      idleAutoReleaseEnabled:
          (json['idleAutoReleaseEnabled'] as bool?) ?? false,
      idleAutoReleaseMinutes:
          ((json['idleAutoReleaseMinutes'] as num?)?.toInt() ?? 30)
              .clamp(5, 240),
      idleAutoAction: IdleAutoAction.fromName(json['idleAutoAction'] as String?),
      appIconPresetId: (json['appIconPresetId'] as String?)?.isNotEmpty == true
          ? (json['appIconPresetId'] as String)
          : 'default',
      customAppIconImagePath:
          (json['customAppIconImagePath'] as String?) ?? '',
      customAppIconLabel:
          (json['customAppIconLabel'] as String?)?.trim().isNotEmpty == true
          ? (json['customAppIconLabel'] as String).trim()
          : '享乐',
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
