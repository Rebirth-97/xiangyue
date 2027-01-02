import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:smb_connect/smb_connect.dart';
import '../models/player_settings.dart';
import 'app_log_service.dart';

/// 高性能独立后台 Isolate SMB 本地回环流媒体代理：
/// 1. 整个 HttpServer + SMB2 网络 I/O 运行在独立后台 Isolate 中，零阻塞 60fps 主 UI 线程。
/// 2. 持久化复用已认证的 SmbConnect 会话连接，拖拽进度条不再重复执行 TCP + NTLM 握手。
/// 3. 使用 SmbRandomAccessFile（单次 64KB RPC，相比 openRead 的 4KB 吞吐提升 16 倍），
///    并为当前播放曲目维护双句柄池 + 24MB 64KB 分块 LRU 缓存（常驻前 512KB FLAC 头/索引表）+ 顺序预读。
class SmbStreamProxy {
  SmbStreamProxy._();

  static Isolate? _isolate;
  static SendPort? _cmdPort;
  static int? _serverPort;
  static Future<void>? _starting;
  static int _seq = 0;

  static Future<void> _ensureStarted() async {
    if (_serverPort != null && _cmdPort != null) return;
    _starting ??= _startIsolate();
    await _starting;
  }

  static Future<void> _startIsolate() async {
    final readyPort = ReceivePort();
    _isolate = await Isolate.spawn(_smbProxyIsolateMain, readyPort.sendPort);
    final initMsg = await readyPort.first as Map<String, dynamic>;
    readyPort.close();
    _serverPort = initMsg['port'] as int;
    _cmdPort = initMsg['cmdPort'] as SendPort;
  }

  /// 为指定 SMB 文件注册一个本地代理播放 URL
  static Future<String?> registerTrack({
    required LibrarySource source,
    required String smbPath,
    required String fileName,
    int? knownSize,
  }) async {
    await _ensureStarted();
    final port = _serverPort;
    final cmdPort = _cmdPort;
    if (port == null || cmdPort == null) return null;

    final token = 't${++_seq}_${DateTime.now().millisecondsSinceEpoch}';
    final ackPort = ReceivePort();
    cmdPort.send({
      'cmd': 'register',
      'token': token,
      'host': source.hostOrPath.trim(),
      'username': source.username.trim(),
      'password': source.passwordOrToken,
      'smbPath': smbPath,
      'fileName': fileName,
      'knownSize': knownSize ?? 0,
      'replyPort': ackPort.sendPort,
    });
    await ackPort.first;
    ackPort.close();

    final encodedName = Uri.encodeComponent(fileName);
    final proxyUrl = 'http://127.0.0.1:$port/smb/$token/$encodedName';
    AppLogService.instance.log(
      'SMB',
      '注册局域网流代理：$fileName (host=${source.hostOrPath.trim()}, knownSize=${knownSize ?? 0})',
    );
    return proxyUrl;
  }

