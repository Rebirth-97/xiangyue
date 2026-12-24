import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

class PlatformImportResult {
  const PlatformImportResult({
    required this.success,
    required this.songs,
    required this.message,
  });

  final bool success;
  final List<SongInfo> songs;
  final String message;
}

class PlatformPlaylistImporter {
  PlatformPlaylistImporter._();

  static String? lastImportSummary;

  static Future<PlatformImportResult> importFromPlatform({
    required ThirdPartyPlatform platform,
    required String rawInput,
    required AudioQuality defaultQuality,
    String? cookieOrToken,
    void Function(int loaded, int total)? onProgress,
  }) async {
    return const PlatformImportResult(
      success: false,
      songs: [],
      message: 'Web 端受浏览器跨域限制，请在 Android 手机端执行第三方平台真实歌单导入',
    );
  }
}
