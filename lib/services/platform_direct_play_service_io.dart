import 'dart:convert';
import 'dart:io';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 平台原生高品质直链解析结果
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

/// 对应平台原生高品质播放服务（优先使用已登录平台官方高品质完整直链；
/// 若未登录、无版权、仅返回 30 秒试听片段或无法满足目标高品质，返回 `success: false` 以便无缝回退到《享乐》自定义 JS 音源）。
class PlatformDirectPlayService {
  PlatformDirectPlayService._();

  static Future<DirectPlayResolveResult> tryResolveNativeHighQuality({
    required SongInfo song,
    required PlayerSettings settings,
    required AudioQuality requestedQuality,
  }) async {
    final code = (song.onlineSource ?? '').toLowerCase().trim();
    if (code.isEmpty) {
      return const DirectPlayResolveResult(success: false);
    }
    final meta = song.onlineMeta ?? const <String, dynamic>{};
    if (meta['noHash'] == true) {
      return const DirectPlayResolveResult(success: false);
    }

    switch (code) {
      case 'wy':
        return _tryNetEaseDirect(song: song, settings: settings, quality: requestedQuality);
      case 'kw':
        return _tryKuwoDirect(song: song, quality: requestedQuality);
      default:
        // QQ / 酷狗 / 汽水官方加密直链在未授权/VIP 时多为试听片段，直接交由自定义 JS 音源无损取链
        return const DirectPlayResolveResult(success: false);
    }
  }

  static ThirdPartyPlatform? _findPlatform(PlayerSettings settings, String id) {
    for (final p in settings.platforms) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// 网易云官方高品质完整直链（仅在用户已登录网易云 Cookie 时尝试，严格过滤 30s 试听片段）
  static Future<DirectPlayResolveResult> _tryNetEaseDirect({
    required SongInfo song,
    required PlayerSettings settings,
    required AudioQuality quality,
  }) async {
    final plat = _findPlatform(settings, 'netease');
    final cookie = plat?.authCookie.trim() ?? '';
    if (cookie.isEmpty) {
      return const DirectPlayResolveResult(success: false);
    }
    final songId = (song.onlineMeta?['id'] ?? song.onlineMeta?['songmid'] ?? '').toString().trim();
    if (songId.isEmpty || !RegExp(r'^\d+$').hasMatch(songId)) {
      return const DirectPlayResolveResult(success: false);
    }

    final level = switch (quality) {
      AudioQuality.hiRes => 'hires',
      AudioQuality.sq => 'lossless',
      AudioQuality.hq => 'exhigh',
      AudioQuality.standard => 'standard',
    };

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final uri = Uri.parse(
        'https://interface3.music.163.com/api/song/enhance/player/url/v1?ids=[$songId]&level=$level&encodeType=flac',
      );
      final req = await client.getUrl(uri);
      req.headers.set('Cookie', cookie);
      req.headers.set('Referer', 'https://music.163.com/');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      final data = (decoded as Map?)?['data'] as List?;
      if (data == null || data.isEmpty || data.first is! Map) {
        return const DirectPlayResolveResult(success: false);
      }
      final item = data.first as Map;
      final url = item['url']?.toString().trim() ?? '';
      final freeTrial = item['freeTrialInfo'];
      final br = (item['br'] as num?)?.toInt() ?? 0;
      // 严禁接受 30s/60s 试听片段或低码率降级（目标无损但实际返回 <=128k）
      if (url.isEmpty || !url.startsWith('http') || freeTrial != null) {
        return const DirectPlayResolveResult(success: false);
      }
      if ((quality == AudioQuality.hiRes || quality == AudioQuality.sq) && br > 0 && br < 320000) {
        return const DirectPlayResolveResult(success: false);
      }
      return DirectPlayResolveResult(
        success: true,
        url: url,
        platformLabel: '网易云原生高品质',
        actualQuality: quality,
        headers: const {'Referer': 'https://music.163.com/'},
      );
    } catch (_) {
      return const DirectPlayResolveResult(success: false);
    } finally {
      client.close(force: true);
    }
  }

  /// 酷我公开直链尝试（若不可用或非目标高品质则立即回退自定义音源）
  static Future<DirectPlayResolveResult> _tryKuwoDirect({
    required SongInfo song,
    required AudioQuality quality,
  }) async {
    // 若用户要求 Hi-Res/SQ 无损，优先交由自定义 JS 音源获取母带/FLAC，避免酷我公开接口返回 128k
    if (quality == AudioQuality.hiRes || quality == AudioQuality.sq) {
      return const DirectPlayResolveResult(success: false);
    }
    var rid = (song.onlineMeta?['songmid'] ?? song.onlineMeta?['id'] ?? '').toString().trim();
    rid = rid.replaceFirst('MUSIC_', '');
    if (rid.isEmpty) return const DirectPlayResolveResult(success: false);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final uri = Uri.parse(
        'https://antiserver.kuwo.cn/anti.s?type=convert_url&rid=MUSIC_$rid&format=mp3&response=url',
      );
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      final url = utf8.decode(bytes, allowMalformed: true).trim();
      if (url.startsWith('http')) {
        return DirectPlayResolveResult(
          success: true,
          url: url,
          platformLabel: '酷我原生直链',
          actualQuality: AudioQuality.hq,
        );
      }
      return const DirectPlayResolveResult(success: false);
    } catch (_) {
      return const DirectPlayResolveResult(success: false);
    } finally {
      client.close(force: true);
    }
  }
}
