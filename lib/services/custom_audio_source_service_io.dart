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
    this.headers,
  });

  final bool success;
  final String? url;
  final String message;
  final int? latencyMs;
  final Map<String, String>? headers;
}

/// 分平台音源健康度与熔断状态（按 sourceId + platformCode 独立追踪）
class SourcePlatformHealth {
  int successCount = 0;
  int failureCount = 0;
  int consecutiveFailures = 0;
  int? avgLatencyMs;
  DateTime? cooldownUntil;

  double get successRate {
    final total = successCount + failureCount;
    if (total == 0) return 0.75; // 初始中性偏乐观分，给未测新源公平竞速机会
    return successCount / total;
  }

  bool isInCooldown([DateTime? now]) {
    final until = cooldownUntil;
    if (until == null) return false;
    return (now ?? DateTime.now()).isBefore(until);
  }
}

/// 远程自定义音源更新检测结果
class SourceUpdateCheckResult {
  const SourceUpdateCheckResult({
    required this.checked,
    required this.updated,
    required this.message,
    this.updatedSource,
  });

  final bool checked;
  final bool updated;
  final String message;
  final CustomAudioSource? updatedSource;
}

/// 单个平台的体检探测结果
class PlatformCheckupItem {
  const PlatformCheckupItem({
    required this.platformCode,
    required this.platformLabel,
    required this.ok,
    required this.qualityLabel,
    this.latencyMs,
  });

  final String platformCode;
  final String platformLabel;
  final bool ok;
  final String qualityLabel;
  final int? latencyMs;

  String get badgeText =>
      ok ? (latencyMs != null ? '$qualityLabel ${latencyMs}ms' : qualityLabel) : '×';

  String get fullLabel => '$platformLabel:$badgeText';
}

/// 全平台一键体检聚合结果
class FullPlatformCheckupResult {
  const FullPlatformCheckupResult({
    required this.items,
    required this.anySuccess,
    this.avgLatencyMs,
    required this.summaryLine,
    required this.badgesMap,
  });

  final List<PlatformCheckupItem> items;
  final bool anySuccess;
  final int? avgLatencyMs;
  final String summaryLine;
  final Map<String, String> badgesMap;
}

/// 在线音源仓库只读全平台探测结果（不自动安装，仅用于展示徽章、优质提示与按需下载排序）
class RepoSourceProbeResult {
  const RepoSourceProbeResult({
    required this.downloadUrl,
    required this.name,
    this.repoId = '',
    this.repoName = '',
    required this.valid,
    required this.okPlatformCount,
    required this.sqPlatformCount,
    this.avgLatencyMs,
    required this.badgesMap,
    required this.summaryLine,
    required this.score,
    required this.probedAtMs,
  });

  final String downloadUrl;
  final String name;
  final String repoId;
  final String repoName;
  final bool valid;
  final int okPlatformCount;
  final int sqPlatformCount;
  final int? avgLatencyMs;
  final Map<String, String> badgesMap;
  final String summaryLine;
  final int score;
  final int probedAtMs;

  /// 是否属于值得主动提示用户按需下载的优质多平台源（>= 3 平台可用，或 >= 2 平台且均为 SQ 无损）
  bool get isHighQuality =>
      valid && (okPlatformCount >= 3 || (okPlatformCount >= 2 && sqPlatformCount >= 2));

  Map<String, dynamic> toJson() => {
        'downloadUrl': downloadUrl,
        'name': name,
        'repoId': repoId,
        'repoName': repoName,
        'valid': valid,
        'okPlatformCount': okPlatformCount,
        'sqPlatformCount': sqPlatformCount,
        if (avgLatencyMs != null) 'avgLatencyMs': avgLatencyMs,
        'badgesMap': badgesMap,
        'summaryLine': summaryLine,
        'score': score,
        'probedAtMs': probedAtMs,
      };

