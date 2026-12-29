/// 歌词行模型
class LyricLine {
  const LyricLine({required this.timestamp, required this.text});

  final Duration timestamp;
  final String text;

  Map<String, dynamic> toJson() => {
    'ms': timestamp.inMilliseconds,
    'text': text,
  };

  factory LyricLine.fromJson(Map<String, dynamic> json) => LyricLine(
    timestamp: Duration(milliseconds: (json['ms'] as num?)?.toInt() ?? 0),
    text: (json['text'] as String?) ?? '',
  );

  static final RegExp _cjkRe = RegExp(r'[\u4e00-\u9fff]');
  static final RegExp _latinRe = RegExp(r'[A-Za-z]');

  static int _countMatches(RegExp re, String s) => re.allMatches(s).length;

  static int _visualWidth(String s) {
    int w = 0;
    for (final rune in s.runes) {
      w += rune > 0x7F ? 2 : 1;
    }
    return w;
  }

  static ({String primary, String? secondary, bool isBilingual})?
      _orderBilingualPair(String a, String b) {
    final sa = a.trim();
    final sb = b.trim();
    if (sa.isEmpty || sb.isEmpty) return null;
    final aCjk = _countMatches(_cjkRe, sa);
    final bCjk = _countMatches(_cjkRe, sb);
    final aLat = _countMatches(_latinRe, sa);
    final bLat = _countMatches(_latinRe, sb);
    if (aCjk > 0 && bCjk == 0 && bLat >= 2) {
      return (primary: sa, secondary: sb, isBilingual: true);
    }
    if (bCjk > 0 && aCjk == 0 && aLat >= 2) {
      return (primary: sb, secondary: sa, isBilingual: true);
    }
    return null;
  }