  /// 解析 HTTP Range 请求头（兼容 `bytes=start-end`、`bytes=start-`、后缀 `bytes=-N` 及越界 416 校验）
  static ({int start, int end, bool isPartial, bool isUnsatisfiable}) parseHttpRange(
    String? rangeHeader,
    int totalSize,
  ) {
    if (totalSize <= 0) {
      return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
    }
    if (rangeHeader == null || !rangeHeader.toLowerCase().startsWith('bytes=')) {
      return (start: 0, end: totalSize - 1, isPartial: false, isUnsatisfiable: false);
    }
    final spec = rangeHeader.substring(6).split(',').first.trim();
    final parts = spec.split('-');
    if (parts.length != 2) {
      return (start: 0, end: totalSize - 1, isPartial: false, isUnsatisfiable: false);
    }
    final startStr = parts[0].trim();
    final endStr = parts[1].trim();

    // 后缀范围请求：bytes=-N（常用于 ExoPlayer 读取 MP3/FLAC/M4A 尾部标签或索引）
    if (startStr.isEmpty && endStr.isNotEmpty) {
      final suffixLen = int.tryParse(endStr);
      if (suffixLen == null || suffixLen <= 0) {
        return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
      }
      final take = math.min(suffixLen, totalSize);
      return (
        start: totalSize - take,
        end: totalSize - 1,
        isPartial: true,
        isUnsatisfiable: false,
      );
    }

    if (startStr.isNotEmpty) {
      final parsedStart = int.tryParse(startStr);
      final parsedEnd = endStr.isNotEmpty ? int.tryParse(endStr) : null;
      if (parsedStart == null || (endStr.isNotEmpty && parsedEnd == null)) {
        return (start: 0, end: totalSize - 1, isPartial: false, isUnsatisfiable: false);
      }
      if (parsedStart < 0 || parsedStart >= totalSize) {
        return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
      }
      if (parsedEnd != null && parsedEnd < parsedStart) {
        return (start: 0, end: -1, isPartial: false, isUnsatisfiable: true);
      }
      final clampedEnd = (parsedEnd ?? (totalSize - 1)).clamp(parsedStart, totalSize - 1);
      return (
        start: parsedStart,
        end: clampedEnd,
        isPartial: true,
        isUnsatisfiable: false,
      );
    }

    return (start: 0, end: totalSize - 1, isPartial: false, isUnsatisfiable: false);
  }

  /// 校验读取到的数据块是否完整可缓存（严禁将网络抖动造成的短读残缺块写入 LRU 缓存）
  static bool isCacheableBlock({
    required int blockLength,
    required int expectedLength,
    required int totalSize,
  }) {
    if (blockLength <= 0) return false;
    if (totalSize > 0 && expectedLength > 0) {
      return blockLength >= expectedLength;
    }
    return true;
  }

  /// 释放后台 Isolate（可选）
  static void shutdown() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _cmdPort = null;
    _serverPort = null;
    _starting = null;
  }
}

// =============================================================================
// 后台 Isolate 内部实现（顶层函数与纯数据结构，不捕获主 Isolate 闭包）
// =============================================================================

class _AsyncMutex {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final prev = _tail;
    final completer = Completer<void>();
    _tail = completer.future;
    return prev.then((_) => action()).whenComplete(() {
      if (!completer.isCompleted) completer.complete();
    });
  }
}

class _TrackMeta {
  _TrackMeta({
    required this.token,
    required this.host,
    required this.username,
    required this.password,
    required this.smbPath,
    required this.fileName,
    required this.knownSize,
  });

  final String token;
  final String host;
  final String username;
  final String password;
  final String smbPath;
  final String fileName;
  int knownSize;

  String get sessionKey => '$host|$username|$password';
}

class _PooledHandle {
  _PooledHandle(this.raf);

  final RandomAccessFile raf;
  final _AsyncMutex mutex = _AsyncMutex();
  bool busy = false;
  int fileSize = 0;
}

class _TrackRuntime {
  _TrackRuntime(this.meta);

  static const int blockSize = 65536; // 64 KB 对齐分块
  static const int maxCachedBlocks = 384; // 约 24 MB 内存块缓存
  static const int pinnedHeaderBlocks = 8; // 前 512 KB（FLAC STREAMINFO + SEEKTABLE）常驻

  final _TrackMeta meta;
  final List<_PooledHandle> handles = [];
  final LinkedHashMap<int, Uint8List> blockCache = LinkedHashMap<int, Uint8List>();
  final Map<int, Future<Uint8List?>> inflightReads = {};
  final _AsyncMutex openMutex = _AsyncMutex();
  int totalSize = 0;
  bool prefetchRunning = false;
  bool disposed = false;

  Future<void> closeAll() async {
    disposed = true;
    blockCache.clear();
    inflightReads.clear();
    final copy = List<_PooledHandle>.from(handles);
    handles.clear();
    for (final h in copy) {
      try {
        await h.raf.close();
      } catch (_) {}
    }
  }
}

