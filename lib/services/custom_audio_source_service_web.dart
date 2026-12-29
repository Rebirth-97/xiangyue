import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

class RepoAudioSourceItem {
  const RepoAudioSourceItem({
    required this.name,
    required this.downloadUrl,
    required this.repoTag,
    this.subtitle = '',
  });

  final String name;
  final String downloadUrl;
  final String repoTag;
  final String subtitle;
}

class ResolveUrlResult {
  const ResolveUrlResult({
    required this.success,
    this.url,
    required this.message,
    this.latencyMs,
  });

  final bool success;
  final String? url;
  final String message;
  final int? latencyMs;
}

/// Web 端占位实现（浏览器跨域与安全限制，自定义 JS 音源引擎在 Android 手机端完整运行）
class CustomAudioSourceService {
  CustomAudioSourceService._();

  static Future<CustomAudioSource> importFromUrl(
    String url, {
    String? hintName,
    bool isBuiltInRepoOrigin = false,
  }) async {
    throw UnsupportedError('Web 端受浏览器跨域限制，请在 Android 手机端导入自定义 JS 音源');
  }

  static Future<CustomAudioSource> importFromLocalFile(String filePath) async {
    throw UnsupportedError('Web 端不支持直接读取本地文件路径，请在 Android 手机端操作');
  }

  static Future<CustomAudioSource> importFromScriptText({
    required String rawScript,
    required String sourceUrl,
    required String fallbackName,
  }) async {
    throw UnsupportedError('Web 端不支持导入本地自定义 JS 音源，请在 Android 手机端操作');
  }

  static Future<({bool ok, bool cancelled, String? fileName, String? uri, String? content, String? error})>
      pickLocalJsFileWithSystemPicker() async => (
        ok: false,
        cancelled: false,
        fileName: null,
        uri: null,
        content: null,
        error: 'Web 端不支持系统本地文件选择器',
      );

  static Future<List<({String name, String path, int sizeBytes})>>
      listLocalJsFilesInDirectory(String dirPath) async => const [];

  static Map<String, dynamic> buildNormalizedLxMusicInfo({
    required String platformCode,
    required Map<String, dynamic> rawMusicInfo,
  }) =>
      Map<String, dynamic>.from(rawMusicInfo);

  static int computeStrictTrackMatchScore({
    required String expectedTitle,
    required String expectedArtist,
    required String candidateTitle,
    required String candidateArtist,
  }) =>
      expectedTitle.trim().toLowerCase() == candidateTitle.trim().toLowerCase() ? 10 : 0;

  static Future<ResolveUrlResult> resolvePlayableUrl({
    required CustomAudioSource source,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
  }) async {
    return const ResolveUrlResult(
      success: false,
      message: 'Web 端不支持原生 JS 音源取链，请在 Android 手机端试听',
    );
  }

  static Future<({ResolveUrlResult result, CustomAudioSource? winner})> raceFastestPlayableUrl({
    required List<CustomAudioSource> sources,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
  }) async {
    return (
      result: const ResolveUrlResult(success: false, message: 'Web 端不支持原生 JS 音源取链'),
      winner: null,
    );
  }

  static Future<({CustomAudioSource? imported, bool valid, int? latencyMs, String message})>
      validateAndImportRepoItem(
    RepoAudioSourceItem item, {
    bool isBuiltInRepo = true,
  }) async {
    return (imported: null, valid: false, latencyMs: null, message: '请在 Android 手机端检测');
  }

  static Future<CustomAudioSource?> autoDetectAndDownloadBestMultiPlatformSource(
    PlayerSettings settings,
  ) async =>
      null;

  static Future<ResolveUrlResult> testCustomSource(CustomAudioSource source) async {
    return const ResolveUrlResult(
      success: false,
      message: '请在 Android 手机端测试 JS 音源取链',
    );
  }

  static Future<List<RepoAudioSourceItem>> fetchRepository(
    AudioSourceRepoConfig repo, {
    bool forceRefresh = false,
  }) async =>
      const [];

  static Future<List<RepoAudioSourceItem>> fetchLx77Repository() async => const [];

  static Future<List<RepoAudioSourceItem>> fetchNairocyRepository() async => const [];

  static Future<List<SongInfo>> searchOnlineSongs({
    required String keyword,
    required String platformCode,
    required AudioQuality defaultQuality,
  }) async =>
      const [];
}
