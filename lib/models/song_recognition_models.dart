/// 《享乐》听歌识曲核心状态与结果数据模型（全平台统一共享类型，避免条件导入产生跨库同名类型分裂）
enum SongRecognitionStatus {
  idle,
  listening,
  matched,
  noMatch,
  error,
}

class RecognizedSongItem {
  const RecognizedSongItem({
    required this.title,
    required this.artist,
    this.album = '',
    this.coverUrl = '',
    this.mode = 'internal',
    required this.recognizedAtMs,
    this.offsetSec = -1.0,
    this.captureStartMs = 0,
  });

  final String title;
  final String artist;
  final String album;
  final String coverUrl;
  final String mode;
  final int recognizedAtMs;

  /// 采样起点在原曲中的精确秒数（>=0 表示支持同步进度播放）
  final double offsetSec;

  /// 开始采集有效音频时的毫秒时间戳（用于推算此刻外部音频实时播放进度）
  final int captureStartMs;

  bool get hasValidOffset => offsetSec >= 0.0;

  /// 估算外部正在播放歌曲的当前实时进度
  Duration? estimateCurrentPosition({DateTime? now}) {
    if (!hasValidOffset) return null;
    final baseMs = (offsetSec * 1000).round();
    if (captureStartMs <= 0) {
      return Duration(milliseconds: baseMs.clamp(0, 3600 * 1000));
    }
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final elapsedMs = (nowMs - captureStartMs).clamp(0, 10 * 60 * 1000);
    return Duration(milliseconds: (baseMs + elapsedMs).clamp(0, 3600 * 1000));
  }

  String formatEstimatedPosition({DateTime? now}) {
    final d = estimateCurrentPosition(now: now);
    if (d == null) return '';
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get searchKeyword =>
      artist.trim().isNotEmpty ? '${title.trim()} ${artist.trim()}'.trim() : title.trim();

  /// 生成从精确到清洗后缀的多级候选检索词（如剥离 `(电影《...》主题曲)`、`feat.` 等修饰），大幅提升跨音源命中率
  List<String> get candidateSearchKeywords {
    final out = <String>[];
    void addUnique(String s) {
      final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty && !out.contains(t)) {
        out.add(t);
      }
    }

    addUnique(searchKeyword);

    final cleanTitle = title
        .replaceAll(RegExp(r'[\(\（\[\【][^)\）\]\】]*[\)\）\]\】]'), ' ')
        .replaceAll(RegExp(r'\s+-\s+.*$'), ' ')
        .trim();
    final cleanArtist = artist
        .replaceAll(RegExp(r'\b(feat\.?|ft\.?)\b.*$', caseSensitive: false), ' ')
        .split(RegExp(r'[/&、,，]'))
        .first
        .trim();

    if (cleanTitle.isNotEmpty && cleanArtist.isNotEmpty) {
      addUnique('$cleanTitle $cleanArtist');
    }
    if (cleanTitle.isNotEmpty) {
      addUnique(cleanTitle);
    }
    addUnique(title);
    return out;
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'album': album,
        'coverUrl': coverUrl,
        'mode': mode,
        'recognizedAtMs': recognizedAtMs,
        if (offsetSec >= 0.0) 'offsetSec': offsetSec,
        if (captureStartMs > 0) 'captureStartMs': captureStartMs,
      };

  factory RecognizedSongItem.fromJson(Map<String, dynamic> json) {
    return RecognizedSongItem(
      title: (json['title'] as String?) ?? '',
      artist: (json['artist'] as String?) ?? '',
      album: (json['album'] as String?) ?? '',
      coverUrl: (json['coverUrl'] as String?) ?? '',
      mode: (json['mode'] as String?) ?? 'internal',
      recognizedAtMs: (json['recognizedAtMs'] as num?)?.toInt() ?? 0,
      offsetSec: (json['offsetSec'] as num?)?.toDouble() ?? -1.0,
      captureStartMs: (json['captureStartMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SongRecognitionSnapshot {
  const SongRecognitionSnapshot({
    this.status = SongRecognitionStatus.idle,
    this.mode = 'internal',
    this.level = 0.0,
    this.elapsedSec = 0,
    this.floatingVisible = false,
    this.hasMediaProjection = false,
    this.supportsInternalCapture = true,
    this.lastMatch,
    this.errorMessage = '',
  });

  final SongRecognitionStatus status;
  final String mode;
  final double level;
  final int elapsedSec;
  final bool floatingVisible;
  final bool hasMediaProjection;
  final bool supportsInternalCapture;
  final RecognizedSongItem? lastMatch;
  final String errorMessage;

  bool get isListening => status == SongRecognitionStatus.listening;

  SongRecognitionSnapshot copyWith({
    SongRecognitionStatus? status,
    String? mode,
    double? level,
    int? elapsedSec,
    bool? floatingVisible,
    bool? hasMediaProjection,
    bool? supportsInternalCapture,
    RecognizedSongItem? lastMatch,
    bool clearMatch = false,
    String? errorMessage,
  }) {
    return SongRecognitionSnapshot(
      status: status ?? this.status,
      mode: mode ?? this.mode,
      level: level ?? this.level,
      elapsedSec: elapsedSec ?? this.elapsedSec,
      floatingVisible: floatingVisible ?? this.floatingVisible,
      hasMediaProjection: hasMediaProjection ?? this.hasMediaProjection,
      supportsInternalCapture:
          supportsInternalCapture ?? this.supportsInternalCapture,
      lastMatch: clearMatch ? null : (lastMatch ?? this.lastMatch),
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}
