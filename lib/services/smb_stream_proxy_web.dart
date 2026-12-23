import '../models/player_settings.dart';

/// Web 端占位实现（浏览器不支持原生 SMB 代理）
class SmbStreamProxy {
  SmbStreamProxy._();

  static Future<String?> registerTrack({
    required LibrarySource source,
    required String smbPath,
    required String fileName,
    int? knownSize,
  }) async {
    return null;
  }
}
