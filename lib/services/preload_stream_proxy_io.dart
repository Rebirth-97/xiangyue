import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/mock_music_data.dart';
import 'app_log_service.dart';
import 'audio_cache_service_io.dart';

/// 临时切歌预缓冲条目（完全独立于永久缓存目录，主开关关闭时播完即自动清空）
class PreloadBufferEntry {
  PreloadBufferEntry({
    required this.prefix,
    required this.songId,
    required this.qualityKey,
    required this.filePath,
    required this.sourceUrl,
    required this.headers,
    required this.contentType,
    required this.extension,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.isComplete,
    required this.acceptsRanges,
    required this.title,
    required this.artist,
    required this.qualityLabel,
    required this.lyrics,
    required this.createdAt,
  });

  final String prefix;
  final String songId;
  final String qualityKey;
  final String filePath;
  final String sourceUrl;
  final Map<String, String>? headers;
  final String contentType;
  final String extension;
  int totalBytes;
  int downloadedBytes;
  bool isComplete;
  bool acceptsRanges;
  final String? title;
  final String? artist;
  final String? qualityLabel;
  final List<LyricLine>? lyrics;
  final DateTime createdAt;

  bool continuationRunning = false;
  bool continuationFailed = false;
  bool disposed = false;
  bool promotedToPermanent = false;
  HttpClient? activeContinuationClient;
  Future<void>? continuationFuture;
  Future<String?>? promoteFuture;

  final List<Completer<void>> _waiters = <Completer<void>>[];

  void notifyProgress() {
    if (_waiters.isEmpty) return;
    final list = List<Completer<void>>.from(_waiters);
    _waiters.clear();
    for (final c in list) {
      if (!c.isCompleted) c.complete();
    }
  }

  Future<void> waitForMoreData({
    Duration timeout = const Duration(milliseconds: 500),
  }) async {
    if (isComplete || continuationFailed || disposed) return;
    final c = Completer<void>();
    _waiters.add(c);
    try {
      await c.future.timeout(timeout);
    } catch (_) {
      _waiters.remove(c);
    }
  }
}

/// 切歌预缓冲播放源解析结果
class PreloadPlaybackSource {
  const PreloadPlaybackSource({
    this.localFilePath,
    this.proxyUrl,
    required this.isTemporaryPrebuffer,
  });

  final String? localFilePath;
  final String? proxyUrl;
  final bool isTemporaryPrebuffer;
}

/// 下一首切歌分段预缓冲 + 本地 HTTP Range 边播边续传代理（IO 实现）：
/// 1. 预加载阶段按可配置比例（30%~100%，默认 50%）只拉取下一首前 N% 数据写入独立临时目录，省流量不阻塞当前播放；
/// 2. 切歌命中预缓冲后：
///    - 若已下载 100%：主开关开启则转正入永久缓存并直播；主开关关闭则直接播临时文件，播完自动清空；
///    - 若已下载部分（如 50%）：通过本地 `127.0.0.1` Range 代理零延迟吐出本地已缓数据，同时后台发起
///      `Range: bytes=<downloadedBytes>-` 续传剩余字节并无缝喂给播放器，绝不 EOF 中断；
/// 3. 播完或切走时：主开关开启则保留永久缓存，主开关关闭则自动删除该首临时预缓冲文件（绝不触碰用户永久缓存）。
class PreloadStreamProxy {
  PreloadStreamProxy._();

  static const int minUsableBytes = 8 * 1024;
  static const int _seekProxyAheadThresholdBytes = 256 * 1024;

  static HttpServer? _server;
  static int? _serverPort;
  static Future<void>? _starting;
  static int _tokenSeq = 0;

  static final Map<String, PreloadBufferEntry> _entriesByPrefix =
      <String, PreloadBufferEntry>{};
  static final Map<String, PreloadBufferEntry> _entriesByToken =
      <String, PreloadBufferEntry>{};
  static final Map<String, HttpClient> _inflightPreloadClients =
      <String, HttpClient>{};

