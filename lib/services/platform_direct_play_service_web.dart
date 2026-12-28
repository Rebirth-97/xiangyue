import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

class DirectPlayResolveResult {
  const DirectPlayResolveResult({
    required this.success,
    this.url,
    this.platformLabel,
    this.actualQuality,
    this.headers,
  });

  final bool success;
  final String? url;
  final String? platformLabel;
  final AudioQuality? actualQuality;
  final Map<String, String>? headers;
}

class PlatformDirectPlayService {
  PlatformDirectPlayService._();

  static Future<DirectPlayResolveResult> tryResolveNativeHighQuality({
    required SongInfo song,
    required PlayerSettings settings,
    required AudioQuality requestedQuality,
  }) async {
    return const DirectPlayResolveResult(success: false);
  }
}
