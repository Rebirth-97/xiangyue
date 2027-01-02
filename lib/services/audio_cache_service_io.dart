import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import '../models/mock_music_data.dart';

/// 本地歌曲缓存条目元数据（用于设置页「下载缓存」展示与单曲清理）
class CachedAudioEntry {
  const CachedAudioEntry({
    required this.filePath,
    required this.songId,
    required this.title,
    required this.artist,
    required this.qualityKey,
    required this.qualityLabel,
    required this.formatCode,
    required this.sizeBytes,
    required this.modifiedAt,
    this.hasLyrics = false,
  });

  final String filePath;
  final String songId;
  final String title;
  final String artist;
  final String qualityKey;
  final String qualityLabel;
  final String formatCode;
  final int sizeBytes;
  final DateTime modifiedAt;
  final bool hasLyrics;

  String get formattedSize {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
  }
}

/// 《享乐》歌曲播放本地缓存服务（Android / Desktop IO 实现）：
/// - 按 `(songId, qualityKey)` 维度独立缓存，切换音质自动区分，不混用旧音质；
/// - 采用 `歌手 - 歌名 [音质]_<16位指纹>.<标准音频扩展名>` 标准命名，并同步缓存同名 `.lrc` 歌词文件；
/// - 通过文件头魔数（Magic Bytes）+ Content-Type + URL 精准识别标准音频格式（FLAC/MP3/M4A/WAV/OGG/OPUS/AAC）；
/// - 后台下载先写入 `.part` 临时文件，校验完整字节数后再原子重命名，自动维护 512 MB LRU 容量上限。
class AudioCacheService {
  AudioCacheService._();

  static const int maxCacheBytes = 512 * 1024 * 1024; // 512 MB
  static const int minValidAudioBytes = 16 * 1024; // 16 KB 防止误缓存 HTML/JSON 错误页
  static const String _indexFileName = 'cache_index.json';

  static final Set<String> _inflightKeys = <String>{};
  static final Map<String, HttpClient> _inflightClients = <String, HttpClient>{};
  static final Map<String, String> _memoryPathIndex = <String, String>{};
  static String? _memoryIndexDirPath;

  /// 仅供单元测试注入临时缓存目录
  static Directory? debugOverrideCacheDir;

  static void _ensureMemoryIndexDir(Directory dir) {
    if (_memoryIndexDirPath != dir.path) {
      _memoryPathIndex.clear();
      _memoryIndexDirPath = dir.path;
    }
  }