  /// 仅供单元测试注入临时预缓冲目录
  static Directory? debugOverrideTempDir;

  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  static Future<Directory?> _resolveTempDir({bool create = true}) async {
    if (debugOverrideTempDir != null) {
      if (create && !await debugOverrideTempDir!.exists()) {
        await debugOverrideTempDir!.create(recursive: true);
      }
      return debugOverrideTempDir;
    }
    if (_isTestEnv) return null;
    try {
      final base = await getTemporaryDirectory();
      final dir = Directory(
        '${base.path}${Platform.pathSeparator}xiangyue_preload_temp',
      );
      if (create && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _ensureServerStarted() async {
    if (_server != null && _serverPort != null) return;
    _starting ??= () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = srv;
      _serverPort = srv.port;
      srv.listen(_handleHttpRequest);
    }();
    await _starting;
  }

  static bool hasPreloadEntry({
    required String songId,
    required String qualityKey,
  }) {
    final prefix = AudioCacheService.cacheKeyPrefix(
      songId: songId,
      qualityKey: qualityKey,
    );
    final entry = _entriesByPrefix[prefix];
    if (entry == null || entry.disposed) return false;
    return entry.downloadedBytes >= minUsableBytes &&
        File(entry.filePath).existsSync();
  }

  static PreloadBufferEntry? getEntry({
    required String songId,
    required String qualityKey,
  }) {
    final prefix = AudioCacheService.cacheKeyPrefix(
      songId: songId,
      qualityKey: qualityKey,
    );
    final entry = _entriesByPrefix[prefix];
    if (entry == null || entry.disposed) return null;
    return entry;
  }

  /// 取消所有正在进行的分段预加载任务（不影响已切换正在续传的活跃曲目）
  static void cancelInflightPreloads({
    String? exceptSongId,
    String? exceptQualityKey,
  }) {
    final exceptPrefix = (exceptSongId != null && exceptQualityKey != null)
        ? AudioCacheService.cacheKeyPrefix(
            songId: exceptSongId,
            qualityKey: exceptQualityKey,
          )
        : null;
    final keys = _inflightPreloadClients.keys.toList();
    for (final k in keys) {
      if (exceptPrefix != null && k == exceptPrefix) continue;
      final client = _inflightPreloadClients.remove(k);
      try {
        client?.close(force: true);
      } catch (_) {}
    }
  }

  /// 后台预加载下一首曲目的前 [targetPercent]%（30~100）数据到独立临时目录
  static Future<PreloadBufferEntry?> preloadPartial({
    required String songId,
    required String qualityKey,
    required String url,
    Map<String, String>? headers,
    String? extensionHint,
    String? title,
    String? artist,
    String? qualityLabel,
    List<LyricLine>? lyrics,
    int targetPercent = 50,
    bool promoteToPermanentIfComplete = false,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true) return null;
    final dir = await _resolveTempDir(create: true);
    if (dir == null) return null;

    final clampedPercent = targetPercent.clamp(30, 100);
    final prefix = AudioCacheService.cacheKeyPrefix(
      songId: songId,
      qualityKey: qualityKey,
    );
    if (_inflightPreloadClients.containsKey(prefix)) {
      return _entriesByPrefix[prefix];
    }

    final existing = _entriesByPrefix[prefix];
    if (existing != null &&
        !existing.disposed &&
        await File(existing.filePath).exists() &&
        existing.downloadedBytes >= minUsableBytes) {
      if (existing.isComplete ||
          (existing.totalBytes > 0 &&
              existing.downloadedBytes * 100 >=
                  existing.totalBytes * clampedPercent)) {
        return existing;
      }
    }

    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    HttpClient? client;
    File? tempFile;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..badCertificateCallback = (_, _, _) => true;
      _inflightPreloadClients[prefix] = client;

      final req = await client.getUrl(uri);
      headers?.forEach((k, v) {
        if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
          req.headers.set(k, v);
        }
      });
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (isCancelled?.call() == true) return null;
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;

      final ct = resp.headers.value(HttpHeaders.contentTypeHeader) ?? '';
      if (ct.toLowerCase().contains('text/html') ||
          ct.toLowerCase().contains('application/json')) {
        return null;
      }

      final totalBytes = resp.contentLength;
      final acceptRangesHeader =
          (resp.headers.value(HttpHeaders.acceptRangesHeader) ?? '')
              .toLowerCase();
      final acceptsRanges =
          acceptRangesHeader != 'none' && totalBytes > 0;
      final int? targetBytes = (totalBytes > 0 && clampedPercent < 100)
          ? math.max(
              minUsableBytes,
              (totalBytes * clampedPercent / 100.0).ceil(),
            )
          : null;

      tempFile = File('${dir.path}${Platform.pathSeparator}$prefix.prebuf');
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }

      final sink = tempFile.openWrite();
      final headBuffer = <int>[];
      int written = 0;
      bool aborted = false;
      bool reachedTargetEarly = false;

      try {
        await for (final chunk in resp) {
          if (isCancelled?.call() == true) {
            aborted = true;
            break;
          }
          if (headBuffer.length < 64) {
            final need = 64 - headBuffer.length;
            headBuffer.addAll(
              chunk.length <= need ? chunk : chunk.sublist(0, need),
            );
          }
          sink.add(chunk);
          written += chunk.length;
          if (targetBytes != null && written >= targetBytes) {
            reachedTargetEarly = true;
            break;
          }
        }
        if (!aborted) {
          await sink.flush();
        }
      } finally {
        await sink.close();
      }

      if (aborted || isCancelled?.call() == true || written < minUsableBytes) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
        return null;
      }

