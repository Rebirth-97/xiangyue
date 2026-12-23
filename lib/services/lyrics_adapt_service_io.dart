import 'dart:convert';
import 'dart:io';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 真实歌词在线自动适配与 LRC 解析服务（支持本地同名 .lrc、网易云双语词库、LRCLIB 开源词库）
class LyricsAdaptService {
  LyricsAdaptService._();

  /// 解析标准 LRC 文本为按时间排序的 LyricLine 列表（支持双语翻译合并）
  static List<LyricLine> parseLrc(String lrcText, {String? translationLrc}) {
    final map = <int, String>{};
    final lineRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]');

    void ingest(String raw, {required bool isTranslation}) {
      for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
        final matches = lineRegex.allMatches(rawLine).toList();
        if (matches.isEmpty) continue;
        final text = rawLine.replaceAll(lineRegex, '').trim();
        if (text.isEmpty) continue;
        for (final m in matches) {
          final min = int.tryParse(m.group(1) ?? '0') ?? 0;
          final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
          final fracStr = m.group(3) ?? '0';
          final fracMs = fracStr.length == 3
              ? (int.tryParse(fracStr) ?? 0)
              : fracStr.length == 2
                  ? (int.tryParse(fracStr) ?? 0) * 10
                  : (int.tryParse(fracStr) ?? 0) * 100;
          final totalMs = (min * 60 + sec) * 1000 + fracMs;
          if (!isTranslation) {
            map[totalMs] = text;
          } else if (map.containsKey(totalMs)) {
            map[totalMs] = '${map[totalMs]} · $text';
          }
        }
      }
    }

    ingest(lrcText, isTranslation: false);
    if (translationLrc != null && translationLrc.trim().isNotEmpty) {
      ingest(translationLrc, isTranslation: true);
    }

    final sortedKeys = map.keys.toList()..sort();
    return sortedKeys
        .map((ms) => LyricLine(timestamp: Duration(milliseconds: ms), text: map[ms]!))
        .toList(growable: false);
  }

  /// 为指定歌曲自动适配真实滚动歌词（本地同名 .lrc -> 网易云在线词库 -> LRCLIB 开源词库）
  static Future<List<LyricLine>?> fetchLyricsForSong({
    required SongInfo song,
    required LyricsAdaptConfig config,
  }) async {
    // 1. 本地同名 .lrc 优先
    if (config.preferEmbeddedFirst &&
        song.fileUri != null &&
        !song.fileUri!.startsWith('http') &&
        !song.fileUri!.startsWith('smb://')) {
      final dot = song.fileUri!.lastIndexOf('.');
      if (dot > 0) {
        final lrcPath = '${song.fileUri!.substring(0, dot)}.lrc';
        try {
          final f = File(lrcPath);
          if (await f.exists()) {
            final text = await f.readAsString();
            final parsed = parseLrc(text);
            if (parsed.length >= 4) return parsed;
          }
        } catch (_) {}
      }
    }

    if (!config.autoAdaptEnabled) return null;

    // 清理歌名中的括号后缀（如 "(Live)"、"(Remix)"）以提高检索命中率
    final cleanTitle = song.title.replaceAll(RegExp(r'\s*[\(（\[].*?[\)）\]]'), '').trim();
    final cleanArtist = song.artist.split(RegExp(r'[/、,&]')).first.trim();
    final queryTitle = cleanTitle.isEmpty ? song.title : cleanTitle;

    // 2. 网易云在线歌词库（支持双语翻译）
    if (config.enabledSources.any((s) => s.contains('网易云'))) {
      final wyId = song.onlineSource == 'wy' ? (song.onlineMeta?['id']?.toString()) : null;
      final wyLyrics = await _fetchFromNetEase(
        title: queryTitle,
        artist: cleanArtist,
        wySongId: wyId,
        includeTranslation: config.enableBilingualTranslation,
      );
      if (wyLyrics != null && wyLyrics.length >= 4) return wyLyrics;
    }

    // 3. LRCLIB 开源歌词库兜底
    if (config.enabledSources.any((s) => s.contains('LRCLIB'))) {
      final lrcLib = await _fetchFromLrcLib(title: queryTitle, artist: cleanArtist);
      if (lrcLib != null && lrcLib.length >= 4) return lrcLib;
    }

    return null;
  }

  static Future<List<LyricLine>?> _fetchFromNetEase({
    required String title,
    required String artist,
    String? wySongId,
    required bool includeTranslation,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      String? songId = wySongId;
      if (songId == null || songId.isEmpty) {
        final searchReq = await client.postUrl(Uri.parse('https://music.163.com/api/search/get/web'));
        searchReq.headers.set('Content-Type', 'application/x-www-form-urlencoded');
        searchReq.headers.set('Referer', 'https://music.163.com/');
        searchReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
        searchReq.add(utf8.encode('s=${Uri.encodeComponent('$title $artist')}&type=1&limit=3'));
        final sResp = await searchReq.close().timeout(const Duration(seconds: 8));
        final sBytes = await sResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final sJson = jsonDecode(utf8.decode(sBytes, allowMalformed: true));
        final songs = ((sJson as Map?)?['result'] as Map?)?['songs'] as List?;
        if (songs != null && songs.isNotEmpty && songs.first is Map) {
          songId = songs.first['id']?.toString();
        }
      }
      if (songId == null || songId.isEmpty) return null;

      final lrcReq = await client.getUrl(
        Uri.parse('https://music.163.com/api/song/lyric?os=pc&id=$songId&lv=-1&tv=-1'),
      );
      lrcReq.headers.set('Referer', 'https://music.163.com/');
      final lResp = await lrcReq.close().timeout(const Duration(seconds: 8));
      final lBytes = await lResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      final lJson = jsonDecode(utf8.decode(lBytes, allowMalformed: true));
      final lrc = ((lJson as Map?)?['lrc'] as Map?)?['lyric']?.toString() ?? '';
      final tlyric = includeTranslation
          ? ((lJson?['tlyric'] as Map?)?['lyric']?.toString())
          : null;
      if (lrc.trim().isEmpty) return null;
      return parseLrc(lrc, translationLrc: tlyric);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<LyricLine>?> _fetchFromLrcLib({
    required String title,
    required String artist,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {
        'track_name': title,
        if (artist.isNotEmpty) 'artist_name': artist,
      });
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'XiangYueMusic/1.0');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      final list = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (list is! List || list.isEmpty) return null;
      for (final item in list) {
        if (item is! Map) continue;
        final synced = item['syncedLyrics']?.toString() ?? '';
        if (synced.trim().isNotEmpty) {
          final parsed = parseLrc(synced);
          if (parsed.length >= 4) return parsed;
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
