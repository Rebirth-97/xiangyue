import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:smb_connect/smb_connect.dart';
import '../models/audio_format_spec.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'audio_duration_parser.dart';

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

/// Android / 桌面端真实曲库扫描引擎（支持 SMB2/SMB3、WebDAV、Subsonic/Navidrome、本地目录）
class LibraryScannerService {
  LibraryScannerService._();

  static const int maxSongsPerScan = 20000;
  static const int _maxSongsPerScan = maxSongsPerScan;
  static const int _maxHeaderProbePerScan = 600;
  static const int _maxRecursionDepth = 5;
  static const MethodChannel _localMediaChannel = MethodChannel('com.xiangyue.music/local_media');

  /// 根据曲库源类型与协议执行真实连接与歌曲扫描
  static Future<LibraryScanResult> scanSource(LibrarySource source) async {
    switch (source.type) {
      case LibrarySourceType.localPath:
        return _scanLocalDirectory(source);
      case LibrarySourceType.lanNas:
        final proto = source.protocol.toUpperCase();
        if (proto.startsWith('SMB')) {
          return _scanSmbSource(source);
        }
        return _scanWebDavSource(source);
      case LibrarySourceType.publicServer:
        final proto = source.protocol.toUpperCase();
        if (proto.contains('SUBSONIC') || proto.contains('NAVIDROME')) {
          return _scanSubsonicSource(source);
        }
        return _scanWebDavSource(source);
    }
  }

  /// 扫描本机目录音频文件（Android 优先通过原生运行时权限 + MediaStore + MediaMetadataRetriever 商业级引擎）
  static Future<LibraryScanResult> _scanLocalDirectory(LibrarySource source) async {
    final sw = Stopwatch()..start();
    final path = source.hostOrPath.trim();
    if (path.isEmpty) {
      return const LibraryScanResult(
        success: false,
        songs: [],
        message: '本地目录路径为空，请先选择目录',
      );
    }

    if (Platform.isAndroid) {
      final nativeRes = await _scanLocalDirectoryAndroid(source, path, sw);
      if (nativeRes != null) return nativeRes;
    }

    try {
      final dir = Directory(path);
      if (!await dir.exists()) {
        return LibraryScanResult(
          success: false,
          songs: const [],
          message: '目录不存在：$path',
        );
      }

      final songs = <SongInfo>[];
      await for (final entity in dir.list(recursive: source.scanSubfolders, followLinks: false)) {
        if (songs.length >= _maxSongsPerScan) break;
        if (entity is File) {
          final fileSize = await _safeFileLength(entity);
          final spec = await _readLocalHeaderSpec(entity, fileSize: fileSize);
          final song = _buildSongFromFilePath(
            source: source,
            fullPath: entity.path,
            fileUri: entity.path,
            fileSize: fileSize,
            duration: spec.duration,
            qualityOverride: spec.quality,
            audioSpecLabel: spec.specLabel,
          );
          if (song != null) songs.add(song);
        }
      }

      sw.stop();
      final ms = sw.elapsedMilliseconds.clamp(1, 99999);
      return LibraryScanResult(
        success: true,
        songs: songs,
        latencyMs: ms,
        message: songs.isEmpty
            ? '目录访问正常，但未扫描到受支持的音频文件（FLAC/WAV/DSD/MP3/AAC 等）'
            : '本地扫描完成，共发现 ${songs.length} 首曲目',
      );
    } on FileSystemException catch (e) {
      return LibraryScanResult(
        success: false,
        songs: const [],
        message: '无法读取本地目录（请检查存储权限）：${e.message}',
      );
    } catch (e) {
      return LibraryScanResult(
        success: false,
        songs: const [],
        message: '本地目录扫描异常：$e',
      );
    }
  }