      final isComplete =
          !reachedTargetEarly && (totalBytes <= 0 || written >= totalBytes);
      final effectiveTotal = isComplete
          ? written
          : (totalBytes > 0 ? totalBytes : -1);
      final ext = AudioCacheService.detectStandardAudioExtension(
        Uint8List.fromList(headBuffer),
        hint: extensionHint ?? url,
        contentType: ct,
      );
      final effectiveMime = ct.isNotEmpty ? ct : _mimeForExt(ext);

      final entry = PreloadBufferEntry(
        prefix: prefix,
        songId: songId,
        qualityKey: qualityKey,
        filePath: tempFile.path,
        sourceUrl: url,
        headers: headers == null ? null : Map<String, String>.from(headers),
        contentType: effectiveMime,
        extension: ext,
        totalBytes: effectiveTotal,
        downloadedBytes: written,
        isComplete: isComplete,
        acceptsRanges: acceptsRanges,
        title: title,
        artist: artist,
        qualityLabel: qualityLabel,
        lyrics: lyrics,
        createdAt: DateTime.now(),
      );

      // 替换旧条目
      final old = _entriesByPrefix[prefix];
      if (old != null && old != entry) {
        old.disposed = true;
        old.notifyProgress();
      }
      _entriesByPrefix[prefix] = entry;
      AppLogService.instance.log(
        'Preload',
        '预缓冲就绪：${title ?? songId} (${(written / 1024).toStringAsFixed(0)}KB'
        '${effectiveTotal > 0 ? '/${(effectiveTotal / 1024).toStringAsFixed(0)}KB' : ''}, '
        'complete=$isComplete, target=$clampedPercent%)',
      );