  /// 立即中止所有正在进行的后台预缓存下载（可排除指定曲目），防止切歌时与新歌拉流抢占带宽与磁盘 I/O
  static void cancelBackgroundDownloads({
    String? exceptSongId,
    String? exceptQualityKey,
  }) {
    final exceptPrefix = (exceptSongId != null && exceptQualityKey != null)
        ? cacheKeyPrefix(songId: exceptSongId, qualityKey: exceptQualityKey)
        : null;
    final keys = _inflightClients.keys.toList();
    for (final key in keys) {
      if (exceptPrefix != null && key == exceptPrefix) continue;
      final client = _inflightClients.remove(key);
      try {
        client?.close(force: true);
      } catch (_) {}
    }
  }

  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  /// FNV-1a 64-bit 轻量哈希，用于生成跨平台安全文件名
  static String shortHash(String input) {
    final bytes = utf8.encode(input);
    BigInt hash = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = BigInt.parse('ffffffffffffffff', radix: 16);
    for (final b in bytes) {
      hash = ((hash ^ BigInt.from(b)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  static String cacheKeyPrefix({
    required String songId,
    required String qualityKey,
  }) {
    final cleanQ = qualityKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${shortHash('$songId|$cleanQ')}_$cleanQ';
  }

  /// 清理文件名非法字符，生成跨平台安全的可读片段
  static String sanitizeFileNameSegment(String input, {int maxLen = 36}) {
    var cleaned = input
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    cleaned = cleaned.replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (cleaned.length > maxLen) {
      cleaned = cleaned.substring(0, maxLen).trim();
    }
    return cleaned;
  }

  /// 构建标准易读的缓存文件名：`歌手 - 歌名 [SQ]_<hash>.flac`
  static String buildStandardCacheFileName({
    required String songId,
    required String qualityKey,
    required String extension,
    String? title,
    String? artist,
    String? qualityLabel,
  }) {
    final cleanQ = qualityKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final hash = shortHash('$songId|$cleanQ');
    final safeArtist = sanitizeFileNameSegment(artist ?? '', maxLen: 28);
    final safeTitle = sanitizeFileNameSegment(
      (title ?? '').trim().isNotEmpty ? title! : songId,
      maxLen: 42,
    );
    final rawQLabel = (qualityLabel ?? '').trim().isNotEmpty
        ? qualityLabel!.trim()
        : cleanQ.toUpperCase();
    final safeQLabel = sanitizeFileNameSegment(rawQLabel, maxLen: 16);
    final ext = extension.startsWith('.') ? extension : '.$extension';

    final baseName = safeArtist.isNotEmpty
        ? '$safeArtist - $safeTitle'
        : (safeTitle.isNotEmpty ? safeTitle : songId);
    final qualityTag = safeQLabel.isNotEmpty ? ' [$safeQLabel]' : '';
    return '$baseName${qualityTag}_$hash$ext';
  }

  static String _lyricsSidecarPathForAudio(String audioPath) {
    final dot = audioPath.lastIndexOf('.');
    return dot > 0 ? '${audioPath.substring(0, dot)}.lrc' : '$audioPath.lrc';
  }

  static String _songLyricsFallbackFileName(String songId) {
    return 'lyrics_${shortHash(songId)}.lrc';
  }

  static bool _matchesCacheKey(
    String fileName, {
    required String songId,
    required String qualityKey,
  }) {
    if (fileName == _indexFileName ||
        fileName.endsWith('.part') ||
        fileName.endsWith('.lrc')) {
      return false;
    }
    final cleanQ = qualityKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final hash = shortHash('$songId|$cleanQ');
    if (fileName.contains('_$hash.')) return true;
    if (fileName.startsWith('${hash}_$cleanQ.')) return true;
    return false;
  }

  /// 将 LyricLine 列表序列化为标准 LRC 文本（支持双语换行拆分为同时间戳双行）
  static String formatLyricsToLrc(List<LyricLine> lyrics) {
    final sb = StringBuffer();
    for (final line in lyrics) {
      final totalMs = line.timestamp.inMilliseconds.clamp(0, 359999999);
      final min = (totalMs ~/ 60000).toString().padLeft(2, '0');
      final sec = ((totalMs % 60000) ~/ 1000).toString().padLeft(2, '0');
      final cs = ((totalMs % 1000) ~/ 10).toString().padLeft(2, '0');
      final ts = '[$min:$sec.$cs]';
      final parts = line.text
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parts.isEmpty) continue;
      for (final p in parts) {
        sb.writeln('$ts$p');
      }
    }
    return sb.toString().trim();
  }

  /// 同步缓存歌曲歌词为标准 `.lrc` 文件（若传入 audioFilePath 则同步写入同名 `.lrc`，同时写按 songId 索引的跨音质兜底 `.lrc`）
  static Future<String?> saveCachedLyrics({
    required String songId,
    required List<LyricLine> lyrics,
    String? audioFilePath,
  }) async {
    if (lyrics.length < 2) return null;
    final dir = await _resolveCacheDir(create: true);
    if (dir == null) return null;
    final lrcText = formatLyricsToLrc(lyrics);
    if (lrcText.isEmpty) return null;

    String? writtenPath;
    try {
      if (audioFilePath != null && audioFilePath.trim().isNotEmpty) {
        final sidecar = File(_lyricsSidecarPathForAudio(audioFilePath));
        await sidecar.writeAsString(lrcText);
        writtenPath = sidecar.path;
      }
      final fallback = File(
        '${dir.path}${Platform.pathSeparator}${_songLyricsFallbackFileName(songId)}',
      );
      await fallback.writeAsString(lrcText);
      writtenPath ??= fallback.path;
    } catch (_) {}
    return writtenPath;
  }

  /// 优先读取本地缓存的歌曲 `.lrc` 歌词文本（音频同名 `.lrc` 优先，其次按 songId 跨音质复用）
  static Future<String?> loadCachedLyricsLrc({
    required String songId,
    String? audioFilePath,
  }) async {
    try {
      if (audioFilePath != null && audioFilePath.trim().isNotEmpty) {
        final sidecar = File(_lyricsSidecarPathForAudio(audioFilePath));
        if (await sidecar.exists()) {
          final text = (await sidecar.readAsString()).trim();
          if (text.isNotEmpty) return text;
        }
      }
      final dir = await _resolveCacheDir(create: false);
      if (dir == null || !await dir.exists()) return null;
      final fallback = File(
        '${dir.path}${Platform.pathSeparator}${_songLyricsFallbackFileName(songId)}',
      );
      if (await fallback.exists()) {
        final text = (await fallback.readAsString()).trim();
        if (text.isNotEmpty) return text;
      }
    } catch (_) {}
    return null;
  }

  /// 基于音频文件头魔数 + Content-Type + 路径提示，精准识别标准音频扩展名
  static String detectStandardAudioExtension(
    Uint8List headBytes, {
    String? hint,
    String? contentType,
  }) {
    if (headBytes.length >= 4) {
      if (headBytes[0] == 0x66 &&
          headBytes[1] == 0x4C &&
          headBytes[2] == 0x61 &&
          headBytes[3] == 0x43) {
        return '.flac';
      }
      if (headBytes.length >= 12 &&
          headBytes[0] == 0x52 &&
          headBytes[1] == 0x49 &&
          headBytes[2] == 0x46 &&
          headBytes[3] == 0x46 &&
          headBytes[8] == 0x57 &&
          headBytes[9] == 0x41 &&
          headBytes[10] == 0x56 &&
          headBytes[11] == 0x45) {
        return '.wav';
      }
      if (headBytes.length >= 12 &&
          headBytes[0] == 0x46 &&
          headBytes[1] == 0x4F &&
          headBytes[2] == 0x52 &&
          headBytes[3] == 0x4D &&
          headBytes[8] == 0x41 &&
          headBytes[9] == 0x49 &&
          headBytes[10] == 0x46) {
        return '.aiff';
      }
      if (headBytes[0] == 0x4F &&
          headBytes[1] == 0x67 &&
          headBytes[2] == 0x67 &&
          headBytes[3] == 0x53) {
        final ascii = latin1.decode(headBytes, allowInvalid: true);
        if (ascii.contains('OpusHead')) return '.opus';
        return '.ogg';
      }
      if (headBytes[0] == 0x4D &&
          headBytes[1] == 0x41 &&
          headBytes[2] == 0x43 &&
          headBytes[3] == 0x20) {
        return '.ape';
      }
      if (headBytes.length >= 8 &&
          headBytes[4] == 0x66 &&
          headBytes[5] == 0x74 &&
          headBytes[6] == 0x79 &&
          headBytes[7] == 0x70) {
        return '.m4a';
      }
      if (headBytes[0] == 0x49 &&
          headBytes[1] == 0x44 &&
          headBytes[2] == 0x33) {
        return '.mp3';
      }
      if (headBytes[0] == 0xFF && (headBytes[1] & 0xF6) == 0xF0) {
        return '.aac';
      }
      if (headBytes[0] == 0xFF &&
          (headBytes[1] & 0xE0) == 0xE0 &&
          (headBytes[1] & 0x06) != 0x00) {
        return '.mp3';
      }
    }

    final ct = (contentType ?? '').toLowerCase();
    if (ct.contains('flac')) return '.flac';
    if (ct.contains('mpeg') || ct.contains('mp3')) return '.mp3';
    if (ct.contains('mp4') || ct.contains('m4a')) return '.m4a';
    if (ct.contains('aac')) return '.aac';
    if (ct.contains('opus')) return '.opus';
    if (ct.contains('ogg')) return '.ogg';
    if (ct.contains('wav')) return '.wav';
    if (ct.contains('aiff')) return '.aiff';

    final raw = (hint ?? '').toLowerCase().split('?').first;
    for (final ext in const [
      '.flac',
      '.mp3',
      '.m4a',
      '.aac',
      '.ogg',
      '.opus',
      '.wav',
      '.alac',
      '.ape',
      '.aiff',
    ]) {
      if (raw.endsWith(ext)) return ext;
    }
    return '.mp3';
  }

  static String formatCodeFromPath(String path) {
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot >= 0 && dot + 1 < lower.length) {
      return lower.substring(dot + 1).toUpperCase();
    }
    return 'AUDIO';
  }

  static Future<Directory?> _resolveCacheDir({bool create = true}) async {
    if (debugOverrideCacheDir != null) {
      if (create && !await debugOverrideCacheDir!.exists()) {
        await debugOverrideCacheDir!.create(recursive: true);
      }
      return debugOverrideCacheDir;
    }
    if (_isTestEnv) return null;
    try {
      final base = await getTemporaryDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}xiangyue_audio_cache');
      if (create && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> _readIndex(Directory dir) async {
    try {
      final file = File('${dir.path}${Platform.pathSeparator}$_indexFileName');
      if (!await file.exists()) return <String, dynamic>{};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  static Future<void> _writeIndex(Directory dir, Map<String, dynamic> index) async {
    try {
      final file = File('${dir.path}${Platform.pathSeparator}$_indexFileName');
      await file.writeAsString(jsonEncode(index));
    } catch (_) {}
  }

  /// 查询指定 `(songId, qualityKey)` 的本地完整缓存路径；命中时优先走 O(1) 内存索引并异步刷新访问时间
  static Future<String?> getCachedFilePath({
    required String songId,
    required String qualityKey,
  }) async {
    final dir = await _resolveCacheDir(create: false);
    if (dir == null || !await dir.exists()) return null;
    _ensureMemoryIndexDir(dir);

    final prefix = cacheKeyPrefix(songId: songId, qualityKey: qualityKey);
    final memPath = _memoryPathIndex[prefix];
    if (memPath != null) {
      try {
        final memFile = File(memPath);
        if (await memFile.exists()) {
          final stat = await memFile.stat();
          if (stat.size >= minValidAudioBytes) {
            unawaited(
              memFile.setLastModified(DateTime.now()).catchError((_) => memFile),
            );
            return memPath;
          }
        }
      } catch (_) {}
      _memoryPathIndex.remove(prefix);
    }

    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : entity.path.split(Platform.pathSeparator).last;
        if (!_matchesCacheKey(name, songId: songId, qualityKey: qualityKey)) {
          continue;
        }
        final stat = await entity.stat();
        if (stat.size >= minValidAudioBytes) {
          _memoryPathIndex[prefix] = entity.path;
          unawaited(
            entity.setLastModified(DateTime.now()).catchError((_) => entity),
          );
          return entity.path;
        } else {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return null;
  }

  /// 后台静默下载音频流并按真实标准音频格式原子落盘缓存，同时同步缓存歌曲歌词 `.lrc`
  /// 支持通过 [isCancelled] 在切歌瞬间立即中止下载，避免残留下载与新歌播放抢占带宽和 I/O
  static Future<String?> cacheUrlInBackground({
    required String songId,
    required String qualityKey,
    required String url,
    Map<String, String>? headers,
    String? extensionHint,
    String? title,
    String? artist,
    String? qualityLabel,
    List<LyricLine>? lyrics,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true) return null;
    final dir = await _resolveCacheDir(create: true);
    if (dir == null) return null;
    _ensureMemoryIndexDir(dir);
    final prefix = cacheKeyPrefix(songId: songId, qualityKey: qualityKey);
    if (!_inflightKeys.add(prefix)) return null;

    File? partFile;
    HttpClient? client;
    try {
      final existing = await getCachedFilePath(
        songId: songId,
        qualityKey: qualityKey,
      );
      if (isCancelled?.call() == true) return null;
      if (existing != null) {
        if (lyrics != null && lyrics.length >= 2) {
          await saveCachedLyrics(
            songId: songId,
            lyrics: lyrics,
            audioFilePath: existing,
          );
        }
        return existing;
      }

      final uri = Uri.tryParse(url);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        return null;
      }

      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..badCertificateCallback = (_, _, _) => true;
      _inflightClients[prefix] = client;
      final req = await client.getUrl(uri);
      headers?.forEach((k, v) {
        if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
          req.headers.set(k, v);
        }
      });
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (isCancelled?.call() == true) return null;
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return null;
      }
      final ct = resp.headers.value(HttpHeaders.contentTypeHeader) ?? '';
      if (ct.toLowerCase().contains('text/html') ||
          ct.toLowerCase().contains('application/json')) {
        return null;
      }

      partFile = File('${dir.path}${Platform.pathSeparator}$prefix.part');
      final sink = partFile.openWrite();
      final headBuffer = <int>[];
      int written = 0;
      bool aborted = false;
      try {
        await for (final chunk in resp) {
          if (isCancelled?.call() == true) {
            aborted = true;
            break;
          }
          if (headBuffer.length < 64) {
            final need = 64 - headBuffer.length;
            headBuffer.addAll(chunk.length <= need ? chunk : chunk.sublist(0, need));
          }
          sink.add(chunk);
          written += chunk.length;
        }
        if (!aborted) {
          await sink.flush();
        }
      } finally {
        await sink.close();
      }

      if (aborted || isCancelled?.call() == true) {
        try {
          if (await partFile.exists()) await partFile.delete();
        } catch (_) {}
        return null;
      }

      final expectedLen = resp.contentLength;
      final sizeOk = written >= minValidAudioBytes &&
          (expectedLen <= 0 || written >= expectedLen);
      if (!sizeOk) {
        try {
          if (await partFile.exists()) await partFile.delete();
        } catch (_) {}
        return null;
      }

      final ext = detectStandardAudioExtension(
        Uint8List.fromList(headBuffer),
        hint: extensionHint ?? url,
        contentType: ct,
      );
      final fileName = buildStandardCacheFileName(
        songId: songId,
        qualityKey: qualityKey,
        extension: ext,
        title: title,
        artist: artist,
        qualityLabel: qualityLabel,
      );
      final finalPath = '${dir.path}${Platform.pathSeparator}$fileName';
      final targetFile = File(finalPath);
      if (await targetFile.exists()) {
        try {
          await targetFile.delete();
        } catch (_) {}
      }
      await partFile.rename(finalPath);
      partFile = null;
      _memoryPathIndex[prefix] = finalPath;

      if (lyrics != null && lyrics.length >= 2) {
        await saveCachedLyrics(
          songId: songId,
          lyrics: lyrics,
          audioFilePath: finalPath,
        );
      }

      final index = await _readIndex(dir);
      index[fileName] = <String, dynamic>{
        'songId': songId,
        'title': (title ?? '').trim().isNotEmpty ? title!.trim() : songId,
        'artist': (artist ?? '').trim(),
        'qualityKey': qualityKey,
        'qualityLabel': (qualityLabel ?? '').trim().isNotEmpty
            ? qualityLabel!.trim()
            : qualityKey.toUpperCase(),
        'formatCode': formatCodeFromPath(finalPath),
      };
      await _writeIndex(dir, index);

      // 错峰执行 LRU 容量清理，避免在切歌临界点扫描磁盘争抢 I/O
      if (_isTestEnv) {
        unawaited(_pruneCacheIfNeeded(dir));
      } else {
        unawaited(
          Future<void>.delayed(
            const Duration(seconds: 3),
            () => _pruneCacheIfNeeded(dir),
          ),
        );
      }
      return finalPath;
    } catch (_) {
      try {
        if (partFile != null && await partFile.exists()) {
          await partFile.delete();
        }
      } catch (_) {}
      return null;
    } finally {
      _inflightClients.remove(prefix);
      client?.close(force: true);
      _inflightKeys.remove(prefix);
    }
  }

  /// 将已下载完整的临时预缓冲文件转正写入永久缓存目录（含同名 `.lrc` 歌词与内存索引）
  static Future<String?> promoteFileToPermanentCache({
    required String sourceFilePath,
    required String songId,
    required String qualityKey,
    required String extension,
    String? title,
    String? artist,
    String? qualityLabel,
    List<LyricLine>? lyrics,
  }) async {
    final src = File(sourceFilePath);
    if (!await src.exists()) return null;
    final stat = await src.stat();
    if (stat.size < minValidAudioBytes) return null;

    final dir = await _resolveCacheDir(create: true);
    if (dir == null) return null;
    _ensureMemoryIndexDir(dir);

    final prefix = cacheKeyPrefix(songId: songId, qualityKey: qualityKey);
    final existing = await getCachedFilePath(
      songId: songId,
      qualityKey: qualityKey,
    );
    if (existing != null) {
      if (lyrics != null && lyrics.length >= 2) {
        await saveCachedLyrics(
          songId: songId,
          lyrics: lyrics,
          audioFilePath: existing,
        );
      }
      return existing;
    }

    final fileName = buildStandardCacheFileName(
      songId: songId,
      qualityKey: qualityKey,
      extension: extension,
      title: title,
      artist: artist,
      qualityLabel: qualityLabel,
    );
    final finalPath = '${dir.path}${Platform.pathSeparator}$fileName';
    final tmpCopy = File('${dir.path}${Platform.pathSeparator}$prefix.promote.part');
    try {
      await src.copy(tmpCopy.path);
      final targetFile = File(finalPath);
      if (await targetFile.exists()) {
        try {
          await targetFile.delete();
        } catch (_) {}
      }
      await tmpCopy.rename(finalPath);
      _memoryPathIndex[prefix] = finalPath;

      if (lyrics != null && lyrics.length >= 2) {
        await saveCachedLyrics(
          songId: songId,
          lyrics: lyrics,
          audioFilePath: finalPath,
        );
      }
      final index = await _readIndex(dir);
      index[fileName] = <String, dynamic>{
        'songId': songId,
        'title': (title ?? '').trim().isNotEmpty ? title!.trim() : songId,
        'artist': (artist ?? '').trim(),
        'qualityKey': qualityKey,
        'qualityLabel': (qualityLabel ?? '').trim().isNotEmpty
            ? qualityLabel!.trim()
            : qualityKey.toUpperCase(),
        'formatCode': formatCodeFromPath(finalPath),
      };
      await _writeIndex(dir, index);
      if (_isTestEnv) {
        unawaited(_pruneCacheIfNeeded(dir));
      } else {
        unawaited(
          Future<void>.delayed(
            const Duration(seconds: 3),
            () => _pruneCacheIfNeeded(dir),
          ),
        );
      }
      return finalPath;
    } catch (_) {
      try {
        if (await tmpCopy.exists()) await tmpCopy.delete();
      } catch (_) {}
      return null;
    }
  }

  /// 列出所有本地歌曲缓存条目（按最近访问倒序），供「下载缓存」设置页展示与管理
  static Future<List<CachedAudioEntry>> listCachedEntries() async {
    final dir = await _resolveCacheDir(create: false);
    if (dir == null || !await dir.exists()) return const <CachedAudioEntry>[];
    final index = await _readIndex(dir);
    final entries = <CachedAudioEntry>[];
    final liveNames = <String>{};

    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : entity.path.split(Platform.pathSeparator).last;
        if (name == _indexFileName || name.endsWith('.part') || name.endsWith('.lrc')) {
          continue;
        }
        final stat = await entity.stat();
        if (stat.size < minValidAudioBytes) continue;
        liveNames.add(name);
        final meta = index[name] as Map<String, dynamic>?;
        final songId = (meta?['songId'] as String?) ?? name;
        final formatCode = (meta?['formatCode'] as String?)?.trim();
        final hasSidecar = await File(_lyricsSidecarPathForAudio(entity.path)).exists();
        final hasFallback = await File(
          '${dir.path}${Platform.pathSeparator}${_songLyricsFallbackFileName(songId)}',
        ).exists();
        entries.add(
          CachedAudioEntry(
            filePath: entity.path,
            songId: songId,
            title: (meta?['title'] as String?)?.trim().isNotEmpty == true
                ? (meta!['title'] as String).trim()
                : name,
            artist: (meta?['artist'] as String?)?.trim() ?? '',
            qualityKey: (meta?['qualityKey'] as String?) ?? '',
            qualityLabel: (meta?['qualityLabel'] as String?)?.trim().isNotEmpty == true
                ? (meta!['qualityLabel'] as String).trim()
                : formatCodeFromPath(entity.path),
            formatCode: (formatCode != null && formatCode.isNotEmpty)
                ? formatCode
                : formatCodeFromPath(entity.path),
            sizeBytes: stat.size,
            modifiedAt: stat.modified,
            hasLyrics: hasSidecar || hasFallback,
          ),
        );
      }
      if (index.keys.any((k) => !liveNames.contains(k))) {
        index.removeWhere((k, _) => !liveNames.contains(k));
        await _writeIndex(dir, index);
      }
    } catch (_) {}

    entries.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return entries;
  }

  /// 获取本地歌曲缓存统计摘要
  static Future<({int count, int totalBytes, String directoryPath})> getCacheSummary() async {
    final dir = await _resolveCacheDir(create: false);
    final list = await listCachedEntries();
    int total = 0;
    for (final e in list) {
      total += e.sizeBytes;
    }
    return (
      count: list.length,
      totalBytes: total,
      directoryPath: dir?.path ?? '系统临时缓存目录/xiangyue_audio_cache',
    );
  }

  /// 删除单条缓存文件并同步删除同名 `.lrc` 歌词与索引
  static Future<void> deleteFile(String filePath) async {
    try {
      final f = File(filePath);
      final name = f.uri.pathSegments.isNotEmpty
          ? f.uri.pathSegments.last
          : f.path.split(Platform.pathSeparator).last;
      if (await f.exists()) {
        await f.delete();
      }
      _memoryPathIndex.removeWhere((_, v) => v == filePath);
      final sidecar = File(_lyricsSidecarPathForAudio(filePath));
      if (await sidecar.exists()) {
        try {
          await sidecar.delete();
        } catch (_) {}
      }
      final dir = await _resolveCacheDir(create: false);
      if (dir != null && await dir.exists()) {
        final index = await _readIndex(dir);
        if (index.remove(name) != null) {
          await _writeIndex(dir, index);
        }
      }
    } catch (_) {}
  }

  /// 删除指定曲目+音质的缓存（含同名 `.lrc`）
  static Future<void> evict({
    required String songId,
    required String qualityKey,
  }) async {
    _memoryPathIndex.remove(
      cacheKeyPrefix(songId: songId, qualityKey: qualityKey),
    );
    final dir = await _resolveCacheDir(create: false);
    if (dir == null || !await dir.exists()) return;
    final index = await _readIndex(dir);
    bool indexChanged = false;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : entity.path.split(Platform.pathSeparator).last;
        if (_matchesCacheKey(name, songId: songId, qualityKey: qualityKey)) {
          try {
            await entity.delete();
          } catch (_) {}
          try {
            final sidecar = File(_lyricsSidecarPathForAudio(entity.path));
            if (await sidecar.exists()) await sidecar.delete();
          } catch (_) {}
          if (index.remove(name) != null) indexChanged = true;
        }
      }
      if (indexChanged) {
        await _writeIndex(dir, index);
      }
    } catch (_) {}
  }

