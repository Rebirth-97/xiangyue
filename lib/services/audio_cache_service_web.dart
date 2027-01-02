import '../models/mock_music_data.dart';

/// Web 平台缓存条目模型占位
class CachedAudioEntry {
  const CachedAudioEntry({
    required this.filePath,
    required this.songId,
    required this.title,
    required this.artist,
    required this.qualityKey,
    required this.qualityLabel,
    required this.formatCode,
    required this.sizeBytes,
    required this.modifiedAt,
    this.hasLyrics = false,
  });

  final String filePath;
  final String songId;
  final String title;
  final String artist;
  final String qualityKey;
  final String qualityLabel;
  final String formatCode;
  final int sizeBytes;
  final DateTime modifiedAt;
  final bool hasLyrics;

  String get formattedSize => '0 KB';
}

/// Web 平台播放缓存占位实现（由浏览器自身 HTTP Cache 处理）
class AudioCacheService {
  AudioCacheService._();

  static const int maxCacheBytes = 512 * 1024 * 1024;

  static String shortHash(String input) => input.hashCode.toRadixString(16);

  static String formatLyricsToLrc(List<LyricLine> lyrics) => '';

  static Future<String?> saveCachedLyrics({
    required String songId,
    required List<LyricLine> lyrics,
    String? audioFilePath,
  }) async => null;

  static Future<String?> loadCachedLyricsLrc({
    required String songId,
    String? audioFilePath,
  }) async => null;

  static Future<String?> getCachedFilePath({
    required String songId,
    required String qualityKey,
  }) async => null;

  static void cancelBackgroundDownloads({
    String? exceptSongId,
    String? exceptQualityKey,
  }) {}

  static Future<String?> cacheUrlInBackground({
    required String songId,
    required String qualityKey,
    required String url,
    Map<String, String>? headers,
    String? extensionHint,
    String? title,
    String? artist,
    String? qualityLabel,
    List<LyricLine>? lyrics,
    bool Function()? isCancelled,
  }) async => null;

  static Future<String?> promoteFileToPermanentCache({
    required String sourceFilePath,
    required String songId,
    required String qualityKey,
    required String extension,
    String? title,
    String? artist,
    String? qualityLabel,
    List<LyricLine>? lyrics,
  }) async => null;

  static Future<List<CachedAudioEntry>> listCachedEntries() async =>
      const <CachedAudioEntry>[];

  static Future<({int count, int totalBytes, String directoryPath})>
  getCacheSummary() async =>
      (count: 0, totalBytes: 0, directoryPath: '浏览器缓存');

  static Future<void> deleteFile(String filePath) async {}

  static Future<void> evict({
    required String songId,
    required String qualityKey,
  }) async {}

  static Future<void> clearAll() async {}
}