class _IsolateSmbEngine {
  final Map<String, _TrackMeta> _tracks = {};
  final Map<String, SmbConnect> _sessions = {};
  final Map<String, _AsyncMutex> _sessionMutexes = {};
  _TrackRuntime? _activeRuntime;

  void registerTrack(_TrackMeta meta) {
    if (_tracks.length > 24) {
      _tracks.remove(_tracks.keys.first);
    }
    _tracks[meta.token] = meta;
  }

  Future<SmbConnect> _getSession(_TrackMeta meta, {bool forceReconnect = false}) async {
    final key = meta.sessionKey;
    final mutex = _sessionMutexes.putIfAbsent(key, _AsyncMutex.new);
    return mutex.run(() async {
      if (!forceReconnect && _sessions.containsKey(key)) {
        return _sessions[key]!;
      }
      final old = _sessions.remove(key);
      if (old != null) {
        try {
          await old.close();
        } catch (_) {}
      }
      final conn = await SmbConnect.connectAuth(
        host: meta.host,
        username: meta.username,
        password: meta.password,
        domain: '',
      ).timeout(const Duration(seconds: 10));
      _sessions[key] = conn;
      return conn;
    });
  }

  Future<_TrackRuntime> _getOrCreateRuntime(_TrackMeta meta) async {
    final cur = _activeRuntime;
    if (cur != null && cur.meta.token == meta.token && !cur.disposed) {
      return cur;
    }
    if (cur != null) {
      unawaited(cur.closeAll());
    }
    final next = _TrackRuntime(meta);
    _activeRuntime = next;
    return next;
  }

  Future<_PooledHandle> _acquireHandle(_TrackRuntime rt) async {
    // 优先复用空闲句柄
    for (final h in rt.handles) {
      if (!h.busy) return h;
    }
    // 最多并发打开 2 个 RandomAccessFile 句柄（主播放流 + ExoPlayer 拖拽/探测流互不阻塞）
    if (rt.handles.length < 2) {
      return rt.openMutex.run(() async {
        for (final h in rt.handles) {
          if (!h.busy) return h;
        }
        if (rt.handles.length >= 2) return rt.handles.first;
        final conn = await _getSession(rt.meta);
        SmbFile smbFile;
        try {
          smbFile = await conn.file(rt.meta.smbPath).timeout(const Duration(seconds: 8));
        } catch (_) {
          final freshConn = await _getSession(rt.meta, forceReconnect: true);
          smbFile = await freshConn.file(rt.meta.smbPath).timeout(const Duration(seconds: 8));
        }
        if (!smbFile.isExists) {
          throw const FileSystemException('SMB file not found');
        }
        final activeConn = await _getSession(rt.meta);
        final raf = await activeConn.open(smbFile, mode: FileMode.read).timeout(
              const Duration(seconds: 8),
            );
        final handle = _PooledHandle(raf);
        final len = await raf.length();
        handle.fileSize = len > 0 ? len : (smbFile.size > 0 ? smbFile.size : rt.meta.knownSize);
        if (handle.fileSize > 0) {
          rt.totalSize = handle.fileSize;
          rt.meta.knownSize = handle.fileSize;
        }
        rt.handles.add(handle);
        return handle;
      });
    }
    return rt.handles.first;
  }

  Future<int> _ensureFileSize(_TrackRuntime rt) async {
    if (rt.totalSize > 0) return rt.totalSize;
    final handle = await _acquireHandle(rt);
    if (rt.totalSize <= 0 && handle.fileSize > 0) {
      rt.totalSize = handle.fileSize;
    }
    return rt.totalSize;
  }

