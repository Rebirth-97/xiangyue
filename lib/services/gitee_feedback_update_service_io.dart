import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../models/gitee_service_models.dart';
import 'app_log_service.dart';

/// Android / Desktop 端 Gitee 功能开发反馈推送 & Gitee Releases 更新推送服务
class GiteeFeedbackUpdateService {
  static const MethodChannel _nativeChannel =
      MethodChannel('com.xiangyue.music/local_media');

  static const Duration _httpTimeout = Duration(seconds: 15);

  /// 采集当前设备必要参数与 Android 进程最近 Logcat（已脱敏）
  static Future<DeviceDiagnosticInfo> collectDeviceDiagnostics({
    required String screenMetrics,
    required String appStateSummary,
  }) async {
    Map<String, dynamic> nativeInfo = const {};
    if (Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        final raw = await _nativeChannel.invokeMethod<String>('getDeviceDiagnostics');
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            nativeInfo = decoded;
          }
        }
      } catch (e) {
        AppLogService.instance.log('Diagnostics', '读取原生设备参数失败：$e', level: 'WARN');
      }
    }

    final appVer = (nativeInfo['appVersionName'] as String?)?.trim().isNotEmpty == true
        ? (nativeInfo['appVersionName'] as String).trim()
        : AppVersionMeta.currentVersion;
    final buildNo = nativeInfo['appVersionCode']?.toString().trim().isNotEmpty == true
        ? nativeInfo['appVersionCode'].toString().trim()
        : AppVersionMeta.currentBuildNumber.toString();
    final pkgName = (nativeInfo['packageName'] as String?)?.trim().isNotEmpty == true
        ? (nativeInfo['packageName'] as String).trim()
        : AppVersionMeta.packageName;

    final osVersion = Platform.isAndroid
        ? 'Android ${nativeInfo['androidRelease'] ?? Platform.operatingSystemVersion} (SDK ${nativeInfo['sdkInt'] ?? '?'})'
        : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

    final totalMb = nativeInfo['totalMemMb'];
    final availMb = nativeInfo['availMemMb'];
    final memSummary = (totalMb != null && availMb != null)
        ? '可用 $availMb MB / 总计 $totalMb MB'
        : '系统托管';

    final rawLogcat = (nativeInfo['recentLogcat'] as String?) ?? '';
    final sanitizedLogcat = rawLogcat.isEmpty
        ? ''
        : AppLogService.filterNoisyLogcat(
            AppLogService.sanitizeSensitiveText(rawLogcat),
          );

    return DeviceDiagnosticInfo(
      appName: AppVersionMeta.appName,
      appVersion: appVer,
      buildNumber: buildNo,
      packageName: pkgName,
      platform: Platform.operatingSystem,
      osVersion: osVersion,
      manufacturer: (nativeInfo['manufacturer'] as String?) ?? Platform.operatingSystem,
      brand: (nativeInfo['brand'] as String?) ?? Platform.operatingSystem,
      model: (nativeInfo['model'] as String?) ?? Platform.localHostname,
      device: (nativeInfo['device'] as String?) ?? Platform.operatingSystem,
      supportedAbis: (nativeInfo['abis'] as String?) ?? 'arm64-v8a',
      screenMetrics: screenMetrics,
      memorySummary: memSummary,
      appStateSummary: appStateSummary,
      collectedAtIso: DateTime.now().toIso8601String(),
      nativeLogcatExcerpt: sanitizedLogcat,
    );
  }

  /// 测试 Gitee 仓库连通性与令牌有效性
  static Future<GiteeActionResult> testConnection(GiteeConfig config) async {
    if (!config.hasValidRepo) {
      return const GiteeActionResult(
        ok: false,
        message: '请先填写 Gitee 用户名（Owner）与仓库名（Repo）',
      );
    }
    final owner = Uri.encodeComponent(config.owner.trim());
    final repo = Uri.encodeComponent(config.repo.trim());
    final query = config.hasAccessToken
        ? '?access_token=${Uri.encodeQueryComponent(config.accessToken.trim())}'
        : '';
    final uri = Uri.parse('https://gitee.com/api/v5/repos/$owner/$repo$query');

    final client = HttpClient()..connectionTimeout = _httpTimeout;
    try {
      final req = await client.getUrl(uri).timeout(_httpTimeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'XiangYue-Music/${AppVersionMeta.currentVersion}');
      final resp = await req.close().timeout(_httpTimeout);
      final body = await resp.transform(utf8.decoder).join().timeout(_httpTimeout);
      if (resp.statusCode == 200) {
        final map = jsonDecode(body) as Map<String, dynamic>;
        final fullName = map['full_name']?.toString() ?? config.repoFullPath;
        final isPrivate = map['private'] == true;
        AppLogService.instance.log('Gitee', '仓库连通成功：$fullName');
        return GiteeActionResult(
          ok: true,
          httpStatus: 200,
          message:
              '连通成功：$fullName（${isPrivate ? '私有仓库' : '公开仓库'}，${config.hasAccessToken ? '已携带私人令牌' : '未填令牌，仅可读公开 Release'}）',
        );
      }
      final errMsg = _extractGiteeError(body, resp.statusCode);
      AppLogService.instance.log('Gitee', '连通失败(${resp.statusCode})：$errMsg', level: 'WARN');
      return GiteeActionResult(
        ok: false,
        httpStatus: resp.statusCode,
        message: 'Gitee 连接失败（HTTP ${resp.statusCode}）：$errMsg',
      );
    } catch (e) {
      AppLogService.instance.log('Gitee', '连通异常：$e', level: 'ERROR');
      return GiteeActionResult(ok: false, message: '网络异常：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 一键将功能开发需求 / 问题反馈（附带设备参数与运行时日志）作为 Markdown 文件创建到 Gitee 仓库指定文件夹中
  static Future<GiteeActionResult> submitFeedback({
    required GiteeConfig config,
    required FeedbackSubmissionPayload payload,
  }) async {
    if (!config.hasValidRepo) {
      return const GiteeActionResult(
        ok: false,
        message: '请先在下方配置您的 Gitee 用户名（Owner）与仓库名（Repo）',
      );
    }
    if (!config.hasAccessToken) {
      return const GiteeActionResult(
        ok: false,
        message: '提交反馈文件到仓库需要 Gitee 私人令牌（Access Token）',
      );
    }
    if (payload.title.trim().isEmpty) {
      return const GiteeActionResult(ok: false, message: '请填写反馈或需求标题');
    }

    final owner = Uri.encodeComponent(config.owner.trim());
    final repo = Uri.encodeComponent(config.repo.trim());
    final repoFilePath = buildFeedbackRepoFilePath(
      feedbackDir: config.normalizedFeedbackDir,
      category: payload.category,
      title: payload.title,
      now: DateTime.now(),
    );
    final encodedPath = repoFilePath.split('/').map(Uri.encodeComponent).join('/');
    final uri = Uri.parse('https://gitee.com/api/v5/repos/$owner/$repo/contents/$encodedPath');

    final markdownDoc = '# ${payload.buildIssueTitle()}\n\n${payload.buildIssueBody()}\n';
    final requestPayload = <String, dynamic>{
      'access_token': config.accessToken.trim(),
      'content': base64Encode(utf8.encode(markdownDoc)),
      'message': 'feedback: ${payload.buildIssueTitle()}',
    };

    final client = HttpClient()..connectionTimeout = _httpTimeout;
    try {
      final req = await client.postUrl(uri).timeout(_httpTimeout);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'XiangYue-Music/${AppVersionMeta.currentVersion}');
      req.add(utf8.encode(jsonEncode(requestPayload)));
      final resp = await req.close().timeout(_httpTimeout);
      final body = await resp.transform(utf8.decoder).join().timeout(_httpTimeout);

      if (resp.statusCode == 201 || resp.statusCode == 200) {
        final map = jsonDecode(body) as Map<String, dynamic>;
        final contentMap = map['content'] is Map<String, dynamic>
            ? map['content'] as Map<String, dynamic>
            : const <String, dynamic>{};
        final createdPath = contentMap['path']?.toString() ?? repoFilePath;
        final htmlUrl = contentMap['html_url']?.toString() ?? '${config.repoWebUrl}/blob/master/$createdPath';
        AppLogService.instance.log('Feedback', '已推送反馈文件至 Gitee 仓库：$createdPath');
        return GiteeActionResult(
          ok: true,
          httpStatus: resp.statusCode,
          filePath: createdPath,
          issueUrl: htmlUrl,
          message: '推送成功！已创建反馈文件：$createdPath',
        );
      }

      final errMsg = _extractGiteeError(body, resp.statusCode);
      AppLogService.instance.log('Feedback', '推送失败(${resp.statusCode})：$errMsg', level: 'ERROR');
      return GiteeActionResult(
        ok: false,
        httpStatus: resp.statusCode,
        message: '推送失败（HTTP ${resp.statusCode}）：$errMsg',
      );
    } catch (e) {
      AppLogService.instance.log('Feedback', '推送异常：$e', level: 'ERROR');
      return GiteeActionResult(ok: false, message: '网络请求失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 生成存放在 Gitee 仓库文件夹中的唯一反馈文件路径，例如 feedback/20261224_133012_feature_增加锁屏歌词.md
  static String buildFeedbackRepoFilePath({
    required String feedbackDir,
    required FeedbackCategory category,
    required String title,
    DateTime? now,
  }) {
    final t = (now ?? DateTime.now()).toLocal();
    final stamp =
        '${t.year.toString().padLeft(4, '0')}'
        '${t.month.toString().padLeft(2, '0')}'
        '${t.day.toString().padLeft(2, '0')}_'
        '${t.hour.toString().padLeft(2, '0')}'
        '${t.minute.toString().padLeft(2, '0')}'
        '${t.second.toString().padLeft(2, '0')}';
    final safeTitle = title
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\s#%&?+]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final clipped = safeTitle.length > 28 ? safeTitle.substring(0, 28) : safeTitle;
    final slug = clipped.isEmpty ? 'item' : clipped;
    final dir = feedbackDir.trim().replaceAll('\\', '/').replaceAll(RegExp(r'^/+|/+$'), '');
    final folder = dir.isEmpty ? GiteeConfig.defaultFeedbackDir : dir;
    return '$folder/${stamp}_${category.giteeLabel}_$slug.md';
  }

  /// 检查更新：优先读取 Gitee 仓库根目录 version.json，若不存在则自动回退到 Gitee Releases
  static Future<GiteeActionResult> checkLatestRelease({
    required GiteeConfig config,
    String currentVersion = AppVersionMeta.currentVersion,
    int currentBuildNumber = AppVersionMeta.currentBuildNumber,
  }) async {
    if (!config.hasValidRepo) {
      return const GiteeActionResult(
        ok: false,
        message: '请先配置 Gitee 用户名与仓库名',
      );
    }
    final owner = Uri.encodeComponent(config.owner.trim());
    final repo = Uri.encodeComponent(config.repo.trim());
    final tokenParam = config.hasAccessToken
        ? 'access_token=${Uri.encodeQueryComponent(config.accessToken.trim())}'
        : '';

    final client = HttpClient()..connectionTimeout = _httpTimeout;
    try {
      // 1. 优先读取仓库根目录 version.json（兼容轻键同款 JSON 更新配置）
      final versionJsonUri = Uri.parse(
        'https://gitee.com/api/v5/repos/$owner/$repo/contents/version.json${tokenParam.isNotEmpty ? '?$tokenParam' : ''}',
      );
      try {
        final vReq = await client.getUrl(versionJsonUri).timeout(_httpTimeout);
        vReq.headers.set(HttpHeaders.acceptHeader, 'application/json');
        vReq.headers.set(HttpHeaders.userAgentHeader, 'XiangYue-Music/$currentVersion');
        final vResp = await vReq.close().timeout(_httpTimeout);
        final vBody = await vResp.transform(utf8.decoder).join().timeout(_httpTimeout);
        if (vResp.statusCode == 200) {
          final wrapper = jsonDecode(vBody);
          if (wrapper is Map<String, dynamic> && wrapper['content'] is String) {
            final rawB64 = (wrapper['content'] as String).replaceAll(RegExp(r'\s+'), '');
            final decodedText = utf8.decode(base64Decode(rawB64));
            final parsedJson = jsonDecode(decodedText);
            if (parsedJson is Map<String, dynamic>) {
              final info = parseVersionJson(
                parsedJson,
                currentVersion: currentVersion,
                currentBuildNumber: currentBuildNumber,
                fallbackHtmlUrl: config.releasesWebUrl,
              );
              AppLogService.instance.log(
                'Update',
                '已通过 version.json 检查更新：远端 ${info.tagName} (code=${info.versionCode})，有新版=${info.hasNewerVersion}',
              );
              return GiteeActionResult(
                ok: true,
                httpStatus: 200,
                release: info,
                message: info.hasNewerVersion
                    ? '发现新版本 ${info.tagName}（来自 version.json，当前 v$currentVersion）'
                    : '当前已是最新版本（v$currentVersion，已核对 version.json）',
              );
            }
          }
        }
      } catch (e) {
        AppLogService.instance.log('Update', '读取 version.json 未命中，回退 Releases：$e', level: 'DEBUG');
      }

      // 2. 回退到 Gitee Releases 最新发行版
      final latestUri = Uri.parse(
        'https://gitee.com/api/v5/repos/$owner/$repo/releases/latest${tokenParam.isNotEmpty ? '?$tokenParam' : ''}',
      );
      Map<String, dynamic>? releaseJson;
      int statusCode = 0;
      String lastBody = '';

      final req = await client.getUrl(latestUri).timeout(_httpTimeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'XiangYue-Music/$currentVersion');
      final resp = await req.close().timeout(_httpTimeout);
      statusCode = resp.statusCode;
      lastBody = await resp.transform(utf8.decoder).join().timeout(_httpTimeout);

      if (statusCode == 200) {
        final decoded = jsonDecode(lastBody);
        if (decoded is Map<String, dynamic>) {
          releaseJson = decoded;
        }
      } else if (statusCode == 404) {
        final listQuery = [
          'page=1',
          'per_page=5',
          'direction=desc',
          if (tokenParam.isNotEmpty) tokenParam,
        ].join('&');
        final listUri = Uri.parse('https://gitee.com/api/v5/repos/$owner/$repo/releases?$listQuery');
        final req2 = await client.getUrl(listUri).timeout(_httpTimeout);
        req2.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final resp2 = await req2.close().timeout(_httpTimeout);
        statusCode = resp2.statusCode;
        lastBody = await resp2.transform(utf8.decoder).join().timeout(_httpTimeout);
        if (statusCode == 200) {
          final decoded = jsonDecode(lastBody);
          if (decoded is List && decoded.isNotEmpty && decoded.first is Map<String, dynamic>) {
            releaseJson = decoded.first as Map<String, dynamic>;
          } else {
            return const GiteeActionResult(
              ok: true,
              httpStatus: 200,
              message: '仓库暂无 version.json 或已发布的 Gitee Release 版本',
            );
          }
        }
      }

      if (releaseJson == null) {
        final err = _extractGiteeError(lastBody, statusCode);
        AppLogService.instance.log('Update', '检查更新失败($statusCode)：$err', level: 'WARN');
        return GiteeActionResult(
          ok: false,
          httpStatus: statusCode,
          message: '检查更新失败（HTTP $statusCode）：$err',
        );
      }

      final parsed = parseReleaseJson(
        releaseJson,
        currentVersion: currentVersion,
        fallbackHtmlUrl: config.releasesWebUrl,
      );
      AppLogService.instance.log(
        'Update',
        '检查更新完成：远端 ${parsed.tagName}，当前 v$currentVersion，有新版=${parsed.hasNewerVersion}',
      );
      return GiteeActionResult(
        ok: true,
        httpStatus: 200,
        release: parsed,
        message: parsed.hasNewerVersion
            ? '发现新版本 ${parsed.tagName}（当前 v$currentVersion）'
            : '当前已是最新版本（v$currentVersion）',
      );
    } catch (e) {
      AppLogService.instance.log('Update', '检查更新异常：$e', level: 'ERROR');
      return GiteeActionResult(ok: false, message: '检查更新失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 解析仓库根目录 version.json（兼容 versionCode / versionName / changelog / apkUrl / directDownload / force / sha256）
  static GiteeReleaseInfo parseVersionJson(
    Map<String, dynamic> json, {
    required String currentVersion,
    required int currentBuildNumber,
    required String fallbackHtmlUrl,
  }) {
    final rawVerName = (json['versionName']?.toString() ?? '').trim();
    final version = SemVerUtils.normalize(rawVerName);
    final rawCode = json['versionCode'];
    final versionCode = rawCode is int ? rawCode : int.tryParse(rawCode?.toString() ?? '');
    final changelog = (json['changelog']?.toString() ?? '').trim();
    final apkUrl = (json['apkUrl']?.toString() ?? '').trim();
    final directDownload = json['directDownload'] is bool ? json['directDownload'] as bool : true;
    final forceUpdate = json['force'] is bool ? json['force'] as bool : false;
    final sha256 = (json['sha256']?.toString() ?? '').trim();

    String? apkFileName;
    if (apkUrl.isNotEmpty) {
      final segs = Uri.tryParse(apkUrl)?.pathSegments ?? const <String>[];
      if (segs.isNotEmpty && segs.last.trim().isNotEmpty) {
        apkFileName = Uri.decodeComponent(segs.last.trim());
      }
    }

    final newerByCode = versionCode != null && versionCode > currentBuildNumber;
    final newerByName = version.isNotEmpty && SemVerUtils.compare(version, currentVersion) > 0;
    final hasNewer = newerByCode || newerByName;
    final displayTag = version.isNotEmpty ? 'v$version' : 'build-${versionCode ?? 0}';

    return GiteeReleaseInfo(
      tagName: displayTag,
      version: version.isNotEmpty ? version : '${versionCode ?? 0}',
      versionCode: versionCode,
      name: '享乐 $displayTag${versionCode != null ? ' (Build $versionCode)' : ''}',
      body: changelog.isNotEmpty ? changelog : '本次更新暂无详细说明。',
      publishedAt: '',
      htmlUrl: fallbackHtmlUrl,
      hasNewerVersion: hasNewer,
      apkDownloadUrl: apkUrl.isNotEmpty ? apkUrl : null,
      apkFileName: apkFileName ?? 'xiangyue-$displayTag.apk',
      directDownload: directDownload,
      forceUpdate: forceUpdate,
      sha256: sha256,
      sourceType: 'version.json',
    );
  }

  /// 解析 Gitee Release JSON（单独暴露便于单元测试）
  static GiteeReleaseInfo parseReleaseJson(
    Map<String, dynamic> json, {
    required String currentVersion,
    required String fallbackHtmlUrl,
  }) {
    final tagName = (json['tag_name']?.toString() ?? '').trim();
    final version = SemVerUtils.normalize(tagName);
    final name = (json['name']?.toString() ?? tagName).trim();
    final body = (json['body']?.toString() ?? '').trim();
    final publishedAt = (json['created_at']?.toString() ?? '').trim();
    final htmlUrl = (json['html_url']?.toString() ?? fallbackHtmlUrl).trim();

    String? apkUrl;
    String? apkName;
    int? apkSize;
    final assets = json['assets'];
    if (assets is List) {
      for (final raw in assets) {
        if (raw is! Map) continue;
        final aName = (raw['name']?.toString() ?? '').trim();
        final aUrl = (raw['browser_download_url']?.toString() ?? '').trim();
        if (aUrl.isEmpty) continue;
        final lower = aName.toLowerCase();
        if (lower.endsWith('.apk') || aUrl.toLowerCase().contains('.apk')) {
          final isArm64 = lower.contains('arm64') || lower.contains('v8a');
          if (apkUrl == null || isArm64) {
            apkUrl = aUrl;
            apkName = aName.isNotEmpty ? aName : 'xiangyue-$tagName.apk';
            final s = raw['size'];
            apkSize = s is int ? s : int.tryParse(s?.toString() ?? '');
          }
        }
      }
    }

    final hasNewer = version.isNotEmpty && SemVerUtils.compare(version, currentVersion) > 0;
    return GiteeReleaseInfo(
      tagName: tagName.isNotEmpty ? tagName : 'v$version',
      version: version,
      name: name.isNotEmpty ? name : tagName,
      body: body.isNotEmpty ? body : '本次更新暂无详细说明。',
      publishedAt: publishedAt,
      htmlUrl: htmlUrl.isNotEmpty ? htmlUrl : fallbackHtmlUrl,
      hasNewerVersion: hasNewer,
      apkDownloadUrl: apkUrl,
      apkFileName: apkName,
      apkSizeBytes: apkSize,
    );
  }

  /// 下载 Gitee Release APK 并通过 Android FileProvider 拉起系统安装器
  static Future<GiteeActionResult> downloadAndInstallApk({
    required String downloadUrl,
    required String fileName,
    void Function(double progress, String status)? onProgress,
  }) async {
    if (!Platform.isAndroid) {
      return const GiteeActionResult(ok: false, message: '仅 Android 设备支持应用内下载安装 APK');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      onProgress?.call(0.02, '正在连接 Gitee 下载服务器...');
      final cacheDir = await getExternalCacheDirectories();
      final targetDir = (cacheDir != null && cacheDir.isNotEmpty)
          ? cacheDir.first
          : await getTemporaryDirectory();
      final safeName = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
      final apkFile = File('${targetDir.path}${Platform.pathSeparator}$safeName');

      final req = await client.getUrl(Uri.parse(downloadUrl)).timeout(const Duration(seconds: 25));
      req.headers.set(HttpHeaders.userAgentHeader, 'XiangYue-Music/${AppVersionMeta.currentVersion}');
      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) {
        return GiteeActionResult(
          ok: false,
          httpStatus: resp.statusCode,
          message: '下载 APK 失败（HTTP ${resp.statusCode}）',
        );
      }

      final total = resp.contentLength;
      int received = 0;
      final sink = apkFile.openWrite();
      await for (final chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          final p = (received / total).clamp(0.0, 1.0);
          onProgress?.call(
            p,
            '正在下载 ${(received / (1024 * 1024)).toStringAsFixed(1)} / ${(total / (1024 * 1024)).toStringAsFixed(1)} MB',
          );
        } else {
          onProgress?.call(0.5, '已下载 ${(received / (1024 * 1024)).toStringAsFixed(1)} MB');
        }
      }
      await sink.flush();
      await sink.close();

      onProgress?.call(1.0, '下载完成，正在拉起系统安装器...');
      AppLogService.instance.log('Update', 'APK 下载完成：${apkFile.path} ($received bytes)');
      final raw = await _nativeChannel.invokeMethod<String>('installApk', {
        'filePath': apkFile.path,
      });
      if (raw != null) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        if (map['ok'] == true) {
          return const GiteeActionResult(ok: true, message: '已调起系统安装程序，请按提示完成更新');
        }
        return GiteeActionResult(
          ok: false,
          message: '拉起安装器失败：${map['error'] ?? '请检查允许安装未知来源应用权限'}',
        );
      }
      return const GiteeActionResult(ok: true, message: '已调起系统安装程序');
    } catch (e) {
      AppLogService.instance.log('Update', '下载或安装 APK 失败：$e', level: 'ERROR');
      return GiteeActionResult(ok: false, message: '下载/安装失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 调用系统浏览器打开外部链接（如 Gitee Issue / Release 页面）
  static Future<bool> openExternalUrl(String url) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _nativeChannel.invokeMethod<bool>('openExternalUrl', {'url': url});
      return ok == true;
    } catch (e) {
      AppLogService.instance.log('Gitee', '打开外部链接失败：$e', level: 'WARN');
      return false;
    }
  }

  static String _extractGiteeError(String body, int statusCode) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['message'] != null) {
        return decoded['message'].toString();
      }
    } catch (_) {}
    if (statusCode == 401) return '私人令牌无效或已过期，请检查 Gitee Access Token';
    if (statusCode == 403) return '权限不足，请确认令牌已勾选 issues / projects 权限';
    if (statusCode == 404) return '未找到仓库或 Release，请核对 Owner 与 Repo 名称';
    return body.isNotEmpty ? body.substring(0, body.length > 120 ? 120 : body.length) : '未知错误';
  }
}