  /// 智能将中英文混排或超长歌词拆分为两行：双语行强制「顶部中文，底部英文」
  static ({String primary, String? secondary, bool isBilingual})
      splitDisplayLines(String raw, {int wrapVisualWidth = 28}) {
    final text = raw.trim();
    if (text.isEmpty) {
      return (primary: '', secondary: null, isBilingual: false);
    }

    // 1. 显式换行
    if (text.contains('\n')) {
      final parts = text
          .split(RegExp(r'\r?\n'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parts.length >= 2) {
        final pair = _orderBilingualPair(parts[0], parts.sublist(1).join(' '));
        if (pair != null) return pair;
        return (
          primary: parts[0],
          secondary: parts.sublist(1).join(' '),
          isBilingual: false,
        );
      }
    }

    // 2. 常见双语分隔符（" · "、" / "、" | "、" — "、" – "、全角空格、多空格、" - "）
    for (final sep in const [
      ' · ',
      ' / ',
      ' | ',
      ' — ',
      ' – ',
      ' - ',
      '　',
    ]) {
      final idx = text.indexOf(sep);
      if (idx > 0 && idx + sep.length < text.length) {
        final left = text.substring(0, idx);
        final right = text.substring(idx + sep.length);
        final pair = _orderBilingualPair(left, right);
        if (pair != null) return pair;
      }
    }
    final multiSpace = RegExp(r'\s{2,}').firstMatch(text);
    if (multiSpace != null) {
      final left = text.substring(0, multiSpace.start);
      final right = text.substring(multiSpace.end);
      final pair = _orderBilingualPair(left, right);
      if (pair != null) return pair;
    }

    // 3. 括号双语：如 "我爱你 (I love you)" 或 "I love you（我爱你）"
    final parenMatch = RegExp(r'^(.+?)\s*[\(（]([^()（）]+)[\)）]\s*$')
        .firstMatch(text);
    if (parenMatch != null) {
      final outer = parenMatch.group(1) ?? '';
      final inner = parenMatch.group(2) ?? '';
      final pair = _orderBilingualPair(outer, inner);
      if (pair != null) return pair;
    }

    // 4. 无分隔符的连续中英双语："English sentence 中文翻译" 或 "中文翻译 English sentence"
    final enThenCn = RegExp(
      r"^([A-Za-z0-9',.!?\-:\s]{6,}?)\s*([\u4e00-\u9fff].{1,})$",
    ).firstMatch(text);
    if (enThenCn != null) {
      final pair = _orderBilingualPair(
        enThenCn.group(1) ?? '',
        enThenCn.group(2) ?? '',
      );
      if (pair != null && _countMatches(_latinRe, pair.secondary ?? '') >= 5) {
        return pair;
      }
    }
    final cnThenEn = RegExp(
      r"^([\u4e00-\u9fff\u3000-\u303f\uff00-\uffef\s]{2,}?)\s*([A-Za-z][A-Za-z0-9',.!?\-:\s]{5,})$",
    ).firstMatch(text);
    if (cnThenEn != null) {
      final pair = _orderBilingualPair(
        cnThenEn.group(1) ?? '',
        cnThenEn.group(2) ?? '',
      );
      if (pair != null && _countMatches(_latinRe, pair.secondary ?? '') >= 5) {
        return pair;
      }
    }

    // 5. 超长单语歌词均衡折成两行（优先在靠近中点的标点或空格处断开）
    final totalW = _visualWidth(text);
    if (totalW <= wrapVisualWidth) {
      return (primary: text, secondary: null, isBilingual: false);
    }
    final targetW = totalW / 2.0;
    int bestSplit = -1;
    double bestScore = double.infinity;
    final breakPunct = RegExp(r'[，。、；：！？,.;!?\s/·—–]');
    int runningW = 0;
    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      runningW += ch.runes.first > 0x7F ? 2 : 1;
      if (i < 2 || i >= text.length - 2) continue;
      if (breakPunct.hasMatch(ch)) {
        final dist = (runningW - targetW).abs();
        if (dist < bestScore) {
          bestScore = dist;
          bestSplit = i;
        }
      }
    }
    if (bestSplit != -1 && bestScore <= totalW * 0.28) {
      final keepLeftPunct = text[bestSplit].trim().isNotEmpty &&
          RegExp(r'[，。、；：！？,.;!?]').hasMatch(text[bestSplit]);
      final p1 = text.substring(0, keepLeftPunct ? bestSplit + 1 : bestSplit).trim();
      final p2 = text.substring(bestSplit + 1).trim();
      if (p1.isNotEmpty && p2.isNotEmpty) {
        return (primary: p1, secondary: p2, isBilingual: false);
      }
    }
    // 纯中文无标点超长句按视觉宽度中点拆分
    runningW = 0;
    int midIdx = text.length ~/ 2;
    for (int i = 0; i < text.length; i++) {
      runningW += text[i].runes.first > 0x7F ? 2 : 1;
      if (runningW >= targetW) {
        midIdx = i + 1;
        break;
      }
    }
    midIdx = midIdx.clamp(1, text.length - 1);
    return (
      primary: text.substring(0, midIdx).trim(),
      secondary: text.substring(midIdx).trim(),
      isBilingual: false,
    );
  }
}

/// 音质枚举（对应本地无损分级与自定义音源 4 档标准）
enum AudioQuality {
  hiRes('Hi-Res', 'HR', 'flac24bit', '母带级 24bit'),
  sq('SQ', 'SQ', 'flac', '无损 FLAC'),
  hq('HQ', 'HQ', '320k', '高品 320kbps'),
  standard('标准', 'SD', '128k', '标准 128kbps');

  const AudioQuality(
    this.badgeLabel,
    this.iconCode,
    this.lxQualityCode,
    this.description,
  );

  final String badgeLabel;
  final String iconCode;
  final String lxQualityCode;
  final String description;

  AudioQuality next() {
    final values = AudioQuality.values;
    return values[(index + 1) % values.length];
  }

  static AudioQuality fromName(String? name) {
    for (final v in AudioQuality.values) {
      if (v.name == name) return v;
    }
    return AudioQuality.standard;
  }
}

