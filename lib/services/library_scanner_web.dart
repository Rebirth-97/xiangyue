import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 曲库扫描结果
class LibraryScanResult {
  const LibraryScanResult({
    required this.success,
    required this.songs,
    required this.message,
    this.latencyMs,
    this.availableShares = const [],
  });

  final bool success;
  final List<SongInfo> songs;
  final String message;
  final int? latencyMs;
  final List<String> availableShares;
}

/// Web 预览端扫描提示实现（浏览器安全沙箱不支持原生 SMB / 本地目录遍历，真机 Android 端已完整启用）
class LibraryScannerService {
  LibraryScannerService._();

  static Future<LibraryScanResult> scanSource(LibrarySource source) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return LibraryScanResult(
      success: false,
      songs: const [],
      message: 'Web 浏览器沙箱无法直接扫描 ${source.protocol} / 本地文件，请在 Android 手机端执行曲库扫描。',
    );
  }
}
