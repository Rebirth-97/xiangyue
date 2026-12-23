import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

class RealDownloadService {
  RealDownloadService._();

  static Future<String> downloadSong({
    required SongInfo song,
    required PlayerSettings settings,
    required DownloadTask task,
    required void Function() onProgress,
    AudioQuality? overrideQuality,
    String? overrideDirectory,
    bool? overrideDownloadLyrics,
  }) async {
    throw UnsupportedError('Web 端不支持直接写入本地存储，请在 Android 手机端执行离线下载');
  }
}