/// 循环播放模式
enum PlayLoopMode {
  listLoop('列表循环'),
  singleLoop('单曲循环'),
  shuffle('随机播放');

  const PlayLoopMode(this.label);

  final String label;

  PlayLoopMode next() {
    final values = PlayLoopMode.values;
    return values[(index + 1) % values.length];
  }

  static PlayLoopMode fromName(String? name) {
    for (final v in PlayLoopMode.values) {
      if (v.name == name) return v;
    }
    return PlayLoopMode.listLoop;
  }
}

/// 歌曲信息模型
class SongInfo {
  const SongInfo({
    required this.id,
    required this.title,
    required this.artist,
    required this.quality,
    required this.duration,
    required this.initialPosition,
    required this.lyrics,
    this.sourceId,
    this.fileUri,
    this.formatCode,
    this.fileSizeBytes,
    this.onlineSource,
    this.onlineMeta,
    this.coverUri,
    this.audioSpecLabel,
  });

  final String id;
  final String title;
  final String artist;
  final AudioQuality quality;
  final Duration duration;
  final Duration initialPosition;
  final List<LyricLine> lyrics;
  final String? sourceId;
  final String? fileUri;
  final String? formatCode;
  final int? fileSizeBytes;

  /// 在线平台标识（如 'wy' / 'tx' / 'kg' / 'kw' / 'mf'），非空表示支持多档音质切换
  final String? onlineSource;

  /// 在线歌曲元数据（songmid / songId / hash 等），用于自定义音源实时解析不同音质直链
  final Map<String, dynamic>? onlineMeta;

  /// 歌曲封面路径（本地缓存图片绝对路径或 https 封面直链）
  final String? coverUri;

  /// 音频真实规格说明（如 '24bit / 96kHz'、'16bit / 44.1kHz'、'320kbps'）
  final String? audioSpecLabel;

  /// 是否为支持切换音质的第三方/在线平台歌曲（本地/NAS 固定格式文件返回 false）
  bool get isSwitchableOnlineTrack =>
      onlineSource != null && onlineSource!.isNotEmpty;

  /// 在本地曲库歌单中是否尚未下载到本地磁盘（远程/NAS/平台曲库无需提示，仅本地曲库展示提示）
  bool get isUndownloadedForLocalLibrary {
    if (!isSwitchableOnlineTrack) {
      final u = fileUri?.trim() ?? '';
      return u.isEmpty || u.startsWith('http://') || u.startsWith('https://');
    }
    final localSaved =
        onlineMeta?['downloadedLocalPath']?.toString().trim() ?? '';
    return localSaved.isEmpty;
  }

  SongInfo copyWith({
    Duration? duration,
    List<LyricLine>? lyrics,
    AudioQuality? quality,
    String? sourceId,
    String? fileUri,
    String? formatCode,
    Map<String, dynamic>? onlineMeta,
    String? coverUri,
    String? audioSpecLabel,
  }) {
    return SongInfo(
      id: id,
      title: title,
      artist: artist,
      quality: quality ?? this.quality,
      duration: duration ?? this.duration,
      initialPosition: initialPosition,
      lyrics: lyrics ?? this.lyrics,
      sourceId: sourceId ?? this.sourceId,
      fileUri: fileUri ?? this.fileUri,
      formatCode: formatCode ?? this.formatCode,
      fileSizeBytes: fileSizeBytes,
      onlineSource: onlineSource,
      onlineMeta: onlineMeta ?? this.onlineMeta,
      coverUri: coverUri ?? this.coverUri,
      audioSpecLabel: audioSpecLabel ?? this.audioSpecLabel,
    );
  }