  Future<Uint8List?> _readBlock(_TrackRuntime rt, int blockIndex) {
    if (rt.disposed) return Future<Uint8List?>.value(null);
    final cached = rt.blockCache.remove(blockIndex);
    if (cached != null) {
      rt.blockCache[blockIndex] = cached; // 刷新 LRU
      return Future<Uint8List?>.value(cached);
    }
    final existing = rt.inflightReads[blockIndex];
    if (existing != null) return existing;

    final future = _fetchBlockFromSmb(rt, blockIndex).whenComplete(() {
      rt.inflightReads.remove(blockIndex);
    });
    rt.inflightReads[blockIndex] = future;
    return future;
  }

  Future<Uint8List?> _fetchBlockFromSmb(_TrackRuntime rt, int blockIndex) async {
    final totalSize = await _ensureFileSize(rt);
    final blockStart = blockIndex * _TrackRuntime.blockSize;
    if (totalSize > 0 && blockStart >= totalSize) return null;
    final toRead = totalSize > 0
        ? math.min(_TrackRuntime.blockSize, totalSize - blockStart)
        : _TrackRuntime.blockSize;
    if (toRead <= 0) return null;

    for (int attempt = 0; attempt < 2; attempt++) {
      if (rt.disposed) return null;
      final handle = await _acquireHandle(rt);
      try {
        final data = await handle.mutex.run(() async {
          handle.busy = true;
          try {
            await handle.raf.setPosition(blockStart);
            final buf = Uint8List(toRead);
            int filled = 0;
            while (filled < toRead) {
              final n = await handle.raf.readInto(buf, filled, toRead);
              if (n <= 0) break;
              filled += n;
            }
            if (totalSize > 0 && filled < toRead) {
              throw FileSystemException(
                'SMB short read ($filled/$toRead bytes at offset $blockStart)',
              );
            }
            return filled == toRead ? buf : Uint8List.sublistView(buf, 0, filled);
          } finally {
            handle.busy = false;
          }
        });

        if (!rt.disposed &&
            SmbStreamProxy.isCacheableBlock(
              blockLength: data.length,
              expectedLength: toRead,
              totalSize: totalSize,
            )) {
          _putCacheBlock(rt, blockIndex, data);
        }
        return data;
      } catch (_) {
        // 句柄断开时清理并重试重连一次
        rt.handles.remove(handle);
        try {
          await handle.raf.close();
        } catch (_) {}
        if (attempt == 0) {
          await _getSession(rt.meta, forceReconnect: true);
        } else {
          rethrow;
        }
      }
    }
    return null;
  }

  void _putCacheBlock(_TrackRuntime rt, int blockIndex, Uint8List data) {
    rt.blockCache[blockIndex] = data;
    while (rt.blockCache.length > _TrackRuntime.maxCachedBlocks) {
      int? evictKey;
      for (final k in rt.blockCache.keys) {
        if (k >= _TrackRuntime.pinnedHeaderBlocks) {
          evictKey = k;
          break;
        }
      }
      evictKey ??= rt.blockCache.keys.first;
      rt.blockCache.remove(evictKey);
    }
  }

  /// 后台顺序预读（Ahead 4 个 64KB 块 = 256KB），平滑消除 Wi-Fi 抖动卡顿
  void _schedulePrefetch(_TrackRuntime rt, int fromBlock) {
    if (rt.disposed || rt.prefetchRunning) return;
    rt.prefetchRunning = true;
    unawaited(() async {
      try {
        for (int b = fromBlock; b < fromBlock + 4; b++) {
          if (rt.disposed) break;
          if (rt.totalSize > 0 && b * _TrackRuntime.blockSize >= rt.totalSize) break;
          if (rt.blockCache.containsKey(b) || rt.inflightReads.containsKey(b)) continue;
          await _readBlock(rt, b);
        }
      } catch (_) {
      } finally {
        rt.prefetchRunning = false;
      }
    }());
  }