  factory RepoSourceProbeResult.fromJson(Map<String, dynamic> json) =>
      RepoSourceProbeResult(
        downloadUrl: (json['downloadUrl'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        repoId: (json['repoId'] as String?) ?? '',
        repoName: (json['repoName'] as String?) ?? '',
        valid: (json['valid'] as bool?) ?? false,
        okPlatformCount: (json['okPlatformCount'] as num?)?.toInt() ?? 0,
        sqPlatformCount: (json['sqPlatformCount'] as num?)?.toInt() ?? 0,
        avgLatencyMs: (json['avgLatencyMs'] as num?)?.toInt(),
        badgesMap: (json['badgesMap'] as Map?)?.map(
              (k, v) => MapEntry(k.toString(), v.toString()),
            ) ??
            const {},
        summaryLine: (json['summaryLine'] as String?) ?? '',
        score: (json['score'] as num?)?.toInt() ?? 0,
        probedAtMs: (json['probedAtMs'] as num?)?.toInt() ?? 0,
      );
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
  static final Map<String, HttpClient> _inflightJsHttpClients = {};
  static final Map<String, SourcePlatformHealth> _platformHealthMap = {};

  /// 连续失败阈值与熔断冷却时长（连续失败 3 次自动冷却 5 分钟，冷却后自动恢复试探）
  static const int circuitBreakerThreshold = 3;
  static const Duration circuitBreakerCooldown = Duration(minutes: 5);
  static const int minProbedFullTrackBytes = 64 * 1024;

  static String _healthKey(String sourceId, String platformCode) =>
      '${sourceId.trim()}|${platformCode.trim().toLowerCase()}';

  /// 记录指定音源在指定平台的取链/探活结果，自动维护成功率、平滑延迟与熔断状态
  static void recordPlatformOutcome({
    required String sourceId,
    required String platformCode,
    required bool success,
    int? latencyMs,
    DateTime? now,
  }) {
    final key = _healthKey(sourceId, platformCode);
    final h = _platformHealthMap.putIfAbsent(key, SourcePlatformHealth.new);
    if (success) {
      h.successCount++;
      h.consecutiveFailures = 0;
      h.cooldownUntil = null;
      if (latencyMs != null && latencyMs > 0) {
        h.avgLatencyMs = h.avgLatencyMs == null
            ? latencyMs
            : ((h.avgLatencyMs! * 2 + latencyMs) ~/ 3);
      }
    } else {
      h.failureCount++;
      h.consecutiveFailures++;
      if (h.consecutiveFailures >= circuitBreakerThreshold) {
        h.cooldownUntil = (now ?? DateTime.now()).add(circuitBreakerCooldown);
      }
    }
  }

  /// 查询指定音源在指定平台是否正处于熔断冷却期
  static bool isInPlatformCooldown(
    String sourceId,
    String platformCode, {
    DateTime? now,
  }) {
    final h = _platformHealthMap[_healthKey(sourceId, platformCode)];
    return h?.isInCooldown(now) ?? false;
  }

  /// 读取分平台健康度快照（供 UI 展示或单测断言）
  static SourcePlatformHealth? getPlatformHealth(
    String sourceId,
    String platformCode,
  ) => _platformHealthMap[_healthKey(sourceId, platformCode)];

  /// 计算音源在指定平台的综合调度分（分越高越优先进入竞速梯队；置顶源在未熔断时享有优先加权）
  static double computePlatformPriorityScore(
    CustomAudioSource source,
    String platformCode, {
    DateTime? now,
  }) {
    final h = _platformHealthMap[_healthKey(source.id, platformCode)];
    final inCooldown = h?.isInCooldown(now) ?? false;
    final rate = h?.successRate ?? 0.75;
    final latency = h?.avgLatencyMs ?? source.avgLatencyMs ?? 1800;
    final consecutivePenalty = (h?.consecutiveFailures ?? 0) * 180.0;
    final cooldownPenalty = inCooldown ? 5000.0 : 0.0;
    final pinBonus = (source.isPinned && !inCooldown) ? 1800.0 : 0.0;
    final latencyScore = (3000 - latency.clamp(50, 3000)) * 0.25;
    return rate * 1000.0 + pinBonus + latencyScore - consecutivePenalty - cooldownPenalty;
  }

  /// 按分平台健康度排序并过滤熔断源；若该平台下全部启用源均处于冷却期，则优雅兜底放行按健康分排序
  static List<CustomAudioSource> rankSourcesForPlatform(
    List<CustomAudioSource> sources,
    String platformCode, {
    DateTime? now,
  }) {
    final enabled = sources.where((s) => s.enabled && !s.isInvalid).toList();
    if (enabled.isEmpty) return const [];
    final healthy = enabled
        .where((s) => !isInPlatformCooldown(s.id, platformCode, now: now))
        .toList();
    final pool = healthy.isNotEmpty ? healthy : enabled;
    final orderIndex = <String, int>{
      for (int i = 0; i < sources.length; i++) sources[i].id: i,
    };
    pool.sort((a, b) {
      final sa = computePlatformPriorityScore(a, platformCode, now: now);
      final sb = computePlatformPriorityScore(b, platformCode, now: now);
      final cmp = sb.compareTo(sa);
      if (cmp != 0) return cmp;
      return (orderIndex[a.id] ?? 9999).compareTo(orderIndex[b.id] ?? 9999);
    });
    return pool;
  }

  /// 切换指定音源置顶状态并原地重排列表（置顶源始终排在最前，新置顶排首位）
  static bool togglePinAndReorder(
    List<CustomAudioSource> sources,
    String sourceId,
  ) {
    final idx = sources.indexWhere((s) => s.id == sourceId);
    if (idx < 0) return false;
    final target = sources.removeAt(idx);
    target.isPinned = !target.isPinned;
    if (target.isPinned) {
      sources.insert(0, target);
    } else {
      final insertPos = sources.indexWhere((s) => !s.isPinned);
      if (insertPos < 0) {
        sources.add(target);
      } else {
        sources.insert(insertPos, target);
      }
    }
    return target.isPinned;
  }

  /// 在同分组（置顶组/普通组）内上移或下移音源顺序
  static bool moveSourceOrder(
    List<CustomAudioSource> sources,
    String sourceId, {
    required bool moveUp,
  }) {
    final idx = sources.indexWhere((s) => s.id == sourceId);
    if (idx < 0) return false;
    final cur = sources[idx];
    final step = moveUp ? -1 : 1;
    int targetIdx = idx + step;
    while (targetIdx >= 0 && targetIdx < sources.length) {
      final cand = sources[targetIdx];
      if (!cand.isInvalid && cand.isPinned == cur.isPinned) {
        sources[idx] = cand;
        sources[targetIdx] = cur;
        return true;
      }
      targetIdx += step;
    }
    return false;
  }

  /// 恢复所有被标记失效隐藏的音源（含已安装音源与音源库黑名单 URL）
  static ({int restoredSources, int clearedUrls}) restoreAllInvalidSources(
    PlayerSettings settings,
  ) {
    int restoredSources = 0;
    for (final s in settings.customSources) {
      if (s.isInvalid) {
        s.isInvalid = false;
        s.lastTestStatus = '已恢复，待检测';
        restoredSources++;
      }
    }
    final clearedUrls = settings.invalidSourceUrls.length;
    settings.invalidSourceUrls.clear();
    return (restoredSources: restoredSources, clearedUrls: clearedUrls);
  }

  /// 恢复单个已安装的失效音源（同步从 invalidSourceUrls 中移除）
  static bool restoreSingleInvalidSource(
    PlayerSettings settings,
    String sourceId,
  ) {
    final idx = settings.customSources.indexWhere((s) => s.id == sourceId);
    if (idx < 0) return false;
    final src = settings.customSources[idx];
    src.isInvalid = false;
    src.lastTestStatus = '已恢复，待检测';
    if (src.sourceUrl.isNotEmpty) {
      settings.invalidSourceUrls.remove(src.sourceUrl);
    }
    return true;
  }

  /// 重置内存中的分平台健康度统计（供单元测试或用户手动重置）
  static void resetHealthMetrics() {
    _platformHealthMap.clear();
  }

  /// 强制关闭所有在途 JS HTTP 代理连接（竞速胜出后释放落败源的冗余连接）
  static void cancelInflightJsHttpRequests() {
    final ids = _inflightJsHttpClients.keys.toList();
    for (final id in ids) {
      final c = _inflightJsHttpClients.remove(id);
      try {
        c?.close(force: true);
      } catch (_) {}
    }
  }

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
    if (httpId.isNotEmpty) {
      _inflightJsHttpClients[httpId] = client;
    }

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
      if (httpId.isNotEmpty) {
        _inflightJsHttpClients.remove(httpId);
      }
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
        Map<String, String>? parsedHeaders;
        final rawHeaders = res['headers'];
        if (rawHeaders is Map) {
          final map = <String, String>{};
          rawHeaders.forEach((k, v) {
            if (k != null && v != null && k.toString().trim().isNotEmpty) {
              map[k.toString().trim()] = v.toString();
            }
          });
          if (map.isNotEmpty) parsedHeaders = map;
        }
        return ResolveUrlResult(
          success: true,
          url: resolvedUrl,
          latencyMs: ms,
          headers: parsedHeaders,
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

  /// 极速探活校验（Range: bytes=0-1，默认 1.8s 超时）：
  /// 过滤 403 防盗链、404 过期链接、text/html 报错页以及小于 64KB 的无效碎片/试听片段
  static Future<bool> probePlayableUrl(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(milliseconds: 1800),
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      headers?.forEach((k, v) {
        if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
          req.headers.set(k, v);
        }
      });
      if (req.headers.value(HttpHeaders.userAgentHeader) == null) {
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
        );
      }
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != HttpStatus.ok &&
          resp.statusCode != HttpStatus.partialContent) {
        return false;
      }
      final ct =
          (resp.headers.value(HttpHeaders.contentTypeHeader) ?? '').toLowerCase();
      if (ct.contains('text/html') ||
          ct.contains('application/json') ||
          ct.contains('text/plain')) {
        return false;
      }
      int totalBytes = -1;
      final contentRange = resp.headers.value(HttpHeaders.contentRangeHeader);
      if (contentRange != null) {
        final m = RegExp(r'/(\d+)\s*$').firstMatch(contentRange);
        if (m != null) {
          totalBytes = int.tryParse(m.group(1) ?? '') ?? -1;
        }
      } else if (resp.statusCode == HttpStatus.ok && resp.contentLength > 0) {
        totalBytes = resp.contentLength;
      }
      if (totalBytes > 0 && totalBytes < minProbedFullTrackBytes) {
        return false;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 多音源并发竞速：
  /// 1. 按「分平台健康度 + 延迟 + 熔断冷却」动态排序，选出最优前 3 个音源并发取链；
  /// 2. 开启 [probeUrl] 时对返回直链执行极速探活，淘汰 403/404/HTML 死链让同批有效源顶上；
  /// 3. 胜出后记录分平台健康度，并在多源竞速完成时释放冗余在途连接。
  static Future<({ResolveUrlResult result, CustomAudioSource? winner})> raceFastestPlayableUrl({
    required List<CustomAudioSource> sources,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
    bool probeUrl = true,
    Future<ResolveUrlResult> Function({
      required CustomAudioSource source,
      required String platformCode,
      required AudioQuality quality,
      required Map<String, dynamic> musicInfo,
    })?
    resolverOverride,
    Future<bool> Function(String url, Map<String, String>? headers)? probeOverride,
  }) async {
    final valid = rankSourcesForPlatform(sources, platformCode);
    if (valid.isEmpty) {
      return (
        result: const ResolveUrlResult(success: false, message: '暂无可用自定义音源'),
        winner: null,
      );
    }

    final resolver = resolverOverride ?? resolvePlayableUrl;
    final prober = probeOverride ??
        (String u, Map<String, String>? h) => probePlayableUrl(u, headers: h);

    Future<ResolveUrlResult> resolveAndVerify(CustomAudioSource src) async {
      final res = await resolver(
        source: src,
        platformCode: platformCode,
        quality: quality,
        musicInfo: musicInfo,
      );
      if (!res.success || res.url == null || res.url!.isEmpty) {
        recordPlatformOutcome(
          sourceId: src.id,
          platformCode: platformCode,
          success: false,
        );
        return res;
      }
      if (probeUrl) {
        final alive = await prober(res.url!, res.headers);
        if (!alive) {
          recordPlatformOutcome(
            sourceId: src.id,
            platformCode: platformCode,
            success: false,
          );
          return ResolveUrlResult(
            success: false,
            latencyMs: res.latencyMs,
            message: '直链探活未通过（死链/403/非音频）',
          );
        }
      }
      recordPlatformOutcome(
        sourceId: src.id,
        platformCode: platformCode,
        success: true,
        latencyMs: res.latencyMs,
      );
      if (res.latencyMs != null) {
        src.avgLatencyMs = src.avgLatencyMs == null
            ? res.latencyMs
            : ((src.avgLatencyMs! * 2 + res.latencyMs!) ~/ 3);
      }
      return res;
    }

    if (valid.length == 1) {
      final src = valid.first;
      final res = await resolveAndVerify(src);
      return (result: res, winner: res.success ? src : null);
    }

    // 并发竞速前 3 个健康度最高、延迟最低的音源，首个通过探活的立即胜出
    final batch = valid.take(3).toList(growable: false);
    final completer = Completer<({ResolveUrlResult result, CustomAudioSource? winner})>();
    int remaining = batch.length;
    ResolveUrlResult lastFailure = const ResolveUrlResult(success: false, message: '取链失败');

    for (final src in batch) {
      unawaited(
        resolveAndVerify(src).then((res) {
          if (res.success && res.url != null && res.url!.isNotEmpty) {
            if (!completer.isCompleted) {
              completer.complete((result: res, winner: src));
              if (resolverOverride == null) {
                cancelInflightJsHttpRequests();
              }
            }
          } else {
            lastFailure = res;
          }
        }).catchError((Object e) {
          recordPlatformOutcome(
            sourceId: src.id,
            platformCode: platformCode,
            success: false,
          );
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

  /// 检查并热更新单个远程自定义音源（对比 @version 或脚本正文变化，保留开关状态并重载沙箱）
  static Future<SourceUpdateCheckResult> checkAndUpdateSource(
    CustomAudioSource source, {
    Future<String> Function(String url)? fetcherOverride,
  }) async {
    final url = source.sourceUrl.trim();
    if (url.isEmpty ||
        (!url.startsWith('http://') && !url.startsWith('https://'))) {
      return const SourceUpdateCheckResult(
        checked: false,
        updated: false,
        message: '本地导入音源无远程更新地址',
      );
    }
    try {
      final rawScript = fetcherOverride != null
          ? await fetcherOverride(url)
          : await _httpGetWithMirrorFallback(url);
      if (rawScript.trim().isEmpty) {
        return const SourceUpdateCheckResult(
          checked: true,
          updated: false,
          message: '远端脚本内容为空',
        );
      }
      final meta = parseScriptMetadata(rawScript, fallbackName: source.name);
      final versionChanged = meta.version.trim() != source.version.trim();
      final bodyChanged = rawScript.trim() != source.rawScript.trim();
      if (!versionChanged && !bodyChanged) {
        return SourceUpdateCheckResult(
          checked: true,
          updated: false,
          message: '已是最新版本 (v${source.version})',
        );
      }

      String scriptType = source.scriptType;
      List<String> platforms = source.supportedPlatforms;
      List<String> qualities = source.supportedQualities;
      String status = '已更新至 v${meta.version}';

      // 清除旧脚本加载标记，Android 端立即热重载入 WebView 沙箱
      _loadedScriptIds.remove(source.id);
      if (Platform.isAndroid && fetcherOverride == null) {
        final loadRes = await _loadIntoEngine(source.id, meta.name, rawScript);
        if (loadRes['ok'] == true) {
          scriptType = (loadRes['scriptType'] as String?) ?? scriptType;
          final rawSrcs =
              (loadRes['sources'] as List?)?.map((e) => e.toString()).toList();
          if (rawSrcs != null && rawSrcs.isNotEmpty) platforms = rawSrcs;
          final rawQuals =
              (loadRes['qualities'] as List?)?.map((e) => e.toString()).toList();
          if (rawQuals != null && rawQuals.isNotEmpty) qualities = rawQuals;
          status = '已热更新至 v${meta.version} (${platforms.join("/")})';
        } else {
          status = '已更新至 v${meta.version}（校验提示：${loadRes['error'] ?? '未知'}）';
        }
      }

      final updated = CustomAudioSource(
        id: source.id,
        name: meta.name,
        version: meta.version,
        author: meta.author.isNotEmpty ? meta.author : source.author,
        description:
            meta.description.isNotEmpty ? meta.description : source.description,
        sourceUrl: source.sourceUrl,
        scriptType: scriptType,
        supportedPlatforms: platforms,
        supportedQualities: qualities,
        rawScript: rawScript,
        enabled: source.enabled,
        lastTestStatus: status,
        isInvalid: false,
        avgLatencyMs: source.avgLatencyMs,
        isBuiltInRepoOrigin: source.isBuiltInRepoOrigin,
        isPinned: source.isPinned,
        platformHealthBadges: source.platformHealthBadges,
      );
      return SourceUpdateCheckResult(
        checked: true,
        updated: true,
        updatedSource: updated,
        message: '「${updated.name}」已更新：v${source.version} → v${updated.version}',
      );
    } catch (e) {
      return SourceUpdateCheckResult(
        checked: true,
        updated: false,
        message: '检查更新失败：$e',
      );
    }
  }

  /// 一键检查并原地热更新列表中所有远程自定义音源
  static Future<({int checkedCount, int updatedCount, int failedCount, List<String> details})>
      checkAndUpdateAllSources(
    List<CustomAudioSource> sources, {
    Future<String> Function(String url)? fetcherOverride,
  }) async {
    int checked = 0;
    int updated = 0;
    int failed = 0;
    final details = <String>[];
    for (int i = 0; i < sources.length; i++) {
      final src = sources[i];
      if (src.isInvalid) continue;
      final url = src.sourceUrl.trim();
      if (url.isEmpty ||
          (!url.startsWith('http://') && !url.startsWith('https://'))) {
        continue;
      }
      checked++;
      final res = await checkAndUpdateSource(
        src,
        fetcherOverride: fetcherOverride,
      );
      if (res.updated && res.updatedSource != null) {
        sources[i] = res.updatedSource!;
        updated++;
        details.add(res.message);
      } else if (res.message.startsWith('检查更新失败')) {
        failed++;
      }
    }
    return (
      checkedCount: checked,
      updatedCount: updated,
      failedCount: failed,
      details: details,
    );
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

  /// 内置实测高可用多平台音源清单（已随安装包打入 assets/sources/，开箱即用，无需首次等待下载）
  static const List<({
    String id,
    String assetPath,
    String name,
    String version,
    String description,
    String sourceUrl,
    List<String> platforms,
  })>
  builtInAudioSourceSpecs = [
    (
      id: 'builtin_lx_doubao',
      assetPath: 'assets/sources/doubao_latest.js',
      name: '豆包定制[聚合音源]',
      version: '11.11',
      description: '内置首选 · QQ/网易/酷狗/酷我全平台 FLAC 无损聚合源',
      sourceUrl: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/doubao/latest.js',
      platforms: ['tx', 'wy', 'kg', 'kw'],
    ),
    (
      id: 'builtin_lx_qixian',
      assetPath: 'assets/sources/qixian_dev.js',
      name: '栖弦Dev1.1.2蛊',
      version: '1.1.2',
      description: '内置主力 · QQ/网易/酷狗/酷我全平台 FLAC 无损源',
      sourceUrl: 'https://77f77.48364836.xyz/lx/?file=V270101%2F%E4%BC%98%E8%B4%A8%2F%E6%A0%96%E5%BC%A6Dev1.1.2%E8%9B%8A.js',
      platforms: ['tx', 'wy', 'kg', 'kw'],
    ),
    (
      id: 'builtin_lx_anne',
      assetPath: 'assets/sources/anne_v7.js',
      name: '安妮独家音源 v7.01',
      version: '7.0.1',
      description: '内置容灾 · 网易/酷我无损 + QQ高品多平台洛雪兼容源',
      sourceUrl: 'https://77f77.48364836.xyz/lx/?file=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F%E5%AE%89%E5%A6%AE%E7%8B%AC%E5%AE%B6%E9%9F%B3%E6%BA%90%20v7.01%20%E6%B4%9B%E9%9B%AA%E5%85%BC%E5%AE%B9%E7%89%88.js',
      platforms: ['tx', 'wy', 'kg', 'kw'],
    ),
    (
      id: 'builtin_lx_xingchen',
      assetPath: 'assets/sources/xingchen_v110.js',
      name: '星尘音乐源 V1.1.0',
      version: '1.1.0',
      description: '内置极速 · 毫秒级响应多平台聚合音源',
      sourceUrl: 'https://77f77.48364836.xyz/lx/?file=V270101%2F%E4%BC%98%E8%B4%A8%2F%E6%98%9F%E5%B0%98%E9%9F%B3%E6%BA%90%20V1.1.0.js',
      platforms: ['tx', 'wy', 'kg', 'kw'],
    ),
  ];

  /// 幂等加载 App 内置的 4 个实测高可用多平台音源（豆包 / 栖弦 / 安妮 / 星尘），
  /// 不重复添加已存在的同 ID 或同 sourceUrl 音源，并保留用户的开关与自定义源。
  static Future<int> ensureBuiltInAudioSourcesLoaded(
    PlayerSettings settings, {
    Future<String> Function(String assetPath)? assetLoader,
  }) async {
    final loader = assetLoader ?? rootBundle.loadString;
    final existingIds = <String>{for (final s in settings.customSources) s.id};
    final existingUrls = <String>{
      for (final s in settings.customSources)
        if (s.sourceUrl.trim().isNotEmpty) s.sourceUrl.trim(),
    };
    int added = 0;
    final toInsert = <CustomAudioSource>[];
    for (final spec in builtInAudioSourceSpecs) {
      if (existingIds.contains(spec.id) ||
          existingUrls.contains(spec.sourceUrl)) {
        continue;
      }
      try {
        final script = await loader(spec.assetPath);
        if (script.trim().length < 200) continue;
        toInsert.add(
          CustomAudioSource(
            id: spec.id,
            name: spec.name,
            version: spec.version,
            author: '享乐内置精选',
            description: spec.description,
            sourceUrl: spec.sourceUrl,
            scriptType: 'lx',
            supportedPlatforms: spec.platforms,
            supportedQualities: const ['128k', '320k', 'flac', 'flac24bit'],
            rawScript: script,
            enabled: true,
            lastTestStatus: '内置实测可用 · 等待 24h 自动巡检',
            isInvalid: false,
            isBuiltInRepoOrigin: true,
          ),
        );
        existingIds.add(spec.id);
        existingUrls.add(spec.sourceUrl);
        added++;
      } catch (_) {}
    }
    if (toInsert.isNotEmpty) {
      if (settings.customSources.isEmpty) {
        settings.customSources.addAll(toInsert);
      } else {
        settings.customSources.addAll(toInsert);
      }
    }
    return added;
  }

  /// 计算单个音源的全平台健康综合分（用于 24 小时自动巡检后按最优排序置顶为默认源）
  static int scoreSourceForRanking(CustomAudioSource source) {
    if (source.isInvalid) return -1000000;
    int okPlatforms = 0;
    int sqPlatforms = 0;
    for (final badge in source.platformHealthBadges.values) {
      final b = badge.trim();
      if (b.isNotEmpty && b != '×') {
        okPlatforms++;
        if (b.toUpperCase().contains('SQ') || b.toUpperCase().contains('FLAC')) {
          sqPlatforms++;
        }
      }
    }
    final lat = (source.avgLatencyMs ?? 3500).clamp(50, 10000);
    final enabledBonus = source.enabled ? 500 : 0;
    final lxBonus = source.scriptType == 'lx' ? 300 : 0;
    return okPlatforms * 10000 + sqPlatforms * 2500 + enabledBonus + lxBonus - lat;
  }

  /// 按全平台体检综合分对音源列表降序重排，将综合最优的有效音源置顶（索引 0 作为默认首选源）
  static CustomAudioSource? sortSourcesByHealthAndQuality(
    List<CustomAudioSource> sources,
  ) {
    if (sources.isEmpty) return null;
    sources.sort((a, b) {
      if (a.isInvalid != b.isInvalid) return a.isInvalid ? 1 : -1;
      final scoreDiff =
          scoreSourceForRanking(b).compareTo(scoreSourceForRanking(a));
      if (scoreDiff != 0) return scoreDiff;
      final latA = a.avgLatencyMs ?? 99999;
      final latB = b.avgLatencyMs ?? 99999;
      return latA.compareTo(latB);
    });
    final top = sources.first;
    if (!top.isInvalid) {
      top.enabled = true;
      return top;
    }
    return null;
  }

  static bool _isPeriodicCheckupRunning = false;

  /// 判断是否已达到每 24 小时自动全平台音源巡检周期
  static bool isPeriodicSourceCheckupDue(
    PlayerSettings settings, {
    Duration interval = const Duration(hours: 24),
    DateTime? now,
  }) {
    if (settings.lastFullSourceCheckupAtMs <= 0) return true;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final diffMs = nowMs - settings.lastFullSourceCheckupAtMs;
    return diffMs < 0 || diffMs >= interval.inMilliseconds;
  }

  /// 启动后每 24 小时自动对全部内置 + 自定义音源执行全平台有效性检测，
  /// 标记失效源、刷新平台健康徽章，并将综合最优的有效音源自动排序置顶作为默认首选源。
  static Future<({
    bool executed,
    int checkedCount,
    int validCount,
    CustomAudioSource? bestSource,
  })>
  runPeriodicAllSourcesCheckup(
    PlayerSettings settings, {
    bool force = false,
    Duration interval = const Duration(hours: 24),
    DateTime? now,
    Future<FullPlatformCheckupResult> Function(CustomAudioSource source)?
        checkupOverride,
  }) async {
    if (_isPeriodicCheckupRunning) {
      return (
        executed: false,
        checkedCount: 0,
        validCount: 0,
        bestSource: null,
      );
    }
    if (!force &&
        !isPeriodicSourceCheckupDue(
          settings,
          interval: interval,
          now: now,
        )) {
      return (
        executed: false,
        checkedCount: 0,
        validCount: 0,
        bestSource: null,
      );
    }
    if (settings.customSources.isEmpty) {
      return (
        executed: false,
        checkedCount: 0,
        validCount: 0,
        bestSource: null,
      );
    }

    _isPeriodicCheckupRunning = true;
    try {
      final targets = List<CustomAudioSource>.from(settings.customSources);
      final runner = checkupOverride ??
          (CustomAudioSource s) =>
              testCustomSourceAllPlatforms(s, probeUrl: true);
      int validCount = 0;
      for (int i = 0; i < targets.length; i += 2) {
        final chunk = targets.skip(i).take(2).toList();
        await Future.wait(
          chunk.map((src) async {
            try {
              final res = await runner(src);
              src.platformHealthBadges
                ..clear()
                ..addAll(res.badgesMap);
              if (res.avgLatencyMs != null) {
                src.avgLatencyMs = res.avgLatencyMs;
              }
              if (res.anySuccess) {
                src.isInvalid = false;
                src.lastTestStatus = '24h自动体检：${res.summaryLine}';
                validCount++;
              } else {
                src.isInvalid = true;
                src.lastTestStatus = '24h自动体检：全部平台暂不可用';
              }
            } catch (_) {
              src.isInvalid = true;
              src.lastTestStatus = '24h自动体检：检测异常';
            }
          }),
        );
      }

      final best = sortSourcesByHealthAndQuality(settings.customSources);
      settings.lastFullSourceCheckupAtMs =
          (now ?? DateTime.now()).millisecondsSinceEpoch;
      return (
        executed: true,
        checkedCount: targets.length,
        validCount: validCount,
        bestSource: best,
      );
    } finally {
      _isPeriodicCheckupRunning = false;
    }
  }

  static const String _repoProbeCacheKey = 'xiangyue_online_repo_probe_cache_v1';
  static final Map<String, RepoSourceProbeResult> _repoProbeMemCache = {};
  static bool _repoProbeCacheLoaded = false;
  static bool _isOnlineRepoProbeRunning = false;

  /// 清空在线仓库探测缓存（主要用于单元测试或用户重置缓存）
  static Future<void> clearCachedRepoProbeResults() async {
    _repoProbeMemCache.clear();
    _repoProbeCacheLoaded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_repoProbeCacheKey);
    } catch (_) {}
  }

  /// 读取持久化与内存中的在线仓库只读探测结果（自动过滤超过 48 小时的陈旧记录）
  static Future<Map<String, RepoSourceProbeResult>> loadCachedRepoProbeResults({
    DateTime? now,
  }) async {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    const ttlMs = 48 * 3600 * 1000;
    if (!_repoProbeCacheLoaded) {
      _repoProbeCacheLoaded = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_repoProbeCacheKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              if (v is Map) {
                final item = RepoSourceProbeResult.fromJson(
                  Map<String, dynamic>.from(v),
                );
                if (item.downloadUrl.isNotEmpty &&
                    nowMs - item.probedAtMs <= ttlMs) {
                  _repoProbeMemCache[item.downloadUrl] = item;
                }
              }
            });
          }
        }
      } catch (_) {}
    }
    _repoProbeMemCache.removeWhere(
      (_, v) => v.probedAtMs <= 0 || nowMs - v.probedAtMs > ttlMs,
    );
    return Map<String, RepoSourceProbeResult>.from(_repoProbeMemCache);
  }

  /// 合并保存在线仓库只读探测结果到内存与 SharedPreferences
  static Future<void> saveRepoProbeResults(
    Map<String, RepoSourceProbeResult> updates,
  ) async {
    if (updates.isEmpty) return;
    _repoProbeMemCache.addAll(updates);
    _repoProbeCacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        for (final e in _repoProbeMemCache.entries) e.key: e.value.toJson(),
      };
      await prefs.setString(_repoProbeCacheKey, jsonEncode(payload));
    } catch (_) {}
  }

  /// 对单个在线仓库条目执行只读全平台有效性探测（绝不自动写入 settings.customSources）
  static Future<RepoSourceProbeResult> probeOnlineRepoItemReadOnly(
    RepoAudioSourceItem item, {
    String repoId = '',
    String repoName = '',
    DateTime? now,
    Future<CustomAudioSource> Function(RepoAudioSourceItem item)?
        importerOverride,
    Future<FullPlatformCheckupResult> Function(CustomAudioSource src)?
        checkupOverride,
  }) async {
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    try {
      final tempSrc = importerOverride != null
          ? await importerOverride(item)
          : await importFromUrl(
              item.downloadUrl,
              hintName: item.name,
              isBuiltInRepoOrigin: true,
            );
      final check = checkupOverride != null
          ? await checkupOverride(tempSrc)
          : await testCustomSourceAllPlatforms(tempSrc, probeUrl: true);
      int okCount = 0;
      int sqCount = 0;
      for (final badge in check.badgesMap.values) {
        final b = badge.trim();
        if (b.isNotEmpty && b != '×') {
          okCount++;
          if (b.toUpperCase().contains('SQ') ||
              b.toUpperCase().contains('FLAC')) {
            sqCount++;
          }
        }
      }
      final lat = (check.avgLatencyMs ?? 3500).clamp(50, 10000);
      final score = check.anySuccess
          ? okCount * 10000 + sqCount * 2500 - lat
          : -1000000;
      final res = RepoSourceProbeResult(
        downloadUrl: item.downloadUrl,
        name: tempSrc.name.trim().isNotEmpty ? tempSrc.name.trim() : item.name,
        repoId: repoId,
        repoName: repoName,
        valid: check.anySuccess,
        okPlatformCount: okCount,
        sqPlatformCount: sqCount,
        avgLatencyMs: check.avgLatencyMs,
        badgesMap: check.badgesMap,
        summaryLine: check.summaryLine,
        score: score,
        probedAtMs: ts,
      );
      await saveRepoProbeResults({res.downloadUrl: res});
      return res;
    } catch (_) {
      final fail = RepoSourceProbeResult(
        downloadUrl: item.downloadUrl,
        name: item.name,
        repoId: repoId,
        repoName: repoName,
        valid: false,
        okPlatformCount: 0,
        sqPlatformCount: 0,
        badgesMap: const {},
        summaryLine: '脚本拉取或探活失败',
        score: -1000000,
        probedAtMs: ts,
      );
      await saveRepoProbeResults({fail.downloadUrl: fail});
      return fail;
    }
  }

  /// 判断是否已达到每 24 小时在线音源仓库只读探测周期
  static bool isOnlineRepoProbeDue(
    PlayerSettings settings, {
    Duration interval = const Duration(hours: 24),
    DateTime? now,
  }) {
    if (settings.lastOnlineRepoProbeAtMs <= 0) return true;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final diffMs = nowMs - settings.lastOnlineRepoProbeAtMs;
    return diffMs < 0 || diffMs >= interval.inMilliseconds;
  }

  /// 判断在线探测到的优质源是否显著优于当前本地默认音源（用于 24h 自动静默升级默认源）：
  /// - 必须先满足 isHighQuality（>= 3 平台可用，或 >= 2 平台且均为 SQ 无损）；
  /// - 若本地无有效默认源，直接胜出；
  /// - 否则按「可用平台数 > SQ 无损数 > 平均延迟（至少快 150ms 防抖）」严格对比。
  static bool isOnlineSourceBetterThanLocalDefault(
    RepoSourceProbeResult online,
    CustomAudioSource? localDefault,
  ) {
    if (!online.isHighQuality) return false;
    if (localDefault == null || localDefault.isInvalid) return true;
    int localOk = 0;
    int localSq = 0;
    for (final badge in localDefault.platformHealthBadges.values) {
      final b = badge.trim();
      if (b.isNotEmpty && b != '×') {
        localOk++;
        if (b.toUpperCase().contains('SQ') || b.toUpperCase().contains('FLAC')) {
          localSq++;
        }
      }
    }
    if (online.okPlatformCount != localOk) {
      return online.okPlatformCount > localOk;
    }
    if (online.sqPlatformCount != localSq) {
      return online.sqPlatformCount > localSq;
    }
    final localLat = (localDefault.avgLatencyMs ?? 3500).clamp(50, 10000);
    final onlineLat = (online.avgLatencyMs ?? 3500).clamp(50, 10000);
    return onlineLat + 150 < localLat;
  }

  /// 每 24 小时后台对在线音源仓库中「尚未安装」的脚本执行只读全平台探测：
  /// - 有效结果写入缓存供「优质源发现提示条」与在线仓库徽章排序展示；
  /// - 当发现的优质在线源显著优于当前本地默认源且 [autoUpgradeDefaultIfBetter] 为 true 时，
  ///   无需用户确认，自动下载并置顶替换当前默认首选音源（原本地源保留为容灾备份）；
  /// - 全部平台失效的链接记入 invalidSourceUrls 自动隐藏。
  static Future<({
    bool executed,
    int probedCount,
    int validCount,
    List<RepoSourceProbeResult> recommended,
    CustomAudioSource? autoUpgradedSource,
  })>
  runPeriodicOnlineReposProbe(
    PlayerSettings settings, {
    bool force = false,
    bool autoUpgradeDefaultIfBetter = true,
    Duration interval = const Duration(hours: 24),
    int maxPerRepo = 5,
    int maxTotal = 12,
    DateTime? now,
    Future<List<RepoAudioSourceItem>> Function(AudioSourceRepoConfig repo)?
        repoFetcherOverride,
    Future<RepoSourceProbeResult> Function(
      RepoAudioSourceItem item,
      AudioSourceRepoConfig repo,
    )?
        probeOverride,
    Future<CustomAudioSource> Function(RepoSourceProbeResult winner)?
        importerOverride,
  }) async {
    if (_isOnlineRepoProbeRunning) {
      return (
        executed: false,
        probedCount: 0,
        validCount: 0,
        recommended: const <RepoSourceProbeResult>[],
        autoUpgradedSource: null,
      );
    }
    if (!force &&
        !isOnlineRepoProbeDue(settings, interval: interval, now: now)) {
      return (
        executed: false,
        probedCount: 0,
        validCount: 0,
        recommended: const <RepoSourceProbeResult>[],
        autoUpgradedSource: null,
      );
    }
    if (settings.sourceRepos.isEmpty) {
      return (
        executed: false,
        probedCount: 0,
        validCount: 0,
        recommended: const <RepoSourceProbeResult>[],
        autoUpgradedSource: null,
      );
    }

    _isOnlineRepoProbeRunning = true;
    try {
      final installedUrls = <String>{
        for (final s in settings.customSources)
          if (s.sourceUrl.trim().isNotEmpty) s.sourceUrl.trim(),
      };
      final invalidSet = settings.invalidSourceUrls.toSet();
      final seenUrls = <String>{...installedUrls, ...invalidSet};
      final candidates = <({RepoAudioSourceItem item, AudioSourceRepoConfig repo})>[];

      final fetcher = repoFetcherOverride ??
          (AudioSourceRepoConfig repo) =>
              fetchRepository(repo, forceRefresh: false);

      for (final repo in settings.sourceRepos) {
        try {
          final list = await fetcher(repo);
          int perRepo = 0;
          for (final item in list) {
            final u = item.downloadUrl.trim();
            if (u.isEmpty || !seenUrls.add(u)) continue;
            candidates.add((item: item, repo: repo));
            perRepo++;
            if (perRepo >= maxPerRepo || candidates.length >= maxTotal) break;
          }
        } catch (_) {}
        if (candidates.length >= maxTotal) break;
      }

      final prober = probeOverride ??
          (RepoAudioSourceItem item, AudioSourceRepoConfig repo) =>
              probeOnlineRepoItemReadOnly(
                item,
                repoId: repo.id,
                repoName: repo.name,
                now: now,
              );

      final updates = <String, RepoSourceProbeResult>{};
      int validCount = 0;
      for (int i = 0; i < candidates.length; i += 2) {
        final chunk = candidates.skip(i).take(2).toList();
        await Future.wait(
          chunk.map((entry) async {
            final r = await prober(entry.item, entry.repo);
            updates[r.downloadUrl] = r;
            if (r.valid) {
              validCount++;
            } else if (!settings.invalidSourceUrls.contains(r.downloadUrl)) {
              settings.invalidSourceUrls.add(r.downloadUrl);
            }
          }),
        );
      }

      if (updates.isNotEmpty) {
        await saveRepoProbeResults(updates);
      }
      settings.lastOnlineRepoProbeAtMs =
          (now ?? DateTime.now()).millisecondsSinceEpoch;

      var recommended = getRecommendedOnlineRepoSources(
        settings,
        probesOverride: _repoProbeMemCache,
      );

      // 与本地当前默认最优源对比：若在线优质源更优，免确认自动下载并置顶替换默认源
      CustomAudioSource? autoUpgraded;
      if (autoUpgradeDefaultIfBetter && recommended.isNotEmpty) {
        final winner = recommended.first;
        final localDefault = settings.customSources
            .where((s) => !s.isInvalid)
            .firstOrNull;
        if (isOnlineSourceBetterThanLocalDefault(winner, localDefault)) {
          try {
            final imported = importerOverride != null
                ? await importerOverride(winner)
                : await importFromUrl(
                    winner.downloadUrl,
                    hintName: winner.name,
                    isBuiltInRepoOrigin: true,
                  );
            imported.enabled = true;
            imported.isInvalid = false;
            imported.avgLatencyMs = winner.avgLatencyMs;
            imported.platformHealthBadges
              ..clear()
              ..addAll(winner.badgesMap);
            imported.lastTestStatus = '24h自动优选替换：${winner.summaryLine}';
            settings.customSources.removeWhere(
              (s) =>
                  s.id == imported.id ||
                  (imported.sourceUrl.isNotEmpty &&
                      s.sourceUrl == imported.sourceUrl),
            );
            settings.customSources.insert(0, imported);
            autoUpgraded = imported;
            recommended = getRecommendedOnlineRepoSources(
              settings,
              probesOverride: _repoProbeMemCache,
            );
          } catch (_) {}
        }
      }

      return (
        executed: true,
        probedCount: candidates.length,
        validCount: validCount,
        recommended: recommended,
        autoUpgradedSource: autoUpgraded,
      );
    } finally {
      _isOnlineRepoProbeRunning = false;
    }
  }

  /// 获取在线仓库中已探测为「优质且尚未安装」的音源推荐清单（按综合分降序）
  static List<RepoSourceProbeResult> getRecommendedOnlineRepoSources(
    PlayerSettings settings, {
    Map<String, RepoSourceProbeResult>? probesOverride,
  }) {
    final map = probesOverride ?? _repoProbeMemCache;
    if (map.isEmpty) return const [];
    final installedUrls = <String>{
      for (final s in settings.customSources)
        if (!s.isInvalid && s.sourceUrl.trim().isNotEmpty) s.sourceUrl.trim(),
    };
    final invalidSet = settings.invalidSourceUrls.toSet();
    final list = <RepoSourceProbeResult>[
      for (final r in map.values)
        if (r.isHighQuality &&
            !installedUrls.contains(r.downloadUrl.trim()) &&
            !invalidSet.contains(r.downloadUrl.trim()))
          r,
    ];
    list.sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  /// 在线仓库列表展示排序：已探测有效源（按高分/多平台降序）> 未探测源（保留原序）> 已探测失效源
  static List<RepoAudioSourceItem> sortRepoItemsWithProbes(
    List<RepoAudioSourceItem> items,
    Map<String, RepoSourceProbeResult> probes,
  ) {
    if (items.length <= 1 || probes.isEmpty) {
      return List<RepoAudioSourceItem>.from(items);
    }
    final indexed = <({RepoAudioSourceItem item, int origIdx, RepoSourceProbeResult? probe})>[
      for (int i = 0; i < items.length; i++)
        (item: items[i], origIdx: i, probe: probes[items[i].downloadUrl]),
    ];
    int bucket(RepoSourceProbeResult? p) {
      if (p == null) return 1;
      return p.valid ? 0 : 2;
    }

    indexed.sort((a, b) {
      final ba = bucket(a.probe);
      final bb = bucket(b.probe);
      if (ba != bb) return ba.compareTo(bb);
      if (ba == 0) {
        final scoreDiff = b.probe!.score.compareTo(a.probe!.score);
        if (scoreDiff != 0) return scoreDiff;
      }
      return a.origIdx.compareTo(b.origIdx);
    });
    return indexed.map((e) => e.item).toList(growable: false);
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

  static String _platformShortLabel(String code) => switch (code.toLowerCase()) {
    'tx' => 'QQ',
    'wy' => '网易',
    'kg' => '酷狗',
    'kw' => '酷我',
    'mg' => '咪咕',
    _ => code.toUpperCase(),
  };

  static Map<String, dynamic> _sampleTrackForPlatform(String platformCode) =>
      switch (platformCode.toLowerCase()) {
        'tx' => {
          'songmid': '0027oMO61wWi55',
          'id': '0027oMO61wWi55',
          'name': '发如雪',
          'title': '发如雪',
          'singer': '周杰伦',
          'artist': '周杰伦',
          'meta': {'songmid': '0027oMO61wWi55'},
        },
        'wy' => {
          'songmid': '186016',
          'id': '186016',
          'name': '晴天',
          'title': '晴天',
          'singer': '周杰伦',
          'artist': '周杰伦',
          'meta': {'songId': '186016'},
        },
        'kg' => {
          'hash': '4398E3A303E23B612313F70B79680970',
          'songmid': '4398E3A303E23B612313F70B79680970',
          'id': '4398E3A303E23B612313F70B79680970',
          'name': '晴天',
          'title': '晴天',
          'singer': '周杰伦',
          'artist': '周杰伦',
          'meta': {'hash': '4398E3A303E23B612313F70B79680970'},
        },
        'kw' => {
          'songmid': '228908',
          'id': '228908',
          'name': '晴天',
          'title': '晴天',
          'singer': '周杰伦',
          'artist': '周杰伦',
          'meta': {'songId': '228908'},
        },
        _ => {
          'songmid': '0027oMO61wWi55',
          'id': '0027oMO61wWi55',
          'name': '发如雪',
          'title': '发如雪',
          'singer': '周杰伦',
          'artist': '周杰伦',
          'meta': {'songmid': '0027oMO61wWi55'},
        },
      };

  /// 全平台一键体检：并发探测该音源在 QQ/网易/酷狗/酷我 等支持平台的最高可用音质与响应延迟，
  /// 同步更新分平台健康度与卡片徽章数据
  static Future<FullPlatformCheckupResult> testCustomSourceAllPlatforms(
    CustomAudioSource source, {
    bool probeUrl = true,
    Future<ResolveUrlResult> Function({
      required CustomAudioSource source,
      required String platformCode,
      required AudioQuality quality,
      required Map<String, dynamic> musicInfo,
    })?
    resolverOverride,
    Future<bool> Function(String url, Map<String, String>? headers)? probeOverride,
  }) async {
    const standardOrder = ['tx', 'wy', 'kg', 'kw'];
    final declared = source.supportedPlatforms
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final targetPlatforms = <String>[
      for (final p in standardOrder)
        if (declared.isEmpty || declared.contains(p)) p,
    ];
    if (targetPlatforms.isEmpty) {
      targetPlatforms.addAll(declared.take(4));
    }

    final resolver = resolverOverride ?? resolvePlayableUrl;
    final prober = probeOverride ??
        (String u, Map<String, String>? h) => probePlayableUrl(u, headers: h);

    Future<PlatformCheckupItem> checkOne(String p) async {
      final sample = _sampleTrackForPlatform(p);
      final label = _platformShortLabel(p);
      for (final q in const [AudioQuality.sq, AudioQuality.hq]) {
        try {
          final res = await resolver(
            source: source,
            platformCode: p,
            quality: q,
            musicInfo: sample,
          );
          if (res.success && res.url != null && res.url!.isNotEmpty) {
            final alive = !probeUrl || await prober(res.url!, res.headers);
            if (alive) {
              recordPlatformOutcome(
                sourceId: source.id,
                platformCode: p,
                success: true,
                latencyMs: res.latencyMs,
              );
              return PlatformCheckupItem(
                platformCode: p,
                platformLabel: label,
                ok: true,
                qualityLabel: q == AudioQuality.sq ? 'SQ' : 'HQ',
                latencyMs: res.latencyMs,
              );
            }
          }
        } catch (_) {}
      }
      recordPlatformOutcome(
        sourceId: source.id,
        platformCode: p,
        success: false,
      );
      return PlatformCheckupItem(
        platformCode: p,
        platformLabel: label,
        ok: false,
        qualityLabel: '×',
      );
    }

    final items = await Future.wait(targetPlatforms.map(checkOne));
    final okItems = items.where((e) => e.ok).toList();
    final latencies = okItems
        .map((e) => e.latencyMs)
        .whereType<int>()
        .toList();
    final avgLatency = latencies.isEmpty
        ? null
        : (latencies.reduce((a, b) => a + b) ~/ latencies.length);
    final badgesMap = <String, String>{
      for (final item in items) item.platformCode: item.badgeText,
    };
    final summaryLine = items.map((e) => e.fullLabel).join(' · ');

    source.platformHealthBadges
      ..clear()
      ..addAll(badgesMap);
    source.lastTestStatus = okItems.isNotEmpty
        ? '全平台体检：$summaryLine'
        : '全平台体检：全部平台暂不可用';
    if (avgLatency != null) {
      source.avgLatencyMs = avgLatency;
    }

    return FullPlatformCheckupResult(
      items: items,
      anySuccess: okItems.isNotEmpty,
      avgLatencyMs: avgLatency,
      summaryLine: summaryLine,
      badgesMap: badgesMap,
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

  /// 解析 77f77 洛雪目录页 `const allFiles = [...]`：
  /// 自动提取最新 `V\d{6}` 版本目录（优先「优质」子目录且过滤安卓6旧兼容副本），
  /// 并按文件名去重，彻底避免旧目录占满前 30 条导致新音源被截断。
  static List<RepoAudioSourceItem> parseLxDirectoryAllFiles(
    List<dynamic> list, {
    required String baseUrl,
  }) {
    final verRegex = RegExp(r'^[vV](\d{6})');
    int maxVer = -1;
    for (final raw in list) {
      if (raw is! Map) continue;
      final path = raw['path']?.toString() ?? '';
      final name = raw['name']?.toString() ?? '';
      if (!name.endsWith('.js')) continue;
      final m = verRegex.firstMatch(path);
      if (m != null) {
        final v = int.tryParse(m.group(1)!) ?? -1;
        if (v > maxVer) maxVer = v;
      }
    }

    int scoreEntry(Map raw) {
      final path = raw['path']?.toString() ?? '';
      final m = verRegex.firstMatch(path);
      final ver = m != null ? (int.tryParse(m.group(1)!) ?? 0) : 0;
      final isLatestVer = maxVer > 0 && ver == maxVer;
      final isQuality = path.contains('优质');
      final isAndroid6Compat = path.contains('安卓6兼容');
      int s = ver;
      if (isLatestVer) s += 5000000;
      if (isQuality) s += 1000000;
      if (isAndroid6Compat) s -= 200000;
      return s;
    }

    final candidates = <Map>[
      for (final raw in list)
        if (raw is Map && (raw['name']?.toString() ?? '').endsWith('.js')) raw,
    ];
    candidates.sort((a, b) => scoreEntry(b).compareTo(scoreEntry(a)));

    final items = <RepoAudioSourceItem>[];
    final seenNames = <String>{};
    for (final raw in candidates) {
      final path = raw['path']?.toString() ?? '';
      final name = raw['name']?.toString() ?? '';
      final category = raw['category']?.toString() ?? '';
      final cleanName = name.replaceAll('.js', '').trim();
      if (cleanName.isEmpty || !seenNames.add(cleanName.toLowerCase())) {
        continue;
      }
      final dlUrl = '$baseUrl?file=${Uri.encodeComponent(path)}';
      items.add(
        RepoAudioSourceItem(
          name: cleanName,
          downloadUrl: dlUrl,
          repoTag: '洛雪 LX · ${category.isEmpty ? '优质音源' : category}',
          subtitle: raw['version']?.toString() ?? '最新优质版',
        ),
      );
      if (items.length >= 30) break;
    }
    return items;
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

    // 格式 A：洛雪目录页 const allFiles = [...]（自动优先最新 Vxxxxxx/优质 目录并按文件名去重）
    final lxMatch = RegExp(r'const\s+allFiles\s*=\s*(\[[\s\S]*?\]);').firstMatch(body);
    if (lxMatch != null) {
      final list = jsonDecode(lxMatch.group(1)!) as List<dynamic>;
      final base = '${uri.scheme}://${uri.authority}${uri.path}';
      final items = parseLxDirectoryAllFiles(list, baseUrl: base);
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
          name: '豆包定制[聚合音源]',
          downloadUrl: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/doubao/latest.js',
          repoTag: '洛雪 LX · 聚合无损（实测 4/4 全平台）',
          subtitle: 'QQ/网易/酷狗/酷我全平台 FLAC 无损',
        ),
        RepoAudioSourceItem(
          name: '杰翔聚合音源',
          downloadUrl: 'https://fastly.jsdelivr.net/gh/pdone/lx-music-source@main/jiexiang/latest.js',
          repoTag: '洛雪 LX · 聚合无损（实测高稳）',
          subtitle: 'QQ/酷我双平台 FLAC 无损 · 低延迟',
        ),
      ];
    }
    if (url.contains('77f77')) {
      return const [
        RepoAudioSourceItem(
          name: '栖弦Dev1.1.2蛊',
          downloadUrl:
              'https://77f77.48364836.xyz/lx/?file=V270101%2F%E4%BC%98%E8%B4%A8%2F%E6%A0%96%E5%BC%A6Dev1.1.2%E8%9B%8A.js',
          repoTag: '洛雪 LX · 优质（实测 4/4 全平台）',
          subtitle: 'QQ / 网易云 / 酷狗 / 酷我全平台 FLAC 无损',
        ),
        RepoAudioSourceItem(
          name: '安妮独家音源 v7.01 洛雪兼容版',
          downloadUrl:
              'https://77f77.48364836.xyz/lx/?file=V120609-%E5%AE%89%E5%8D%936%E5%85%BC%E5%AE%B9%2F%E4%BC%98%E8%B4%A8%2F%E5%AE%89%E5%A6%AE%E7%8B%AC%E5%AE%B6%E9%9F%B3%E6%BA%90%20v7.01%20%E6%B4%9B%E9%9B%AA%E5%85%BC%E5%AE%B9%E7%89%88.js',
          repoTag: '洛雪 LX · 优质（实测 3/4 平台）',
          subtitle: '支持 QQ / 网易云 / 酷我多平台',
        ),
        RepoAudioSourceItem(
          name: '星尘音源 V1.1.0',
          downloadUrl:
              'https://77f77.48364836.xyz/lx/?file=V270101%2F%E4%BC%98%E8%B4%A8%2F%E6%98%9F%E5%B0%98%E9%9F%B3%E6%BA%90%20V1.1.0.js',
          repoTag: '洛雪 LX · 优质（极速响应）',
          subtitle: '毫秒级响应多平台聚合源',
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
    Future<String> Function(String url, String body, Map<String, String> headers)?
        qqPostOverride,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    switch (platformCode) {
      case 'tx':
        return _searchQqMusic(
          q,
          defaultQuality,
          postOverride: qqPostOverride,
        );
      case 'wy':
        return _searchNetEase(q, defaultQuality);
      case 'kw':
        return _searchKuwo(q, defaultQuality);
      case 'kg':
        return _searchKugou(q, defaultQuality);
      default:
        return _searchQqMusic(
          q,
          defaultQuality,
          postOverride: qqPostOverride,
        );
    }
  }

  static Future<List<SongInfo>> _searchQqMusic(
    String keyword,
    AudioQuality defaultQuality, {
    Future<String> Function(String url, String body, Map<String, String> headers)?
        postOverride,
  }) async {
    const endpoint = 'https://u.y.qq.com/cgi-bin/musicu.fcg';
    final attempts = <({Map<String, dynamic> comm, String userAgent})>[
      (
        comm: const {'ct': '19', 'cv': '1859', 'uin': '0'},
        userAgent:
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      (
        comm: const {
          'ct': '11',
          'cv': '1003006',
          'v': '1003006',
          'os_ver': '12',
          'phonetype': '24031PN0DC',
          'devicelevel': '31',
          'new_json': 1,
          'tmeAppID': 'qqmusic',
          'nettype': 'NETWORK_WIFI',
        },
        userAgent:
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      ),
      (
        comm: const {'ct': '19', 'cv': '1859', 'uin': '0'},
        userAgent:
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
      ),
    ];

    Object? lastError;
    bool hadValidResponse = false;
    for (int i = 0; i < attempts.length; i++) {
      final attempt = attempts[i];
      final body = jsonEncode({
        'comm': attempt.comm,
        'req': {
          'method': 'DoSearchForQQMusicDesktop',
          'module': 'music.search.SearchCgiService',
          'param': {
            'grp': 1,
            'num_per_page': 20,
            'page_num': 1,
            'query': keyword,
            'search_type': 0,
          },
        },
      });
      final headers = <String, String>{
        'Content-Type': 'application/json; charset=utf-8',
        'Referer': 'https://y.qq.com/',
        'User-Agent': attempt.userAgent,
      };
      try {
        final respText = postOverride != null
            ? await postOverride(endpoint, body, headers)
            : await _httpPostUtf8(endpoint, body: body, headers: headers);
        final decoded = jsonDecode(respText);
        if (decoded is Map) {
          hadValidResponse = true;
        }
        final reqMap = (decoded as Map?)?['req'] as Map?;
        final reqCode = (reqMap?['code'] as num?)?.toInt() ?? 0;
        final list =
            ((reqMap?['data'] as Map?)?['body']?['song']?['list'] as List?) ??
            const [];
        final parsed = _parseQqSearchSongList(list, defaultQuality);
        if (parsed.isNotEmpty) {
          return parsed;
        }
        // QQ 音乐网关偶发返回 req.code == 2001 空列表或短暂空回时，自动切换参数重试
        if (reqCode != 0 && i < attempts.length - 1) {
          continue;
        }
      } catch (e) {
        lastError = e;
        if (i < attempts.length - 1) continue;
      }
    }
    if (!hadValidResponse && lastError != null) {
      throw lastError;
    }
    return const [];
  }

  static List<SongInfo> _parseQqSearchSongList(
    List<dynamic> list,
    AudioQuality defaultQuality,
  ) {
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
            LyricLine(
              timestamp: Duration.zero,
              text: '$title - ${singers.isEmpty ? 'QQ音乐' : singers}',
            ),
            const LyricLine(
              timestamp: Duration(seconds: 5),
              text: '正在通过享乐在线歌词引擎自动适配歌词...',
            ),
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
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final encodedBytes = utf8.encode(body);
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      req.contentLength = encodedBytes.length;
      req.add(encodedBytes);
      final resp = await req.close().timeout(const Duration(seconds: 15));
      final bytes = await resp.fold<List<int>>(<int>[], (acc, c) => acc..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }
}