  /// 清空全部播放缓存（含同步缓存的 `.lrc` 歌词与索引）
  static Future<void> clearAll() async {
    cancelBackgroundDownloads();
    _memoryPathIndex.clear();
    final dir = await _resolveCacheDir(create: false);
    if (dir == null || !await dir.exists()) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<void> _pruneCacheIfNeeded(Directory dir) async {
    try {
      final entries = <({File file, String name, int size, DateTime modified})>[];
      int total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : entity.path.split(Platform.pathSeparator).last;
        if (name == _indexFileName || name.endsWith('.part') || name.endsWith('.lrc')) {
          continue;
        }
        final st = await entity.stat();
        total += st.size;
        entries.add((file: entity, name: name, size: st.size, modified: st.modified));
      }
      if (total <= maxCacheBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      final index = await _readIndex(dir);
      bool changed = false;
      for (final item in entries) {
        if (total <= (maxCacheBytes * 0.82).round()) break;
        try {
          await item.file.delete();
          final sidecar = File(_lyricsSidecarPathForAudio(item.file.path));
          if (await sidecar.exists()) await sidecar.delete();
          total -= item.size;
          if (index.remove(item.name) != null) changed = true;
        } catch (_) {}
      }
      if (changed) {
        await _writeIndex(dir, index);
      }
    } catch (_) {}
  }
}
