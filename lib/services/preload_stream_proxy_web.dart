import '../models/mock_music_data.dart';

class PreloadPlaybackSource {
  const PreloadPlaybackSource({
    this.localFilePath,
    this.proxyUrl,
    required this.isTemporaryPrebuffer,
  });

  final String? localFilePath;
  final String? proxyUrl;
  final bool isTemporaryPrebuffer;
}

/// Web 平台占位实现（不支持本地临时文件与回环代理）
class PreloadStreamProxy {
  PreloadStreamProxy._();

  static bool hasPreloadEntry({
    required String songId,
    required String qualityKey,
  }) => false;

  static void cancelInflightPreloads({
    String? exceptSongId,
    String? exceptQualityKey,
  }) {}

  static Future<Object?> preloadPartial({
    required String songId,
    required String qualityKey,
    required String url,
    Map<String, String>? headers,
    String? extensionHint,
    String? title,
    String? artist,
    String? qualityLabel,
    List<LyricLine>? lyrics,
    int targetPercent = 50,
    bool promoteToPermanentIfComplete = false,
    bool Function()? isCancelled,
  }) async => null;

  static Future<PreloadPlaybackSource?> preparePlaybackSource({
    required String songId,
    required String qualityKey,
    required bool keepPermanent,
  }) async => null;

  static Future<void> releaseTrack({
    required String songId,
    required String qualityKey,
    required bool keepPermanent,
  }) async {}

  static Future<void> clearAllTemp() async {}
}