  /// 导入来源平台 id（kugou / qqmusic / netease / qishui / kuwo），兼容旧数据按 onlineSource 推断
  String? get importPlatformId {
    final tagged = onlineMeta?['importPlatform'];
    if (tagged is String && tagged.isNotEmpty) return tagged;
    return null;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'quality': quality.name,
    'durationMs': duration.inMilliseconds,
    'initialPositionMs': initialPosition.inMilliseconds,
    'lyrics': lyrics.map((l) => l.toJson()).toList(),
    if (sourceId != null) 'sourceId': sourceId,
    if (fileUri != null) 'fileUri': fileUri,
    if (formatCode != null) 'formatCode': formatCode,
    if (fileSizeBytes != null) 'fileSizeBytes': fileSizeBytes,
    if (onlineSource != null) 'onlineSource': onlineSource,
    if (onlineMeta != null) 'onlineMeta': onlineMeta,
    if (coverUri != null) 'coverUri': coverUri,
    if (audioSpecLabel != null) 'audioSpecLabel': audioSpecLabel,
  };

  factory SongInfo.fromJson(Map<String, dynamic> json) {
    final rawLyrics = json['lyrics'] as List<dynamic>? ?? const [];
    final rawMeta = json['onlineMeta'];
    return SongInfo(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '未知曲目',
      artist: (json['artist'] as String?) ?? '未知歌手',
      quality: AudioQuality.fromName(json['quality'] as String?),
      duration: Duration(
        milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0,
      ),
      initialPosition: Duration(
        milliseconds: (json['initialPositionMs'] as num?)?.toInt() ?? 0,
      ),
      lyrics: rawLyrics
          .whereType<Map<String, dynamic>>()
          .map(LyricLine.fromJson)
          .toList(growable: false),
      sourceId: json['sourceId'] as String?,
      fileUri: json['fileUri'] as String?,
      formatCode: json['formatCode'] as String?,
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      onlineSource: json['onlineSource'] as String?,
      onlineMeta: rawMeta is Map ? Map<String, dynamic>.from(rawMeta) : null,
      coverUri: json['coverUri'] as String?,
      audioSpecLabel: json['audioSpecLabel'] as String?,
    );
  }
}

/// 内置模拟曲库与带时间戳的歌词数据
class MockMusicData {
  MockMusicData._();

