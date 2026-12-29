import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 远程音源仓库中的单个可下载 .js 音源条目
class RepoAudioSourceItem {
  const RepoAudioSourceItem({
    required this.name,
    required this.downloadUrl,
    required this.repoTag,
    this.subtitle = '',
  });

  final String name;
  final String downloadUrl;
  final String repoTag;
  final String subtitle;

  Map<String, dynamic> toJson() => {
        'name': name,
        'downloadUrl': downloadUrl,
        'repoTag': repoTag,
        'subtitle': subtitle,
      };

  factory RepoAudioSourceItem.fromJson(Map<String, dynamic> json) => RepoAudioSourceItem(
        name: (json['name'] as String?) ?? '',
        downloadUrl: (json['downloadUrl'] as String?) ?? '',
        repoTag: (json['repoTag'] as String?) ?? '',
        subtitle: (json['subtitle'] as String?) ?? '',
      );
}

/// 音源取链解析结果
class ResolveUrlResult {
  const ResolveUrlResult({
    required this.success,
    this.url,
    required this.message,
    this.latencyMs,
  });

  final bool success;
  final String? url;
  final String message;
  final int? latencyMs;
}

/// Android / IO 端自定义 JS 音源引擎（基于原生 WebView V8 桥接 + Dart HttpClient 无跨域网络层），
/// 同时支持：
/// 1. 洛雪 (LX Music) .js 音源（https://77f77.48364836.xyz/lx/）
/// 2. MusicFree .js 插件（https://music.nairocy.com/down）
/// 3. 全网实时搜歌（QQ音乐 / 网易云 / 酷我 / 酷狗）
class CustomAudioSourceService {
  CustomAudioSourceService._();

  static const MethodChannel _channel = MethodChannel('com.xiangyue.music/js_runtime');
  static bool _bridgeInited = false;
  static int _reqSeq = 0;
  static final Set<String> _loadedScriptIds = {};
  static final Map<String, Completer<Map<String, dynamic>>> _loadWaiters = {};
  static final Map<String, Completer<Map<String, dynamic>>> _resolveWaiters = {};

