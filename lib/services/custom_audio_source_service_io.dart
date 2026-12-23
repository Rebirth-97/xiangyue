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

  /// 下载远程 .js 音源脚本并解析元数据，同时加载到 JS 引擎校验
  static Future<CustomAudioSource> importFromUrl(String url, {String? hintName}) async {
    final rawScript = await _httpGetUtf8(url);
    if (rawScript.trim().length < 40) {
      throw Exception('下载的音源脚本内容过短或无效');
    }
    return importFromScriptText(
      rawScript: rawScript,
      sourceUrl: url,
      fallbackName: hintName ?? Uri.decodeComponent(url.split('/').last.split('?').first),
    );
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
          'musicInfo': musicInfo,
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

  /// 一键测试指定 JS 音源是否能正常取链（使用经典测试曲目：周杰伦《发如雪》tx / 网易云）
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
    return resolvePlayableUrl(
      source: source,
      platformCode: platform,
      quality: AudioQuality.hq,
      musicInfo: sampleInfo,
    );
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
    final rawUrl = repo.url.trim();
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
          subtitle: rawUrl,
        ),
      ];
    }

    // MusicFree /down 页面自动转拉轻量 file.json（体积小、速度快）
    String fetchUrl = rawUrl;
    if (uri.path.endsWith('/down') || uri.path.endsWith('/down.html')) {
      fetchUrl = '${uri.scheme}://${uri.authority}/file.json';
    }

    final body = await _httpGetUtf8WithRetry(fetchUrl);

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
            subtitle: raw['version']?.toString() ?? '安卓兼容版',
          ),
        );
        if (items.length >= 30) break;
      }
      if (items.isNotEmpty) return items;
    }

    // 格式 B：JSON（MusicFree file.json {"plugins":[...]} 或标准数组 [...]）
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final decoded = jsonDecode(trimmed);
      final List<dynamic> list = decoded is List
          ? decoded
          : ((decoded is Map ? (decoded['plugins'] ?? decoded['data'] ?? decoded['sources']) : null)
                  as List<dynamic>? ??
              const []);
      final items = <RepoAudioSourceItem>[];
      for (final p in list) {
        if (p is! Map) continue;
        final name = p['name']?.toString() ?? p['title']?.toString() ?? '';
        final localFile = p['localFile']?.toString() ?? '';
        final directUrl = localFile.isNotEmpty
            ? '${uri.scheme}://${uri.authority}/${Uri.encodeFull(localFile)}'
            : (p['url']?.toString() ?? p['downloadUrl']?.toString() ?? '');
        if (name.isEmpty || directUrl.isEmpty) continue;
        items.add(
          RepoAudioSourceItem(
            name: name.replaceAll('.js', ''),
            downloadUrl: directUrl,
            repoTag: 'MusicFree / JSON 插件',
            subtitle: localFile.isNotEmpty ? localFile : directUrl,
          ),
        );
        if (items.length >= 50) break;
      }
      if (items.isNotEmpty) return items;
    }

    // 格式 C：任意 HTML 页面提取所有 .js 链接
    final hrefRegex = RegExp(r'''href=["']([^"']+\.js(?:\?[^"']*)?)["']''', caseSensitive: false);
    final items = <RepoAudioSourceItem>[];
    final seen = <String>{};
    for (final m in hrefRegex.allMatches(body)) {
      final href = m.group(1) ?? '';
      if (href.isEmpty) continue;
      final resolved = uri.resolve(href).toString();
      if (!seen.add(resolved)) continue;
      final fileName = Uri.decodeComponent(resolved.split('/').last.split('?').first);
      items.add(
        RepoAudioSourceItem(
          name: fileName.replaceAll('.js', ''),
          downloadUrl: resolved,
          repoTag: '自定义网页音源',
          subtitle: resolved,
        ),
      );
      if (items.length >= 40) break;
    }
    return items;
  }

  static List<RepoAudioSourceItem> _builtInFallbackForRepo(String url) {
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

  static Future<String> _httpGetUtf8WithRetry(String url) async {
    Object? lastErr;
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        return await _httpGetUtf8(url);
      } catch (e) {
        lastErr = e;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 450));
        }
      }
    }
    throw lastErr ?? Exception('网络请求失败');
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
