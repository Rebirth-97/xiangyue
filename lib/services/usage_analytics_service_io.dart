import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/gitee_service_models.dart';

/// 《享乐》纯后台静默匿名使用量上报服务（无任何前端 UI/看板）：
/// 每次软件启动时自动静默向 Gitee 仓库 `analytics/usage_stats.json` 上报汇总：
/// - `totalUsers` / `totalUniqueDevices`：总独立用户使用数量（按匿名设备码去重）
/// - `totalLaunches`：全网累计总启动次数（每次打开 App 精确 +1）
/// - `todayActiveUsers`：今日活跃用户数
class UsageAnalyticsService {
  UsageAnalyticsService._();

  static const String _kInstallId = 'xy_usage_install_id';
  static const String _statsFilePath = 'analytics/usage_stats.json';

  static String _todayKey([DateTime? now]) {
    final t = (now ?? DateTime.now()).toLocal();
    return '${t.year.toString().padLeft(4, '0')}-'
        '${t.month.toString().padLeft(2, '0')}-'
        '${t.day.toString().padLeft(2, '0')}';
  }

  static String _generateAnonymousInstallId() {
    final rnd = math.Random.secure();
    const chars = '0123456789ABCDEF';
    final buf = StringBuffer('XY-');
    for (int i = 0; i < 8; i++) {
      buf.write(chars[rnd.nextInt(chars.length)]);
    }
    return buf.toString();
  }

  /// 应用启动时后台静默上报总用户数与总启动次数至 Gitee（遇 409 冲突自动重试 1 次，永不弹窗打扰用户）
  static Future<void> recordAppLaunch({
    required GiteeConfig giteeConfig,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (!giteeConfig.hasValidRepo || !giteeConfig.hasAccessToken) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      var installId = prefs.getString(_kInstallId) ?? '';
      if (installId.isEmpty) {
        installId = _generateAnonymousInstallId();
        await prefs.setString(_kInstallId, installId);
      }
      final today = _todayKey();
      for (int attempt = 0; attempt < 2; attempt++) {
        final ok = await _pushSilentHeartbeat(
          giteeConfig: giteeConfig,
          installId: installId,
          today: today,
        );
        if (ok) break;
      }
    } catch (_) {}
  }

  /// 纯函数合并云端统计 JSON（便于单元测试校验去重总用户数、DAU 与总启动次数）
  static Map<String, dynamic> mergeCloudStats({
    required Map<String, dynamic> existing,
    required String installId,
    required String today,
    required String appVersion,
    required String updatedAtIso,
  }) {
    final devices = (existing['devices'] as List? ?? const []).map((e) => e.toString()).toSet();
    final isNewDevice = devices.add(installId);

    final dailyActive = <String, List<String>>{};
    if (existing['dailyActive'] is Map) {
      (existing['dailyActive'] as Map).forEach((k, v) {
        if (v is List) {
          dailyActive[k.toString()] = v.map((e) => e.toString()).toSet().toList();
        }
      });
    }
    final todaySet = (dailyActive[today] ?? <String>[]).toSet()..add(installId);
    dailyActive[today] = todaySet.toList();
    final sortedDays = dailyActive.keys.toList()..sort();
    while (sortedDays.length > 30) {
      dailyActive.remove(sortedDays.removeAt(0));
    }

    final versions = <String, int>{};
    if (existing['versions'] is Map) {
      (existing['versions'] as Map).forEach((k, v) {
        versions[k.toString()] = (v as num?)?.toInt() ?? 0;
      });
    }
    if (isNewDevice || !versions.containsKey(appVersion)) {
      versions[appVersion] = (versions[appVersion] ?? 0) + 1;
    }

    final totalLaunches = ((existing['totalLaunches'] as num?)?.toInt() ?? 0) + 1;
    return <String, dynamic>{
      'totalUsers': devices.length,
      'totalUniqueDevices': devices.length,
      'todayActiveUsers': todaySet.length,
      'todayActiveDevices': todaySet.length,
      'totalLaunches': totalLaunches,
      'updatedAt': updatedAtIso,
      'versions': versions,
      'devices': devices.toList(),
      'dailyActive': dailyActive,
    };
  }

  static Future<bool> _pushSilentHeartbeat({
    required GiteeConfig giteeConfig,
    required String installId,
    required String today,
  }) async {
    final owner = Uri.encodeComponent(giteeConfig.owner.trim());
    final repo = Uri.encodeComponent(giteeConfig.repo.trim());
    final token = giteeConfig.accessToken.trim();
    final encodedPath = _statsFilePath.split('/').map(Uri.encodeComponent).join('/');
    final baseUri = 'https://gitee.com/api/v5/repos/$owner/$repo/contents/$encodedPath';

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      String? sha;
      Map<String, dynamic> existing = {};
      final getReq = await client
          .getUrl(Uri.parse('$baseUri?access_token=${Uri.encodeQueryComponent(token)}'))
          .timeout(const Duration(seconds: 8));
      getReq.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final getResp = await getReq.close().timeout(const Duration(seconds: 8));
      final getBody =
          await getResp.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
      if (getResp.statusCode == 200) {
        final decoded = jsonDecode(getBody);
        if (decoded is Map<String, dynamic>) {
          sha = decoded['sha']?.toString();
          final b64 = (decoded['content']?.toString() ?? '').replaceAll(RegExp(r'\s+'), '');
          if (b64.isNotEmpty) {
            final decodedStr = utf8.decode(base64Decode(b64), allowMalformed: true);
            final parsed = jsonDecode(decodedStr);
            if (parsed is Map<String, dynamic>) existing = parsed;
          }
        }
      }

      final nowLabel = DateTime.now().toLocal().toString().substring(0, 16);
      final merged = mergeCloudStats(
        existing: existing,
        installId: installId,
        today: today,
        appVersion: 'v${AppVersionMeta.currentVersion}',
        updatedAtIso: nowLabel,
      );

      final contentB64 =
          base64Encode(utf8.encode(const JsonEncoder.withIndent('  ').convert(merged)));
      final payload = <String, dynamic>{
        'access_token': token,
        'content': contentB64,
        'message': 'analytics: users=${merged['totalUsers']} launches=${merged['totalLaunches']} ($today)',
        if (sha != null && sha.isNotEmpty) 'sha': sha,
      };

      final writeReq = (sha != null && sha.isNotEmpty)
          ? await client.putUrl(Uri.parse(baseUri)).timeout(const Duration(seconds: 8))
          : await client.postUrl(Uri.parse(baseUri)).timeout(const Duration(seconds: 8));
      writeReq.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      writeReq.add(utf8.encode(jsonEncode(payload)));
      final writeResp = await writeReq.close().timeout(const Duration(seconds: 8));
      await writeResp.drain<void>();
      return writeResp.statusCode == 200 || writeResp.statusCode == 201;
    } finally {
      client.close(force: true);
    }
  }
}