      if (isComplete && promoteToPermanentIfComplete) {
        unawaited(_promoteEntryToPermanent(entry));
      }
      return entry;
    } catch (e) {
      AppLogService.instance.log(
        'Preload',
        '预缓冲失败(${title ?? songId})：$e',
        level: 'WARN',
      );
      try {
        if (tempFile != null && await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
      return null;
    } finally {
      _inflightPreloadClients.remove(prefix);
      try {
        client?.close(force: true);
      } catch (_) {}
    }
  }

  /// 切歌时准备播放源：
  /// - 完整预缓冲（100%）：若开启主开关则转正入永久缓存并直播；否则直播临时文件；
  /// - 部分预缓冲（如 50%）：启动本地 HTTP Range 代理并立刻发起后台 Range 续传，返回代理 URL 实现无缝续播。
  static Future<PreloadPlaybackSource?> preparePlaybackSource({
    required String songId,
    required String qualityKey,
    required bool keepPermanent,
  }) async {
    final prefix = AudioCacheService.cacheKeyPrefix(
      songId: songId,
      qualityKey: qualityKey,
    );
    final entry = _entriesByPrefix[prefix];
    if (entry == null || entry.disposed) return null;

    final file = File(entry.filePath);
    if (!await file.exists()) {
      _entriesByPrefix.remove(prefix);
      return null;
    }
    if (entry.downloadedBytes < minUsableBytes) {
      return null;
    }

    if (entry.isComplete) {
      if (keepPermanent) {
        final permanentPath = await _promoteEntryToPermanent(entry);
        if (permanentPath != null) {
          await _deleteEntryFileAndRemove(entry);
          return PreloadPlaybackSource(
            localFilePath: permanentPath,
            isTemporaryPrebuffer: false,
          );
        }
      }
      return PreloadPlaybackSource(
        localFilePath: entry.filePath,
        isTemporaryPrebuffer: !keepPermanent,
      );
    }

    // 部分缓存（例如 50%）：必须知道总字节数才能通过 Range 代理无缝续播
    if (entry.totalBytes <= 0) {
      return null;
    }

    await _ensureServerStarted();
    final port = _serverPort;
    if (port == null) return null;

    final token = 'p${++_tokenSeq}_${DateTime.now().millisecondsSinceEpoch}';
    _entriesByToken[token] = entry;
    _startContinuationDownload(entry, keepPermanent: keepPermanent);

    final encodedName = Uri.encodeComponent('track${entry.extension}');
    final proxyUrl = 'http://127.0.0.1:$port/preload/$token/$encodedName';
    AppLogService.instance.log(
      'Preload',
      '启用 Range 续传代理：${entry.title ?? songId} '
      '(已缓 ${(entry.downloadedBytes / 1024).toStringAsFixed(0)}KB/'
      '${(entry.totalBytes / 1024).toStringAsFixed(0)}KB, keepPermanent=$keepPermanent)',
    );
    return PreloadPlaybackSource(
      proxyUrl: proxyUrl,
      isTemporaryPrebuffer: !keepPermanent,
    );
  }

  /// 曲目播完或切走时释放其临时预缓冲：
  /// - `keepPermanent == true`：若已下完则转正入永久缓存并清理临时文件；
  /// - `keepPermanent == false`：自动中止续传并删除临时预缓冲文件（绝不删除永久缓存）。
  static Future<void> releaseTrack({
    required String songId,
    required String qualityKey,
    required bool keepPermanent,
  }) async {
    final prefix = AudioCacheService.cacheKeyPrefix(
      songId: songId,
      qualityKey: qualityKey,
    );
    final entry = _entriesByPrefix[prefix];
    if (entry == null) return;

    if (keepPermanent) {
      // 若续传已拉完全部字节但正处于 flush/close 收尾，先等待收尾完成再转正，避免切歌瞬间删早了临时文件
      if (entry.continuationRunning &&
          entry.continuationFuture != null &&
          entry.totalBytes > 0 &&
          entry.downloadedBytes >= entry.totalBytes) {
        try {
          await entry.continuationFuture!.timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      if (entry.isComplete) {
        await _promoteEntryToPermanent(entry);
      } else if (entry.promoteFuture != null) {
        try {
          await entry.promoteFuture;
        } catch (_) {}
      }
    }
    await _deleteEntryFileAndRemove(entry);
  }

  /// 清空所有临时预缓冲文件（不影响永久缓存目录）
  static Future<void> clearAllTemp() async {
    cancelInflightPreloads();
    final entries = _entriesByPrefix.values.toList();
    for (final e in entries) {
      await _deleteEntryFileAndRemove(e);
    }
    _entriesByPrefix.clear();
    _entriesByToken.clear();
    final dir = await _resolveTempDir(create: false);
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

  static Future<void> _deleteEntryFileAndRemove(PreloadBufferEntry entry) async {
    entry.disposed = true;
    try {
      entry.activeContinuationClient?.close(force: true);
    } catch (_) {}
    entry.activeContinuationClient = null;
    entry.notifyProgress();
    _entriesByPrefix.remove(entry.prefix);
    _entriesByToken.removeWhere((_, v) => identical(v, entry));
    try {
      final f = File(entry.filePath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  static Future<String?> _promoteEntryToPermanent(
    PreloadBufferEntry entry,
  ) {
    if (entry.promoteFuture != null) {
      return entry.promoteFuture!;
    }
    if (entry.promotedToPermanent) {
      return AudioCacheService.getCachedFilePath(
        songId: entry.songId,
        qualityKey: entry.qualityKey,
      );
    }
    final future = () async {
      final promoted = await AudioCacheService.promoteFileToPermanentCache(
        sourceFilePath: entry.filePath,
        songId: entry.songId,
        qualityKey: entry.qualityKey,
        extension: entry.extension,
        title: entry.title,
        artist: entry.artist,
        qualityLabel: entry.qualityLabel,
        lyrics: entry.lyrics,
      );
      if (promoted != null) {
        entry.promotedToPermanent = true;
      }
      return promoted;
    }();
    entry.promoteFuture = future;
    return future;
  }

  static void _startContinuationDownload(
    PreloadBufferEntry entry, {
    required bool keepPermanent,
  }) {
    if (entry.isComplete || entry.continuationRunning || entry.disposed) return;
    entry.continuationRunning = true;
    entry.continuationFailed = false;
    final future = _runContinuationDownload(entry, keepPermanent: keepPermanent);
    entry.continuationFuture = future;
    unawaited(future);
  }

  static Future<void> _runContinuationDownload(
    PreloadBufferEntry entry, {
    required bool keepPermanent,
  }) async {
    HttpClient? client;
    RandomAccessFile? raf;
    try {
      final uri = Uri.tryParse(entry.sourceUrl);
      if (uri == null) {
        entry.continuationFailed = true;
        entry.notifyProgress();
        return;
      }

      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..badCertificateCallback = (_, _, _) => true;
      entry.activeContinuationClient = client;

      final startOffset = entry.downloadedBytes;
      final req = await client.getUrl(uri);
      entry.headers?.forEach((k, v) {
        if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
          req.headers.set(k, v);
        }
      });
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$startOffset-');

      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (entry.disposed) return;

      final bool isPartialResp = resp.statusCode == HttpStatus.partialContent;
      final bool isFullResp = resp.statusCode == HttpStatus.ok;
      if (!isPartialResp && !isFullResp) {
        entry.continuationFailed = true;
        entry.notifyProgress();
        return;
      }

      raf = await File(entry.filePath).open(mode: FileMode.append);
      int skipRemaining = isFullResp ? startOffset : 0;

      await for (final chunk in resp) {
        if (entry.disposed) return;
        if (skipRemaining > 0) {
          if (chunk.length <= skipRemaining) {
            skipRemaining -= chunk.length;
            continue;
          }
          final slice = chunk.sublist(skipRemaining);
          skipRemaining = 0;
          await raf.writeFrom(slice);
          entry.downloadedBytes += slice.length;
        } else {
          await raf.writeFrom(chunk);
          entry.downloadedBytes += chunk.length;
        }
        entry.notifyProgress();
      }

      await raf.flush();
      await raf.close();
      raf = null;

      if (!entry.disposed &&
          (entry.totalBytes <= 0 || entry.downloadedBytes >= entry.totalBytes)) {
        entry.totalBytes = entry.downloadedBytes;
        entry.isComplete = true;
        entry.notifyProgress();
        AppLogService.instance.log(
          'Preload',
          'Range 后台续传完成：${entry.title ?? entry.songId} (${(entry.downloadedBytes / 1024).toStringAsFixed(0)}KB)',
        );
        if (keepPermanent) {
          unawaited(_promoteEntryToPermanent(entry));
        }
      }
    } catch (e) {
      entry.continuationFailed = true;
      entry.notifyProgress();
      AppLogService.instance.log(
        'Preload',
        'Range 后台续传异常(${entry.title ?? entry.songId})，将切回上游直连：$e',
        level: 'WARN',
      );
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
      if (identical(entry.activeContinuationClient, client)) {
        entry.activeContinuationClient = null;
      }
      try {
        client?.close(force: true);
      } catch (_) {}
      entry.continuationRunning = false;
      entry.notifyProgress();
    }
  }

  static Future<void> _handleHttpRequest(HttpRequest request) async {
    try {
      final segs = request.uri.pathSegments;
      if (segs.length < 2 || segs[0] != 'preload') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final token = segs[1];
      final entry = _entriesByToken[token];
      if (entry == null || entry.disposed || entry.totalBytes <= 0) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      final totalSize = entry.totalBytes;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final parsed = _parseRange(rangeHeader, totalSize);
      if (parsed.isUnsatisfiable) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalSize',
        );
        await request.response.close();
        return;
      }

      final start = parsed.start;
      final end = parsed.end;
      final length = end - start + 1;

      request.response.statusCode = parsed.isPartial
          ? HttpStatus.partialContent
          : HttpStatus.ok;
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.set(
        HttpHeaders.contentTypeHeader,
        entry.contentType,
      );
      request.response.headers.set(
        HttpHeaders.contentLengthHeader,
        length.toString(),
      );
      if (parsed.isPartial) {
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$totalSize',
        );
      }

      if (request.method.toUpperCase() == 'HEAD') {
        await request.response.close();
        return;
      }

      // 若播放器 seek 到远超当前已下载位置（如拖到 85%），直接透传上游 Range，免等待续传追赶
      if (!entry.isComplete &&
          start > entry.downloadedBytes + _seekProxyAheadThresholdBytes) {
        await _pipeDirectUpstreamRange(request.response, entry, start, end);
        return;
      }

      RandomAccessFile? raf;
      try {
        final fileRaf = await File(entry.filePath).open(mode: FileMode.read);
        raf = fileRaf;
        int cursor = start;
        const int chunkSize = 64 * 1024;

        while (cursor <= end) {
          if (entry.disposed) break;
          final available = entry.downloadedBytes;
          if (cursor < available) {
            final toRead = math.min(
              chunkSize,
              math.min(end - cursor + 1, available - cursor),
            );
            await fileRaf.setPosition(cursor);
            final data = await fileRaf.read(toRead);
            if (data.isEmpty) {
              if (entry.isComplete || entry.continuationFailed) break;
              await entry.waitForMoreData();
              continue;
            }
            request.response.add(data);
            cursor += data.length;
          } else if (entry.isComplete) {
            break;
          } else if (entry.continuationFailed) {
            // 续传异常时无缝切回上游直连补完剩余字节，避免播到一半中断
            await fileRaf.close();
            raf = null;
            await _pipeDirectUpstreamRange(request.response, entry, cursor, end);
            return;
          } else {
            await entry.waitForMoreData();
          }
        }
      } finally {
        try {
          await raf?.close();
        } catch (_) {}
      }

      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  static Future<void> _pipeDirectUpstreamRange(
    HttpResponse response,
    PreloadBufferEntry entry,
    int start,
    int end,
  ) async {
    HttpClient? client;
    try {
      final uri = Uri.tryParse(entry.sourceUrl);
      if (uri == null) return;
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..badCertificateCallback = (_, _, _) => true;
      final req = await client.getUrl(uri);
      entry.headers?.forEach((k, v) {
        if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
          req.headers.set(k, v);
        }
      });
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (resp.statusCode == HttpStatus.partialContent ||
          resp.statusCode == HttpStatus.ok) {
        int remaining = end - start + 1;
        int skip = resp.statusCode == HttpStatus.ok ? start : 0;
        await for (final chunk in resp) {
          if (remaining <= 0) break;
          List<int> slice = chunk;
          if (skip > 0) {
            if (slice.length <= skip) {
              skip -= slice.length;
              continue;
            }
            slice = slice.sublist(skip);
            skip = 0;
          }
          if (slice.length > remaining) {
            slice = slice.sublist(0, remaining);
          }
          response.add(slice);
          remaining -= slice.length;
        }
      }
    } finally {
      try {
        client?.close(force: true);
      } catch (_) {}
      try {
        await response.close();
      } catch (_) {}
    }
  }

  static ({int start, int end, bool isPartial, bool isUnsatisfiable})
  _parseRange(String? rangeHeader, int totalSize) {
    if (totalSize <= 0) {
      return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
    }
    if (rangeHeader == null || !rangeHeader.toLowerCase().startsWith('bytes=')) {
      return (
        start: 0,
        end: totalSize - 1,
        isPartial: false,
        isUnsatisfiable: false,
      );
    }
    final spec = rangeHeader.substring(6).split(',').first.trim();
    final parts = spec.split('-');
    if (parts.length != 2) {
      return (
        start: 0,
        end: totalSize - 1,
        isPartial: false,
        isUnsatisfiable: false,
      );
    }
    final startStr = parts[0].trim();
    final endStr = parts[1].trim();
    if (startStr.isEmpty && endStr.isNotEmpty) {
      final suffix = int.tryParse(endStr);
      if (suffix == null || suffix <= 0) {
        return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
      }
      final take = math.min(suffix, totalSize);
      return (
        start: totalSize - take,
        end: totalSize - 1,
        isPartial: true,
        isUnsatisfiable: false,
      );
    }
    final start = int.tryParse(startStr);
    if (start == null || start < 0 || start >= totalSize) {
      return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
    }
    final end = endStr.isEmpty
        ? totalSize - 1
        : math.min(int.tryParse(endStr) ?? (totalSize - 1), totalSize - 1);
    if (end < start) {
      return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
    }
    return (start: start, end: end, isPartial: true, isUnsatisfiable: false);
  }

  static String _mimeForExt(String ext) => switch (ext.toLowerCase()) {
    '.flac' => 'audio/flac',
    '.m4a' => 'audio/mp4',
    '.aac' => 'audio/aac',
    '.ogg' => 'audio/ogg',
    '.opus' => 'audio/opus',
    '.wav' => 'audio/wav',
    _ => 'audio/mpeg',
  };
}
