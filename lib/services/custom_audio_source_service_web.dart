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

  static Future<CustomAudioSource> importFromUrl(String url, {String? hintName}) async {
    throw UnsupportedError('Web 端受浏览器跨域限制，请在 Android 手机端导入自定义 JS 音源');
  }

  static Future<CustomAudioSource> importFromLocalFile(String filePath) async {
    throw UnsupportedError('Web 端不支持直接读取本地文件路径，请在 Android 手机端操作');
  }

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