  static Future<LibraryScanResult?> _scanLocalDirectoryAndroid(
    LibrarySource source,
    String path,
    Stopwatch sw,
  ) async {
    try {
      final rawJson = await _localMediaChannel.invokeMethod<String>('scanLocalAudio', {
        'path': path,
        'recursive': source.scanSubfolders,
        'ignoreShort': source.ignoreShortAudio,
      });
      if (rawJson == null || rawJson.isEmpty) return null;
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final granted = (decoded['granted'] as bool?) ?? false;
      if (!granted) {
        return LibraryScanResult(
          success: false,
          songs: const [],
          message: (decoded['error'] as String?) ?? '请先授予「音乐和音频」权限后再扫描本地曲库',
        );
      }

      final rawTracks = (decoded['tracks'] as List<dynamic>? ?? const []);
      final songs = <SongInfo>[];
      int headerProbed = 0;
      for (final item in rawTracks) {
        if (item is! Map) continue;
        final filePath = (item['path'] as String?) ?? '';
        if (filePath.isEmpty) continue;
        final contentUri = (item['contentUri'] as String?) ?? '';
        final sizeBytes = (item['sizeBytes'] as num?)?.toInt();
        var durationMs = (item['durationMs'] as num?)?.toInt() ?? 0;
        var sampleRate = (item['sampleRate'] as num?)?.toInt() ?? 0;
        var bitsPerSample = (item['bitsPerSample'] as num?)?.toInt() ?? 0;
        var bitrateBps = (item['bitrate'] as num?)?.toInt() ?? 0;
        var bitrateKbps = bitrateBps > 1000 ? (bitrateBps / 1000).round() : bitrateBps;
        final coverPath = (item['coverPath'] as String?)?.trim();

        // 若系统 MediaMetadataRetriever 未返回位深/采样率，再补充读取文件前 4KB 头部精准识别
        // 超大曲库（>600 首）且 MediaStore 已返回有效时长时跳过逐文件头部 I/O，避免数千首扫描卡顿
        final shouldProbeHeader =
            (sampleRate <= 0 || bitsPerSample <= 0 || durationMs <= 0 || bitrateKbps <= 0) &&
            (headerProbed < _maxHeaderProbePerScan || durationMs <= 0);
        if (shouldProbeHeader) {
          headerProbed++;
          final hdr = await _readLocalHeaderSpec(File(filePath), fileSize: sizeBytes);
          if (durationMs <= 0 && hdr.duration > Duration.zero) {
            durationMs = hdr.duration.inMilliseconds;
          }
          if (sampleRate <= 0 && hdr.sampleRate > 0) sampleRate = hdr.sampleRate;
          if (bitsPerSample <= 0 && hdr.bitsPerSample > 0) bitsPerSample = hdr.bitsPerSample;
          if (bitrateKbps <= 0 && hdr.bitrateKbps > 0) bitrateKbps = hdr.bitrateKbps;
        }

        final classified = AudioDurationParser.classifySpec(
          fileName: filePath,
          sampleRate: sampleRate,
          bitsPerSample: bitsPerSample,
          bitrateKbps: bitrateKbps,
        );

        final rawTitle = ((item['title'] as String?) ?? '').trim();
        final rawArtist = ((item['artist'] as String?) ?? '').trim();
        final baseSong = _buildSongFromFilePath(
          source: source,
          fullPath: filePath,
          fileUri: contentUri.isNotEmpty ? contentUri : filePath,
          fileSize: sizeBytes,
          duration: Duration(milliseconds: durationMs.clamp(0, 36000000)),
          qualityOverride: classified.quality,
          audioSpecLabel: classified.specLabel,
          titleOverride: (rawTitle.isNotEmpty && rawTitle.toLowerCase() != '<unknown>')
              ? rawTitle
              : null,
          artistOverride: (rawArtist.isNotEmpty && rawArtist.toLowerCase() != '<unknown>')
              ? rawArtist
              : null,
          coverUri: (coverPath != null && coverPath.isNotEmpty) ? coverPath : null,
          extraMeta: {
            if (filePath.isNotEmpty) 'localPath': filePath,
            if (contentUri.isNotEmpty) 'contentUri': contentUri,
          },
        );
        if (baseSong != null) songs.add(baseSong);
      }

      sw.stop();
      final ms = sw.elapsedMilliseconds.clamp(1, 99999);
      return LibraryScanResult(
        success: true,
        songs: songs,
        latencyMs: ms,
        message: songs.isEmpty
            ? '本地扫描完成，当前目录暂无受支持的非加密音频文件（FLAC/WAV/DSD/MP3/AAC 等）'
            : '本地扫描完成，共发现 ${songs.length} 首曲目',
      );
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<int?> _safeFileLength(File file) async {
    try {
      return await file.length();
    } catch (_) {
      return null;
    }
  }

  static Future<AudioHeaderSpec> _readLocalHeaderSpec(File file, {int? fileSize}) async {
    if (!AudioFormatRegistry.isSupportedUnencryptedFile(file.path)) {
      return const AudioHeaderSpec(duration: Duration.zero);
    }
    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.read);
      final bytes = await raf.read(4096);
      return AudioDurationParser.analyzeHeader(
        bytes,
        fileName: file.path,
        fileSizeBytes: fileSize,
      );
    } catch (_) {
      final c = AudioDurationParser.classifySpec(fileName: file.path);
      return AudioHeaderSpec(duration: Duration.zero, quality: c.quality, specLabel: c.specLabel);
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  static Future<AudioHeaderSpec> _readSmbHeaderSpec(SmbConnect connect, SmbFile entry) async {
    if (!AudioFormatRegistry.isSupportedUnencryptedFile(entry.name) || entry.size <= 16) {
      return const AudioHeaderSpec(duration: Duration.zero);
    }
    try {
      final readLen = math.min(4096, entry.size);
      final stream = await connect.openRead(entry, 0, readLen).timeout(
            const Duration(seconds: 4),
          );
      final builder = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        builder.add(Uint8List.fromList(chunk));
        if (builder.length >= readLen) break;
      }
      return AudioDurationParser.analyzeHeader(
        builder.takeBytes(),
        fileName: entry.name,
        fileSizeBytes: entry.size,
      );
    } catch (_) {
      final c = AudioDurationParser.classifySpec(fileName: entry.name);
      return AudioHeaderSpec(duration: Duration.zero, quality: c.quality, specLabel: c.specLabel);
    }
  }

  /// 真实 SMB2 / SMB3 局域网共享曲库扫描
  static Future<LibraryScanResult> _scanSmbSource(LibrarySource source) async {
    final host = source.hostOrPath.trim();
    if (host.isEmpty) {
      return const LibraryScanResult(
        success: false,
        songs: [],
        message: '请先填写局域网 NAS 的 IP 或主机名',
      );
    }

    final sw = Stopwatch()..start();
    SmbConnect? connect;
    try {
      connect = await SmbConnect.connectAuth(
        host: host,
        username: source.username.trim(),
        password: source.passwordOrToken,
        domain: '',
      ).timeout(const Duration(seconds: 10));

      final latency = sw.elapsedMilliseconds.clamp(1, 9999);

      // 规范化共享目录路径，例如 "\\Music\\Lossless\\" -> "/Music/Lossless"
      var normalizedPath = source.remotePath.trim().replaceAll('\\', '/');
      while (normalizedPath.endsWith('/') && normalizedPath.length > 1) {
        normalizedPath = normalizedPath.substring(0, normalizedPath.length - 1);
      }
      if (normalizedPath.isNotEmpty && !normalizedPath.startsWith('/')) {
        normalizedPath = '/$normalizedPath';
      }

      final songs = <SongInfo>[];
      final discoveredShareNames = <String>[];

      if (normalizedPath.isEmpty || normalizedPath == '/') {
        // 未指定具体共享目录：自动列出 NAS 所有非系统共享并逐个扫描
        final shares = await connect.listShares().timeout(const Duration(seconds: 8));
        for (final share in shares) {
          final shareName = share.name.trim();
          if (shareName.isEmpty || shareName.endsWith('\$')) continue;
          discoveredShareNames.add('/$shareName');
          if (songs.length >= _maxSongsPerScan) break;
          try {
            await _walkSmbFolder(
              connect: connect,
              source: source,
              folder: share,
              songs: songs,
              depth: 0,
            );
          } catch (_) {
            // 某些共享可能无权限，跳过继续扫描其他共享
          }
        }
      } else {
        // 指定了具体共享目录：直接打开目标目录；若不存在则自动列出可用共享名提示用户
        SmbFile? targetFolder;
        try {
          targetFolder = await connect.file(normalizedPath).timeout(const Duration(seconds: 8));
        } catch (_) {
          targetFolder = null;
        }

        if (targetFolder == null || !targetFolder.isExists) {
          // 尝试获取所有可用共享名，便于用户快速定位正确目录
          try {
            final shares = await connect.listShares().timeout(const Duration(seconds: 6));
            for (final s in shares) {
              final n = s.name.trim();
              if (n.isNotEmpty && !n.endsWith('\$')) {
                discoveredShareNames.add('/$n');
              }
            }
          } catch (_) {}

          final shareHint = discoveredShareNames.isNotEmpty
              ? '；检测到可用共享目录：${discoveredShareNames.join('、')}'
              : '；请检查共享目录名大小写或改填 / 自动扫描全部共享';
          return LibraryScanResult(
            success: false,
            songs: const [],
            latencyMs: latency,
            availableShares: discoveredShareNames,
            message: 'SMB 已连通，但未找到路径 "$normalizedPath"$shareHint',
          );
        }

        await _walkSmbFolder(
          connect: connect,
          source: source,
          folder: targetFolder,
          songs: songs,
          depth: 0,
        );
      }

      return LibraryScanResult(
        success: true,
        songs: songs,
        latencyMs: latency,
        availableShares: discoveredShareNames,
        message: songs.isEmpty
            ? 'SMB 连接成功 (${latency}ms)，但在 "$normalizedPath" 下未发现受支持的音频文件'
            : 'SMB 扫描完成 (${latency}ms)，共发现 ${songs.length} 首曲目',
      );
    } catch (e) {
      final errText = e.toString();
      final hint = errText.contains('LOGON_FAILURE') || errText.contains('ACCESS_DENIED')
          ? 'SMB 认证失败：请检查 NAS 用户名和密码是否正确'
          : 'SMB 连接或扫描失败：$errText';
      return LibraryScanResult(
        success: false,
        songs: const [],
        message: hint,
      );
    } finally {
      try {
        await connect?.close();
      } catch (_) {}
    }
  }

  static Future<void> _walkSmbFolder({
    required SmbConnect connect,
    required LibrarySource source,
    required SmbFile folder,
    required List<SongInfo> songs,
    required int depth,
  }) async {
    if (songs.length >= _maxSongsPerScan || depth > _maxRecursionDepth) return;
    final entries = await connect.listFiles(folder).timeout(const Duration(seconds: 12));
    for (final entry in entries) {
      if (songs.length >= _maxSongsPerScan) break;
      final name = entry.name;
      if (name.isEmpty || name == '.' || name == '..' || name.startsWith('.')) continue;

      if (entry.isDirectory()) {
        if (source.scanSubfolders && depth < _maxRecursionDepth) {
          try {
            await _walkSmbFolder(
              connect: connect,
              source: source,
              folder: entry,
              songs: songs,
              depth: depth + 1,
            );
          } catch (_) {
            // 跳过无权限或不可读的子目录
          }
        }
      } else if (entry.isFile()) {
        final spec = await _readSmbHeaderSpec(connect, entry);
        final song = _buildSongFromFilePath(
          source: source,
          fullPath: entry.path,
          fileUri: 'smb://${source.hostOrPath.trim()}${entry.path}',
          fileSize: entry.size > 0 ? entry.size : null,
          duration: spec.duration,
          qualityOverride: spec.quality,
          audioSpecLabel: spec.specLabel,
        );
        if (song != null) songs.add(song);
      }
    }
  }

  /// WebDAV / HTTP 目录扫描（支持 PROPFIND 递归扫描）
  static Future<LibraryScanResult> _scanWebDavSource(LibrarySource source) async {
    final host = source.hostOrPath.trim();
    if (host.isEmpty) {
      return const LibraryScanResult(
        success: false,
        songs: [],
        message: '请先填写服务器地址',
      );
    }

    final sw = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;

    try {
      final scheme = source.type == LibrarySourceType.publicServer
          ? (source.useTls ? 'https' : 'http')
          : 'http';
      final defaultPort = scheme == 'https' ? 443 : (source.type == LibrarySourceType.lanNas ? 5005 : 80);
      final port = source.port ?? defaultPort;
      var path = source.remotePath.trim();
      if (path.isEmpty) path = '/';
      if (!path.startsWith('/')) path = '/$path';

      final uri = Uri(scheme: scheme, host: host, port: port, path: path);
      final req = await client.openUrl('PROPFIND', uri);
      req.headers.set('Depth', source.scanSubfolders ? '2' : '1');
      if (source.username.isNotEmpty) {
        final token = base64Encode(utf8.encode('${source.username}:${source.passwordOrToken}'));
        req.headers.set(HttpHeaders.authorizationHeader, 'Basic $token');
      }
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final body = await resp.transform(utf8.decoder).join();
      sw.stop();
      final latency = sw.elapsedMilliseconds.clamp(1, 9999);

      if (resp.statusCode >= 400) {
        return LibraryScanResult(
          success: false,
          songs: const [],
          latencyMs: latency,
          message: 'WebDAV 响应错误 (HTTP ${resp.statusCode})，请检查路径与账号密码',
        );
      }

      final songs = <SongInfo>[];
      final hrefRegex = RegExp(r'<[^>]*href[^>]*>([^<]+)</[^>]*href>', caseSensitive: false);
      for (final match in hrefRegex.allMatches(body)) {
        if (songs.length >= _maxSongsPerScan) break;
        final rawHref = match.group(1)?.trim() ?? '';
        if (rawHref.isEmpty || rawHref.endsWith('/')) continue;
        final decodedPath = Uri.decodeFull(rawHref);
        final song = _buildSongFromFilePath(
          source: source,
          fullPath: decodedPath,
          fileUri: uri.resolve(rawHref).toString(),
          fileSize: null,
        );
        if (song != null) songs.add(song);
      }

      return LibraryScanResult(
        success: true,
        songs: songs,
        latencyMs: latency,
        message: songs.isEmpty
            ? 'WebDAV 已连接 (${latency}ms)，但未发现受支持的音频文件'
            : 'WebDAV 扫描完成 (${latency}ms)，共发现 ${songs.length} 首曲目',
      );
    } catch (e) {
      return LibraryScanResult(
        success: false,
        songs: const [],
        message: 'WebDAV 连接或扫描失败：$e',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Navidrome / Subsonic OpenAPI 曲库扫描
  static Future<LibraryScanResult> _scanSubsonicSource(LibrarySource source) async {
    final host = source.hostOrPath.trim();
    if (host.isEmpty) {
      return const LibraryScanResult(
        success: false,
        songs: [],
        message: '请先填写服务器地址',
      );
    }

    final sw = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;

    try {
      final scheme = source.useTls ? 'https' : 'http';
      final port = source.port ?? (source.useTls ? 443 : 80);
      var basePath = source.remotePath.trim();
      if (basePath.endsWith('/')) basePath = basePath.substring(0, basePath.length - 1);
      if (!basePath.endsWith('/rest')) basePath = '$basePath/rest';
      if (!basePath.startsWith('/')) basePath = '/$basePath';

      final uri = Uri(
        scheme: scheme,
        host: host,
        port: port,
        path: '$basePath/getRandomSongs',
        queryParameters: {
          'u': source.username,
          'p': source.passwordOrToken,
          'v': '1.16.1',
          'c': 'xiangyue',
          'f': 'json',
          'size': '200',
        },
      );

      final req = await client.getUrl(uri);
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final body = await resp.transform(utf8.decoder).join();
      sw.stop();
      final latency = sw.elapsedMilliseconds.clamp(1, 9999);

      if (resp.statusCode >= 400) {
        return LibraryScanResult(
          success: false,
          songs: const [],
          latencyMs: latency,
          message: 'Subsonic 接口返回 HTTP ${resp.statusCode}',
        );
      }

      final decoded = jsonDecode(body);
      final subResp = decoded is Map<String, dynamic> ? decoded['subsonic-response'] : null;
      if (subResp is! Map<String, dynamic> || subResp['status'] != 'ok') {
        final errMsg = (subResp is Map<String, dynamic> && subResp['error'] is Map)
            ? (subResp['error']['message']?.toString() ?? '认证失败')
            : '接口响应格式异常';
        return LibraryScanResult(
          success: false,
          songs: const [],
          latencyMs: latency,
          message: 'Subsonic 认证/接口错误：$errMsg',
        );
      }

      final rawSongs = ((subResp['randomSongs'] as Map?)?['song'] as List?) ?? const [];
      final songs = <SongInfo>[];
      for (final item in rawSongs) {
        if (item is! Map) continue;
        final id = item['id']?.toString() ?? '${songs.length}';
        final title = item['title']?.toString() ?? '未知曲目';
        final artist = item['artist']?.toString() ?? source.name;
        final durSec = (item['duration'] as num?)?.toInt() ?? 210;
        final suffix = (item['suffix']?.toString() ?? 'flac').toLowerCase();
        final fmt = AudioFormatRegistry.detectByPath('track.$suffix');
        final quality = (fmt != null && fmt.isHiResCapable)
            ? AudioQuality.hiRes
            : (fmt != null && fmt.isLossless)
                ? AudioQuality.sq
                : AudioQuality.hq;

        songs.add(
          SongInfo(
            id: '${source.id}_$id',
            title: title,
            artist: artist,
            quality: quality,
            duration: Duration(seconds: durSec.clamp(1, 36000)),
            initialPosition: Duration.zero,
            lyrics: [
              LyricLine(timestamp: Duration.zero, text: '$title - $artist'),
              LyricLine(timestamp: const Duration(seconds: 6), text: '来源：${source.name} (${suffix.toUpperCase()})'),
            ],
            sourceId: source.id,
            fileUri: '$scheme://$host:$port$basePath/stream?id=$id',
            formatCode: fmt?.code ?? suffix.toUpperCase(),
            fileSizeBytes: (item['size'] as num?)?.toInt(),
          ),
        );
      }

      return LibraryScanResult(
        success: true,
        songs: songs,
        latencyMs: latency,
        message: 'Subsonic 扫描完成 (${latency}ms)，共获取 ${songs.length} 首曲目',
      );
    } catch (e) {
      return LibraryScanResult(
        success: false,
        songs: const [],
        message: 'Subsonic 连接或扫描失败：$e',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 将扫描到的音频文件路径解析为 SongInfo（自动识别格式、音质与「歌手 - 歌名」）
  static SongInfo? _buildSongFromFilePath({
    required LibrarySource source,
    required String fullPath,
    required String fileUri,
    required int? fileSize,
    Duration duration = Duration.zero,
    AudioQuality? qualityOverride,
    String? audioSpecLabel,
    String? titleOverride,
    String? artistOverride,
    String? coverUri,
    Map<String, dynamic>? extraMeta,
  }) {
    final normalized = fullPath.replaceAll('\\', '/');
    final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    final fileName = segments.last;

    final fmt = AudioFormatRegistry.detectByPath(fileName);
    if (fmt == null) return null;

    final dotIdx = fileName.lastIndexOf('.');
    var stem = dotIdx > 0 ? fileName.substring(0, dotIdx).trim() : fileName.trim();
    // 去掉常见音轨编号前缀如 "01 - "、"01. "
    stem = stem.replaceFirst(RegExp(r'^\d{1,3}\s*[\.\-_]\s*'), '');

    String artist = segments.length >= 2 ? segments[segments.length - 2] : source.name;
    String title = stem;
    final sepIdx = stem.indexOf(' - ');
    if (sepIdx > 0 && sepIdx < stem.length - 3) {
      artist = stem.substring(0, sepIdx).trim();
      title = stem.substring(sepIdx + 3).trim();
    }
    if (titleOverride != null && titleOverride.isNotEmpty) title = titleOverride;
    if (artistOverride != null && artistOverride.isNotEmpty) artist = artistOverride;

    final classified = AudioDurationParser.classifySpec(fileName: fileName);
    final quality = qualityOverride ?? classified.quality;
    final specLabel = audioSpecLabel ?? classified.specLabel;

    final songId = '${source.id}_${normalized.hashCode.toUnsigned(32)}';
    return SongInfo(
      id: songId,
      title: title.isEmpty ? fileName : title,
      artist: artist.isEmpty ? source.name : artist,
      quality: quality,
      duration: duration,
      initialPosition: Duration.zero,
      lyrics: [
        LyricLine(timestamp: Duration.zero, text: '$title - $artist'),
        LyricLine(
          timestamp: const Duration(seconds: 6),
          text: '来自 ${source.name} · ${fmt.code} ($specLabel)',
        ),
        const LyricLine(
          timestamp: Duration(seconds: 16),
          text: '暂无内嵌歌词，可在设置中开启歌词在线自动适配',
        ),
      ],
      sourceId: source.id,
      fileUri: fileUri,
      formatCode: fmt.code,
      fileSizeBytes: fileSize,
      coverUri: coverUri,
      audioSpecLabel: specLabel,
      onlineMeta: (extraMeta != null && extraMeta.isNotEmpty) ? extraMeta : null,
    );
  }
}