  static void _ensureBridge() {
    if (_bridgeInited) return;
    _bridgeInited = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onJsEvent') return;
      final raw = call.arguments as String? ?? '{}';
      Map<String, dynamic> data;
      try {
        data = jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {
        return;
      }
      final event = data['event'] as String? ?? '';
      if (event == 'httpRequest') {
        unawaited(_handleJsHttpRequest(data));
      } else if (event == 'scriptLoaded') {
        final sid = data['scriptId'] as String? ?? '';
        _loadWaiters.remove(sid)?.complete(data);
      } else if (event == 'resolveResult') {
        final rid = data['reqId'] as String? ?? '';
        _resolveWaiters.remove(rid)?.complete(data);
      }
    });
  }

  static Future<void> _handleJsHttpRequest(Map<String, dynamic> req) async {
    final httpId = req['httpId'] as String? ?? '';
    final url = req['url'] as String? ?? '';
    final method = (req['method'] as String? ?? 'GET').toUpperCase();
    final headers = (req['headers'] as Map?)?.cast<String, dynamic>() ?? const {};
    final body = req['body'] as String?;
    final timeoutMs = (req['timeoutMs'] as num?)?.toInt() ?? 12000;

    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: timeoutMs.clamp(2000, 20000))
      ..badCertificateCallback = (_, _, _) => true;

    try {
      final uri = Uri.parse(url);
      final httpReq = await client.openUrl(method, uri);
      headers.forEach((k, v) {
        if (v != null) httpReq.headers.set(k, v.toString());
      });
      if (httpReq.headers.value(HttpHeaders.userAgentHeader) == null) {
        httpReq.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
        );
      }
      if (body != null && body.isNotEmpty) {
        final bytes = utf8.encode(body);
        httpReq.add(bytes);
      }
      final resp = await httpReq.close().timeout(Duration(milliseconds: timeoutMs.clamp(3000, 20000)));
      final respBytes = await resp.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
      final respText = utf8.decode(respBytes, allowMalformed: true);
      final respHeaders = <String, String>{};
      resp.headers.forEach((name, values) {
        respHeaders[name] = values.join(', ');
      });
      await _channel.invokeMethod('httpResponse', {
        'httpId': httpId,
        'respJson': jsonEncode({
          'statusCode': resp.statusCode,
          'headers': respHeaders,
          'body': respText,
        }),
      });
    } catch (e) {
      try {
        await _channel.invokeMethod('httpResponse', {
          'httpId': httpId,
          'respJson': jsonEncode({'error': e.toString()}),
        });
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }

  /// 从文本头部注释解析 @name / @version / @author / @description
  static ({String name, String version, String author, String description}) parseScriptMetadata(
    String rawScript, {
    String fallbackName = '自定义 JS 音源',
  }) {
    String pickTag(String tag, String def) {
      final m = RegExp('@$tag\\s+([^\\r\\n*]+)').firstMatch(rawScript);
      return m?.group(1)?.trim() ?? def;
    }

    return (
      name: pickTag('name', fallbackName),
      version: pickTag('version', '1.0.0'),
      author: pickTag('author', ''),
      description: pickTag('description', ''),
    );
  }

  /// 为 GitHub / GitHub Pages 等地址自动构建「主地址 + 国内加速镜像」候选链
  static List<String> _expandCandidateUrls(
    String rawUrl, {
    List<String> extraMirrors = const [],
  }) {
    final clean = rawUrl.trim().split('#').first.trim();
    if (clean.isEmpty) return const [];
    final out = <String>[];
    void add(String u) {
      final t = u.trim();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }

    add(clean);
    for (final m in extraMirrors) {
      add(m.split('#').first);
    }

    final uri = Uri.tryParse(clean);
    if (uri != null) {
      final host = uri.host.toLowerCase();
      if (host == 'raw.githubusercontent.com') {
        add('https://ghfast.top/$clean');
        add('https://gh-proxy.com/$clean');
        final segs = uri.pathSegments;
        if (segs.length >= 4) {
          final owner = segs[0];
          final repo = segs[1];
          final branch = segs[2];
          final rest = segs.sublist(3).join('/');
          add('https://fastly.jsdelivr.net/gh/$owner/$repo@$branch/$rest');
        }
      } else if (host == 'github.com') {
        final segs = uri.pathSegments;
        if (segs.length >= 5 && (segs[2] == 'raw' || segs[2] == 'blob')) {
          final rawGh =
              'https://raw.githubusercontent.com/${segs[0]}/${segs[1]}/${segs[3]}/${segs.sublist(4).join('/')}';
          add(rawGh);
          add('https://ghfast.top/$rawGh');
          add('https://gh-proxy.com/$rawGh');
        }
      } else if (host.endsWith('.github.io')) {
        final owner = host.substring(0, host.length - '.github.io'.length);
        final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
        if (segs.isNotEmpty) {
          final repo = segs.first;
          final sub = segs.length > 1 ? segs.sublist(1).join('/') : 'plugins.json';
          add('https://ghfast.top/https://raw.githubusercontent.com/$owner/$repo/main/$sub');
          add('https://ghfast.top/https://raw.githubusercontent.com/$owner/$repo/master/$sub');
          add('https://ghfast.top/https://raw.githubusercontent.com/$owner/$repo/gh-pages/$sub');
          add('https://gh-proxy.com/https://raw.githubusercontent.com/$owner/$repo/main/$sub');
        }
      }
    }
    return out;
  }

  static Future<String> _httpGetWithMirrorFallback(
    String url, {
    List<String> extraMirrors = const [],
  }) async {
    final candidates = _expandCandidateUrls(url, extraMirrors: extraMirrors);
    Object? lastErr;
    for (final cand in candidates) {
      try {
        final body = await _httpGetUtf8(cand);
        if (body.trim().isNotEmpty) return body;
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? Exception('所有主地址与镜像均拉取失败');
  }

  /// 下载远程 .js 音源脚本并解析元数据，同时加载到 JS 引擎校验（自动支持 GitHub 国内加速镜像）
  static Future<CustomAudioSource> importFromUrl(
    String url, {
    String? hintName,
    bool isBuiltInRepoOrigin = false,
  }) async {
    final rawScript = await _httpGetWithMirrorFallback(url);
    if (rawScript.trim().length < 40) {
      throw Exception('下载的音源脚本内容过短或无效');
    }
    final src = await importFromScriptText(
      rawScript: rawScript,
      sourceUrl: url,
      fallbackName: hintName ?? Uri.decodeComponent(url.split('/').last.split('?').first),
    );
    src.isBuiltInRepoOrigin = isBuiltInRepoOrigin;
    return src;
  }

  /// 从本地 .js 文件导入音源
  static Future<CustomAudioSource> importFromLocalFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('本地文件不存在：$filePath');
    }
    final rawScript = await file.readAsString();
    final name = filePath.replaceAll('\\', '/').split('/').last;
    return importFromScriptText(
      rawScript: rawScript,
      sourceUrl: filePath,
      fallbackName: name,
    );
  }

  static const MethodChannel _localMediaChannel = MethodChannel(
    'com.xiangyue.music/local_media',
  );

  /// 打开 Android 系统文件/文件夹选择器选取本地 .js 音源文件并实时读取内容
  static Future<({bool ok, bool cancelled, String? fileName, String? uri, String? content, String? error})>
      pickLocalJsFileWithSystemPicker() async {
    if (!Platform.isAndroid) {
      return (
        ok: false,
        cancelled: false,
        fileName: null,
        uri: null,
        content: null,
        error: '系统文件选择器仅支持 Android 端，请直接使用下方文件夹浏览选择',
      );
    }
    try {
      final raw = await _localMediaChannel.invokeMethod<String>('pickLocalJsFile');
      if (raw == null || raw.isEmpty) {
        return (
          ok: false,
          cancelled: true,
          fileName: null,
          uri: null,
          content: null,
          error: null,
        );
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final ok = map['ok'] == true;
      final cancelled = map['cancelled'] == true;
      return (
        ok: ok,
        cancelled: cancelled,
        fileName: map['fileName']?.toString(),
        uri: map['uri']?.toString(),
        content: map['content']?.toString(),
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (
        ok: false,
        cancelled: false,
        fileName: null,
        uri: null,
        content: null,
        error: '$e',
      );
    }
  }

  /// 实时读取指定本地文件夹下的所有 .js 音源文件（按修改时间倒序）
  static Future<List<({String name, String path, int sizeBytes})>>
      listLocalJsFilesInDirectory(String dirPath) async {
    final trimmed = dirPath.trim();
    if (trimmed.isEmpty) return const [];
    final dir = Directory(trimmed);
    if (!await dir.exists()) return const [];
    final items = <({String name, String path, int sizeBytes, DateTime modified})>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.replaceAll('\\', '/').split('/').last;
        if (!name.toLowerCase().endsWith('.js')) continue;
        try {
          final st = await entity.stat();
          items.add((
            name: name,
            path: entity.path,
            sizeBytes: st.size,
            modified: st.modified,
          ));
        } catch (_) {}
      }
    } catch (_) {}
    items.sort((a, b) => b.modified.compareTo(a.modified));
    return items
        .map((e) => (name: e.name, path: e.path, sizeBytes: e.sizeBytes))
        .toList(growable: false);
  }

  /// 解析脚本文本并在原生 WebView JS 引擎中注册初始化
  static Future<CustomAudioSource> importFromScriptText({
    required String rawScript,
    required String sourceUrl,
    required String fallbackName,
  }) async {
    final meta = parseScriptMetadata(rawScript, fallbackName: fallbackName);
    final id = 'js_${DateTime.now().millisecondsSinceEpoch}_${meta.name.hashCode.toUnsigned(16)}';

    String scriptType = rawScript.contains('globalThis.lx') || rawScript.contains('EVENT_NAMES')
        ? 'lx'
        : 'musicfree';
    List<String> platforms = const ['wy', 'tx', 'kg', 'kw'];
    List<String> qualities = const ['128k', '320k', 'flac', 'flac24bit'];
    String status = '已导入';

    // 尝试在原生 Android WebView 中加载校验
    if (Platform.isAndroid) {
      final loadRes = await _loadIntoEngine(id, meta.name, rawScript);
      if (loadRes['ok'] == true) {
        scriptType = (loadRes['scriptType'] as String?) ?? scriptType;
        final rawSrcs = (loadRes['sources'] as List?)?.map((e) => e.toString()).toList();
        if (rawSrcs != null && rawSrcs.isNotEmpty) {
          platforms = rawSrcs;
        }
        final rawQuals = (loadRes['qualities'] as List?)?.map((e) => e.toString()).toList();
        if (rawQuals != null && rawQuals.isNotEmpty) {
          qualities = rawQuals;
        }
        status = '引擎加载成功 (${platforms.join("/")})';
      } else {
        status = '已导入（校验提示：${loadRes['error'] ?? '未知'}）';
      }
    }

    return CustomAudioSource(
      id: id,
      name: meta.name,
      version: meta.version,
      author: meta.author,
      description: meta.description,
      sourceUrl: sourceUrl,
      scriptType: scriptType,
      supportedPlatforms: platforms,
      supportedQualities: qualities,
      rawScript: rawScript,
      enabled: true,
      lastTestStatus: status,
    );
  }

  static Future<Map<String, dynamic>> _loadIntoEngine(
    String scriptId,
    String scriptName,
    String rawScript,
  ) async {
    _ensureBridge();
    final completer = Completer<Map<String, dynamic>>();
    _loadWaiters[scriptId] = completer;
    try {
      await _channel.invokeMethod('loadScript', {
        'scriptId': scriptId,
        'scriptName': scriptName,
        'rawScript': rawScript,
      });
      final res = await completer.future.timeout(const Duration(seconds: 8));
      if (res['ok'] == true) {
        _loadedScriptIds.add(scriptId);
      }
      return res;
    } catch (e) {
      _loadWaiters.remove(scriptId);
      return {'ok': false, 'error': e.toString()};
    }
  }

  /// 标准化补全洛雪 (LX Music) / MusicFree 脚本所需的全部兼容别名字段，
  /// 避免因脚本读取 `songmid` / `strMediaMid` / `songId` / `hash` / `albumId` 字段名差异而原平台取链失败误落入跨平台串歌。
  static Map<String, dynamic> buildNormalizedLxMusicInfo({
    required String platformCode,
    required Map<String, dynamic> rawMusicInfo,
  }) {
    final p = platformCode.toLowerCase().trim();
    final out = Map<String, dynamic>.from(rawMusicInfo);
    final rawMeta = out['meta'] is Map
        ? Map<String, dynamic>.from(out['meta'] as Map)
        : <String, dynamic>{};

    String pick(List<String> keys) {
      for (final k in keys) {
        final v = out[k]?.toString().trim() ?? '';
        if (v.isNotEmpty && v != '0' && v != 'null') return v;
        final mv = rawMeta[k]?.toString().trim() ?? '';
        if (mv.isNotEmpty && mv != '0' && mv != 'null') return mv;
      }
      return '';
    }

    final title = pick(const ['name', 'title', 'songname']);
    final artist = pick(const ['singer', 'artist', 'singername']);
    final hash = pick(const ['hash', 'FileHash', 'sqhash', 'hash_flac', 'hash_320', 'hash_128']);
    final albumId = pick(const ['albumId', 'album_id']);
    var primaryId = pick(const ['songmid', 'strMediaMid', 'mid', 'songId', 'id', 'hash']);
    if (p == 'kw' && primaryId.startsWith('MUSIC_')) {
      primaryId = primaryId.substring(6);
    }

    if (title.isNotEmpty) {
      out['name'] = title;
      out['title'] = title;
    }
    if (artist.isNotEmpty) {
      out['singer'] = artist;
      out['artist'] = artist;
    }
    if (p == 'kg' && hash.isNotEmpty) {
      out['hash'] = hash.toUpperCase();
      out['songmid'] = hash.toUpperCase();
      out['id'] = hash.toUpperCase();
      rawMeta['hash'] = hash.toUpperCase();
      rawMeta['songId'] = hash.toUpperCase();
    } else if (primaryId.isNotEmpty) {
      out['songmid'] = primaryId;
      out['id'] = primaryId;
      out['songId'] = primaryId;
      if (p == 'tx') {
        out['mid'] = primaryId;
        out['strMediaMid'] = primaryId;
        rawMeta['strMediaMid'] = primaryId;
      }
      rawMeta['songmid'] = primaryId;
      rawMeta['songId'] = primaryId;
    }
    if (albumId.isNotEmpty) {
      out['albumId'] = albumId;
      out['album_id'] = albumId;
      rawMeta['albumId'] = albumId;
    }
    out['source'] = p;
    out['meta'] = rawMeta;
    return out;
  }

  static final RegExp _specialVersionRegex = RegExp(
    r'(live|现场|演唱会|remix|dj|慢摇|咚鼓|电音版|伴奏|instrumental|karaoke|纯音乐|纯音|串烧|片段|铃声|demo|翻唱|cover|男声版|女声版|烟嗓版|吉他版|钢琴版|加速|sped\s*up|nightcore|0\.8x|0\.9x|1\.2x)',
    caseSensitive: false,
  );

  static String _normToken(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_·•()（）\[\]【】《》/、,&+!！?？.,，。~`"\x27]+'), '');

  static String _stripParens(String raw) =>
      raw.replaceAll(RegExp(r'\s*[\(（\[【].*?[\)）\]】]'), '').trim();

  static List<String> _extractArtistTokens(String raw) {
    final out = <String>[];
    void addTok(String s) {
      final n = _normToken(s);
      if (n.isNotEmpty && !out.contains(n)) out.add(n);
    }

    for (final part in raw.split(RegExp(r'[/、,&+]|feat\.?|ft\.?', caseSensitive: false))) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      addTok(trimmed);
      final stripped = _stripParens(trimmed);
      if (stripped.isNotEmpty && stripped != trimmed) {
        addTok(stripped);
      }
      for (final m in RegExp(r'[\(（\[【]([^\)）\]】]+)[\)）\]】]').allMatches(trimmed)) {
        final inner = m.group(1)?.trim() ?? '';
        if (inner.length >= 2) addTok(inner);
      }
    }
    return out;
  }

  /// 跨平台换源严格匹配评分（满分 15，低于 10 分直接拒绝，彻底杜绝发现推荐/侧滑栏串歌或播放其他曲目）
  static int computeStrictTrackMatchScore({
    required String expectedTitle,
    required String expectedArtist,
    required String candidateTitle,
    required String candidateArtist,
  }) {
    final expNorm = _normToken(expectedTitle);
    final candNorm = _normToken(candidateTitle);
    if (expNorm.isEmpty || candNorm.isEmpty) return 0;

    final expBase = _normToken(_stripParens(expectedTitle));
    final candBase = _normToken(_stripParens(candidateTitle));

    // 版本一致性强校验：原曲不含 DJ/Remix/Live/伴奏/翻唱 时，绝不允许匹配带这些标签的变体
    final expHasSpecial = _specialVersionRegex.hasMatch(expectedTitle);
    final candHasSpecial = _specialVersionRegex.hasMatch(candidateTitle);
    if (!expHasSpecial && candHasSpecial) {
      return 0;
    }

    // 曲名必须精确一致（或去括号主歌名精确一致），严禁宽松子串包含导致串歌
    int score = 0;
    if (candNorm == expNorm) {
      score += 9;
    } else if (expBase.isNotEmpty && candBase == expBase) {
      score += 8;
    } else {
      return 0;
    }

    const genericArtists = {
      '酷狗音乐',
      'qq音乐',
      '网易云音乐',
      '酷我音乐',
      '汽水音乐',
      '未知歌手',
      'm3u8导入',
      '',
    };
    final cleanExpArtist = expectedArtist.trim();
    final normExpArtist = _normToken(cleanExpArtist);
    if (normExpArtist.isEmpty || genericArtists.contains(normExpArtist)) {
      return score >= 9 ? score + 2 : 0;
    }

    final normCandArtist = _normToken(candidateArtist);
    if (normCandArtist.isEmpty) return 0;

    final expArtists = _extractArtistTokens(cleanExpArtist);
    final candArtists = _extractArtistTokens(candidateArtist);

    if (normCandArtist == normExpArtist) {
      score += 6;
    } else if (expArtists.any(
      (ea) => candArtists.any(
        (ca) =>
            ca == ea ||
            (ea.length >= 3 && ca.length >= 3 && (ca.contains(ea) || ea.contains(ca))),
      ),
    )) {
      score += 4;
    } else {
      // 歌手完全不匹配，直接判定为不同歌曲（防串歌）
      return 0;
    }

    return score;
  }

  /// 调用自定义 .js 音源实时解析可播放直链
  static Future<ResolveUrlResult> resolvePlayableUrl({
    required CustomAudioSource source,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
  }) async {
    if (!Platform.isAndroid) {
      return const ResolveUrlResult(
        success: false,
        message: '自定义 JS 音源引擎需在 Android 手机端运行',
      );
    }

    final sw = Stopwatch()..start();
    if (!_loadedScriptIds.contains(source.id)) {
      final loadRes = await _loadIntoEngine(source.id, source.name, source.rawScript);
      if (loadRes['ok'] != true) {
        return ResolveUrlResult(
          success: false,
          message: '音源初始化失败：${loadRes['error'] ?? '未知错误'}',
        );
      }
    }

    final normalizedInfo = buildNormalizedLxMusicInfo(
      platformCode: platformCode,
      rawMusicInfo: musicInfo,
    );

    final reqId = 'r${++_reqSeq}_${DateTime.now().millisecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    _resolveWaiters[reqId] = completer;

    try {
      await _channel.invokeMethod('resolveUrl', {
        'reqId': reqId,
        'scriptId': source.id,
        'payloadJson': jsonEncode({
          'source': platformCode,
          'quality': quality.lxQualityCode,
          'musicInfo': normalizedInfo,
        }),
      });
      final res = await completer.future.timeout(const Duration(seconds: 15));
      sw.stop();
      final ms = sw.elapsedMilliseconds.clamp(1, 99999);
      if (res['ok'] == true && res['url'] is String) {
        final resolvedUrl = res['url'] as String;
        final host = Uri.tryParse(resolvedUrl)?.host ?? 'stream';
        return ResolveUrlResult(
          success: true,
          url: resolvedUrl,
          latencyMs: ms,
          message: '取链成功 (${ms}ms · $host)',
        );
      }
      return ResolveUrlResult(
        success: false,
        latencyMs: ms,
        message: '取链失败：${res['error'] ?? '未返回播放地址'}',
      );
    } catch (e) {
      _resolveWaiters.remove(reqId);
      return ResolveUrlResult(
        success: false,
        message: '音源解析超时或异常：$e',
      );
    }
  }

  /// 多音源并发竞速：同时向多个已启用的有效音源请求取链，最快返回可用直链的音源胜出并记录平均耗时
  static Future<({ResolveUrlResult result, CustomAudioSource? winner})> raceFastestPlayableUrl({
    required List<CustomAudioSource> sources,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
  }) async {
    final valid = sources.where((s) => s.enabled && !s.isInvalid).toList()
      ..sort((a, b) => (a.avgLatencyMs ?? 5000).compareTo(b.avgLatencyMs ?? 5000));
    if (valid.isEmpty) {
      return (
        result: const ResolveUrlResult(success: false, message: '暂无可用自定义音源'),
        winner: null,
      );
    }
    if (valid.length == 1) {
      final src = valid.first;
      final res = await resolvePlayableUrl(
        source: src,
        platformCode: platformCode,
        quality: quality,
        musicInfo: musicInfo,
      );
      if (res.success && res.latencyMs != null) {
        src.avgLatencyMs = src.avgLatencyMs == null
            ? res.latencyMs
            : ((src.avgLatencyMs! * 2 + res.latencyMs!) ~/ 3);
      }
      return (result: res, winner: res.success ? src : null);
    }

    // 并发竞速前 3 个最快音源，首个成功立即返回
    final batch = valid.take(3).toList(growable: false);
    final completer = Completer<({ResolveUrlResult result, CustomAudioSource? winner})>();
    int remaining = batch.length;
    ResolveUrlResult lastFailure = const ResolveUrlResult(success: false, message: '取链失败');

    for (final src in batch) {
      unawaited(
        resolvePlayableUrl(
          source: src,
          platformCode: platformCode,
          quality: quality,
          musicInfo: musicInfo,
        ).then((res) {
          if (res.success && res.url != null && res.url!.isNotEmpty) {
            if (res.latencyMs != null) {
              src.avgLatencyMs = src.avgLatencyMs == null
                  ? res.latencyMs
                  : ((src.avgLatencyMs! * 2 + res.latencyMs!) ~/ 3);
            }
            if (!completer.isCompleted) {
              completer.complete((result: res, winner: src));
            }
          } else {
            lastFailure = res;
          }
        }).catchError((Object e) {
          lastFailure = ResolveUrlResult(success: false, message: '$e');
        }).whenComplete(() {
          remaining--;
          if (remaining <= 0 && !completer.isCompleted) {
            completer.complete((result: lastFailure, winner: null));
          }
        }),
      );
    }
    return completer.future;
  }

  /// 下载并实测远程音源条目有效性
  static Future<({CustomAudioSource? imported, bool valid, int? latencyMs, String message})>
      validateAndImportRepoItem(
    RepoAudioSourceItem item, {
    bool isBuiltInRepo = true,
  }) async {
    try {
      final src = await importFromUrl(
        item.downloadUrl,
        hintName: item.name,
        isBuiltInRepoOrigin: isBuiltInRepo,
      );
      final testRes = await testCustomSource(src);
      src.lastTestStatus = testRes.message;
      src.avgLatencyMs = testRes.latencyMs;
      src.isInvalid = !testRes.success;
      src.enabled = testRes.success;
      return (
        imported: src,
        valid: testRes.success,
        latencyMs: testRes.latencyMs,
        message: testRes.message,
      );
    } catch (e) {
      return (
        imported: null,
        valid: false,
        latencyMs: null,
        message: '失效或不可达：$e',
      );
    }
  }

  /// 首次启动后台自动检测各音源库连接并择优下载启用一个支持多平台、响应最快的有效音源
  static Future<CustomAudioSource?> autoDetectAndDownloadBestMultiPlatformSource(
    PlayerSettings settings,
  ) async {
    if (!Platform.isAndroid) return null;
    final candidates = <RepoAudioSourceItem>[];
    final seenUrls = <String>{...settings.invalidSourceUrls};

    for (final repo in settings.sourceRepos) {
      try {
        final list = await fetchRepository(repo, forceRefresh: false);
        int perRepo = 0;
        for (final item in list) {
          if (seenUrls.add(item.downloadUrl)) {
            candidates.add(item);
            perRepo++;
          }
          if (perRepo >= 6 || candidates.length >= 15) break;
        }
      } catch (_) {}
      if (candidates.length >= 15) break;
    }

    CustomAudioSource? best;
    int bestScore = -999999;

    for (int i = 0; i < candidates.length; i += 3) {
      final chunk = candidates.skip(i).take(3).toList();
      final results = await Future.wait(
        chunk.map((item) => validateAndImportRepoItem(item, isBuiltInRepo: true)),
      );
      for (int j = 0; j < results.length; j++) {
        final r = results[j];
        final item = chunk[j];
        if (r.valid && r.imported != null) {
          final src = r.imported!;
          final platCount = src.supportedPlatforms.length;
          final lat = r.latencyMs ?? 3000;
          final lxBonus = src.scriptType == 'lx' ? 1500 : 0;
          final flacBonus = src.lastTestStatus.contains('SQ') ? 1200 : 0;
          final score = platCount * 2000 + lxBonus + flacBonus - lat;
          if (score > bestScore) {
            bestScore = score;
            best = src;
          }
        } else {
          if (!settings.invalidSourceUrls.contains(item.downloadUrl)) {
            settings.invalidSourceUrls.add(item.downloadUrl);
          }
        }
      }
      // 已找到支持 >= 3 平台、无损直出且响应 < 1800ms 的优质音源即可提前结束
      if (best != null &&
          best.supportedPlatforms.length >= 3 &&
          best.lastTestStatus.contains('SQ') &&
          (best.avgLatencyMs ?? 9999) < 1800) {
        break;
      }
    }

    if (best != null) {
      settings.customSources.removeWhere((s) => s.sourceUrl == best!.sourceUrl);
      best.enabled = true;
      best.isInvalid = false;
      settings.customSources.insert(0, best);
    }
    return best;
  }

  /// 一键测试指定 JS 音源是否能正常取链（优先探测 SQ 无损，再降级 HQ 高品）
  static Future<ResolveUrlResult> testCustomSource(CustomAudioSource source) async {
    final tryTx = source.supportedPlatforms.contains('tx');
    final platform = tryTx ? 'tx' : (source.supportedPlatforms.isNotEmpty ? source.supportedPlatforms.first : 'tx');
    final sampleInfo = platform == 'tx'
        ? {
            'songmid': '0027oMO61wWi55',
            'id': '0027oMO61wWi55',
            'name': '发如雪',
            'title': '发如雪',
            'singer': '周杰伦',
            'artist': '周杰伦',
            'meta': {'songmid': '0027oMO61wWi55'},
          }
        : {
            'songmid': '186016',
            'id': '186016',
            'name': '晴天',
            'title': '晴天',
            'singer': '周杰伦',
            'artist': '周杰伦',
            'meta': {'songId': '186016'},
          };
    final sqRes = await resolvePlayableUrl(
      source: source,
      platformCode: platform,
      quality: AudioQuality.sq,
      musicInfo: sampleInfo,
    );
    if (sqRes.success && sqRes.url != null && sqRes.url!.isNotEmpty) {
      return ResolveUrlResult(
        success: true,
        url: sqRes.url,
        latencyMs: sqRes.latencyMs,
        message: 'SQ无损 · ${sqRes.message}',
      );
    }
    final hqRes = await resolvePlayableUrl(
      source: source,
      platformCode: platform,
      quality: AudioQuality.hq,
      musicInfo: sampleInfo,
    );
    if (hqRes.success && hqRes.url != null && hqRes.url!.isNotEmpty) {
      return ResolveUrlResult(
        success: true,
        url: hqRes.url,
        latencyMs: hqRes.latencyMs,
        message: 'HQ高品 · ${hqRes.message}',
      );
    }
    return hqRes;
  }

  static final Map<String, List<RepoAudioSourceItem>> _repoMemCache = {};

  /// 极速稳定拉取任意自定义音源库连接（支持 gzip 压缩 + 2 次自动重试 + 本地持久化缓存秒开 + 多格式自适应解析）
  static Future<List<RepoAudioSourceItem>> fetchRepository(
    AudioSourceRepoConfig repo, {
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'xiangyue_repo_cache_${repo.url.hashCode.toUnsigned(32)}';

    // 1. 非强制刷新时优先命中内存或本地缓存，实现 0ms 秒开
    if (!forceRefresh) {
      final mem = _repoMemCache[repo.url];
      if (mem != null && mem.isNotEmpty) return mem;
      try {
        final prefs = await SharedPreferences.getInstance();
        final cachedRaw = prefs.getString(cacheKey);
        if (cachedRaw != null && cachedRaw.isNotEmpty) {
          final decoded = jsonDecode(cachedRaw) as List<dynamic>;
          final list = decoded
              .whereType<Map<String, dynamic>>()
              .map(RepoAudioSourceItem.fromJson)
              .toList();
          if (list.isNotEmpty) {
            _repoMemCache[repo.url] = list;
            return list;
          }
        }
      } catch (_) {}
    }

    // 2. 带 gzip 与 2 次重试的真实网络拉取
    try {
      final list = await _fetchRepositoryLive(repo);
      if (list.isNotEmpty) {
        _repoMemCache[repo.url] = list;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(cacheKey, jsonEncode(list.map((e) => e.toJson()).toList()));
        } catch (_) {}
        return list;
      }
    } catch (_) {
      // 网络抖动时降级读取旧缓存或内置精选保底列表，绝不出现长时间卡死白屏
      final mem = _repoMemCache[repo.url];
      if (mem != null && mem.isNotEmpty) return mem;
      try {
        final prefs = await SharedPreferences.getInstance();
        final cachedRaw = prefs.getString(cacheKey);
        if (cachedRaw != null && cachedRaw.isNotEmpty) {
          final decoded = jsonDecode(cachedRaw) as List<dynamic>;
          final list = decoded
              .whereType<Map<String, dynamic>>()
              .map(RepoAudioSourceItem.fromJson)
              .toList();
          if (list.isNotEmpty) return list;
        }
      } catch (_) {}
      final fallback = _builtInFallbackForRepo(repo.url);
      if (fallback.isNotEmpty) return fallback;
      rethrow;
    }

    return _builtInFallbackForRepo(repo.url);
  }

  static Future<List<RepoAudioSourceItem>> _fetchRepositoryLive(AudioSourceRepoConfig repo) async {
    final rawUrl = repo.url.trim().split('#').first.trim();
    if (rawUrl.isEmpty) return const [];
    final uri = Uri.parse(rawUrl);

    // 若用户直接填了单个 .js 文件链接，直接返回该条目
    if (uri.path.toLowerCase().endsWith('.js')) {
      final name = Uri.decodeComponent(uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '自定义音源.js');
      return [
        RepoAudioSourceItem(
          name: name.replaceAll('.js', ''),
          downloadUrl: rawUrl,
          repoTag: '直链 .js 音源',
          subtitle: '单文件音源脚本',
        ),
      ];
    }

    // MusicFree /down 页面自动转拉轻量 file.json；目录页同步探测 plugins.json
    String fetchUrl = rawUrl;
    final extraProbes = <String>[...repo.mirrorUrls];
    if (uri.path.endsWith('/down') || uri.path.endsWith('/down.html')) {
      fetchUrl = '${uri.scheme}://${uri.authority}/file.json';
    } else if (rawUrl.endsWith('/')) {
      extraProbes.insert(0, '${rawUrl}plugins.json');
    }

    final body = await _httpGetWithMirrorFallback(fetchUrl, extraMirrors: extraProbes);

    // 格式 A：洛雪目录页 const allFiles = [...]
    final lxMatch = RegExp(r'const\s+allFiles\s*=\s*(\[[\s\S]*?\]);').firstMatch(body);
    if (lxMatch != null) {
      final list = jsonDecode(lxMatch.group(1)!) as List<dynamic>;
      final base = '${uri.scheme}://${uri.authority}${uri.path}';
      final items = <RepoAudioSourceItem>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final path = raw['path']?.toString() ?? '';
        final name = raw['name']?.toString() ?? '';
        final category = raw['category']?.toString() ?? '';
        if (!name.endsWith('.js')) continue;
        if (!path.contains('优质') && items.length >= 25) continue;
        final dlUrl = '$base?file=${Uri.encodeComponent(path)}';
        items.add(
          RepoAudioSourceItem(
            name: name.replaceAll('.js', ''),
            downloadUrl: dlUrl,
            repoTag: '洛雪 LX · ${category.isEmpty ? '音源' : category}',
            subtitle: raw['version']?.toString() ?? '多平台兼容版',
          ),
        );
        if (items.length >= 30) break;
      }
      if (items.isNotEmpty) return items;
    }

    // 格式 B：JSON（MusicFree plugins.json / file.json {"plugins":[...]} 或标准数组 [...]）
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final decoded = jsonDecode(trimmed);
      final List<dynamic> list = decoded is List
          ? decoded
          : ((decoded is Map ? (decoded['plugins'] ?? decoded['data'] ?? decoded['sources']) : null)
                  as List<dynamic>? ??
              const []);
      final nonMusicPluginRegex = RegExp(
        r'(歌词网|歌词千寻|歌词|webdav|navidrome|猫耳|有声书|番茄畅听|dj多多|suno|udio|快手|音悦台|youtube|audiomack|电台|专辑|cctv|gitcode|5sing|千千)',
        caseSensitive: false,
      );
      final priorityMusicRegex = RegExp(
        r'(qq|网易|酷狗|酷我|汽水|咪咕|聚合|碳酸氢钠|onemusic|gd音乐台|元力)',
        caseSensitive: false,
      );
      final prioritized = <RepoAudioSourceItem>[];
      final regular = <RepoAudioSourceItem>[];
      for (final p in list) {
        if (p is! Map) continue;
        final name = p['name']?.toString() ?? p['title']?.toString() ?? '';
        final localFile = p['localFile']?.toString() ?? '';
        var directUrl = localFile.isNotEmpty
            ? '${uri.scheme}://${uri.authority}/${Uri.encodeFull(localFile)}'
            : (p['url']?.toString() ?? p['srcUrl']?.toString() ?? p['downloadUrl']?.toString() ?? '');
        if (name.isEmpty || directUrl.isEmpty) continue;
        if (nonMusicPluginRegex.hasMatch(name)) continue;
        if (!directUrl.startsWith('http')) {
          directUrl = uri.resolve(directUrl).toString();
        }
        final ver = p['version']?.toString() ?? '';
        final item = RepoAudioSourceItem(
          name: name.replaceAll('.js', ''),
          downloadUrl: directUrl,
          repoTag: 'MusicFree 音乐插件',
          subtitle: ver.isNotEmpty ? 'v$ver · 音乐直连插件' : '多平台音乐插件',
        );
        if (priorityMusicRegex.hasMatch(name)) {
          prioritized.add(item);
        } else {
          regular.add(item);
        }
      }
      final items = <RepoAudioSourceItem>[...prioritized, ...regular].take(40).toList();
      if (items.isNotEmpty) return items;
    }

    // 格式 C：HTML / Markdown 文档页提取 .js 音源链接（自动过滤前端脚本、去重代理重复项、智能命名 latest.js）
    final ignoreBundleRegex = RegExp(
      r'(webpack|chunk|vendor|jquery|analytics|polyfill|_app|framework|vite|runtime|hmr|gtag|baidu|hm\.js|main\.|index\.)',
      caseSensitive: false,
    );
    final linkRegex = RegExp(
      r'''(?:href=["']([^"']+\.js(?:\?[^"']*)?)["']|(https?://[^\s"'<>`]+\.js(?:\?[^\s"'<>`]*)?))''',
      caseSensitive: false,
    );
    const knownDirNames = <String, String>{
      'allinone': '全能聚合源 (AllInOne)',
      'xinghai': '星海音乐源 (XingHai)',
      'flower': '野花音乐源 (Flower)',
      'huibq': '汇播音源 (Huibq)',
      'changqing': '长青音源 (ChangQing)',
      'doubao': '豆包音乐源 (DouBao)',
      'suyin': '溯音音乐源 (SuYin)',
      'juhe': '聚合无损源 (JuheApi)',
      'hyw': 'HYW 公益无损源',
      'helloworld': 'HelloWorld 音乐源',
      'jiexiang': '杰翔聚合源 (JieXiang)',
      'xinglan': '星澜音乐源 (XingLan)',
      'qingliang': '清凉音乐源 (QingLiang)',
      'yuningxi': '雨凝汐音源 (YuNingXi)',
      'grass': '小草音乐源 (Grass)',
      'huanyin': '幻音音乐源 (HuanYin)',
      'qdy': 'QDY 音乐源',
    };
    final items = <RepoAudioSourceItem>[];
    final seenCanonical = <String>{};
    for (final m in linkRegex.allMatches(body)) {
      final rawLink = (m.group(1) ?? m.group(2) ?? '').trim();
      if (rawLink.isEmpty) continue;
      // 剥离第三方代理前缀用于统一去重，并转为高速稳定的 fastly.jsdelivr.net 地址
      var canonical = uri.resolve(rawLink).toString();
      canonical = canonical.replaceFirst(RegExp(r'^https?://gh-proxy\.(?:org|com)/(?:https?://)?'), 'https://');
      canonical = canonical.replaceFirst(RegExp(r'^https?://ghfast\.top/(?:https?://)?'), 'https://');
      if (ignoreBundleRegex.hasMatch(canonical)) continue;
      if (!seenCanonical.add(canonical)) continue;

      String downloadUrl = canonical;
      final cu = Uri.tryParse(canonical);
      String displayName = Uri.decodeComponent(canonical.split('/').last.split('?').first)
          .replaceAll('.js', '');
      if (cu != null && cu.host.toLowerCase() == 'raw.githubusercontent.com' && cu.pathSegments.length >= 4) {
        final owner = cu.pathSegments[0];
        final repoName = cu.pathSegments[1];
        final branch = cu.pathSegments[2];
        final rest = cu.pathSegments.sublist(3).join('/');
        downloadUrl = 'https://fastly.jsdelivr.net/gh/$owner/$repoName@$branch/$rest';
        if (displayName.toLowerCase() == 'latest' && cu.pathSegments.length >= 5) {
          final parentDir = cu.pathSegments[cu.pathSegments.length - 2].toLowerCase();
          displayName = knownDirNames[parentDir] ?? '洛雪音源 ($parentDir)';
        }
      } else if (displayName.toLowerCase() == 'latest' && cu != null && cu.pathSegments.length >= 2) {
        final parentDir = cu.pathSegments[cu.pathSegments.length - 2].toLowerCase();
        displayName = knownDirNames[parentDir] ?? '洛雪音源 ($parentDir)';
      }

      items.add(
        RepoAudioSourceItem(
          name: displayName,
          downloadUrl: downloadUrl,
          repoTag: '洛雪 LX · 聚合无损',
          subtitle: '国内 CDN 加速 · 支持 SQ/HQ 自动测速',
        ),
      );
      if (items.length >= 30) break;
    }
    return items;
  }

  static List<RepoAudioSourceItem> _builtInFallbackForRepo(String url) {
    if (url.contains('pdone')) {
      return const [
        RepoAudioSourceItem(
          name: '全能聚合源 (AllInOne)',
          downloadUrl: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/allinone/latest.js',
          repoTag: '洛雪 LX · 聚合无损（离线保底目录）',
          subtitle: '多平台聚合 · 国内 CDN 加速',
        ),
        RepoAudioSourceItem(
          name: '星海音乐源 (XingHai)',
          downloadUrl: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/xinghai/latest.js',
          repoTag: '洛雪 LX · 聚合无损（离线保底目录）',
          subtitle: '高稳无损源 · 支持 QQ/网易/酷狗/酷我',
        ),
        RepoAudioSourceItem(
          name: '野花音乐源 (Flower)',
          downloadUrl: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/flower/latest.js',
          repoTag: '洛雪 LX · 聚合无损（离线保底目录）',
          subtitle: '经典洛雪多平台源',
        ),
      ];
    }
    if (url.contains('77f77')) {
      return const [
        RepoAudioSourceItem(
          name: '安妮独家音源 v7.01 洛雪兼容版',
          downloadUrl:
              'https://77f77.48364836.xyz/lx/?file=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F%E5%AE%89%E5%A6%AE%E7%8B%AC%E5%AE%B6%E9%9F%B3%E6%BA%90%20v7.01%20%E6%B4%9B%E9%9B%AA%E5%85%BC%E5%AE%B9%E7%89%88.js',
          repoTag: '洛雪 LX · 优质（离线保底目录）',
          subtitle: '支持 QQ / 网易云 / 酷狗 / 酷我',
        ),
        RepoAudioSourceItem(
          name: '星海音乐源 v3.2.23',
          downloadUrl:
              'https://77f77.48364836.xyz/lx/?file=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F%E6%98%9F%E6%B5%B7%E9%9F%B3%E4%B9%90%E6%BA%90%20v3.2.23.js',
          repoTag: '洛雪 LX · 优质（离线保底目录）',
          subtitle: '多平台聚合无损源',
        ),
        RepoAudioSourceItem(
          name: 'HYWmusic_公益版-lx_v1.3.0',
          downloadUrl:
              'https://77f77.48364836.xyz/lx/?file=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2FHYWmusic_%E5%85%AC%E7%9B%8A%E7%89%88-lx_v1.3.0%EF%BC%88QQ%E9%9F%B3%E4%B9%90%E4%BF%AE%E5%A4%8D%E4%B8%AD%EF%BC%89.js',
          repoTag: '洛雪 LX · 优质（离线保底目录）',
          subtitle: '公益版洛雪音源',
        ),
      ];
    }
    if (url.contains('nairocy')) {
      return const [
        RepoAudioSourceItem(
          name: 'QQ音乐_onemusic',
          downloadUrl: 'https://music.nairocy.com/file/QQ%E9%9F%B3%E4%B9%90_onemusic.js',
          repoTag: 'MusicFree 插件（离线保底目录）',
          subtitle: 'file/QQ音乐_onemusic.js',
        ),
        RepoAudioSourceItem(
          name: '碳酸氢钠 (carbonate)',
          downloadUrl: 'https://gitee.com/nainoz_naa/music/raw/master/carbonate.js',
          repoTag: 'MusicFree 插件（离线保底目录）',
          subtitle: '聚合多平台插件',
        ),
      ];
    }
    return const [];
  }

  /// 获取用户提供的仓库 1（兼容旧调用）
  static Future<List<RepoAudioSourceItem>> fetchLx77Repository() => fetchRepository(
        AudioSourceRepoConfig(
          id: 'repo_lx_77f77',
          name: '洛雪优质源 (77f77)',
          url:
              'https://77f77.48364836.xyz/lx/?dir=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F',
        ),
      );

  /// 获取用户提供的仓库 2（兼容旧调用）
  static Future<List<RepoAudioSourceItem>> fetchNairocyRepository() => fetchRepository(
        AudioSourceRepoConfig(
          id: 'repo_mf_nairocy',
          name: 'MusicFree (nairocy)',
          url: 'https://music.nairocy.com/down',
        ),
      );

  /// 全网实时搜歌（返回带真实 songmid/songId 的 SongInfo，可由自定义 JS 音源多音质取链播放）
  static Future<List<SongInfo>> searchOnlineSongs({
    required String keyword,
    required String platformCode,
    required AudioQuality defaultQuality,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    switch (platformCode) {
      case 'tx':
        return _searchQqMusic(q, defaultQuality);
      case 'wy':
        return _searchNetEase(q, defaultQuality);
      case 'kw':
        return _searchKuwo(q, defaultQuality);
      case 'kg':
        return _searchKugou(q, defaultQuality);
      default:
        return _searchQqMusic(q, defaultQuality);
    }
  }

  static Future<List<SongInfo>> _searchQqMusic(String keyword, AudioQuality defaultQuality) async {
    final body = jsonEncode({
      'comm': {'ct': '19', 'cv': '1859', 'uin': '0'},
      'req': {
        'method': 'DoSearchForQQMusicDesktop',
        'module': 'music.search.SearchCgiService',
        'param': {'grp': 1, 'num_per_page': 20, 'page_num': 1, 'query': keyword, 'search_type': 0},
      },
    });
    final respText = await _httpPostUtf8(
      'https://u.y.qq.com/cgi-bin/musicu.fcg',
      body: body,
      headers: {
        'Content-Type': 'application/json',
        'Referer': 'https://y.qq.com/',
      },
    );
    final decoded = jsonDecode(respText);
    final list = (((decoded as Map?)?['req'] as Map?)?['data'] as Map?)?['body']?['song']?['list']
            as List? ??
        const [];
    final results = <SongInfo>[];
    for (final item in list) {
      if (item is! Map) continue;
      final mid = item['mid']?.toString() ?? '';
      final title = item['name']?.toString() ?? item['title']?.toString() ?? '';
      if (mid.isEmpty || title.isEmpty) continue;
      final singers = (item['singer'] as List? ?? const [])
          .whereType<Map>()
          .map((s) => s['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .join(' / ');
      final intervalSec = (item['interval'] as num?)?.toInt() ?? 0;
      results.add(
        SongInfo(
          id: 'tx_$mid',
          title: title,
          artist: singers.isEmpty ? 'QQ音乐' : singers,
          quality: defaultQuality,
          duration: Duration(seconds: intervalSec.clamp(0, 36000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$title - ${singers.isEmpty ? 'QQ音乐' : singers}'),
            const LyricLine(timestamp: Duration(seconds: 5), text: '正在通过享乐在线歌词引擎自动适配歌词...'),
          ],
          formatCode: 'QQ在线',
          onlineSource: 'tx',
          onlineMeta: {
            'songmid': mid,
            'id': mid,
            'name': title,
            'title': title,
            'singer': singers,
            'artist': singers,
            'meta': {'songmid': mid},
          },
        ),
      );
    }
    return results;
  }

  static Future<List<SongInfo>> _searchNetEase(String keyword, AudioQuality defaultQuality) async {
    final respText = await _httpPostUtf8(
      'https://music.163.com/api/search/get/web',
      body: 's=${Uri.encodeComponent(keyword)}&type=1&offset=0&total=true&limit=20',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Referer': 'https://music.163.com/',
      },
    );
    final decoded = jsonDecode(respText);
    final songs = ((decoded as Map?)?['result'] as Map?)?['songs'] as List? ?? const [];
    final results = <SongInfo>[];
    for (final item in songs) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      final title = item['name']?.toString() ?? '';
      if (id.isEmpty || title.isEmpty) continue;
      final artists = (item['artists'] as List? ?? const [])
          .whereType<Map>()
          .map((a) => a['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .join(' / ');
      final durMs = (item['duration'] as num?)?.toInt() ?? 0;
      results.add(
        SongInfo(
          id: 'wy_$id',
          title: title,
          artist: artists.isEmpty ? '网易云音乐' : artists,
          quality: defaultQuality,
          duration: Duration(milliseconds: durMs.clamp(0, 36000000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$title - ${artists.isEmpty ? '网易云音乐' : artists}'),
            const LyricLine(timestamp: Duration(seconds: 5), text: '正在通过享乐在线歌词引擎自动适配歌词...'),
          ],
          formatCode: '网易在线',
          onlineSource: 'wy',
          onlineMeta: {
            'songmid': id,
            'id': id,
            'name': title,
            'title': title,
            'singer': artists,
            'artist': artists,
            'meta': {'songId': id},
          },
        ),
      );
    }
    return results;
  }

  static Future<List<SongInfo>> _searchKuwo(String keyword, AudioQuality defaultQuality) async {
    final url =
        'https://search.kuwo.cn/r.s?all=${Uri.encodeComponent(keyword)}&ft=music&rformat=json&encoding=utf8&rn=20&pn=0';
    final respText = await _httpGetUtf8(url);
    final normalized = respText.replaceAll("'", '"');
    final decoded = jsonDecode(normalized);
    final list = (decoded as Map?)?['abslist'] as List? ?? const [];
    final results = <SongInfo>[];
    for (final item in list) {
      if (item is! Map) continue;
      final rid = (item['MUSICRID']?.toString() ?? '').replaceFirst('MUSIC_', '');
      final title = item['SONGNAME']?.toString() ?? '';
      final artist = item['ARTIST']?.toString() ?? '酷我音乐';
      final durSec = int.tryParse(item['DURATION']?.toString() ?? '') ?? 0;
      if (rid.isEmpty || title.isEmpty) continue;
      results.add(
        SongInfo(
          id: 'kw_$rid',
          title: title,
          artist: artist,
          quality: defaultQuality,
          duration: Duration(seconds: durSec.clamp(0, 36000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$title - $artist'),
            const LyricLine(timestamp: Duration(seconds: 5), text: '正在通过享乐在线歌词引擎自动适配歌词...'),
          ],
          formatCode: '酷我在线',
          onlineSource: 'kw',
          onlineMeta: {
            'songmid': rid,
            'id': rid,
            'name': title,
            'title': title,
            'singer': artist,
            'artist': artist,
            'meta': {'songId': rid},
          },
        ),
      );
    }
    return results;
  }

  static Future<List<SongInfo>> _searchKugou(String keyword, AudioQuality defaultQuality) async {
    final url =
        'http://mobilecdn.kugou.com/api/v3/search/song?format=json&keyword=${Uri.encodeComponent(keyword)}&page=1&pagesize=20&showtype=1';
    final respText = await _httpGetUtf8(url);
    final decoded = jsonDecode(respText);
    final list = ((decoded as Map?)?['data'] as Map?)?['info'] as List? ?? const [];
    final results = <SongInfo>[];
    for (final item in list) {
      if (item is! Map) continue;
      final hash = (item['hash'] ?? '').toString().trim();
      final title = (item['songname'] ?? item['filename'] ?? '').toString().trim();
      final artist = (item['singername'] ?? '酷狗音乐').toString().trim();
      final albumId = (item['album_id'] ?? '').toString();
      final durSec = (item['duration'] as num?)?.toInt() ?? 0;
      if (hash.isEmpty || title.isEmpty) continue;
      results.add(
        SongInfo(
          id: 'kg_$hash',
          title: title,
          artist: artist.isEmpty ? '酷狗音乐' : artist,
          quality: defaultQuality,
          duration: Duration(seconds: durSec.clamp(0, 36000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$title - ${artist.isEmpty ? '酷狗音乐' : artist}'),
            const LyricLine(timestamp: Duration(seconds: 5), text: '正在通过享乐在线歌词引擎自动适配歌词...'),
          ],
          formatCode: '酷狗在线',
          onlineSource: 'kg',
          onlineMeta: {
            'hash': hash,
            'songmid': hash,
            'id': hash,
            'albumId': albumId,
            'name': title,
            'title': title,
            'singer': artist,
            'artist': artist,
            'meta': {'hash': hash, 'albumId': albumId},
          },
        ),
      );
    }
    return results;
  }

  static Future<String> _httpGetUtf8(String url) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 7)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip, deflate');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (acc, c) => acc..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _httpPostUtf8(
    String url, {
    required String body,
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      req.add(utf8.encode(body));
      final resp = await req.close().timeout(const Duration(seconds: 15));
      final bytes = await resp.fold<List<int>>(<int>[], (acc, c) => acc..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }
}