  static const List<SongInfo> playlist = [
    SongInfo(
      id: 'summer_dawn',
      title: '夏日晨曦 (Summer Dawn)',
      artist: '苏见晴 (Sujing)',
      quality: AudioQuality.hiRes,
      duration: Duration(minutes: 4, seconds: 15),
      initialPosition: Duration(minutes: 1, seconds: 42),
      lyrics: [
        LyricLine(timestamp: Duration(seconds: 0), text: '夏日晨曦 - 苏见晴'),
        LyricLine(timestamp: Duration(seconds: 12), text: '天边泛起一抹浅浅的蔚蓝'),
        LyricLine(timestamp: Duration(seconds: 26), text: '露珠在窗台折射柔和光线'),
        LyricLine(timestamp: Duration(seconds: 40), text: '戴上耳机隔绝喧嚣的街巷'),
        LyricLine(timestamp: Duration(seconds: 56), text: '云朵在远方慢慢舒展翅膀'),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 10),
          text: '穿过斑驳树影洒落在肩上',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 24),
          text: '呼吸着空气里青草的芬芳',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 38),
          text: '听风轻拂过树梢，带着清晨的微光',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 48),
          text: '这一刻世界很静，只有旋律在流淌',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 2),
          text: '气泡载着心事飘向晴朗的天窗',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 16),
          text: '每个音符都在光影里轻轻晃荡',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 32),
          text: '把疲惫都留在昨夜未眠的月光',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 48),
          text: '此刻只需闭上眼感受心跳节拍',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 5),
          text: '海风吹散云雾露出盛夏的晴空',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 22),
          text: '温柔的旋律陪我走过漫长白昼',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 40),
          text: '听风轻拂过树梢，带着清晨的微光',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 56),
          text: '愿这首歌永远停在最美的时光',
        ),
      ],
    ),
    SongInfo(
      id: 'sea_breeze',
      title: '晴空气泡 (Sky Bubbles)',
      artist: '林屿白 (Linyu)',
      quality: AudioQuality.hiRes,
      duration: Duration(minutes: 3, seconds: 48),
      initialPosition: Duration(seconds: 52),
      lyrics: [
        LyricLine(timestamp: Duration(seconds: 0), text: '晴空气泡 - 林屿白'),
        LyricLine(timestamp: Duration(seconds: 12), text: '午后的风吹过蓝色海岸线'),
        LyricLine(timestamp: Duration(seconds: 24), text: '阳光在水面跳跃成碎金点点'),
        LyricLine(timestamp: Duration(seconds: 36), text: '云影在远方海面轻轻停驻'),
        LyricLine(timestamp: Duration(seconds: 48), text: '透明气泡升起在云端漫游'),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 2),
          text: '带走所有未曾说出口的温柔',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 16),
          text: '耳机里的和弦像海浪般轻柔',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 30),
          text: '时间慢下来停留在这一秒钟',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 44),
          text: '微风拂过指尖唤醒沉睡的梦',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 58),
          text: '在湛蓝天际写下夏日的回响',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 14),
          text: '白色浪花卷起一路清凉微风',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 30),
          text: '把每个瞬间折成发光的纸船',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 46),
          text: '沿着日光漂向遥远的灯塔旁',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 2),
          text: '此刻心跳和海浪同频共振着',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 20),
          text: '直到星光点亮远方整片海洋',
        ),
      ],
    ),
    SongInfo(
      id: 'morning_melody',
      title: '微光旋律 (Dawn Melody)',
      artist: '苏见晴 (Sujing)',
      quality: AudioQuality.sq,
      duration: Duration(minutes: 4, seconds: 4),
      initialPosition: Duration(minutes: 1, seconds: 10),
      lyrics: [
        LyricLine(timestamp: Duration(seconds: 0), text: '微光旋律 - 苏见晴'),
        LyricLine(timestamp: Duration(seconds: 14), text: '清晨第一缕风轻轻推开窗'),
        LyricLine(timestamp: Duration(seconds: 28), text: '白色云层透出温暖的鹅黄'),
        LyricLine(timestamp: Duration(seconds: 42), text: '把思绪调成最舒缓的频道'),
        LyricLine(timestamp: Duration(seconds: 56), text: '远处街道还未醒来的宁静'),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 8),
          text: '让清澈的琴声在耳畔环绕',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 22),
          text: '不需要言语也能听懂心跳',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 36),
          text: '所有美好都在此刻静静停靠',
        ),
        LyricLine(
          timestamp: Duration(minutes: 1, seconds: 52),
          text: '沿着光的方向继续轻声歌唱',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 8),
          text: '微风穿过树叶奏响轻快节拍',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 24),
          text: '露水折射出七彩透明的光环',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 40),
          text: '每段旋律都像温柔的晴朗约定',
        ),
        LyricLine(
          timestamp: Duration(minutes: 2, seconds: 58),
          text: '陪我把漫长旅途走成一首诗',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 16),
          text: '让每一次聆听都充满晴朗力量',
        ),
        LyricLine(
          timestamp: Duration(minutes: 3, seconds: 36),
          text: '在晨光里慢慢收藏整季温柔',
        ),
      ],
    ),
  ];

  /// 格式化时间为 mm:ss
  static String formatDuration(Duration d) {
    final totalSeconds = d.inSeconds.clamp(0, 35999);
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  /// 格式化文件大小（如 42.5 MB）
  static String formatFileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '--:--';
    const mb = 1024 * 1024;
    if (bytes >= mb) {
      return '${(bytes / mb).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  /// 曲目列表右侧展示：始终显示 mm:ss 时长格式（未解析出时长时显示 --:--，不显示文件体积）
  static String formatTrackDuration(SongInfo song) {
    if (song.duration > Duration.zero) {
      return formatDuration(song.duration);
    }
    return '--:--';
  }
}