  Future<void> handleHttpRequest(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    if (segments.length < 2 || segments[0] != 'smb') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final meta = _tracks[segments[1]];
    if (meta == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    bool headersSent = false;
    bool clientClosed = false;
    unawaited(request.response.done.then((_) => clientClosed = true).catchError((_) => clientClosed = true));

    try {
      final rt = await _getOrCreateRuntime(meta);
      final totalSize = await _ensureFileSize(rt);
      if (totalSize <= 0) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      request.response.headers.set(HttpHeaders.contentTypeHeader, _mimeForFileName(meta.fileName));
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

      if (request.method == 'HEAD') {
        request.response.contentLength = totalSize;
        request.response.statusCode = HttpStatus.ok;
        headersSent = true;
        await request.response.close();
        return;
      }

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final range = SmbStreamProxy.parseHttpRange(rangeHeader, totalSize);
      if (range.isUnsatisfiable) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalSize',
        );
        request.response.contentLength = 0;
        headersSent = true;
        await request.response.close();
        return;
      }
      final int start = range.start;
      final int end = range.end;
      final bool isPartial = range.isPartial;

      final length = end - start + 1;
      if (isPartial) {
        request.response.statusCode = HttpStatus.partialContent;
        request.response.contentLength = length;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$totalSize',
        );
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.contentLength = totalSize;
      }
      headersSent = true;

      int cursor = start;
      int unflushed = 0;
      while (cursor <= end && !clientClosed && !rt.disposed) {
        final blockIndex = cursor ~/ _TrackRuntime.blockSize;
        final blockOffset = cursor % _TrackRuntime.blockSize;
        final blockData = await _readBlock(rt, blockIndex);
        if (blockData == null || blockData.isEmpty || clientClosed || rt.disposed) break;

        final avail = blockData.length - blockOffset;
        if (avail <= 0) break;
        final want = end - cursor + 1;
        final take = math.min(avail, want);

        final slice = (blockOffset == 0 && take == blockData.length)
            ? blockData
            : Uint8List.sublistView(blockData, blockOffset, blockOffset + take);
        request.response.add(slice);
        cursor += take;
        unflushed += take;

        // 触发顺序预读
        _schedulePrefetch(rt, blockIndex + 1);

        // 每写入 256KB 刷新一次缓冲区，防止背压积压且能及时感知客户端拖拽取消
        if (unflushed >= 262144) {
          unflushed = 0;
          await request.response.flush();
        }
      }

      if (!clientClosed) {
        await request.response.close();
      }
    } catch (_) {
      try {
        if (!headersSent) {
          request.response.statusCode = HttpStatus.internalServerError;
        }
        if (!clientClosed) {
          await request.response.close();
        }
      } catch (_) {}
    }
  }
}

Future<void> _smbProxyIsolateMain(SendPort mainSendPort) async {
  final cmdPort = ReceivePort();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final engine = _IsolateSmbEngine();

  cmdPort.listen((msg) {
    if (msg is Map && msg['cmd'] == 'register') {
      engine.registerTrack(
        _TrackMeta(
          token: msg['token'] as String,
          host: msg['host'] as String,
          username: msg['username'] as String,
          password: msg['password'] as String,
          smbPath: msg['smbPath'] as String,
          fileName: msg['fileName'] as String,
          knownSize: (msg['knownSize'] as int?) ?? 0,
        ),
      );
      final reply = msg['replyPort'] as SendPort?;
      reply?.send(true);
    }
  });

  server.listen((req) {
    unawaited(engine.handleHttpRequest(req));
  });

  mainSendPort.send({
    'port': server.port,
    'cmdPort': cmdPort.sendPort,
  });
}

String _mimeForFileName(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.flac')) return 'audio/flac';
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.wav')) return 'audio/wav';
  if (lower.endsWith('.m4a') || lower.endsWith('.alac')) return 'audio/mp4';
  if (lower.endsWith('.aac')) return 'audio/aac';
  if (lower.endsWith('.ogg')) return 'audio/ogg';
  if (lower.endsWith('.opus')) return 'audio/opus';
  if (lower.endsWith('.aiff') || lower.endsWith('.aif')) return 'audio/aiff';
  return 'application/octet-stream';
}
