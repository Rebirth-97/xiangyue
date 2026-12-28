import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mock_music_data.dart';
import '../models/platform_account_models.dart';
import '../models/player_settings.dart';
import 'kugou_crypto.dart';
import 'platform_login_crypto.dart';
import 'platform_playlist_importer_io.dart';

/// 第三方音乐平台账号登录（Android 原生 WebView Cookie 捕获）与账号数据多选同步服务。
/// 完整支持：酷狗音乐（kugou）、网易云音乐（netease）、QQ音乐（qqmusic）、酷我音乐（kuwo）、汽水音乐（qishui）的「我喜欢 + 最近播放 + 多歌单」拉取与导入。
class PlatformAccountService {
  PlatformAccountService._();

  static const MethodChannel _channel = MethodChannel(
    'com.xiangyue.music/local_media',
  );
  static const Set<String> supportedAccountPlatforms = {
    'kugou',
    'netease',
    'qqmusic',
    'kuwo',
    'qishui',
  };

  static bool supportsAccountLogin(String platformId) =>
      supportedAccountPlatforms.contains(platformId);

  static String _https(String hostPath) =>
      'https://'
      '$hostPath';
  static String _http(String hostPath) =>
      'http://'
      '$hostPath';

  /// 解析标准 Cookie 字符串为有序键值表
  static Map<String, String> parseCookieString(String raw) {
    final out = <String, String>{};
    for (final part in raw.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final k = part.substring(0, idx).trim();
      final v = part.substring(idx + 1).trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        out[k] = v;
      }
    }
    return out;
  }

  /// 按 QQ 音乐接口规范优先级挑选用于计算 g_tk 的密钥（p_skey > skey > qm_keyst > qqmusic_key）
  static String resolveQqGtkKey(String cookie) {
    final map = parseCookieString(cookie);
    return (map['p_skey'] ??
            map['skey'] ??
            map['qm_keyst'] ??
            map['qqmusic_key'] ??
            '')
        .trim();
  }

  /// 为网易云请求补全 Android 移动端 App Cookie 标识（对齐 Android 16 / 9.6.48）
  static String ensureNetEaseMobileCookie(String rawCookie) {
    final map = parseCookieString(rawCookie);
    map.putIfAbsent('os', () => 'android');
    map.putIfAbsent('appver', () => '9.6.48');
    map.putIfAbsent('versioncode', () => '9006048');
    map.putIfAbsent('osver', () => '16');
    map.putIfAbsent('channel', () => 'xiaomi');
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// 手动导入移动端 App 认证信息（支持抓包 URL / Reqable & HttpCanary request.json / .hcy 报文 / Cookie / 纯 Token）
  static PlatformWebLoginResult buildManualMobileSession({
    required String platformId,
    required String rawCredential,
    String userId = '',
    String appId = '',
  }) {
    final raw = rawCredential.trim();
    if (raw.isEmpty) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '请粘贴移动端 App 的抓包 URL、request.json、Cookie 或 Token',
      );
    }

    String cookie = '';
    String uid = userId.trim();
    String token = '';
    String nick = '';
    String resolvedAppId = appId.trim();
    String dfid = '';
    String mid = '';
    String clientVer = '';

    void absorbParams(Map<String, String> params) {
      for (final entry in params.entries) {
        final k = entry.key.trim();
        final lk = k.toLowerCase();
        final v = entry.value.trim();
        if (v.isEmpty) continue;
        if (uid.isEmpty &&
            (lk == 'userid' ||
                lk == 'loginuid' ||
                lk == 'kugouid' ||
                lk == 'kugooid' ||
                lk == 'musicid' ||
                lk == 'uid' ||
                lk == 'uin' ||
                lk == 'kg-fake')) {
          if (v != '0') uid = v;
        } else if (token.isEmpty &&
            (lk == 'token' ||
                lk == 't' ||
                lk == 'music_u' ||
                lk == 'qm_keyst' ||
                lk == 'qqmusic_key' ||
                lk == 'musickey' ||
                lk == 'sessionid' ||
                lk == 'loginsid' ||
                lk == 'websid' ||
                lk == 'sid' ||
                lk == 'kw_token')) {
          token = v;
        } else if (resolvedAppId.isEmpty && (lk == 'a_id' || lk == 'appid')) {
          if (RegExp(r'^\d+$').hasMatch(v)) resolvedAppId = v;
        } else if (dfid.isEmpty && (lk == 'dfid' || lk == 'kg_dfid')) {
          if (v != '-') dfid = v;
        } else if (mid.isEmpty && (lk == 'mid' || lk == 'kg_mid')) {
          if (v != '-') mid = v;
        } else if (clientVer.isEmpty &&
            (lk == 'clientver' || lk == 'version')) {
          if (RegExp(r'^\d+$').hasMatch(v)) clientVer = v;
        } else if (nick.isEmpty && (lk == 'nickname' || lk == 'uname3')) {
          nick = safeDecodeCookieValue(v);
        } else if (cookie.isEmpty && lk == 'cookie') {
          cookie = v;
        }
      }
    }

    void absorbUrl(String candidateUrl) {
      final unescaped = candidateUrl
          .replaceAll(r'\u003d', '=')
          .replaceAll(r'\u0026', '&')
          .trim();
      final cleaned =
          RegExp(r'^[^\s"{}<>]+').firstMatch(unescaped)?.group(0) ?? unescaped;
      final uri = Uri.tryParse(cleaned);
      if (uri != null && uri.queryParameters.isNotEmpty) {
        absorbParams(uri.queryParameters);
      } else if (cleaned.contains('?')) {
        final q = cleaned.substring(cleaned.indexOf('?') + 1).split('#').first;
        try {
          absorbParams(Uri.splitQueryString(q));
        } catch (_) {}
      }
    }

    // 1. 支持直接粘贴抓包/本地提取的 JSON（含 Reqable / HttpCanary request.json 的 url + headers）
    if (raw.startsWith('{') && raw.endsWith('}')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final m = Map<String, dynamic>.from(decoded);
          final flat = <String, String>{};
          m.forEach((k, v) {
            if (v != null && v is! Map && v is! List) {
              flat[k] = v.toString();
            }
          });
          absorbParams(flat);
          if (m['headers'] is Map) {
            final hdrs = <String, String>{};
            (m['headers'] as Map).forEach((k, v) {
              if (v != null) hdrs[k.toString()] = v.toString();
            });
            absorbParams(hdrs);
          }
          final urlVal = (m['url'] ?? m['URL'] ?? '').toString().trim();
          if (urlVal.isNotEmpty) {
            absorbUrl(urlVal);
          }
        }
      } catch (_) {}
    } else if (raw.contains('http://') ||
        raw.contains('https://') ||
        RegExp(r'^(GET|POST)\s+/', caseSensitive: false).hasMatch(raw)) {
      // 2. 支持直接粘贴抓包 URL、cURL 命令或 .hcy HTTP 原始报文
      final urlMatch = RegExp(
        r'https?://[^\s"'
        '<>]+',
      ).firstMatch(raw);
      if (urlMatch != null) {
        absorbUrl(urlMatch.group(0)!);
      } else {
        final pathMatch = RegExp(
          r'^(?:GET|POST)\s+([^\s]+)',
          caseSensitive: false,
        ).firstMatch(raw);
        if (pathMatch != null) {
          absorbUrl('http://placeholder.local${pathMatch.group(1)!}');
        }
      }
      for (final line in raw.split(RegExp(r'[\r\n]+'))) {
        final idx = line.indexOf(':');
        if (idx > 0 && !line.trimLeft().startsWith('http')) {
          final hk = line.substring(0, idx).trim();
          final hv = line.substring(idx + 1).trim();
          if (hk.isNotEmpty && hv.isNotEmpty) {
            absorbParams({hk: hv});
          }
        }
      }
    } else if (raw.contains('=')) {
      if (raw.contains('&') && !raw.contains(';')) {
        try {
          absorbParams(Uri.splitQueryString(raw));
        } catch (_) {
          cookie = raw.replaceAll('\r', '').replaceAll('\n', '; ');
        }
      } else {
        cookie = raw.replaceAll('\r', '').replaceAll('\n', '; ');
      }
    } else {
      // 纯 Token 字符串
      token = raw;
    }

    if (cookie.isNotEmpty) {
      final extracted = extractSessionCredentials(
        platformId: platformId,
        cookie: cookie,
      );
      if (uid.isEmpty) uid = extracted.userId;
      if (token.isEmpty) token = extracted.token;
      if (nick.isEmpty) nick = extracted.nickname;
    }

    if (platformId == 'kugou') {
      uid = RegExp(r'^\d+').firstMatch(uid)?.group(0) ?? uid;
      token = RegExp(r'^[A-Za-z0-9_-]+').firstMatch(token)?.group(0) ?? token;
      dfid = RegExp(r'^[A-Za-z0-9_-]+').firstMatch(dfid)?.group(0) ?? dfid;
      mid = RegExp(r'^[A-Za-z0-9_-]+').firstMatch(mid)?.group(0) ?? mid;
      final aid = resolvedAppId.isNotEmpty ? resolvedAppId : '1005';
      final finalDfid = dfid.isNotEmpty ? dfid : '-';
      final finalMid = mid.isNotEmpty
          ? mid
          : '70a02aad1ce4648e7dca77f2afa7b182';
      final finalVer = clientVer.isNotEmpty
          ? clientVer
          : (aid == '3116' ? '11440' : '22009');
      if (uid.isEmpty || token.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          message: '酷狗移动端凭证缺少 userid 或 token，请补充 UID 或粘贴带 token 的抓包 URL / request.json',
        );
      }
      final baseMap = parseCookieString(cookie);
      baseMap['a_id'] = aid;
      baseMap['clientver'] = finalVer;
      if (finalDfid != '-' || !baseMap.containsKey('dfid')) {
        baseMap['dfid'] = finalDfid;
      }
      if (mid.isNotEmpty || !baseMap.containsKey('mid')) {
        baseMap['mid'] = finalMid;
      }
      baseMap['userid'] = uid;
      baseMap['token'] = token;
      baseMap['t'] = token;
      if (nick.isNotEmpty) baseMap['NickName'] = Uri.encodeComponent(nick);
      final mergedCookie = baseMap.entries
          .map((e) => '${e.key}=${e.value}')
          .join('; ');
      return PlatformWebLoginResult(
        ok: true,
        cookie: mergedCookie,
        userId: uid,
        token: token,
        nickname: nick,
        message: '已解析酷狗移动端 App 认证信息（appid=$aid, ver=$finalVer）',
      );
    }

    if (platformId == 'netease') {
      if (cookie.isEmpty && token.isNotEmpty) {
        cookie = 'MUSIC_U=$token';
      }
      final mobileCookie = ensureNetEaseMobileCookie(cookie);
      final extracted = extractSessionCredentials(
        platformId: 'netease',
        cookie: mobileCookie,
      );
      if (extracted.token.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          message: '未识别到网易云 MUSIC_U 凭证，请粘贴包含 MUSIC_U 的 Cookie 或直接粘贴 MUSIC_U 值',
        );
      }
      return PlatformWebLoginResult(
        ok: true,
        cookie: mobileCookie,
        userId: uid,
        token: extracted.token,
        nickname: nick,
        message: '已导入网易云移动端 App 认证信息',
      );
    }

    if (platformId == 'qqmusic') {
      final map = parseCookieString(cookie);
      if (uid.isNotEmpty &&
          !map.containsKey('uin') &&
          !map.containsKey('p_uin')) {
        map['uin'] = uid;
      }
      if (token.isNotEmpty &&
          !map.containsKey('qm_keyst') &&
          !map.containsKey('qqmusic_key') &&
          !map.containsKey('p_skey')) {
        map['qm_keyst'] = token;
        map['qqmusic_key'] = token;
      }
      final mergedCookie = map.entries
          .map((e) => '${e.key}=${e.value}')
          .join('; ');
      final extracted = extractSessionCredentials(
        platformId: 'qqmusic',
        cookie: mergedCookie,
      );
      final finalUin = uid.isNotEmpty ? uid : extracted.userId;
      if (finalUin.isEmpty || extracted.token.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          message: 'QQ 音乐移动端凭证需同时包含 uin 和 qm_keyst / qqmusic_key / p_skey',
        );
      }
      return PlatformWebLoginResult(
        ok: true,
        cookie: mergedCookie,
        userId: finalUin,
        token: extracted.token,
        nickname: nick,
        message: '已导入 QQ 音乐移动端 App 认证信息',
      );
    }

    // 酷我 / 汽水等平台
    final map = parseCookieString(cookie);
    if (platformId == 'kuwo') {
      if (uid.isNotEmpty) {
        map.putIfAbsent('uid', () => uid);
        map.putIfAbsent('loginUid', () => uid);
        map.putIfAbsent('userid', () => uid);
      }
      if (token.isNotEmpty) {
        map.putIfAbsent('sid', () => token);
        map.putIfAbsent('loginSid', () => token);
        map.putIfAbsent('websid', () => token);
      }
    } else if (cookie.isEmpty && token.isNotEmpty && platformId == 'qishui') {
      map['sessionid'] = token;
      if (uid.isNotEmpty) map['uid_tt'] = uid;
    }
    final mergedCookie = map.isNotEmpty
        ? map.entries.map((e) => '${e.key}=${e.value}').join('; ')
        : cookie;
    if (mergedCookie.isEmpty && token.isEmpty) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '未能解析出有效凭证，请粘贴完整的移动端 Cookie 或 JSON',
      );
    }
    return PlatformWebLoginResult(
      ok: true,
      cookie: mergedCookie,
      userId: uid,
      token: token,
      nickname: nick,
      message: '已导入移动端 App 认证信息',
    );
  }

  /// Root 一键从本机已安装的移动端官方 App 提取认证信息（当前优先完整支持酷狗标准版 1005 / 概念版 3116）
  static Future<PlatformWebLoginResult> extractMobileAppAuthWithRoot(
    String platformId, {
    bool preferLite = false,
  }) async {
    if (!Platform.isAndroid) {
      return const PlatformWebLoginResult(
        ok: false,
        message: 'Root 一键获取移动端认证仅在 Android 手机端支持',
      );
    }
    try {
      final raw = await _channel.invokeMethod<String>(
        'extractMobileAppAuthWithRoot',
        {'platformId': platformId, 'preferLite': preferLite},
      );
      if (raw == null || raw.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          message: 'Root 提取未返回数据，请检查超级用户授权状态',
        );
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] != true) {
        return PlatformWebLoginResult(
          ok: false,
          message: decoded['error']?.toString() ?? 'Root 提取移动端认证失败',
        );
      }
      final built = buildManualMobileSession(
        platformId: platformId,
        rawCredential: raw,
        userId: (decoded['userid'] ?? '').toString(),
        appId: (decoded['appid'] ?? '').toString(),
      );
      if (!built.ok) return built;
      // 注意：/luna/* 裸请求缺 TicketGuard 签名时官方网关可能返回 1000016/1000006，并不代表官方 App 本地会话失效。
      // 本地已提取到有效 sessionid 即视为凭证就绪，由 Overview 融合本地官方缓存与免签名分享通道拉取歌单。
      final customMsg = (decoded['message'] ?? '').toString().trim();
      return PlatformWebLoginResult(
        ok: true,
        cookie: built.cookie,
        userId: built.userId,
        token: built.token,
        nickname: built.nickname,
        message: customMsg.isNotEmpty ? customMsg : built.message,
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: 'Root 提取异常：$e');
    }
  }

  /// 汽水抖音一键登录：拉起抖音 App（com.ss.android.ugc.aweme）确认账号环境，回到享乐后在内嵌官方 OAuth 页完成授权。
  static Future<PlatformWebLoginResult> loginQishuiOfficial({
    required String mode,
    String phone = '',
    int timeoutSeconds = 180,
  }) async {
    if (!Platform.isAndroid) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '汽水官方协同登录仅支持 Android 手机端',
      );
    }
    final cleanPhone = phone.trim();
    if (mode == 'phone' && !RegExp(r'^1\d{10}$').hasMatch(cleanPhone)) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '请先输入正确的 11 位手机号，再获取短信验证码登录',
      );
    }
    try {
      final raw = await _channel.invokeMethod<String>(
        'startQishuiOfficialLogin',
        <String, dynamic>{
          'mode': mode,
          'phone': cleanPhone,
          'timeoutSeconds': timeoutSeconds,
        },
      );
      if (raw == null || raw.isEmpty) {
        return const PlatformWebLoginResult(ok: false, message: '官方登录未返回数据');
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] != true) {
        return PlatformWebLoginResult(
          ok: false,
          message: decoded['error']?.toString() ?? '汽水官方登录未完成',
        );
      }
      final built = buildManualMobileSession(
        platformId: 'qishui',
        rawCredential: raw,
        userId: (decoded['userid'] ?? '').toString(),
        appId: '8478',
      );
      if (!built.ok) return built;
      final msg = (decoded['message'] ?? '').toString().trim();
      return PlatformWebLoginResult(
        ok: true,
        cookie: built.cookie,
        userId: built.userId,
        token: built.token,
        nickname: (decoded['nickname'] ?? built.nickname).toString(),
        message: msg.isNotEmpty ? msg : built.message,
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: '汽水官方登录异常：$e');
    }
  }

  static Future<void> cancelQishuiOfficialLogin() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<String>('cancelQishuiOfficialLogin');
    } catch (_) {}
  }

  /// 汽水音乐·纯 App 内官方网页短信发码：绝不拉起汽水音乐 App；不装汽水也可正常发码。
  /// 若官方下发 1108 滑块风控，在享乐内嵌可见容器弹出官方滑块，通过后自动重试发码。
  static Future<({bool ok, String message})> sendQishuiSmsCode(
    String mobile,
  ) async {
    if (!Platform.isAndroid) {
      return (ok: false, message: '汽水音乐手机号登录仅支持 Android 端');
    }
    final p = mobile.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(p)) {
      return (ok: false, message: '请输入正确的 11 位手机号');
    }
    try {
      final raw = await _channel.invokeMethod<String>(
        'qishuiSendSmsCode',
        <String, dynamic>{'phone': p},
      );
      if (raw == null || raw.isEmpty) return (ok: false, message: '发码无返回结果');
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final ok = m['ok'] == true;
      return (
        ok: ok,
        message: ok
            ? (m['message']?.toString() ?? '验证码已发送，请查收短信')
            : (m['message']?.toString() ?? '短信发送失败，请稍后重试'),
      );
    } catch (e) {
      return (ok: false, message: '汽水音乐发码异常：$e');
    }
  }

  /// 汽水音乐·纯 App 内官方短信验证码提交：严格校验验证码并换取真实 OAuth code 与登录 Cookie。
  /// 绝不在未输入验证码或验证码错误时返回成功。
  static Future<PlatformWebLoginResult> loginQishuiWithSmsCode({
    required String mobile,
    required String code,
  }) async {
    if (!Platform.isAndroid) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '汽水音乐手机号登录仅支持 Android 端',
      );
    }
    final p = mobile.trim();
    final c = code.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(p)) {
      return const PlatformWebLoginResult(ok: false, message: '请输入正确的 11 位手机号');
    }
    if (!RegExp(r'^\d{4,6}$').hasMatch(c)) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '请先输入收到的短信验证码再登录，未输入验证码不会判定登录成功',
      );
    }
    try {
      final raw = await _channel.invokeMethod<String>(
        'qishuiLoginWithSms',
        <String, dynamic>{'phone': p, 'code': c},
      );
      if (raw == null || raw.isEmpty) {
        return const PlatformWebLoginResult(ok: false, message: '登录校验未返回结果');
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] != true) {
        return PlatformWebLoginResult(
          ok: false,
          message: (decoded['error'] ?? decoded['message'] ?? '短信验证码登录失败')
              .toString(),
        );
      }
      final built = buildManualMobileSession(
        platformId: 'qishui',
        rawCredential: raw,
        userId: (decoded['userid'] ?? '').toString(),
        appId: '8478',
      );
      if (!built.ok) return built;
      final uid = built.userId.isNotEmpty
          ? built.userId
          : (decoded['userid'] ?? '').toString();
      if (built.cookie.isEmpty || uid.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          message: '官方未返回有效登录会话凭证，本次未判定登录成功',
        );
      }
      final msg = (decoded['message'] ?? '').toString().trim();
      return PlatformWebLoginResult(
        ok: true,
        cookie: built.cookie,
        userId: uid,
        token: built.token,
        nickname: (decoded['nickname'] ?? built.nickname).toString(),
        message: msg.isNotEmpty ? msg : '手机号短信验证码登录成功',
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: '汽水音乐手机号登录异常：$e');
    }
  }

  static String _qishuiWebInstallIdCache = '';

  static Future<String> getQishuiLunaInstallId() async {
    if (_qishuiWebInstallIdCache.isNotEmpty) return _qishuiWebInstallIdCache;
    if (!Platform.isAndroid) return '';
    try {
      final iid = await _channel.invokeMethod<String>('getQishuiLunaInstallId');
      if (iid != null && iid.isNotEmpty && iid != '0') {
        _qishuiWebInstallIdCache = iid;
        return iid;
      }
    } catch (_) {}
    return '';
  }

  static Future<bool> isQishuiWebSession({
    required String cookie,
    required String userId,
  }) async {
    if (!Platform.isAndroid || cookie.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'isQishuiWebSession',
            <String, dynamic>{'cookie': cookie, 'userId': userId},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<PlatformAccountOverview?> _fetchQishuiWebSessionOverview({
    required String cookie,
    required String userId,
    required String token,
  }) async {
    String cookieWithInstall = cookie;
    final iid = await getQishuiLunaInstallId();
    if (iid.isNotEmpty && !cookieWithInstall.contains('install_id=')) {
      cookieWithInstall = '$cookieWithInstall; install_id=$iid';
    }
    final headers = <String, String>{
      ..._qishuiHeaders(cookieWithInstall),
      'aid': '8478',
    };
    final uid = userId.trim();
    String nickname = '';
    String avatarUrl = '';
    try {
      final infoTxt = await _httpGetUtf8(
        _https('beta-luna.douyin.com/luna/user/info?user_id=$uid'),
        headers: headers,
      );
      final infoJson = jsonDecode(infoTxt) as Map?;
      final user =
          (infoJson?['user'] ??
                  (infoJson?['data'] is Map
                      ? (infoJson!['data'] as Map)['user']
                      : null))
              as Map?;
      if (user != null) {
        nickname = (user['nickname'] ?? user['name'] ?? '').toString().trim();
        avatarUrl = _qishuiCoverUrl(
          user['larger_avatar_url'] ?? user['avatar_thumb'] ?? user['avatar'],
          user['avatar_url'],
        );
      }
    } catch (_) {}

    PlatformRemotePlaylist? liked;
    final playlists = <PlatformRemotePlaylist>[];
    final seenIds = <String>{};
    int totalNum = 0;
    if (uid.isNotEmpty) {
      try {
        final txt = await _httpGetUtf8(
          _https(
            'beta-luna.douyin.com/luna/user/playlist?user_id=$uid&cursor=0&count=100',
          ),
          headers: headers,
        );
        final decoded = jsonDecode(txt) as Map?;
        if (decoded != null && decoded['playlists'] is List) {
          totalNum = (decoded['total_num'] as num?)?.toInt() ?? 0;
          for (final item in (decoded['playlists'] as List)) {
            if (item is! Map) continue;
            final id = (item['id'] ?? '').toString().trim();
            if (id.isEmpty || !seenIds.add(id)) continue;
            final title = (item['title'] ?? item['name'] ?? '汽水歌单')
                .toString()
                .trim();
            final count =
                (item['count_tracks'] as num?)?.toInt() ??
                (item['count'] as num?)?.toInt() ??
                0;
            final cover = _qishuiCoverUrl(
              item['url_cover'] ?? item['cover'],
              item['cover_url'],
            );
            final isLiked = title.endsWith('喜欢的音乐') && !title.contains('抖音');
            if (isLiked) {
              liked = PlatformRemotePlaylist(
                id: id,
                name: '我喜欢的音乐',
                trackCount: count,
                isLikedPlaylist: true,
                isCreated: false,
                coverUrl: cover,
              );
            } else {
              playlists.add(
                PlatformRemotePlaylist(
                  id: id,
                  name: title,
                  trackCount: count,
                  isLikedPlaylist: false,
                  isCreated: true,
                  coverUrl: cover,
                ),
              );
            }
          }
        }
      } catch (_) {}
    }

    final statusNote = (liked != null || playlists.isNotEmpty)
        ? '已通过汽水官方 OAuth 登录会话读取账号歌单（共 ${liked != null ? 1 + playlists.length : playlists.length} 个歌单${totalNum > 0 ? '，云端计数 $totalNum' : ''}），不依赖汽水 App 本地缓存；导入后自动跨平台换源'
        : '官方 OAuth 登录态已确认（UID $uid），暂未读取到公开/自建歌单（可在官方汽水新建歌单后点「刷新概览」）';

    return PlatformAccountOverview(
      profile: PlatformAccountProfile(
        platformId: 'qishui',
        userId: uid,
        nickname: nickname.isNotEmpty ? nickname : '汽水用户',
        avatarUrl: avatarUrl,
        cookie: cookieWithInstall,
        token: token,
      ),
      likedPlaylist: liked,
      recentTracks: const <SongInfo>[],
      playlists: playlists,
      statusNote: statusNote,
    );
  }

  static Future<Map<String, dynamic>?> readQishuiLocalLibrary() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<String>('readQishuiLocalLibrary');
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw);
      if (m is Map<String, dynamic> && m['ok'] == true) return m;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 计算 QQ 音乐接口所需的 g_tk（经典 DJB 哈希）
  static int computeQqGtk(String skey) {
    int hash = 5381;
    for (int i = 0; i < skey.length; i++) {
      hash = ((hash << 5) + hash + skey.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    return hash;
  }

  /// 安全解码 Cookie 值：支持 JS escape 的 %uXXXX 编码，遇非 UTF-8 字节自动降级不抛异常
  static String safeDecodeCookieValue(String raw) {
    if (raw.isEmpty) return '';
    final unicodeFixed = raw.replaceAllMapped(
      RegExp(r'%u([0-9a-fA-F]{4})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    try {
      return Uri.decodeComponent(unicodeFixed);
    } catch (_) {
      // 逐段解码，跳过非法百分号序列（如 GBK 编码昵称），绝不抛出 FormatException
      return unicodeFixed.replaceAllMapped(RegExp(r'(?:%[0-9a-fA-F]{2})+'), (
        m,
      ) {
        final seg = m.group(0)!;
        try {
          return Uri.decodeComponent(seg);
        } catch (_) {
          return seg;
        }
      });
    }
  }

  /// 从 WebView 返回的 Cookie 与 localStorage 中提取平台会话凭证（userId / token / nickname）
  static ({String userId, String token, String nickname})
  extractSessionCredentials({
    required String platformId,
    required String cookie,
    String extraJson = '',
  }) {
    final map = parseCookieString(cookie);
    Map<String, dynamic> storage = const {};
    if (extraJson.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(extraJson);
        if (decoded is Map && decoded['storage'] is Map) {
          storage = Map<String, dynamic>.from(decoded['storage'] as Map);
        }
      } catch (_) {}
    }

    if (platformId == 'kugou') {
      String uid = map['userid'] ?? map['KugooID'] ?? map['kugou_userid'] ?? '';
      String token = map['t'] ?? map['token'] ?? map['kugou_token'] ?? '';
      String nick = safeDecodeCookieValue(
        map['NickName'] ?? map['nickname'] ?? '',
      );

      // 酷狗常见复合 Cookie：KuGoo=KugooID=123456&t=abcdef&NickName=%uXXXX...（可能含非法 % 编码，必须安全解码）
      final composite = map['KuGoo'] ?? '';
      if (composite.isNotEmpty) {
        final normalizedComp = composite.contains('&')
            ? composite
            : safeDecodeCookieValue(composite);
        for (final kv in normalizedComp.split('&')) {
          final eq = kv.indexOf('=');
          if (eq <= 0) continue;
          final k = kv.substring(0, eq).trim();
          final v = safeDecodeCookieValue(kv.substring(eq + 1).trim());
          if (uid.isEmpty && (k == 'KugooID' || k == 'userid')) uid = v;
          if (token.isEmpty && (k == 't' || k == 'token')) token = v;
          if (nick.isEmpty && (k == 'NickName' || k == 'nickname')) nick = v;
        }
      }
      // 补充扫描 localStorage
      for (final entry in storage.entries) {
        final lk = entry.key.toLowerCase();
        final v = entry.value?.toString().trim() ?? '';
        if (v.isEmpty) continue;
        if (v.startsWith('{')) {
          try {
            final obj = jsonDecode(v);
            if (obj is Map) {
              uid = uid.isNotEmpty
                  ? uid
                  : (obj['userid'] ?? obj['KugooID'] ?? '').toString();
              token = token.isNotEmpty
                  ? token
                  : (obj['token'] ?? obj['t'] ?? '').toString();
              nick = nick.isNotEmpty
                  ? nick
                  : (obj['nickname'] ?? obj['username'] ?? '').toString();
            }
          } catch (_) {}
        } else {
          if (uid.isEmpty && (lk == 'userid' || lk == 'kugooid')) uid = v;
          if (token.isEmpty && (lk == 'token' || lk == 'kugou_token')) {
            token = v;
          }
          if (nick.isEmpty && lk.contains('nick')) {
            nick = safeDecodeCookieValue(v);
          }
        }
      }
      return (userId: uid.trim(), token: token.trim(), nickname: nick.trim());
    }

    if (platformId == 'qqmusic') {
      String rawUin =
          map['uin'] ?? map['p_uin'] ?? map['o_uin'] ?? map['wxuin'] ?? '';
      rawUin = rawUin.replaceFirst(RegExp(r'^[oO]0*'), '').trim();
      final token =
          map['qm_keyst'] ??
          map['qqmusic_key'] ??
          map['p_skey'] ??
          map['skey'] ??
          '';
      return (userId: rawUin, token: token.trim(), nickname: '');
    }

    if (platformId == 'netease') {
      final token = map['MUSIC_U'] ?? '';
      return (userId: '', token: token.trim(), nickname: '');
    }

    if (platformId == 'kuwo') {
      String uid = map['loginUid'] ?? map['userid'] ?? map['uid'] ?? '';
      String token =
          map['loginSid'] ??
          map['sid'] ??
          map['kw_token'] ??
          map['websid'] ??
          map['t3kwid'] ??
          '';
      String nick = safeDecodeCookieValue(
        map['uname3'] ?? map['nickname'] ?? '',
      );
      for (final entry in storage.entries) {
        final lk = entry.key.toLowerCase();
        final v = entry.value?.toString().trim() ?? '';
        if (v.isEmpty) continue;
        if (v.startsWith('{')) {
          try {
            final obj = jsonDecode(v);
            if (obj is Map) {
              uid = uid.isNotEmpty
                  ? uid
                  : (obj['userid'] ?? obj['uid'] ?? '').toString();
              token = token.isNotEmpty
                  ? token
                  : (obj['token'] ?? obj['websid'] ?? '').toString();
              nick = nick.isNotEmpty
                  ? nick
                  : (obj['nickname'] ?? obj['uname'] ?? '').toString();
            }
          } catch (_) {}
        } else {
          if (uid.isEmpty && (lk == 'userid' || lk == 'uid')) uid = v;
          if (token.isEmpty && (lk.contains('token') || lk == 'websid')) {
            token = v;
          }
          if (nick.isEmpty && lk.contains('nick')) nick = v;
        }
      }
      return (userId: uid.trim(), token: token.trim(), nickname: nick.trim());
    }

    if (platformId == 'qishui') {
      String uid = map['uid_tt'] ?? map['uid_tt_ss'] ?? map['user_id'] ?? '';
      String token =
          map['sessionid'] ??
          map['sessionid_ss'] ??
          map['sid_tt'] ??
          map['passport_csrf_token'] ??
          '';
      String nick = '';
      for (final entry in storage.entries) {
        final lk = entry.key.toLowerCase();
        final v = entry.value?.toString().trim() ?? '';
        if (v.isEmpty) continue;
        if (v.startsWith('{')) {
          try {
            final obj = jsonDecode(v);
            if (obj is Map) {
              uid = uid.isNotEmpty
                  ? uid
                  : (obj['uid'] ?? obj['user_id'] ?? obj['id'] ?? '')
                        .toString();
              nick = nick.isNotEmpty
                  ? nick
                  : (obj['nickname'] ?? obj['name'] ?? '').toString();
              token = token.isNotEmpty
                  ? token
                  : (obj['sessionid'] ?? obj['token'] ?? '').toString();
            }
          } catch (_) {}
        } else {
          if (uid.isEmpty && (lk == 'uid' || lk == 'user_id')) uid = v;
          if (nick.isEmpty && lk.contains('nick')) nick = v;
        }
      }
      return (userId: uid.trim(), token: token.trim(), nickname: nick.trim());
    }

    return (userId: '', token: '', nickname: '');
  }

  /// 打开 Android 原生 WebView 登录窗口（支持手机号验证码 / 扫码）
  static Future<PlatformWebLoginResult> loginWithWebView(
    ThirdPartyPlatform platform,
  ) async {
    if (!Platform.isAndroid) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '手机号/扫码网页登录仅在 Android 手机端支持',
      );
    }

    final cfg = _loginConfigFor(platform.id);
    if (cfg == null) {
      return PlatformWebLoginResult(
        ok: false,
        message: '${platform.name} 暂未开放账号登录，请使用链接或歌单 ID 导入',
      );
    }

    try {
      final raw = await _channel.invokeMethod<String>('openPlatformWebLogin', {
        'platformId': platform.id,
        'platformName': platform.name,
        'loginUrl': cfg.loginUrl,
        'cookieDomains': cfg.cookieDomains,
        'useDesktopUa': cfg.useDesktopUa,
      });
      if (raw == null || raw.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          cancelled: true,
          message: '已取消登录',
        );
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['cancelled'] == true) {
        return const PlatformWebLoginResult(
          ok: false,
          cancelled: true,
          message: '已取消登录',
        );
      }
      if (decoded['ok'] != true) {
        return PlatformWebLoginResult(
          ok: false,
          message: decoded['error']?.toString() ?? '登录未完成',
        );
      }

      final cookie = (decoded['cookie'] ?? '').toString().trim();
      final extraJson = (decoded['extraJson'] ?? '{}').toString();
      ({String userId, String token, String nickname}) creds = (
        userId: '',
        token: '',
        nickname: '',
      );
      try {
        creds = extractSessionCredentials(
          platformId: platform.id,
          cookie: cookie,
          extraJson: extraJson,
        );
      } catch (_) {}

      if (cookie.isEmpty && creds.token.isEmpty) {
        return const PlatformWebLoginResult(
          ok: false,
          message: '未检测到有效登录态 Cookie，请确认已在页面中完成登录后再点击「提取凭证」',
        );
      }

      return PlatformWebLoginResult(
        ok: true,
        cookie: cookie,
        userId: creds.userId,
        token: creds.token,
        nickname: creds.nickname,
        message: '登录成功，正在拉取账号歌单与记录...',
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: '登录凭证处理失败：$e');
    }
  }

  /// 对齐酷狗 Android 客户端（v22009）网关请求头
  static Map<String, String> _kugouGatewayHeaders({
    String dfid = '-',
    String mid = '',
    Object? clienttime,
    String cookie = '',
    String userId = '',
    String xRouter = '',
    String clientVer = '22009',
    String? userAgent,
    Map<String, String>? extra,
  }) => {
    'User-Agent':
        userAgent ?? 'Android16-AndroidPhone-$clientVer-14-0-CloudList-wifi',
    'dfid': dfid.isEmpty ? '-' : dfid,
    if (mid.isNotEmpty) 'mid': mid,
    if (clienttime != null) 'clienttime': '$clienttime',
    if (cookie.isNotEmpty) 'Cookie': cookie,
    if (userId.isNotEmpty) 'userid': userId,
    if (userId.isNotEmpty) 'KG-FAKE': userId,
    if (xRouter.isNotEmpty) 'x-router': xRouter,
    'clientver': clientVer,
    'kg-rc': '1',
    'kg-thash': '5d816a0',
    'kg-rec': '1',
    'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
    ...?extra,
  };

  static final Map<String, ({String dfid, String mid})> _kugouDeviceCache = {};

  /// 向酷狗移动端设备风控接口注册设备，换取真实有效的 dfid（与 mid 绑定，降低扫码/短信/歌单风控）
  static Future<({String dfid, String mid})> registerKugouDevice({
    bool isLite = false,
  }) async {
    final appId = isLite ? '3116' : '1005';
    final cached = _kugouDeviceCache[appId];
    if (cached != null && cached.dfid.isNotEmpty && cached.dfid != '-') {
      return cached;
    }
    String mid = '';
    try {
      final sp = await SharedPreferences.getInstance();
      mid = sp.getString('kg_dev_mid_$appId') ?? '';
      if (mid.length < 16) {
        mid = _randomHex(32);
        await sp.setString('kg_dev_mid_$appId', mid);
      }
    } catch (_) {
      mid = _randomHex(32);
    }
    final clientVer = isLite ? '11440' : '20489';
    final clientTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final params = <String, String>{
      'appid': appId,
      'clientver': clientVer,
      'clienttime': '$clientTime',
      'mid': mid,
      'uuid': '-',
      'dfid': '-',
      'platid': '4',
      'userid': '0',
    };
    final rawPayload = jsonEncode({
      'mid': mid,
      'uuid': '-',
      'appid': appId,
      'userid': '0',
    });
    final body = base64Encode(utf8.encode(rawPayload));
    final sig = PlatformPlaylistImporter.signKugouParams(
      params,
      body: body,
      isLite: isLite,
    );
    final qs = params.entries
        .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    try {
      final txt = await _httpPostJsonStr(
        _https(
          'userservice.kugou.com/risk/v1/r_register_dev?$qs&signature=$sig',
        ),
        body,
        headers: _kugouGatewayHeaders(
          mid: mid,
          clienttime: clientTime,
          clientVer: clientVer,
        ),
      );
      final decoded = jsonDecode(txt) as Map?;
      final dfid = (decoded?['data']?['dfid'] ?? '').toString().trim();
      if (dfid.isNotEmpty && dfid != '-') {
        final pair = (dfid: dfid, mid: mid);
        _kugouDeviceCache[appId] = pair;
        return pair;
      }
    } catch (_) {}
    return (dfid: '-', mid: mid);
  }

  /// 酷狗客户端原生扫码：生成官方登录二维码（支持标准版 appid=1005 与概念版 appid=3116）
  static Future<KugouQrCodeSession> createKugouQrCode({
    bool isLite = false,
  }) async {
    try {
      final dev = await registerKugouDevice(isLite: isLite);
      final targetAppId = isLite ? '3116' : '1005';
      final clientVer = isLite ? '11440' : '20489';
      final clientTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final params = <String, String>{
        'appid': targetAppId,
        'type': '1',
        'plat': '4',
        'qrcode_txt':
            '${_https('h5.kugou.com/apps/loginQRCode/html/index.html')}?appid=$targetAppId&',
        'srcappid': '2919',
        'clientver': clientVer,
        'clienttime': '$clientTime',
        'mid': dev.mid,
        'uuid': '-',
        'dfid': dev.dfid,
      };
      final sig = PlatformPlaylistImporter.signKugouParams(
        params,
        isLite: isLite,
      );
      final qs = params.entries
          .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final txt = await _httpGetUtf8(
        _https('login-user.kugou.com/v2/qrcode?$qs&signature=$sig'),
        headers: {'Referer': _https('www.kugou.com/')},
      );
      final parsed = parseKugouQrCreateJson(jsonDecode(txt));
      return KugouQrCodeSession(
        ok: parsed.ok,
        qrKey: parsed.qrKey,
        qrImageBase64: parsed.qrImageBase64,
        qrUrl: parsed.qrUrl,
        dfid: dev.dfid,
        mid: dev.mid,
        message: parsed.message,
      );
    } catch (e) {
      return KugouQrCodeSession(ok: false, message: '生成酷狗二维码异常：$e');
    }
  }

  /// 纯解析酷狗 /v2/qrcode 响应（便于单元测试）
  static KugouQrCodeSession parseKugouQrCreateJson(Object? decoded) {
    if (decoded is! Map) {
      return const KugouQrCodeSession(ok: false, message: '酷狗二维码响应格式无效');
    }
    final data = decoded['data'] is Map ? decoded['data'] as Map : const {};
    final qrKey = (data['qrcode'] ?? '').toString().trim();
    final qrImg = (data['qrcode_img'] ?? '').toString().trim();
    if (qrKey.isEmpty) {
      return KugouQrCodeSession(
        ok: false,
        message: (decoded['error'] ?? decoded['message'] ?? '获取二维码失败')
            .toString(),
      );
    }
    return KugouQrCodeSession(
      ok: true,
      qrKey: qrKey,
      qrImageBase64: qrImg,
      qrUrl:
          '${_https('h5.kugou.com/apps/loginQRCode/html/index.html')}?qrcode=$qrKey',
      message: '二维码已生成，请使用酷狗音乐 App 扫码',
    );
  }

  /// 酷狗客户端原生扫码：轮询扫码状态（支持标准版 1005 / 概念版 3116）
  static Future<KugouQrCheckResult> checkKugouQrCode(
    String qrKey, {
    bool isLite = false,
    String dfid = '-',
    String mid = '',
  }) async {
    try {
      final targetAppId = isLite ? '3116' : '1005';
      final clientVer = isLite ? '11440' : '20489';
      final clientTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final params = <String, String>{
        'plat': '4',
        'appid': targetAppId,
        'srcappid': '2919',
        'qrcode': qrKey,
        'clientver': clientVer,
        'clienttime': '$clientTime',
        'mid': mid.isEmpty ? _randomHex(32) : mid,
        'uuid': '-',
        'dfid': dfid.isEmpty ? '-' : dfid,
      };
      final sig = PlatformPlaylistImporter.signKugouParams(
        params,
        isLite: isLite,
      );
      final qs = params.entries
          .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final txt = await _httpGetUtf8(
        _https(
          'login-user.kugou.com/v2/get_userinfo_qrcode?$qs&signature=$sig',
        ),
        headers: {'Referer': _https('www.kugou.com/')},
      );
      return parseKugouQrCheckJson(jsonDecode(txt));
    } catch (e) {
      return KugouQrCheckResult(status: 1, message: '轮询二维码状态异常：$e');
    }
  }

  /// 纯解析酷狗 /v2/get_userinfo_qrcode 轮询响应（便于单元测试）
  static KugouQrCheckResult parseKugouQrCheckJson(Object? decoded) {
    if (decoded is! Map) {
      return const KugouQrCheckResult(status: 0, message: '二维码状态解析失败');
    }
    final data = decoded['data'] is Map ? decoded['data'] as Map : const {};
    final status = _safeInt(data['status'], fallback: 0);
    final nick = (data['nickname'] ?? '').toString().trim();
    final uid = (data['userid'] ?? '').toString().trim();
    final token = (data['token'] ?? '').toString().trim();
    final msg = switch (status) {
      0 => '二维码已过期，请刷新重试',
      1 => '等待扫码...',
      2 => nick.isNotEmpty ? '已扫码（$nick），请在手机上点击确认登录' : '已扫码，请在手机上点击确认登录',
      4 => '扫码登录成功',
      _ => (decoded['error'] ?? '等待确认').toString(),
    };
    return KugouQrCheckResult(
      status: status,
      userId: uid,
      token: token,
      nickname: nick,
      message: msg,
    );
  }

  /// 酷狗客户端原生手机号登录（步骤 1：发送短信验证码，支持标准版 1005 与概念版 3116）
  static Future<({bool ok, String message})> sendKugouSmsCode(
    String mobile, {
    bool isLite = false,
  }) async {
    final phone = mobile.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      return (ok: false, message: '请输入正确的 11 位中国大陆手机号');
    }
    try {
      final dev = await registerKugouDevice(isLite: isLite);
      final appId = isLite ? '3116' : '1005';
      final clientVer = isLite ? '11440' : '20489';
      final clientTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final params = <String, String>{
        'appid': appId,
        'clientver': clientVer,
        'clienttime': '$clientTime',
        'mid': dev.mid,
        'uuid': '-',
        'dfid': dev.dfid,
      };
      final body = jsonEncode({'businessid': 5, 'mobile': phone, 'plat': 3});
      final sig = PlatformPlaylistImporter.signKugouParams(
        params,
        body: body,
        isLite: isLite,
      );
      final qs = params.entries
          .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final txt = await _httpPostJsonStr(
        _https('gateway.kugou.com/v7/send_mobile_code?$qs&signature=$sig'),
        body,
        headers: _kugouGatewayHeaders(
          dfid: dev.dfid,
          mid: dev.mid,
          clienttime: clientTime,
          clientVer: clientVer,
          xRouter: 'login.user.kugou.com',
        ),
      );
      final decoded = jsonDecode(txt) as Map?;
      final status = _safeInt(decoded?['status'], fallback: 0);
      final errCode = _safeInt(
        decoded?['error_code'],
        fallback: _safeInt(decoded?['err_code'], fallback: -1),
      );
      if (status == 1 && errCode == 0) {
        return (
          ok: true,
          message: '短信验证码已发送（${isLite ? '概念版 3116' : '标准版 1005'}），请查收',
        );
      }
      if (errCode == 20028) {
        return (
          ok: false,
          message: '酷狗触发安全滑块风控 (20028)，建议使用上方「Root 一键获取」或下方粘贴移动端凭证',
        );
      }
      final errMsg = (decoded?['data'] ?? decoded?['error'] ?? '').toString();
      return (
        ok: false,
        message:
            '验证码发送失败 (err=$errCode${errMsg.isNotEmpty ? ' $errMsg' : ''})，可使用「Root 一键获取」或粘贴移动端凭证',
      );
    } catch (e) {
      return (ok: false, message: '发送酷狗验证码异常：$e');
    }
  }

  static String _randomAlphaNumLower(int length) {
    const chars = '0123456789abcdefghijklmnopqrstuvwxyz';
    final rng = Random.secure();
    return List.generate(
      length,
      (_) => chars[rng.nextInt(chars.length)],
    ).join();
  }

  /// 酷狗客户端原生手机号登录（步骤 2：AES-256-CBC + RSA-1024 加密提交，支持标准版 1005 与概念版 3116）
  static Future<PlatformWebLoginResult> loginKugouWithSmsCode({
    required String mobile,
    required String code,
    bool isLite = false,
  }) async {
    final phone = mobile.trim();
    final sms = code.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone) || sms.length < 4) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '请输入正确的手机号和短信验证码',
      );
    }
    try {
      final dev = await registerKugouDevice(isLite: isLite);
      final appId = isLite ? '3116' : '1005';
      final clientVer = isLite ? '11440' : '20489';
      final dateTimeMs = DateTime.now().millisecondsSinceEpoch;
      final clientTime = dateTimeMs ~/ 1000;
      final seed = _randomAlphaNumLower(16);
      final aesKey = PlatformPlaylistImporter.computeMd5Hex(seed);
      final aesIv = aesKey.substring(16);

      final encryptedParams = KugouCrypto.aes256CbcEncryptHex(
        jsonEncode({'mobile': phone, 'code': sms}),
        aesKey,
        aesIv,
      );
      final pkUpper = KugouCrypto.rsaRawEncryptUpperHex(
        jsonEncode({'clienttime_ms': dateTimeMs, 'key': seed}),
        isLite: isLite,
      );
      final paramsKey = KugouCrypto.signParamsKey(
        dateTimeMs,
        isLite: isLite,
        appId: appId,
        clientVer: clientVer,
      );

      final maskedMobile =
          '${phone.substring(0, 2)}*****${phone.substring(10, 11)}';
      final bodyMap = <String, dynamic>{
        'plat': 1,
        'support_multi': 1,
        't1': isLite ? KugouCrypto.encryptLiteT1(dateTimeMs) : 0,
        't2': isLite ? KugouCrypto.encryptLiteT2(dateTimeMs) : 0,
        'clienttime_ms': dateTimeMs,
        'mobile': maskedMobile,
        'key': paramsKey,
        'pk': pkUpper,
        'params': encryptedParams,
        if (isLite) 'dfid': dev.dfid,
        if (isLite) 'dev': 'XIANGYUE01',
        if (isLite) 'gitversion': '5f0b7c4',
        if (!isLite) 't3': 'MCwwLDAsMCwwLDAsMCwwLDA=',
      };
      final body = jsonEncode(bodyMap);
      final params = <String, String>{
        'dfid': dev.dfid,
        'mid': dev.mid,
        'uuid': '-',
        'appid': appId,
        'clientver': clientVer,
        'clienttime': '$clientTime',
      };
      final sig = PlatformPlaylistImporter.signKugouParams(
        params,
        body: body,
        isLite: isLite,
      );
      final qs = params.entries
          .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final txt = await _httpPostJsonStr(
        _https(
          'loginserviceretry.kugou.com/v7/login_by_verifycode?$qs&signature=$sig',
        ),
        body,
        headers: _kugouGatewayHeaders(
          dfid: dev.dfid,
          mid: dev.mid,
          clienttime: clientTime,
          clientVer: clientVer,
          userAgent: 'Android16-1070-11440-130-0-LOGIN-wifi',
          extra: const {'support-calm': '1'},
        ),
      );
      final decoded = jsonDecode(txt) as Map?;
      final status = _safeInt(decoded?['status'], fallback: 0);
      final errCode = _safeInt(
        decoded?['error_code'],
        fallback: _safeInt(decoded?['err_code'], fallback: -1),
      );
      if (status == 1 && decoded?['data'] is Map) {
        final data = Map<String, dynamic>.from(decoded!['data'] as Map);
        String uid = (data['userid'] ?? '').toString().trim();
        String token = (data['token'] ?? '').toString().trim();
        String nick = (data['nickname'] ?? data['username'] ?? '')
            .toString()
            .trim();
        final secuHex = (data['secu_params'] ?? '').toString().trim();
        if (secuHex.length >= 32) {
          try {
            final decrypted = KugouCrypto.aes256CbcDecryptUtf8(
              secuHex,
              aesKey,
              aesIv,
            ).trim();
            if (decrypted.startsWith('{')) {
              final secObj = jsonDecode(decrypted);
              if (secObj is Map) {
                if (token.isEmpty) {
                  token = (secObj['token'] ?? '').toString().trim();
                }
                if (uid.isEmpty || uid == '0') {
                  uid = (secObj['userid'] ?? '').toString().trim();
                }
                if (nick.isEmpty) {
                  nick = (secObj['nickname'] ?? '').toString().trim();
                }
              }
            } else if (token.isEmpty && decrypted.isNotEmpty) {
              token = decrypted;
            }
          } catch (_) {}
        }
        if (uid.isNotEmpty && uid != '0' && token.isNotEmpty) {
          return buildManualMobileSession(
            platformId: 'kugou',
            rawCredential: jsonEncode({
              'userid': uid,
              'token': token,
              'nickname': nick,
              'appid': appId,
              'dfid': dev.dfid,
              'mid': dev.mid,
              'clientver': clientVer,
            }),
            userId: uid,
            appId: appId,
          );
        }
      }
      if (errCode == 20028) {
        return const PlatformWebLoginResult(
          ok: false,
          message: '酷狗手机号登录触发安全风控 (20028)，建议使用上方「Root 一键获取」或粘贴移动端凭证',
        );
      }
      final errMsg = (decoded?['error'] ?? decoded?['data'] ?? '').toString();
      return PlatformWebLoginResult(
        ok: false,
        message:
            '酷狗手机号登录失败 (err=$errCode${errMsg.isNotEmpty ? ' $errMsg' : ''})',
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: '酷狗手机号登录异常：$e');
    }
  }

  /// 网易云官方纯自实现登录链路：发送短信验证码（支持 URS 411 上行短信）
  static Future<NetEaseSmsSendResult> sendNetEaseSmsCode(String mobile) async {
    if (mobile.trim().isEmpty) {
      return const NetEaseSmsSendResult(ok: false, message: '请输入手机号');
    }
    try {
      final raw = await _channel.invokeMethod<String>(
        'neteaseOfficialSendSms',
        <String, dynamic>{'mobile': mobile.trim()},
      );
      final map = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
      final needUplink = map['needUplinkSms'] == true;
      return NetEaseSmsSendResult(
        ok: map['ok'] == true,
        message: (map['message'] ?? '').toString(),
        needUplinkSms: needUplink,
        smsNumber: (map['smsNumber'] ?? '').toString(),
        smsContent: (map['smsContent'] ?? '').toString(),
      );
    } on PlatformException catch (e) {
      return NetEaseSmsSendResult(
        ok: false,
        message: '调用官方登录桥失败：${e.message ?? e.code}',
      );
    } catch (e) {
      return NetEaseSmsSendResult(ok: false, message: '官方发码请求异常：$e');
    }
  }

  /// 网易云官方纯自实现登录链路：拉起系统短信 App 发送上行短信
  static Future<({bool ok, String message})> openNetEaseSmsUnlock({
    required String smsNumber,
    required String smsContent,
  }) async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'neteaseOfficialOpenUplink',
        <String, dynamic>{'smsNumber': smsNumber, 'smsContent': smsContent},
      );
      final map = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        message:
            (map['message'] ??
                    (map['ok'] == true ? '已打开短信应用，请点击发送后返回重试' : '打开短信应用失败'))
                .toString(),
      );
    } catch (e) {
      return (ok: false, message: '打开短信应用异常：$e');
    }
  }

  /// 网易云官方纯自实现登录链路：验证码 / 上行回执 / 二次放号 / 密保问答登录
  static Future<PlatformWebLoginResult> loginNetEaseWithSmsCode({
    required String mobile,
    required String code,
    String extraStep = '',
    String answer = '',
  }) async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'neteaseOfficialLogin',
        <String, dynamic>{
          'mobile': mobile.trim(),
          'code': code.trim(),
          'extraStep': extraStep,
          'answer': answer.trim(),
        },
      );
      final map = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
      final ok = map['ok'] == true;
      final rawCookie = (map['cookie'] ?? '').toString();
      return PlatformWebLoginResult(
        ok: ok,
        cancelled: map['cancelled'] == true,
        cookie: ok && rawCookie.isNotEmpty
            ? ensureNetEaseMobileCookie(rawCookie)
            : '',
        userId: (map['userId'] ?? '').toString(),
        token: (map['token'] ?? '').toString(),
        nickname: (map['nickname'] ?? '').toString(),
        message: (map['message'] ?? '').toString(),
        extraStep: (map['extraStep'] ?? '').toString(),
        stepData: (map['stepData'] ?? '').toString(),
        questionText: (map['questionText'] ?? '').toString(),
        smsNumber: (map['smsNumber'] ?? '').toString(),
        smsContent: (map['smsContent'] ?? '').toString(),
        needUplinkSms: map['needUplinkSms'] == true,
      );
    } on PlatformException catch (e) {
      return PlatformWebLoginResult(
        ok: false,
        message: '调用官方登录接口失败：${e.message ?? e.code}',
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: '官方登录请求异常：$e');
    }
  }

  // QQ 音乐官方登录服务（music.login.LoginServer）：SendPhoneAuthCode / Login
  // 触发腾讯安全验证时返回 code=20276 + securityURL，需要先过滑块再原样重发。
  static const String _qqMusicUa =
      'Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36';

  static Map<String, dynamic>? _qqCommCache;

  static Future<Map<String, dynamic>> _qqComm() async {
    final cached = _qqCommCache;
    if (cached != null) return Map<String, dynamic>.from(cached);
    String udid = '';
    String qimei = '';
    String mvalue = '';
    String uid = '';
    String sid = '';
    try {
      final sp = await SharedPreferences.getInstance();
      udid = sp.getString('qq_dev_udid') ?? '';
      qimei = sp.getString('qq_dev_qimei') ?? '';
      mvalue = sp.getString('qq_dev_mvalue') ?? '';
      uid = sp.getString('qq_anon_uid') ?? '';
      sid = sp.getString('qq_anon_sid') ?? '';
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(udid)) {
        udid = _randomHex(32);
        await sp.setString('qq_dev_udid', udid);
      }
      if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(qimei)) {
        qimei = _randomHex(40);
        await sp.setString('qq_dev_qimei', qimei);
      }
      if (mvalue.isEmpty) {
        final raw = List<int>.generate(16, (_) => Random.secure().nextInt(256));
        mvalue = base64Encode(raw);
        await sp.setString('qq_dev_mvalue', mvalue);
      }
      if (!RegExp(r'^\d{10}$').hasMatch(uid)) {
        uid = '${Random.secure().nextInt(9) + 1}${_randomDigits(9)}';
        await sp.setString('qq_anon_uid', uid);
      }
      if (sid.isEmpty) {
        sid = '${DateTime.now().millisecondsSinceEpoch}UnknownUserId';
        await sp.setString('qq_anon_sid', sid);
      }
    } catch (_) {
      if (udid.length != 32) udid = _randomHex(32);
      if (qimei.length != 40) qimei = _randomHex(40);
      if (mvalue.isEmpty) {
        mvalue = base64Encode(List<int>.generate(16, (_) => 7));
      }
      if (uid.length != 10) {
        uid = '${Random.secure().nextInt(9) + 1}${_randomDigits(9)}';
      }
      if (sid.isEmpty) {
        sid = '${DateTime.now().millisecondsSinceEpoch}UnknownUserId';
      }
    }
    final comm = <String, dynamic>{
      'ct': '11',
      'cv': '21000708',
      'v': '21000708',
      'format': 'json',
      'inCharset': 'utf-8',
      'outCharset': 'utf-8',
      'chid': '73387',
      'os_ver': '16',
      'phonetype': 'NX809J',
      'OpenUDID': udid,
      'udid': udid,
      'aid': '2ce131a909da4066',
      'QIMEI36': qimei,
      'tmeAppID': 'qqmusic',
      'modeSwitch': '6',
      'teenMode': '0',
      'ui_mode': '1',
      'M-Value': mvalue,
      'tmeLoginType': '0',
      'tmeLoginMethod': '3',
      'uid': uid,
      'sid': sid,
      'wid': uid,
      'nettype': '1030',
      'devicelevel': '0',
      'newdevicelevel': '0',
      'deviceScore': '0.0',
    };
    _qqCommCache = comm;
    return Map<String, dynamic>.from(comm);
  }

  static Future<
    ({int code, Map<String, dynamic>? data, String msg, String securityUrl})
  >
  _qqLoginServerCall(String method, Map<String, dynamic> param) async {
    final comm = await _qqComm();
    final body = jsonEncode(<String, dynamic>{
      'comm': comm,
      'req': <String, dynamic>{
        'module': 'music.login.LoginServer',
        'method': method,
        'param': param,
      },
    });
    final txt = await _httpPostJsonStr(
      _https('u.y.qq.com/cgi-bin/musicu.fcg'),
      body,
      headers: <String, String>{
        'Referer': _https('y.qq.com/'),
        'Origin': _https('y.qq.com'),
        'User-Agent': _qqMusicUa,
      },
    );
    final decoded = jsonDecode(txt) as Map?;
    final node =
        (decoded?['req'] ??
                decoded?['music.login.LoginServer.$method'] ??
                decoded?['music.login.LoginServer'])
            as Map?;
    final data = node?['data'] as Map?;
    final code = _safeInt(
      node?['code'],
      fallback: _safeInt(
        data?['code'],
        fallback: _safeInt(decoded?['code'], fallback: -1),
      ),
    );
    final msg =
        (data?['errMsg'] ??
                data?['msg'] ??
                node?['msg'] ??
                decoded?['msg'] ??
                '')
            .toString()
            .trim();
    final secUrl = (data?['securityURL'] ?? node?['securityURL'] ?? '')
        .toString()
        .trim();
    return (
      code: code,
      data: data == null ? null : Map<String, dynamic>.from(data),
      msg: msg,
      securityUrl: secUrl,
    );
  }

  /// 唤起原生滑块窗口（QqCaptchaActivity），返回是否已通过验证
  static Future<bool> _openQqCaptchaSlider(String url) async {
    if (!Platform.isAndroid) return false;
    try {
      final raw = await _channel.invokeMethod<String>('openQqCaptcha', {
        'url': url,
      });
      if (raw == null || raw.isEmpty) return false;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// QQ 音乐官方协议：发送手机短信验证码（遇到 20276 自动唤起滑块并在通过后重发）
  static Future<({bool ok, String message})> sendQqSmsCode(
    String mobile,
  ) async {
    final phone = mobile.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      return (ok: false, message: '请输入正确的 11 位中国大陆手机号');
    }
    try {
      for (int attempt = 0; attempt <= 2; attempt++) {
        final r = await _qqLoginServerCall(
          'SendPhoneAuthCode',
          <String, dynamic>{
            'tmeAppid': 'qqmusic',
            'phoneNo': phone,
            'areaCode': '86',
          },
        );
        if (r.code == 0) {
          return (ok: true, message: 'QQ 音乐短信验证码已发送，请查收（6 位）');
        }
        if (r.code == 20276) {
          if (r.securityUrl.isEmpty) {
            return (
              ok: false,
              message: 'QQ 音乐短信发送需要安全验证，但未获取到验证地址，请稍后重试或使用「Root 一键获取」',
            );
          }
          if (attempt >= 2) {
            return (ok: false, message: 'QQ 音乐安全验证未通过，短信未能发送，请重新点击发送并完成滑块');
          }
          final passed = await _openQqCaptchaSlider(r.securityUrl);
          if (!passed) {
            return (ok: false, message: '已取消 QQ 音乐安全验证（滑块），短信未发送');
          }
          await Future<void>.delayed(const Duration(milliseconds: 800));
          continue;
        }
        return (
          ok: false,
          message:
              'QQ 音乐短信发送失败 (code=${r.code}${r.msg.isNotEmpty ? ' ${r.msg}' : ''})',
        );
      }
      return (ok: false, message: 'QQ 音乐短信发送失败，请稍后重试');
    } catch (e) {
      return (ok: false, message: '发送 QQ 音乐验证码异常：$e');
    }
  }

  /// QQ 音乐官方协议：手机号 + 短信验证码登录
  static Future<PlatformWebLoginResult> loginQqWithSmsCode({
    required String mobile,
    required String code,
  }) async {
    final phone = mobile.trim();
    final sms = code.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone) || sms.length < 4) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '请输入正确的手机号和短信验证码',
      );
    }
    try {
      final r = await _qqLoginServerCall('Login', <String, dynamic>{
        'code': sms,
        'phoneNo': phone,
        'loginMode': 1,
      });
      final data = r.data;
      final uin =
          (data?['musicid'] ?? data?['str_musicid'] ?? data?['uin'] ?? '')
              .toString()
              .trim();
      final key =
          (data?['musickey'] ?? data?['qm_keyst'] ?? data?['qqmusic_key'] ?? '')
              .toString()
              .trim();
      final nick = (data?['nick'] ?? data?['nickname'] ?? '').toString().trim();
      if (r.code == 0 && uin.isNotEmpty && uin != '0' && key.isNotEmpty) {
        final cookie = 'uin=$uin; qm_keyst=$key; qqmusic_key=$key';
        return PlatformWebLoginResult(
          ok: true,
          cookie: cookie,
          userId: uin,
          token: key,
          nickname: nick,
          message: 'QQ 音乐手机号验证码登录成功',
        );
      }
      if (r.code == 20276) {
        return const PlatformWebLoginResult(
          ok: false,
          message: 'QQ 音乐登录需要安全验证，请重新发送验证码并完成滑块后再登录',
        );
      }
      return PlatformWebLoginResult(
        ok: false,
        message:
            'QQ 音乐验证码登录失败 (code=${r.code}${r.msg.isNotEmpty ? ' ${r.msg}' : ''})',
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: 'QQ 音乐手机号登录异常：$e');
    }
  }

  static String _randomDigits(int count) {
    final rng = Random.secure();
    return List.generate(count, (_) => rng.nextInt(10)).join();
  }

  static String _randomHex(int count) {
    const chars = '0123456789abcdef';
    final rng = Random.secure();
    return List.generate(count, (_) => chars[rng.nextInt(16)]).join();
  }

  static String _md5Upper(String s) =>
      PlatformPlaylistImporter.computeMd5Hex(s).toUpperCase();

  static ({String devId, String user})? _kuwoSmsDeviceCache;

  static Future<({String devId, String user})> _kuwoSmsDevice() async {
    final cached = _kuwoSmsDeviceCache;
    if (cached != null) return cached;
    String devId = '';
    String user = '';
    try {
      final sp = await SharedPreferences.getInstance();
      devId = sp.getString('kw_sms_dev_id') ?? '';
      user = sp.getString('kw_sms_user') ?? '';
      if (!RegExp(r'^\d{10}$').hasMatch(devId)) {
        devId = '${Random.secure().nextInt(9) + 1}${_randomDigits(9)}';
        await sp.setString('kw_sms_dev_id', devId);
      }
      if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(user)) {
        user = _randomHex(16);
        await sp.setString('kw_sms_user', user);
      }
    } catch (_) {
      if (!RegExp(r'^\d{10}$').hasMatch(devId)) {
        devId = '${Random.secure().nextInt(9) + 1}${_randomDigits(9)}';
      }
      if (user.length != 16) user = _randomHex(16);
    }
    return _kuwoSmsDeviceCache = (devId: devId, user: user);
  }

  static String _kuwoSmsSecret(String phone, String type, String tmMs) {
    final inner =
        '${_md5Upper('imbadboy@!153')}${_md5Upper('$phone$type$tmMs')}';
    return _md5Upper(inner);
  }

  static Future<Map<String, dynamic>> _kuwoEncryptedGet(
    String endpoint,
    String plainQuery,
    String sx,
  ) async {
    final encBytes = PlatformLoginCrypto.kuwoEncrypt(utf8.encode(plainQuery));
    final qParam = Uri.encodeComponent(base64Encode(encBytes));
    final raw = await _httpGetRawBytes(
      'http://ar.i.kuwo.cn/US_NEW/kuwo/$endpoint?f=ar&q=$qParam',
      headers: {
        'User-Agent': 'Dalvik/2.1.0 (Linux; U; Android 16; NX809J Build/BP2A.250605.031.A3)',
      },
    );
    final bodyText = utf8.decode(raw, allowMalformed: true).trim();
    String jsonText;
    if (bodyText.startsWith('{')) {
      jsonText = bodyText;
    } else {
      final b64 = bodyText.replaceAll(RegExp(r'\s+'), '');
      final plainBytes = PlatformLoginCrypto.kuwoDecrypt(base64Decode(b64), sx);
      jsonText = utf8
          .decode(
            PlatformLoginCrypto.stripTrailingNuls(plainBytes),
            allowMalformed: true,
          )
          .trim();
    }
    final decoded = jsonDecode(jsonText);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const FormatException('酷我服务端返回了无法解析的数据');
  }

  static String _kuwoSmsTmKey(String phone) => 'kw_sms_tm_$phone';

  static Future<void> _kuwoRememberSmsTm(String phone, String tm) async {
    if (tm.isEmpty) return;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kuwoSmsTmKey(phone), tm);
    } catch (_) {}
  }

  static Future<String> _kuwoRememberedSmsTm(String phone) async {
    try {
      final sp = await SharedPreferences.getInstance();
      return (sp.getString(_kuwoSmsTmKey(phone)) ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  /// 酷我音乐移动端协议：发送短信验证码
  static Future<({bool ok, String message})> sendKuwoSmsCode(
    String mobile,
  ) async {
    final phone = mobile.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      return (ok: false, message: '请输入正确的 11 位中国大陆手机号');
    }
    try {
      final dev = await _kuwoSmsDevice();
      try {
        final sxProbe = _randomDigits(8);
        await _kuwoEncryptedGet(
          'checkLoginType',
          'dev_id=${dev.devId}&user=${dev.user}&dev_name=kwplayer_ar_12.2.8.0'
              '&src=kwplayer_ar_12.2.8.0_40.apk&urlencode=1&devResolution=1080*2400'
              '&devType=NX809J&sx=$sxProbe&from=android&version=12.2.8.0',
          sxProbe,
        );
      } catch (_) {}
      const type = '4';
      final tm = '${DateTime.now().millisecondsSinceEpoch}';
      final sx = _randomDigits(8);
      final secret = _kuwoSmsSecret(phone, type, tm);
      final plainQuery =
          'mobile=$phone&type=$type&tm=$tm&secret=$secret'
          '&src=kwplayer_ar_12.2.8.0_40.apk&version=12.2.8.0'
          '&dev_id=${dev.devId}&user=${dev.user}&dev_name=kwplayer_ar_12.2.8.0'
          '&devType=NX809J&sx=$sx&from=android&devResolution=1080*2400';
      final decoded = await _kuwoEncryptedGet('send_sms', plainQuery, sx);
      final status = _safeInt(decoded['status'], fallback: -1);
      if (decoded['result'] == 'succ') {
        final srvTm = (decoded['tm'] ?? '').toString().trim();
        await _kuwoRememberSmsTm(phone, srvTm);
        return (ok: true, message: '酷我音乐短信验证码已发送，请查收（5 位）');
      }
      final msg = (decoded['msg'] ?? decoded['message'] ?? '')
          .toString()
          .trim();
      return (
        ok: false,
        message: '酷我短信发送失败 (status=$status${msg.isNotEmpty ? ' $msg' : ''})',
      );
    } catch (e) {
      return (ok: false, message: '发送酷我验证码异常：$e');
    }
  }

  /// 酷我音乐移动端协议：手机号 + 短信验证码登录
  static Future<PlatformWebLoginResult> loginKuwoWithSmsCode({
    required String mobile,
    required String code,
  }) async {
    final phone = mobile.trim();
    final sms = code.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone) || sms.length < 4) {
      return const PlatformWebLoginResult(
        ok: false,
        message: '请输入正确的手机号和短信验证码',
      );
    }
    try {
      final dev = await _kuwoSmsDevice();
      final rememberedTm = await _kuwoRememberedSmsTm(phone);
      final tm = rememberedTm.isNotEmpty
          ? rememberedTm
          : '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
      final sx = _randomDigits(8);
      final devName = Uri.encodeComponent('安卓设备');
      final plainQuery =
          'mobile=$phone&code=$sms&tm=$tm'
          '&src=kwplayer_ar_12.2.8.0_40.apk&version=12.2.8.0'
          '&dev_id=${dev.devId}&dev_name=$devName'
          '&devType=NX809J&sx=$sx&from=android&devResolution=1080*2400';
      final decoded = await _kuwoEncryptedGet('login_sms', plainQuery, sx);
      final userInfo = decoded['userInfo'] as Map?;
      final uid = (decoded['uid'] ?? userInfo?['uid'] ?? '').toString().trim();
      final sid = (decoded['sid'] ?? '').toString().trim();
      final nick = (decoded['nick'] ?? userInfo?['nickName'] ?? '')
          .toString()
          .trim();
      if (decoded['result'] == 'succ' &&
          uid.isNotEmpty &&
          uid != '0' &&
          sid.isNotEmpty) {
        final cookie = StringBuffer(
          'uid=$uid; sid=$sid; loginUid=$uid; loginSid=$sid; websid=$sid',
        );
        if (nick.isNotEmpty) {
          cookie.write('; nickname=${Uri.encodeComponent(nick)}');
        }
        return PlatformWebLoginResult(
          ok: true,
          cookie: cookie.toString(),
          userId: uid,
          token: sid,
          nickname: nick,
          message: '酷我音乐手机号登录成功',
        );
      }
      final status = _safeInt(decoded['status'], fallback: -1);
      final msg = (decoded['msg'] ?? decoded['message'] ?? '')
          .toString()
          .trim();
      return PlatformWebLoginResult(
        ok: false,
        message: '酷我登录失败 (status=$status${msg.isNotEmpty ? ' $msg' : ''})',
      );
    } catch (e) {
      return PlatformWebLoginResult(ok: false, message: '酷我手机号登录异常：$e');
    }
  }

  static Future<({bool ok, String message})> saveQrImageToGallery(
    Uint8List bytes,
  ) async {
    if (!Platform.isAndroid) {
      return (ok: false, message: '仅支持在 Android 手机上保存到相册');
    }
    try {
      final raw = await _channel.invokeMethod<String>('saveImageToGallery', {
        'bytes': bytes,
        'fileName':
            'xiangyue_kugou_qr_${DateTime.now().millisecondsSinceEpoch}.png',
      });
      if (raw == null || raw.isEmpty) {
        return (ok: false, message: '保存相册失败');
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] == true) {
        return (
          ok: true,
          message: decoded['message']?.toString() ?? '已保存到系统相册',
        );
      }
      return (ok: false, message: decoded['error']?.toString() ?? '保存相册失败');
    } catch (e) {
      return (ok: false, message: '保存相册失败：$e');
    }
  }

  /// 退出登录并清理 WebView Cookie
  static Future<void> logout(ThirdPartyPlatform platform) async {
    platform.authCookie = '';
    platform.authUserId = '';
    platform.authToken = '';
    platform.authNickname = '';
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('clearPlatformCookies');
      } catch (_) {}
    }
  }

  static ({String loginUrl, List<String> cookieDomains, bool useDesktopUa})?
  _loginConfigFor(String platformId) {
    return switch (platformId) {
      'netease' => (
        loginUrl: _https('y.music.163.com/m/login'),
        cookieDomains: [_https('music.163.com'), _https('y.music.163.com')],
        useDesktopUa: false,
      ),
      'qqmusic' => (
        loginUrl: _https('y.qq.com/m/'),
        cookieDomains: [
          _https('y.qq.com'),
          _https('c.y.qq.com'),
          _https('u.y.qq.com'),
        ],
        useDesktopUa: false,
      ),
      'kugou' => (
        loginUrl: _https('m.kugou.com/'),
        cookieDomains: [
          _https('m.kugou.com'),
          _https('www.kugou.com'),
          _https('gateway.kugou.com'),
        ],
        useDesktopUa: false,
      ),
      'kuwo' => (
        loginUrl: _https('m.kuwo.cn/'),
        cookieDomains: [
          _https('m.kuwo.cn'),
          _https('www.kuwo.cn'),
          _http('nplserver.kuwo.cn'),
        ],
        useDesktopUa: false,
      ),
      'qishui' => (
        loginUrl: _https('music.douyin.com/qishui'),
        cookieDomains: [
          _https('music.douyin.com'),
          _https('qishui.douyin.com'),
          _https('api.qishui.com'),
          _https('www.douyin.com'),
        ],
        useDesktopUa: false,
      ),
      _ => null,
    };
  }

  /// 拉取已登录账号的「我喜欢 + 最近播放 + 全部歌单」目录总览
  static Future<PlatformAccountOverview?> fetchAccountOverview({
    required String platformId,
    required String cookie,
    String userId = '',
    String token = '',
    AudioQuality defaultQuality = AudioQuality.hiRes,
  }) async {
    switch (platformId) {
      case 'netease':
        return _fetchNetEaseOverview(
          cookie: cookie,
          defaultQuality: defaultQuality,
        );
      case 'qqmusic':
        return _fetchQqOverview(
          cookie: cookie,
          userId: userId,
          defaultQuality: defaultQuality,
        );
      case 'kugou':
        return _fetchKugouOverview(
          cookie: cookie,
          userId: userId,
          token: token,
          defaultQuality: defaultQuality,
        );
      case 'kuwo':
        return _fetchKuwoOverview(
          cookie: cookie,
          userId: userId,
          token: token,
          defaultQuality: defaultQuality,
        );
      case 'qishui':
        return _fetchQishuiOverview(
          cookie: cookie,
          userId: userId,
          token: token,
          defaultQuality: defaultQuality,
        );
      default:
        return null;
    }
  }

  /// 按用户自由勾选的组合（「我喜欢」+「最近播放」+ 多个指定歌单）批量全量拉取曲目
  static Future<AccountBatchImportResult> importSelectedData({
    required ThirdPartyPlatform platform,
    required PlatformAccountOverview overview,
    required AccountImportSelection selection,
    required AudioQuality defaultQuality,
    void Function(String stage, int loaded, int total)? onProgress,
  }) async {
    if (!selection.hasAnySelection) {
      return const AccountBatchImportResult(
        success: false,
        message: '请至少勾选一项要导入的数据（我喜欢 / 最近播放 / 歌单）',
      );
    }

    List<SongInfo> likedSongs = const [];
    List<SongInfo> recentSongs = const [];
    final playlistSongsMap = <String, List<SongInfo>>{};

    List<SongInfo> tagSongs(List<SongInfo> list) => list
        .map(
          (s) => s.copyWith(
            onlineMeta: {...?s.onlineMeta, 'importPlatform': platform.id},
          ),
        )
        .toList();

    // 1. 拉取「我喜欢」
    if (selection.importLiked && overview.likedPlaylist != null) {
      final pl = overview.likedPlaylist!;
      onProgress?.call('正在同步「${pl.name}」', 0, pl.trackCount);
      final fetched = await _fetchRemotePlaylistTracks(
        platformId: platform.id,
        playlist: pl,
        profile: overview.profile,
        defaultQuality: defaultQuality,
        onProgress: (l, t) => onProgress?.call('正在同步「${pl.name}」', l, t),
      );
      likedSongs = tagSongs(fetched);
    }

    // 2. 拉取「最近播放」
    if (selection.importRecent && overview.recentTracks.isNotEmpty) {
      onProgress?.call(
        '正在导入「最近播放」',
        overview.recentTracks.length,
        overview.recentTracks.length,
      );
      recentSongs = tagSongs(overview.recentTracks);
    }

    // 3. 逐个拉取用户勾选的多个歌单（保留各自独立歌单名称）
    for (int i = 0; i < selection.selectedPlaylists.length; i++) {
      final pl = selection.selectedPlaylists[i];
      final stage =
          '正在同步歌单 (${i + 1}/${selection.selectedPlaylists.length})：${pl.name}';
      onProgress?.call(stage, 0, pl.trackCount);
      final fetched = await _fetchRemotePlaylistTracks(
        platformId: platform.id,
        playlist: pl,
        profile: overview.profile,
        defaultQuality: defaultQuality,
        onProgress: (l, t) => onProgress?.call(stage, l, t),
      );
      if (fetched.isNotEmpty) {
        playlistSongsMap[pl.name] = tagSongs(fetched);
      }
    }

    final result = AccountBatchImportResult(
      success:
          likedSongs.isNotEmpty ||
          recentSongs.isNotEmpty ||
          playlistSongsMap.isNotEmpty,
      message: '',
      likedSongs: likedSongs,
      recentSongs: recentSongs,
      playlistSongsMap: playlistSongsMap,
    );

    if (!result.success) {
      return const AccountBatchImportResult(
        success: false,
        message: '所选分类未拉取到有效曲目，请检查登录状态或重新登录后再试',
      );
    }

    final summaryParts = <String>[];
    if (likedSongs.isNotEmpty) summaryParts.add('我喜欢 ${likedSongs.length} 首');
    if (recentSongs.isNotEmpty) {
      summaryParts.add('最近播放 ${recentSongs.length} 首');
    }
    if (playlistSongsMap.isNotEmpty) {
      final plTotal = playlistSongsMap.values.fold<int>(
        0,
        (acc, e) => acc + e.length,
      );
      summaryParts.add('${playlistSongsMap.length} 个歌单共 $plTotal 首');
    }

    return AccountBatchImportResult(
      success: true,
      message:
          '已导入 ${summaryParts.join(' · ')}（去重共 ${result.allUniqueSongs.length} 首）',
      likedSongs: likedSongs,
      recentSongs: recentSongs,
      playlistSongsMap: playlistSongsMap,
    );
  }

  // ===========================================================================
  // 1. 网易云音乐（NetEase）账号总览与分页拉取
  // ===========================================================================
  static Future<PlatformAccountOverview?> _fetchNetEaseOverview({
    required String cookie,
    required AudioQuality defaultQuality,
  }) async {
    final mobileCookie = ensureNetEaseMobileCookie(cookie);
    final headers = {
      'Referer': _https('music.163.com/'),
      'Cookie': mobileCookie,
    };

    String uid = '';
    String nickname = '';
    String avatarUrl = '';
    try {
      final accTxt = await _httpGetUtf8(
        _https('music.163.com/api/nuser/account/get'),
        headers: headers,
      );
      final accJson = jsonDecode(accTxt) as Map<String, dynamic>;
      final profile = accJson['profile'] as Map?;
      final account = accJson['account'] as Map?;
      uid = (profile?['userId'] ?? account?['id'] ?? '').toString();
      nickname = (profile?['nickname'] ?? '').toString();
      avatarUrl = (profile?['avatarUrl'] ?? '').toString();
    } catch (_) {}

    if (uid.isEmpty || uid == '0') return null;

    PlatformRemotePlaylist? liked;
    final playlists = <PlatformRemotePlaylist>[];
    try {
      final plTxt = await _httpGetUtf8(
        _https('music.163.com/api/user/playlist/?offset=0&limit=300&uid=$uid'),
        headers: headers,
      );
      final parsed = parseNetEasePlaylistsJson(jsonDecode(plTxt), uid);
      liked = parsed.liked;
      playlists.addAll(parsed.others);
    } catch (_) {}

    final recentTracks = <SongInfo>[];
    for (final recordType in const [0, 1]) {
      try {
        final recTxt = await _httpGetUtf8(
          _https('music.163.com/api/v1/play/record?uid=$uid&type=$recordType'),
          headers: headers,
        );
        final recJson = jsonDecode(recTxt) as Map<String, dynamic>;
        final rawList =
            (recJson['allData'] ?? recJson['weekData']) as List? ?? const [];
        if (rawList.isNotEmpty) {
          final seen = <String>{};
          for (final entry in rawList) {
            if (entry is! Map) continue;
            final songMap = entry['song'] is Map ? entry['song'] as Map : entry;
            final mapped = _mapNetEaseSingleTrack(songMap, defaultQuality);
            if (mapped != null && seen.add(mapped.id)) {
              recentTracks.add(mapped);
            }
          }
          if (recentTracks.isNotEmpty) break;
        }
      } catch (_) {}
    }

    return PlatformAccountOverview(
      profile: PlatformAccountProfile(
        platformId: 'netease',
        userId: uid,
        nickname: nickname,
        avatarUrl: avatarUrl,
        cookie: cookie,
      ),
      likedPlaylist: liked,
      recentTracks: recentTracks,
      playlists: playlists,
      statusNote: recentTracks.isEmpty ? '若未显示最近播放，请在网易云隐私设置中开启听歌排行可见' : '',
    );
  }

  /// 纯解析网易云歌单列表 JSON（便于单元测试）
  static ({PlatformRemotePlaylist? liked, List<PlatformRemotePlaylist> others})
  parseNetEasePlaylistsJson(Object? decoded, String uid) {
    final list = (decoded as Map?)?['playlist'] as List? ?? const [];
    PlatformRemotePlaylist? liked;
    final others = <PlatformRemotePlaylist>[];
    for (final item in list) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString().trim();
      final name = (item['name'] ?? '').toString().trim();
      if (id.isEmpty || name.isEmpty) continue;
      final count = (item['trackCount'] as num?)?.toInt() ?? 0;
      final specialType = (item['specialType'] as num?)?.toInt() ?? 0;
      final creatorUid = ((item['creator'] as Map?)?['userId'] ?? '')
          .toString();
      final isCreated = creatorUid.isEmpty || creatorUid == uid;
      final isLiked =
          specialType == 5 ||
          (liked == null && isCreated && name.contains('喜欢的音乐'));
      final pl = PlatformRemotePlaylist(
        id: id,
        name: isLiked ? '我喜欢的音乐' : name,
        trackCount: count,
        isLikedPlaylist: isLiked,
        isCreated: isCreated,
        coverUrl: (item['coverImgUrl'] ?? '').toString(),
      );
      if (isLiked && liked == null) {
        liked = pl;
      } else {
        others.add(pl);
      }
    }
    return (liked: liked, others: others);
  }

  // ===========================================================================
  // 2. QQ 音乐（QQMusic）账号总览与分页拉取
  // ===========================================================================
  static Future<PlatformAccountOverview?> _fetchQqOverview({
    required String cookie,
    required String userId,
    required AudioQuality defaultQuality,
  }) async {
    final creds = extractSessionCredentials(
      platformId: 'qqmusic',
      cookie: cookie,
    );
    final uin = userId.trim().isNotEmpty ? userId.trim() : creds.userId;
    if (uin.isEmpty) return null;

    final gtkKey = resolveQqGtkKey(cookie);
    final gtk = computeQqGtk(gtkKey.isNotEmpty ? gtkKey : creds.token);
    final headers = {'Referer': _https('y.qq.com/'), 'Cookie': cookie};

    String nickname = '';
    String avatarUrl = '';
    PlatformRemotePlaylist? liked;
    final playlists = <PlatformRemotePlaylist>[];
    final seenIds = <String>{};

    try {
      final homeTxt = await _httpGetUtf8(
        _https(
          'c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg?cid=205360838&userid=$uin&reqfrom=1&format=json&g_tk=$gtk',
        ),
        headers: headers,
      );
      final parsed = parseQqProfileHomepageJson(jsonDecode(homeTxt));
      nickname = parsed.nickname;
      avatarUrl = parsed.avatarUrl;
      liked = parsed.liked;
      if (liked != null) seenIds.add(liked.id);
      for (final pl in parsed.others) {
        if (seenIds.add(pl.id)) playlists.add(pl);
      }
    } catch (_) {}

    // 补充拉取收藏的歌单
    try {
      final favTxt = await _httpGetUtf8(
        _https(
          'c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg?g_tk=$gtk&uin=$uin&format=json&ct=20&cid=205360956&reqtype=3&sin=0&ein=200',
        ),
        headers: headers,
      );
      final favJson = jsonDecode(favTxt) as Map?;
      final cdlist =
          ((favJson?['data'] as Map?)?['cdlist'] as List?) ?? const [];
      for (final item in cdlist) {
        if (item is! Map) continue;
        final id = (item['dissid'] ?? item['id'] ?? '').toString().trim();
        final name = (item['dissname'] ?? item['title'] ?? '')
            .toString()
            .trim();
        if (id.isEmpty || name.isEmpty || !seenIds.add(id)) continue;
        playlists.add(
          PlatformRemotePlaylist(
            id: id,
            name: name,
            trackCount: (item['songnum'] as num?)?.toInt() ?? 0,
            isCreated: false,
            coverUrl: (item['logo'] ?? '').toString(),
          ),
        );
      }
    } catch (_) {}

    // 拉取最近播放
    final recentTracks = <SongInfo>[];
    try {
      final body = jsonEncode({
        'comm': {'ct': 24, 'cv': 0, 'uin': uin},
        'req': {
          'module': 'music.recentPlay.RecentPlayServer',
          'method': 'GetRecentPlayList',
          'param': {'uin': uin, 'type': 0, 'size': 200},
        },
      });
      final recTxt = await _httpPostJsonStr(
        _https('u.y.qq.com/cgi-bin/musicu.fcg'),
        body,
        headers: headers,
      );
      final recJson = jsonDecode(recTxt) as Map?;
      final data = ((recJson?['req'] as Map?)?['data'] as Map?);
      final rawSongs = (data?['songlist'] ?? data?['list'] ?? const []) as List;
      final seen = <String>{};
      for (final item in rawSongs) {
        if (item is! Map) continue;
        final info = item['songInfo'] is Map ? item['songInfo'] as Map : item;
        final mid = (info['mid'] ?? info['songmid'] ?? '').toString().trim();
        final title = (info['title'] ?? info['name'] ?? info['songname'] ?? '')
            .toString()
            .trim();
        if (title.isEmpty) continue;
        final singers = (info['singer'] as List? ?? const [])
            .whereType<Map>()
            .map((s) => (s['name'] ?? '').toString())
            .where((s) => s.isNotEmpty)
            .join(' / ');
        final id = mid.isNotEmpty
            ? 'tx_$mid'
            : 'tx_nohash_${PlatformPlaylistImporter.computeMd5Hex('$title|$singers').substring(0, 16)}';
        if (!seen.add(id)) continue;
        final interval = (info['interval'] as num?)?.toInt() ?? 0;
        recentTracks.add(
          SongInfo(
            id: id,
            title: title,
            artist: singers.isEmpty ? 'QQ音乐' : singers,
            quality: defaultQuality,
            duration: Duration(seconds: interval.clamp(0, 36000)),
            initialPosition: Duration.zero,
            lyrics: [
              LyricLine(
                timestamp: Duration.zero,
                text: '$title - ${singers.isEmpty ? 'QQ音乐' : singers}',
              ),
            ],
            formatCode: 'QQ最近播放',
            onlineSource: 'tx',
            onlineMeta: {
              if (mid.isNotEmpty) 'songmid': mid,
              if (mid.isNotEmpty) 'id': mid,
              if (mid.isEmpty) 'noHash': true,
              'name': title,
              'title': title,
              'singer': singers,
              'artist': singers,
              'meta': {if (mid.isNotEmpty) 'songmid': mid},
            },
          ),
        );
      }
    } catch (_) {}

    return PlatformAccountOverview(
      profile: PlatformAccountProfile(
        platformId: 'qqmusic',
        userId: uin,
        nickname: nickname,
        avatarUrl: avatarUrl,
        cookie: cookie,
        token: creds.token,
      ),
      likedPlaylist: liked,
      recentTracks: recentTracks,
      playlists: playlists,
    );
  }

  /// 纯解析 QQ 音乐个人主页歌单 JSON（便于单元测试）
  static ({
    String nickname,
    String avatarUrl,
    PlatformRemotePlaylist? liked,
    List<PlatformRemotePlaylist> others,
  })
  parseQqProfileHomepageJson(Object? decoded) {
    final data = (decoded as Map?)?['data'] as Map?;
    final creator = data?['creator'] as Map?;
    final nickname = (creator?['nick'] ?? '').toString().trim();
    final avatarUrl = (creator?['headpic'] ?? '').toString().trim();

    PlatformRemotePlaylist? liked;
    final others = <PlatformRemotePlaylist>[];
    final mymusic = data?['mymusic'] as List? ?? const [];
    for (final m in mymusic) {
      if (m is! Map) continue;
      final id = (m['id'] ?? '').toString().trim();
      if (id.isEmpty || id == '0') continue;
      final title = (m['title'] ?? '我喜欢').toString().trim();
      final num0 = (m['num0'] as num?)?.toInt() ?? 0;
      liked ??= PlatformRemotePlaylist(
        id: id,
        name: title.isEmpty ? '我喜欢' : title,
        trackCount: num0,
        isLikedPlaylist: true,
        isCreated: true,
      );
    }

    final mydiss = ((data?['mydiss'] as Map?)?['list'] as List?) ?? const [];
    for (final d in mydiss) {
      if (d is! Map) continue;
      final id = (d['dissid'] ?? '').toString().trim();
      final title = (d['title'] ?? '').toString().trim();
      if (id.isEmpty || title.isEmpty || id == liked?.id) continue;
      final subtitle = (d['subtitle'] ?? '').toString();
      final countMatch = RegExp(r'(\d+)').firstMatch(subtitle);
      final count = int.tryParse(countMatch?.group(1) ?? '') ?? 0;
      others.add(
        PlatformRemotePlaylist(
          id: id,
          name: title,
          trackCount: count,
          isCreated: true,
          coverUrl: (d['picurl'] ?? '').toString(),
        ),
      );
    }

    return (
      nickname: nickname,
      avatarUrl: avatarUrl,
      liked: liked,
      others: others,
    );
  }

  // ===========================================================================
  // 3. 酷狗音乐（Kugou）账号总览与带登录态全量拉取
  // ===========================================================================
  static ({String appId, String mid, String dfid, String clientVer})
  _extractKugouClientMeta(String cookie) {
    final map = parseCookieString(cookie);
    String appId = map['a_id'] ?? map['appid'] ?? '';
    String mid = map['kg_mid'] ?? map['mid'] ?? '';
    String dfid = map['kg_dfid'] ?? map['dfid'] ?? '';
    String clientVer = map['clientver'] ?? '';
    final composite = map['KuGoo'] ?? '';
    if (composite.isNotEmpty) {
      final normalized = composite.contains('&')
          ? composite
          : safeDecodeCookieValue(composite);
      for (final kv in normalized.split('&')) {
        final eq = kv.indexOf('=');
        if (eq <= 0) continue;
        final k = kv.substring(0, eq).trim();
        final v = safeDecodeCookieValue(kv.substring(eq + 1).trim());
        if (appId.isEmpty && (k == 'a_id' || k == 'appid')) appId = v;
        if (mid.isEmpty && (k == 'mid' || k == 'kg_mid')) mid = v;
        if (dfid.isEmpty && (k == 'dfid' || k == 'kg_dfid')) dfid = v;
        if (clientVer.isEmpty && k == 'clientver') clientVer = v;
      }
    }
    return (
      appId: appId.trim(),
      mid: mid.trim().isNotEmpty
          ? mid.trim()
          : '70a02aad1ce4648e7dca77f2afa7b182',
      dfid: dfid.trim().isNotEmpty ? dfid.trim() : '-',
      clientVer: clientVer.trim(),
    );
  }

  static Future<PlatformAccountOverview?> _fetchKugouOverview({
    required String cookie,
    required String userId,
    required String token,
    required AudioQuality defaultQuality,
  }) async {
    final creds = extractSessionCredentials(
      platformId: 'kugou',
      cookie: cookie,
    );
    final uid = userId.trim().isNotEmpty ? userId.trim() : creds.userId;
    final tk = token.trim().isNotEmpty ? token.trim() : creds.token;
    if (uid.isEmpty || tk.isEmpty) return null;

    final meta = _extractKugouClientMeta(cookie);
    final uidInt = int.tryParse(uid) ?? 0;

    // 1:1 对齐真实酷狗 Android 客户端（默认最新标准版 22009，支持概念版 3116 自动回退）
    final preferLite = meta.appId == '3116';
    final stdVer = (!preferLite && meta.clientVer.isNotEmpty)
        ? meta.clientVer
        : '22009';
    final liteVer = (preferLite && meta.clientVer.isNotEmpty)
        ? meta.clientVer
        : '11440';
    final clientProfiles =
        <({String tag, String appid, String clientver, bool isLite})>[
          if (preferLite)
            (tag: 'lite-3116', appid: '3116', clientver: liteVer, isLite: true),
          (tag: 'std-1005', appid: '1005', clientver: stdVer, isLite: false),
          if (!preferLite)
            (tag: 'lite-3116', appid: '3116', clientver: liteVer, isLite: true),
        ];

    PlatformRemotePlaylist? liked;
    final playlists = <PlatformRemotePlaylist>[];
    final diagNotes = <String>[];
    ({String tag, String appid, String clientver, bool isLite})? activeProfile;
    String fallbackNick = '';
    String fallbackAvatar = '';

    // 1. 按 module/user_playlist.js 1:1 拉取全部歌单：
    //    POST https://gateway.kugou.com/v7/get_all_list
    //    Query: plat=1, userid, token, dfid, mid, uuid='-', appid, clientver, clienttime, signature
    //    Body: {userid, token, total_ver: 979, type: 2, page, pagesize}
    for (final prof in clientProfiles) {
      try {
        final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
        final params = <String, String>{
          'appid': prof.appid,
          'clienttime': ts,
          'clientver': prof.clientver,
          'dfid': meta.dfid,
          'mid': meta.mid,
          'plat': '1',
          'token': tk,
          'userid': uid,
          'uuid': '-',
        };
        final bodyStr = jsonEncode({
          'userid': uidInt > 0 ? uidInt : uid,
          'token': tk,
          'total_ver': 979,
          'type': 2,
          'page': 1,
          'pagesize': 200,
        });
        final sig = PlatformPlaylistImporter.signKugouParams(
          params,
          body: bodyStr,
          isWeb: false,
          isLite: prof.isLite,
        );
        final qs = params.entries
            .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
            .join('&');
        final txt = await _httpPostJsonStr(
          _https('gateway.kugou.com/v7/get_all_list?$qs&signature=$sig'),
          bodyStr,
          headers: _kugouGatewayHeaders(
            dfid: meta.dfid,
            mid: meta.mid,
            clienttime: ts,
            cookie: cookie,
            userId: uid,
            xRouter: 'cloudlist.service.kugou.com',
          ),
        );
        final decoded = jsonDecode(txt) as Map?;
        final parsed = parseKugouAllListJson(decoded, currentUid: uid);
        if (parsed.liked != null || parsed.others.isNotEmpty) {
          liked = parsed.liked;
          playlists.addAll(parsed.others);
          activeProfile = prof;
          final rawInfo =
              (decoded?['data'] as Map?)?['info'] as List? ?? const [];
          for (final item in rawInfo) {
            if (item is! Map) continue;
            final creatorId = (item['list_create_userid'] ?? '')
                .toString()
                .trim();
            if (creatorId != uid) continue;
            if (fallbackNick.isEmpty) {
              final un = safeDecodeCookieValue(
                (item['list_create_username'] ?? '').toString().trim(),
              );
              if (un.isNotEmpty) fallbackNick = un;
            }
            if (fallbackAvatar.isEmpty) {
              final pic = (item['create_user_pic'] ?? '').toString().trim();
              if (pic.isNotEmpty) fallbackAvatar = pic;
            }
            if (fallbackNick.isNotEmpty && fallbackAvatar.isNotEmpty) break;
          }
          break;
        }
        final errCode =
            decoded?['error_code'] ?? decoded?['errcode'] ?? decoded?['status'];
        final errMsg = (decoded?['error'] ?? decoded?['errmsg'] ?? '')
            .toString();
        diagNotes.add(
          '${prof.tag}:err=$errCode${errMsg.isNotEmpty ? '($errMsg)' : ''}',
        );
      } catch (e) {
        final msg = e.toString();
        diagNotes.add(
          '${prof.tag}:ex(${e.runtimeType}:${msg.length > 80 ? msg.substring(0, 80) : msg})',
        );
      }
    }

    // 2. 按 module/user_history.js 1:1 拉取云端最近播放：
    //    POST https://gateway.kugou.com/playhistory/v1/get_songs
    //    Body: {token, userid, source_classify: 'app', to_subdivide_sr: 1}
    final recentTracks = <SongInfo>[];
    final histOrder = activeProfile != null ? [activeProfile] : clientProfiles;
    for (final prof in histOrder) {
      try {
        final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
        final params = <String, String>{
          'appid': prof.appid,
          'clienttime': ts,
          'clientver': prof.clientver,
          'dfid': meta.dfid,
          'mid': meta.mid,
          'token': tk,
          'userid': uid,
          'uuid': '-',
        };
        final bodyStr = jsonEncode({
          'token': tk,
          'userid': uidInt > 0 ? uidInt : uid,
          'source_classify': 'app',
          'to_subdivide_sr': 1,
        });
        final sig = PlatformPlaylistImporter.signKugouParams(
          params,
          body: bodyStr,
          isWeb: false,
          isLite: prof.isLite,
        );
        final qs = params.entries
            .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
            .join('&');
        final histTxt = await _httpPostJsonStr(
          _https(
            'gateway.kugou.com/playhistory/v1/get_songs?$qs&signature=$sig',
          ),
          bodyStr,
          headers: _kugouGatewayHeaders(
            dfid: meta.dfid,
            mid: meta.mid,
            clienttime: ts,
            cookie: cookie,
          ),
        );
        final histJson = jsonDecode(histTxt) as Map?;
        final dataMap = histJson?['data'] as Map?;
        final rawSongs =
            (dataMap?['songs'] ?? dataMap?['info'] ?? const []) as List;
        final entries = <Map<String, dynamic>>[];
        for (final item in rawSongs) {
          if (item is Map) {
            final inner = item['info'] is Map ? item['info'] as Map : item;
            entries.add(Map<String, dynamic>.from(inner));
          }
        }
        if (entries.isNotEmpty) {
          recentTracks.addAll(
            PlatformPlaylistImporter.buildKugouSongsFromEntries(
              entries,
              defaultQuality,
            ),
          );
          break;
        }
      } catch (_) {}
    }

    // 3. 当凭证未携带昵称时，补拉酷狗个人资料以显示真实昵称与头像
    String resolvedNick = creds.nickname;
    String avatarUrl = '';
    if (resolvedNick.isEmpty) {
      final infoProf = activeProfile ?? clientProfiles.first;
      try {
        final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
        final params = <String, String>{
          'appid': infoProf.appid,
          'clienttime': ts,
          'clientver': infoProf.clientver,
          'dfid': meta.dfid,
          'mid': meta.mid,
          'token': tk,
          'userid': uid,
          'uuid': '-',
        };
        final bodyStr = jsonEncode({
          'userid': uidInt > 0 ? uidInt : uid,
          'token': tk,
          'p_token': '',
        });
        final sig = PlatformPlaylistImporter.signKugouParams(
          params,
          body: bodyStr,
          isWeb: false,
          isLite: infoProf.isLite,
        );
        final qs = params.entries
            .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
            .join('&');
        final infoTxt = await _httpPostJsonStr(
          _https('gateway.kugou.com/v3/get_my_info?$qs&signature=$sig'),
          bodyStr,
          headers: _kugouGatewayHeaders(
            dfid: meta.dfid,
            mid: meta.mid,
            clienttime: ts,
            cookie: cookie,
            userId: uid,
            xRouter: 'usercenter.kugou.com',
          ),
        );
        final infoJson = jsonDecode(infoTxt) as Map?;
        final data = infoJson?['data'] as Map?;
        final n = safeDecodeCookieValue(
          (data?['nickname'] ?? data?['username'] ?? '').toString().trim(),
        );
        if (n.isNotEmpty) resolvedNick = n;
        avatarUrl = (data?['pic'] ?? '').toString().trim();
      } catch (_) {}
    }
    if (resolvedNick.isEmpty && fallbackNick.isNotEmpty) {
      resolvedNick = fallbackNick;
    }
    if (avatarUrl.isEmpty && fallbackAvatar.isNotEmpty) {
      avatarUrl = fallbackAvatar;
    }

    final diagSummary = diagNotes.isNotEmpty
        ? 'a_id=${meta.appId.isEmpty ? "none" : meta.appId} | ${diagNotes.join(" ; ")}'
        : '';

    return PlatformAccountOverview(
      profile: PlatformAccountProfile(
        platformId: 'kugou',
        userId: uid,
        nickname: resolvedNick,
        avatarUrl: avatarUrl,
        cookie: cookie,
        token: tk,
      ),
      likedPlaylist: liked,
      recentTracks: recentTracks,
      playlists: playlists,
      statusNote: (liked == null && playlists.isEmpty)
          ? '酷狗歌单接口未返回数据（$diagSummary），请点「退出」后改用「抓包/移动端凭证」或重新登录'
          : '',
    );
  }

  static int _safeInt(Object? raw, {int fallback = 0}) {
    if (raw == null) return fallback;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString().trim()) ?? fallback;
  }

  /// 纯解析酷狗 v7/get_all_list 歌单目录 JSON（优先锁定真正的「我喜欢」，避免被 0 首的「默认收藏」占坑）
  static ({PlatformRemotePlaylist? liked, List<PlatformRemotePlaylist> others})
  parseKugouAllListJson(Object? decoded, {String currentUid = ''}) {
    final data = (decoded is Map)
        ? (decoded['data'] is Map ? decoded['data'] as Map : null)
        : null;
    final list = (data?['info'] is List) ? data!['info'] as List : const [];
    PlatformRemotePlaylist? liked;
    bool likedIsExplicit = false;
    final others = <PlatformRemotePlaylist>[];
    final seen = <String>{};
    for (final item in list) {
      if (item is! Map) continue;
      final name = (item['name'] ?? '').toString().trim();
      final listId = (item['listid'] ?? item['id'] ?? '').toString().trim();
      final gid = (item['global_collection_id'] ?? '').toString().trim();
      final isDef = _safeInt(item['is_def']);
      if (name.isEmpty || (listId.isEmpty && gid.isEmpty)) continue;
      final dedupeId = gid.isNotEmpty ? gid : listId;
      if (!seen.add(dedupeId)) continue;
      final count = _safeInt(item['count']);
      final type = _safeInt(item['type']);
      final source = _safeInt(item['source']);
      final isMine = _safeInt(item['is_mine']);
      final creatorUid = (item['list_create_userid'] ?? '').toString().trim();
      final isExplicitLiked = name == '我喜欢' || listId == '2' || isDef == 2;
      final isFallbackLiked = name == '默认收藏' || type == 1;
      final isLiked = isExplicitLiked || isFallbackLiked;
      final isCreated =
          isLiked ||
          source == 1 ||
          (currentUid.isNotEmpty && creatorUid == currentUid) ||
          (source != 2 && (type == 0 || isMine == 1));
      final pl = PlatformRemotePlaylist(
        id: listId.isNotEmpty ? listId : gid,
        name: isExplicitLiked ? '我喜欢' : name,
        trackCount: count,
        isLikedPlaylist: isExplicitLiked,
        isCreated: isCreated,
        globalCollectionId: gid,
        coverUrl: (item['pic'] ?? '').toString(),
      );
      if (isExplicitLiked) {
        if (!likedIsExplicit) {
          if (liked != null && liked.trackCount > 0) {
            others.add(liked);
          }
          liked = pl;
          likedIsExplicit = true;
        } else {
          others.add(pl);
        }
      } else if (isFallbackLiked && liked == null) {
        liked = PlatformRemotePlaylist(
          id: pl.id,
          name: '我喜欢',
          trackCount: pl.trackCount,
          isLikedPlaylist: true,
          isCreated: true,
          globalCollectionId: pl.globalCollectionId,
          coverUrl: pl.coverUrl,
        );
      } else {
        others.add(pl);
      }
    }
    return (liked: liked, others: others);
  }

  // ===========================================================================
  // 4. 酷我音乐（Kuwo）账号总览与带登录态拉取
  // ===========================================================================
  static Future<PlatformAccountOverview?> _fetchKuwoOverview({
    required String cookie,
    required String userId,
    required String token,
    required AudioQuality defaultQuality,
  }) async {
    final creds = extractSessionCredentials(platformId: 'kuwo', cookie: cookie);
    final uid = userId.trim().isNotEmpty ? userId.trim() : creds.userId;
    final tk = token.trim().isNotEmpty ? token.trim() : creds.token;
    if (cookie.trim().isEmpty && uid.isEmpty) return null;

    final headers = <String, String>{
      'Referer': _https('www.kuwo.cn/'),
      'Cookie': cookie,
      if (tk.isNotEmpty) 'csrf': tk,
    };

    String nickname = creds.nickname;
    String avatarUrl = '';
    String resolvedUid = uid;

    // 1. 拉取酷我用户信息
    try {
      final infoTxt = await _httpGetUtf8(
        _https('www.kuwo.cn/api/www/user/userInfo?httpsStatus=1'),
        headers: headers,
      );
      final infoJson = jsonDecode(infoTxt) as Map?;
      final data = infoJson?['data'] as Map?;
      if (data != null) {
        final u = (data['uid'] ?? data['userid'] ?? '').toString().trim();
        if (u.isNotEmpty && u != '0') resolvedUid = u;
        final n = (data['nickname'] ?? data['uname'] ?? '').toString().trim();
        if (n.isNotEmpty) nickname = n;
        avatarUrl = (data['headImg'] ?? data['pic'] ?? '').toString().trim();
      }
    } catch (_) {}

    // 2. 拉取自建与收藏歌单（优先走酷我移动端 pl3_getuserlists，补齐 devid/user/imei/jfencv 避免 errcode=603）
    PlatformRemotePlaylist? liked;
    final playlists = <PlatformRemotePlaylist>[];
    final seenIds = <String>{};
    const mobileHeaders = <String, String>{
      'User-Agent': 'Dalvik/2.1.0 (Linux; U; Android 16; NX809J)',
    };
    final nowMs = '${DateTime.now().millisecondsSinceEpoch}';
    final kwPl3BaseParams = <String, String>{
      'uid': resolvedUid,
      'sid': tk,
      'encode': 'utf-8',
      'plat': 'ar',
      'devid': 'WUxPX2hWXFduXg==',
      'user': 'CkJGC2xcDAI+WAYYCEERVg==',
      'prod': 'kwplayer_ar_12.2.8.0',
      'source': 'kwplayer_ar_12.2.8.0_40.apk',
      'corp': 'kuwo',
      'locationid': '1',
      'approval': 'false',
      'city': '',
      'province': '',
      'imei': 'CkJGC2xcDAI+WAYYCEERVg==',
      'ttime': nowMs,
      'devicetype': 'NX809J',
      'allpay': '0',
      'notrace': '0',
      'oaid': '',
      'vipMode': '0',
      'jfencv': 'devid,user,imei',
    };
    final kwPl3ListsQuery =
        {'op': 'pl3_getuserlists', 'recommend': '1', ...kwPl3BaseParams}.entries
            .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
            .join('&');
    final playlistRequests = <({String url, Map<String, String> hdrs})>[
      if (resolvedUid.isNotEmpty && tk.isNotEmpty)
        (
          url: _https('nplserver.kuwo.cn/pl.svc?$kwPl3ListsQuery'),
          hdrs: mobileHeaders,
        ),
      (
        url: _https(
          'www.kuwo.cn/api/www/playlist/getUserPlaylist?pn=1&rn=200&httpsStatus=1',
        ),
        hdrs: headers,
      ),
      if (resolvedUid.isNotEmpty)
        (
          url: _http(
            'nplserver.kuwo.cn/pl.svc?op=getlist&uid=$resolvedUid&pn=0&rn=200&encode=utf8&keyset=pl2012&vipver=1',
          ),
          hdrs: mobileHeaders,
        ),
    ];
    for (final req in playlistRequests) {
      try {
        final txt = await _httpGetUtf8(req.url, headers: req.hdrs);
        final parsed = parseKuwoPlaylistsJson(jsonDecode(txt));
        final parsedLiked = parsed.liked;
        if (liked == null && parsedLiked != null) {
          liked = parsedLiked;
          seenIds.add(parsedLiked.id);
        }
        for (final pl in parsed.others) {
          if (seenIds.add(pl.id)) playlists.add(pl);
        }
        if (liked != null || playlists.isNotEmpty) break;
      } catch (_) {}
    }

    // 3. 拉取酷我最近播放记录（优先移动端 mobilebasedata.kuwo.cn，回退 Web 接口）
    final recentTracks = <SongInfo>[];
    final recentUrls = <String>[
      if (resolvedUid.isNotEmpty && tk.isNotEmpty)
        _https(
          'mobilebasedata.kuwo.cn/api/recent/get?type=music&loginUid=$resolvedUid&loginSid=$tk&sid=$tk&platform=ar&pn=0&rn=100',
        ),
      _https(
        'www.kuwo.cn/api/www/playHistory/getList?pn=1&rn=100&httpsStatus=1',
      ),
    ];
    for (final recUrl in recentUrls) {
      try {
        final recTxt = await _httpGetUtf8(recUrl, headers: headers);
        final recJson = jsonDecode(recTxt) as Map?;
        final data = recJson?['data'];
        final rawList =
            (data is Map ? (data['list'] ?? data['musicList']) : data)
                as List? ??
            const [];
        final mapped = _mapKuwoRawTracks(
          rawList,
          defaultQuality,
          formatLabel: '酷我最近播放',
        );
        if (mapped.isNotEmpty) {
          recentTracks.addAll(mapped);
          break;
        }
      } catch (_) {}
    }

    return PlatformAccountOverview(
      profile: PlatformAccountProfile(
        platformId: 'kuwo',
        userId: resolvedUid,
        nickname: nickname,
        avatarUrl: avatarUrl,
        cookie: cookie,
        token: tk,
      ),
      likedPlaylist: liked,
      recentTracks: recentTracks,
      playlists: playlists,
      statusNote: (liked == null && playlists.isEmpty)
          ? '酷我账号已认证（UID ${resolvedUid.isEmpty ? "未知" : resolvedUid}），若歌单为空请点「换号」后用「Root 一键获取」重新提取最新 loginSid'
          : '',
    );
  }

  /// 纯解析酷我用户歌单列表 JSON（兼容移动端 pl3_getuserlists 的 plist 与 www.kuwo.cn 格式）
  static ({PlatformRemotePlaylist? liked, List<PlatformRemotePlaylist> others})
  parseKuwoPlaylistsJson(Object? decoded) {
    final map = decoded is Map ? decoded : const <String, dynamic>{};
    final data = map['data'];
    final rawList = <dynamic>[];
    if (map['plist'] is List) {
      rawList.addAll(map['plist'] as List);
    } else if (data is List) {
      rawList.addAll(data);
    } else if (data is Map) {
      for (final key in const [
        'list',
        'createList',
        'collectList',
        'data',
        'plist',
      ]) {
        if (data[key] is List) rawList.addAll(data[key] as List);
      }
    } else if (map['list'] is List) {
      rawList.addAll(map['list'] as List);
    } else if (map['playlist'] is List) {
      rawList.addAll(map['playlist'] as List);
    }

    PlatformRemotePlaylist? liked;
    final others = <PlatformRemotePlaylist>[];
    final seen = <String>{};
    for (final item in rawList) {
      if (item is! Map) continue;
      final id = (item['id'] ?? item['pid'] ?? item['listid'] ?? '')
          .toString()
          .trim();
      final rawName = (item['name'] ?? item['title'] ?? '').toString().trim();
      final typeStr = (item['type'] ?? '').toString().trim().toUpperCase();
      final count = _safeInt(
        item['musicnum'] ??
            item['total'] ??
            item['musicCount'] ??
            item['count'],
      );
      final isLiked =
          typeStr == 'MYFAVORITE' ||
          rawName == '我喜欢' ||
          rawName == '我喜欢听' ||
          rawName == '我喜欢的音乐' ||
          item['type'] == 1 ||
          item['isDefault'] == true;
      final name = rawName.isNotEmpty ? rawName : (isLiked ? '我喜欢听' : '');
      if (id.isEmpty || name.isEmpty || !seen.add(id)) continue;
      if (!isLiked &&
          count == 0 &&
          (typeStr == 'PC_DEFAULT' ||
              typeStr == 'MOBI_DEFAULT' ||
              typeStr == 'RADIO' ||
              typeStr == 'ORDER')) {
        continue;
      }
      final isCreated =
          item['isCollect'] != true && item['source'] != 'collect';
      final pl = PlatformRemotePlaylist(
        id: id,
        name: name,
        trackCount: count,
        isLikedPlaylist: isLiked,
        isCreated: isCreated,
        coverUrl: (item['img'] ?? item['pic'] ?? '').toString(),
      );
      if (isLiked && liked == null) {
        liked = pl;
      } else {
        others.add(pl);
      }
    }
    return (liked: liked, others: others);
  }

  static List<SongInfo> _mapKuwoRawTracks(
    List<dynamic> rawList,
    AudioQuality defaultQuality, {
    String formatLabel = '酷我歌单',
  }) {
    final out = <SongInfo>[];
    final seen = <String>{};
    for (final item in rawList) {
      if (item is! Map) continue;
      final rid = (item['rid'] ?? item['id'] ?? item['MUSICRID'] ?? '')
          .toString()
          .replaceFirst('MUSIC_', '')
          .trim();
      final title = (item['name'] ?? item['FSONGNAME'] ?? item['title'] ?? '')
          .toString()
          .trim();
      final artist = (item['artist'] ?? item['FARTIST'] ?? '酷我音乐')
          .toString()
          .trim();
      if (title.isEmpty) continue;
      final hasRid = rid.isNotEmpty;
      final id = hasRid
          ? 'kw_$rid'
          : 'kw_nohash_${PlatformPlaylistImporter.computeMd5Hex('$title|$artist').substring(0, 16)}';
      if (!seen.add(id)) continue;
      final durSec = int.tryParse((item['duration'] ?? '0').toString()) ?? 0;
      out.add(
        SongInfo(
          id: id,
          title: title,
          artist: artist.isEmpty ? '酷我音乐' : artist,
          quality: defaultQuality,
          duration: Duration(seconds: durSec.clamp(0, 36000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(
              timestamp: Duration.zero,
              text: '$title - ${artist.isEmpty ? '酷我音乐' : artist}',
            ),
          ],
          formatCode: hasRid ? formatLabel : '$formatLabel(换源)',
          onlineSource: 'kw',
          onlineMeta: {
            if (hasRid) 'songmid': rid,
            if (hasRid) 'id': rid,
            if (!hasRid) 'noHash': true,
            'name': title,
            'title': title,
            'singer': artist,
            'artist': artist,
            'meta': {if (hasRid) 'songId': rid},
          },
        ),
      );
    }
    return out;
  }

  // ===========================================================================
  // 5. 汽水音乐（Qishui / Luna）账号总览与带登录态拉取
  // ===========================================================================
  static Map<String, String> _qishuiHeaders(String cookie) {
    return <String, String>{
      'Cookie': cookie,
      'x-luna-api-version': '2023-01-04',
      'x-luna-is-login': '1',
      'passport-sdk-version': '60651',
      'sdk-version': '2',
      'User-Agent': 'com.luna.music/10.2.19 (Linux; U; Android 16; zh_CN) AppleWebKit/537.36',
    };
  }

  static int _qishuiStatusCode(Map? json) {
    if (json == null) return -1;
    final raw =
        json['status_code'] ??
        (json['data'] is Map ? (json['data'] as Map)['status_code'] : null);
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ??
        (json['status_info'] != null ? 0 : 0);
  }

  /// 返回 true=有效，false=服务端明确判定会话过期，null=网络异常无法确认
  static Future<bool?> _checkQishuiSessionAlive(String cookie) async {
    if (cookie.trim().isEmpty) return false;
    try {
      final txt = await _httpGetUtf8(
        _https('beta-luna.douyin.com/luna/me/music_wall/settings'),
        headers: _qishuiHeaders(cookie),
      );
      final json = jsonDecode(txt) as Map?;
      final sc = _qishuiStatusCode(json);
      if (sc == 1000016 || sc == 1101 || sc == 1102) return false;
      if (sc == 0 || (json != null && json.containsKey('data'))) return true;
      final msg = (json?['status_info'] is Map)
          ? (json!['status_info'] as Map)['status_msg']?.toString() ?? ''
          : '';
      if (msg.contains('登录') || msg.contains('会话')) return false;
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _qishuiCoverUrl(dynamic coverField, dynamic coverUrlField) {
    for (final c in [coverField, coverUrlField]) {
      if (c is Map) {
        final urls = c['urls'];
        if (urls is List && urls.isNotEmpty) return urls.first.toString();
        final u = c['url'] ?? c['uri'];
        if (u != null && u.toString().startsWith('http')) return u.toString();
      } else if (c != null && c.toString().startsWith('http')) {
        return c.toString();
      }
    }
    return '';
  }

  static Future<bool> _isQishuiOfficialLoggedOutByRoot() async {
    if (!Platform.isAndroid) return false;
    try {
      final raw = await _channel.invokeMethod<String>('readQishuiLocalLibrary');
      if (raw == null || raw.isEmpty) return false;
      final m = jsonDecode(raw);
      return m is Map && m['officialLoggedOut'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<PlatformAccountOverview?> _fetchQishuiOverview({
    required String cookie,
    required String userId,
    required String token,
    required AudioQuality defaultQuality,
  }) async {
    final creds = extractSessionCredentials(
      platformId: 'qishui',
      cookie: cookie,
    );
    if (cookie.trim().isEmpty && creds.token.isEmpty) return null;

    // 独立 Web 会话（手机号验证码 / 抖音一键 OAuth 在享乐内获取）：完全不依赖汽水 App，不校验官方 Root 登录态，也不混读官方本地缓存
    if (await isQishuiWebSession(cookie: cookie, userId: userId)) {
      return _fetchQishuiWebSessionOverview(
        cookie: cookie,
        userId: userId,
        token: token,
      );
    }

    // 若本机汽水官方已退出登录（官方 is_login=false），绝不返回基于旧本地 SQLite/NetCacheLoader 缓存拼出的假概览
    if (await _isQishuiOfficialLoggedOutByRoot()) return null;

    final headers = _qishuiHeaders(cookie);
    String uid = userId.trim().isNotEmpty ? userId.trim() : creds.userId;
    String nickname = creds.nickname;
    String avatarUrl = '';

    // 不在裸请求 1000016 时直接判死：原生网关会因缺 TicketGuard 签名拦截，本地官方缓存仍有效
    await _checkQishuiSessionAlive(cookie);

    // 1. 拉取汽水账号资料（官方原生 /luna/user/info）
    if (uid.isNotEmpty) {
      try {
        final infoTxt = await _httpGetUtf8(
          _https('beta-luna.douyin.com/luna/user/info?user_id=$uid'),
          headers: headers,
        );
        final infoJson = jsonDecode(infoTxt) as Map?;
        final user =
            (infoJson?['user'] ??
                    (infoJson?['data'] is Map
                        ? (infoJson!['data'] as Map)['user']
                        : null))
                as Map?;
        if (user != null) {
          final u = (user['id'] ?? user['uid'] ?? user['user_id'] ?? '')
              .toString()
              .trim();
          if (u.isNotEmpty) uid = u;
          final n = (user['nickname'] ?? user['name'] ?? '').toString().trim();
          if (n.isNotEmpty) nickname = n;
          final av = _qishuiCoverUrl(
            user['larger_avatar_url'] ?? user['avatar_thumb'] ?? user['avatar'],
            user['avatar_url'],
          );
          if (av.isNotEmpty) avatarUrl = av;
        }
      } catch (_) {}
    }

    // 2. 拉取汽水自建歌单（官方原生 POST /luna/me/playlist/v2）
    PlatformRemotePlaylist? liked;
    final playlists = <PlatformRemotePlaylist>[];
    final seenIds = <String>{};
    try {
      final txt = await _httpPostJsonStr(
        _https('beta-luna.douyin.com/luna/me/playlist/v2'),
        jsonEncode(<String, dynamic>{'cursor': '0', 'count': 200}),
        headers: headers,
      );
      final decoded = jsonDecode(txt) as Map?;
      if (_qishuiStatusCode(decoded) != 1000016) {
        final parsed = parseQishuiPlaylistsJson(decoded);
        if (parsed.liked != null) {
          liked = parsed.liked;
          seenIds.add(parsed.liked!.id);
        }
        for (final pl in parsed.others) {
          if (seenIds.add(pl.id)) playlists.add(pl);
        }
      }
    } catch (_) {}

    // 3. 拉取汽水收藏混合歌单（官方原生 GET /luna/me/collection/mixed）
    try {
      final txt = await _httpGetUtf8(
        _https(
          'beta-luna.douyin.com/luna/me/collection/mixed?cursor=&count=200',
        ),
        headers: headers,
      );
      final decoded = jsonDecode(txt) as Map?;
      if (_qishuiStatusCode(decoded) != 1000016) {
        final parsed = parseQishuiPlaylistsJson(decoded);
        for (final pl in parsed.others) {
          if (pl.name == '我喜欢' || pl.name == '我喜欢的音乐') {
            liked ??= PlatformRemotePlaylist(
              id: pl.id,
              name: pl.name,
              trackCount: pl.trackCount,
              isLikedPlaylist: true,
              isCreated: false,
              coverUrl: pl.coverUrl,
            );
          }
          if (!seenIds.add(pl.id)) continue;
          playlists.add(pl);
        }
        if (parsed.liked != null) {
          liked ??= parsed.liked;
        }
      }
    } catch (_) {}

    List<SongInfo> recentTracks = const <SongInfo>[];
    String statusNote = (liked == null && playlists.isEmpty)
        ? '汽水原生会话校验通过，但暂未读取到自建/收藏歌单（若官方 App 内刚新建歌单，可重新点「提取凭证/刷新」）'
        : '已读取汽水原生歌单；导入的曲目会自动通过已启用的自定义 JS 音源跨平台同名换源播放';

    // 4. 融合汽水官方本地缓存歌单与喜欢曲目（补全 /luna/me/* 受 TicketGuard 签名拦截拿不到的数据）
    final hadRemoteData = liked != null || playlists.isNotEmpty;
    if (Platform.isAndroid) {
      final local = await readQishuiLocalLibrary();
      if (local != null) {
        if (nickname.trim().isEmpty || nickname == '汽水用户') {
          final ln = (local['nickname'] ?? '').toString().trim();
          if (ln.isNotEmpty) nickname = ln;
        }
        if (avatarUrl.isEmpty) {
          final la = (local['avatarUrl'] ?? '').toString().trim();
          if (la.isNotEmpty) avatarUrl = la;
        }
        if (uid.isEmpty) {
          final lu = (local['userId'] ?? '').toString().trim();
          if (lu.isNotEmpty) uid = lu;
        }
        final plList = (local['playlists'] as List? ?? const <dynamic>[])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
        final localLikedTracks = (local['likedTracks'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        for (final item in plList) {
          final id = (item['id'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          final name = (item['title'] ?? '汽水歌单').toString();
          final isLiked = item['isLiked'] == true || name.contains('我喜欢');
          if (isLiked) {
            liked ??= PlatformRemotePlaylist(
              id: id,
              name: name,
              trackCount: (item['count'] as num?)?.toInt() ?? 0,
              isLikedPlaylist: true,
              isCreated: false,
              coverUrl: (item['coverUrl'] ?? '').toString(),
            );
            continue;
          }
          if (seenIds.add(id)) {
            playlists.add(
              PlatformRemotePlaylist(
                id: id,
                name: name,
                trackCount: (item['count'] as num?)?.toInt() ?? 0,
                isLikedPlaylist: false,
                isCreated: true,
                coverUrl: (item['coverUrl'] ?? '').toString(),
              ),
            );
          }
        }
        if (liked == null && localLikedTracks.isNotEmpty) {
          liked = PlatformRemotePlaylist(
            id: _kQishuiLocalLikedPlaylistId,
            name: '我喜欢的音乐',
            trackCount: localLikedTracks.length,
            isLikedPlaylist: true,
            isCreated: false,
          );
        }
        final rt = local['recentTracks'] as List? ?? const <dynamic>[];
        final parsedRt = _parseQishuiCompactTracks(rt, defaultQuality);
        if (parsedRt.isNotEmpty) recentTracks = parsedRt;
        if (!hadRemoteData && (playlists.isNotEmpty || liked != null)) {
          statusNote = recentTracks.isNotEmpty
              ? '已通过 Root 从汽水官方本地缓存读取歌单与喜欢曲目，并附带 ${recentTracks.length} 首最近播放；歌单内歌曲通过官方免签名分享通道拉取，导入后自动跨平台同名换源'
              : '已通过 Root 从汽水官方本地缓存读取歌单；歌单内歌曲通过官方免签名分享通道拉取，导入后自动跨平台同名换源（如需读取更多自建歌单，可在官方汽水内播放一次后重新提取）';
        }
      }
    }

    return PlatformAccountOverview(
      profile: PlatformAccountProfile(
        platformId: 'qishui',
        userId: uid,
        nickname: nickname.isNotEmpty ? nickname : '汽水用户',
        avatarUrl: avatarUrl,
        cookie: cookie,
        token: token.isNotEmpty ? token : creds.token,
      ),
      likedPlaylist: liked,
      recentTracks: recentTracks,
      playlists: playlists,
      statusNote: statusNote,
    );
  }

  static const String _kQishuiLocalLikedPlaylistId = '__qishui_local_liked__';

  static List<SongInfo> _parseQishuiCompactTracks(
    List<dynamic> raw,
    AudioQuality defaultQuality,
  ) {
    final out = <SongInfo>[];
    final seen = <String>{};
    for (final e in raw) {
      if (e is! Map) continue;
      final m = e is Map<String, dynamic> ? e : e.cast<String, dynamic>();
      final name = (m['name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final tid = (m['id'] ?? '').toString().trim();
      final artist = (m['artist'] ?? '汽水音乐').toString().trim();
      final key = tid.isNotEmpty ? tid : '$name|$artist';
      if (!seen.add(key)) continue;
      final durMs = (m['duration'] as num?)?.toInt() ?? 0;
      final cover = (m['cover'] ?? '').toString();
      out.add(
        SongInfo(
          id: tid.isNotEmpty ? 'qs_$tid' : 'qs_${key.hashCode}',
          title: name,
          artist: artist.isNotEmpty ? artist : '汽水音乐',
          quality: defaultQuality,
          duration: Duration(milliseconds: durMs.clamp(0, 36000000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$name - $artist'),
          ],
          formatCode: '汽水歌单(换源)',
          onlineSource: 'tx',
          coverUri: cover.isEmpty ? null : cover,
          onlineMeta: {
            'noHash': true,
            'importPlatform': 'qishui',
            'name': name,
            'title': name,
            'singer': artist,
            'artist': artist,
          },
        ),
      );
    }
    return out;
  }

  /// 纯解析汽水音乐歌单目录 JSON（便于单元测试）
  static ({PlatformRemotePlaylist? liked, List<PlatformRemotePlaylist> others})
  parseQishuiPlaylistsJson(Object? decoded) {
    final map = decoded is Map ? decoded : const <String, dynamic>{};
    final data = map['data'] is Map ? map['data'] as Map : map;
    final rawList = <dynamic>[];
    final mixedIds = <String>{};
    for (final key in const [
      'playlists',
      'my_playlists',
      'collected_playlists',
      'list',
      'items',
    ]) {
      if (data[key] is List) rawList.addAll(data[key] as List);
    }
    if (data['mixed_collections'] is List) {
      for (final it in (data['mixed_collections'] as List)) {
        rawList.add(it);
        if (it is Map && it['playlist'] is Map) {
          final pid =
              ((it['playlist'] as Map)['id'] ??
                      (it['playlist'] as Map)['playlist_id'] ??
                      '')
                  .toString()
                  .trim();
          if (pid.isNotEmpty) mixedIds.add(pid);
        }
      }
    }

    PlatformRemotePlaylist? liked;
    final others = <PlatformRemotePlaylist>[];
    final seen = <String>{};
    for (final item in rawList) {
      if (item is! Map) continue;
      final plMap = item['playlist'] is Map ? item['playlist'] as Map : item;
      final id = (plMap['id'] ?? plMap['playlist_id'] ?? '').toString().trim();
      final title = (plMap['title'] ?? plMap['name'] ?? '').toString().trim();
      if (id.isEmpty || title.isEmpty || !seen.add(id)) continue;
      final count =
          (plMap['countTracks'] as num?)?.toInt() ??
          (plMap['count_tracks'] as num?)?.toInt() ??
          (plMap['track_count'] as num?)?.toInt() ??
          (plMap['count'] as num?)?.toInt() ??
          0;
      final isLiked =
          plMap['is_default'] == true ||
          plMap['type'] == 'liked' ||
          plMap['type'] == 1 ||
          title == '我喜欢的音乐' ||
          title == '我喜欢';
      final isCreated =
          !mixedIds.contains(id) &&
          plMap['is_collected'] != true &&
          plMap['source'] != 'collected';
      final pl = PlatformRemotePlaylist(
        id: id,
        name: title,
        trackCount: count,
        isLikedPlaylist: isLiked,
        isCreated: isCreated,
        coverUrl: _qishuiCoverUrl(
          plMap['urlCover'] ?? plMap['url_cover'],
          plMap['cover_url'],
        ),
      );
      if (isLiked && liked == null) {
        liked = pl;
      } else {
        others.add(pl);
      }
    }
    return (liked: liked, others: others);
  }

  /// 纯解析汽水音乐曲目列表 JSON（标记 noHash=true，播放时自动走自定义 JS 音源跨平台同名换源）
  static List<SongInfo> parseQishuiTracksJson(
    Object? decoded,
    AudioQuality defaultQuality, {
    String formatLabel = '汽水歌单',
  }) {
    final map = decoded is Map ? decoded : const <String, dynamic>{};
    final data = map['data'] is Map ? map['data'] as Map : map;
    final rawList = <dynamic>[];
    for (final key in const [
      'tracks',
      'media_resources',
      'mediaResources',
      'track_wrappers',
      'list',
      'items',
      'songs',
    ]) {
      if (data[key] is List) {
        rawList.addAll(data[key] as List);
        break;
      }
    }
    final out = <SongInfo>[];
    final seen = <String>{};
    for (final item in rawList) {
      if (item is! Map) continue;
      final t = item['track'] is Map
          ? item['track'] as Map
          : (item['entity'] is Map
                ? ((item['entity'] as Map)['track'] is Map
                      ? (item['entity'] as Map)['track'] as Map
                      : item['entity'] as Map)
                : (item['originMedia'] is Map &&
                          (item['originMedia'] as Map)['track'] is Map
                      ? (item['originMedia'] as Map)['track'] as Map
                      : item));
      final title = (t['name'] ?? t['title'] ?? t['track_name'] ?? '')
          .toString()
          .trim();
      if (title.isEmpty) continue;
      final artistsRaw = t['artists'] ?? t['singers'];
      String artist = '';
      if (artistsRaw is List) {
        artist = artistsRaw
            .whereType<Map>()
            .map((a) => (a['name'] ?? '').toString().trim())
            .where((s) => s.isNotEmpty)
            .join(' / ');
      }
      if (artist.isEmpty) {
        artist = (t['artist_name'] ?? t['singer'] ?? '汽水音乐').toString().trim();
      }
      final key = PlatformPlaylistImporter.computeMd5Hex('$title|$artist')
          .substring(0, 16);
      final songId = 'qs_$key';
      if (!seen.add(songId)) continue;
      final durMs = (t['duration'] as num?)?.toInt() ?? 0;
      out.add(
        SongInfo(
          id: songId,
          title: title,
          artist: artist.isEmpty ? '汽水音乐' : artist,
          quality: defaultQuality,
          duration: Duration(milliseconds: durMs.clamp(0, 36000000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(
              timestamp: Duration.zero,
              text: '$title - ${artist.isEmpty ? '汽水音乐' : artist}',
            ),
          ],
          formatCode: '$formatLabel(换源)',
          onlineSource: 'tx',
          onlineMeta: {
            'noHash': true,
            'importPlatform': 'qishui',
            'name': title,
            'title': title,
            'singer': artist,
            'artist': artist,
          },
        ),
      );
    }
    return out;
  }

  // ===========================================================================
  // 6. 单个远端歌单（带登录态）全量分页曲目拉取
  // ===========================================================================
  static Future<List<SongInfo>> _fetchRemotePlaylistTracks({
    required String platformId,
    required PlatformRemotePlaylist playlist,
    required PlatformAccountProfile profile,
    required AudioQuality defaultQuality,
    void Function(int loaded, int total)? onProgress,
  }) async {
    if (platformId == 'kugou') {
      return _fetchKugouAuthenticatedPlaylist(
        playlist: playlist,
        profile: profile,
        defaultQuality: defaultQuality,
        onProgress: onProgress,
      );
    }
    if (platformId == 'kuwo') {
      return _fetchKuwoAuthenticatedPlaylist(
        playlist: playlist,
        profile: profile,
        defaultQuality: defaultQuality,
        onProgress: onProgress,
      );
    }
    if (platformId == 'qishui') {
      return _fetchQishuiAuthenticatedPlaylist(
        playlist: playlist,
        profile: profile,
        defaultQuality: defaultQuality,
        onProgress: onProgress,
      );
    }

    // 网易云与 QQ 音乐直接复用全量分页导入器（携带已登录 Cookie，支持私密歌单与数千首分页）
    final fakePlatform = ThirdPartyPlatform(
      id: platformId,
      name: platformId,
      englishName: platformId,
      brandColor: const Color(0xFF00C83C),
      supportedMethods: const [],
    );
    final res = await PlatformPlaylistImporter.importFromPlatform(
      platform: fakePlatform,
      rawInput: playlist.id,
      defaultQuality: defaultQuality,
      cookieOrToken: profile.cookie,
      onProgress: onProgress,
    );
    return res.songs;
  }

  static Future<List<SongInfo>> _fetchKuwoAuthenticatedPlaylist({
    required PlatformRemotePlaylist playlist,
    required PlatformAccountProfile profile,
    required AudioQuality defaultQuality,
    void Function(int loaded, int total)? onProgress,
  }) async {
    final headers = <String, String>{
      'Referer': _https('www.kuwo.cn/'),
      'Cookie': profile.cookie,
      if (profile.token.isNotEmpty) 'csrf': profile.token,
    };
    final out = <SongInfo>[];
    final seen = <String>{};
    int total = playlist.trackCount;
    const pageSize = 300;

    // 0. 优先走酷我移动端 pl3_getlist（uid + sid + devid/user/imei/jfencv 直拉私密与自建歌单）
    if (profile.userId.isNotEmpty && profile.token.isNotEmpty) {
      try {
        final nowMs = '${DateTime.now().millisecondsSinceEpoch}';
        final pl3Query =
            <String, String>{
                  'op': 'pl3_getlist',
                  'pid': playlist.id,
                  'sig': '0',
                  'uid': profile.userId,
                  'sid': profile.token,
                  'encode': 'utf-8',
                  'plat': 'ar',
                  'devid': 'WUxPX2hWXFduXg==',
                  'user': 'CkJGC2xcDAI+WAYYCEERVg==',
                  'prod': 'kwplayer_ar_12.2.8.0',
                  'source': 'kwplayer_ar_12.2.8.0_40.apk',
                  'corp': 'kuwo',
                  'locationid': '1',
                  'approval': 'false',
                  'city': '',
                  'province': '',
                  'imei': 'CkJGC2xcDAI+WAYYCEERVg==',
                  'ttime': nowMs,
                  'devicetype': 'NX809J',
                  'allpay': '0',
                  'notrace': '0',
                  'oaid': '',
                  'vipMode': '0',
                  'pn': '0',
                  'jfencv': 'devid,user,imei',
                }.entries
                .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
                .join('&');
        final txt = await _httpGetUtf8(
          _https('nplserver.kuwo.cn/pl.svc?$pl3Query'),
          headers: const {
            'User-Agent': 'Dalvik/2.1.0 (Linux; U; Android 16; NX809J)',
          },
        );
        final decoded = jsonDecode(txt) as Map?;
        final info = decoded?['info'] as Map?;
        final list = (info?['musiclist'] as List?) ?? const [];
        if (list.isNotEmpty) {
          final mapped = _mapKuwoRawTracks(list, defaultQuality);
          for (final s in mapped) {
            if (seen.add(s.id)) out.add(s);
          }
          onProgress?.call(out.length, out.length > total ? out.length : total);
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }

    // 1. 回退带登录 Cookie 调用 www.kuwo.cn/api/www/playlist/playListInfo（支持私密歌单）
    for (int pn = 1; pn <= 200; pn++) {
      try {
        final txt = await _httpGetUtf8(
          _https(
            'www.kuwo.cn/api/www/playlist/playListInfo?pid=${playlist.id}&pn=$pn&rn=$pageSize&httpsStatus=1',
          ),
          headers: headers,
        );
        final decoded = jsonDecode(txt) as Map?;
        final data = decoded?['data'] as Map?;
        final remoteTotal = (data?['total'] as num?)?.toInt() ?? 0;
        if (remoteTotal > total) total = remoteTotal;
        final list = (data?['musicList'] as List?) ?? const [];
        if (list.isEmpty) break;
        final mapped = _mapKuwoRawTracks(list, defaultQuality);
        int added = 0;
        for (final s in mapped) {
          if (seen.add(s.id)) {
            out.add(s);
            added++;
          }
        }
        if (added == 0) break;
        if (total > 0 && out.length >= total) break;
      } catch (_) {
        break;
      }
    }

    if (out.isNotEmpty) return out;

    // 2. 回退 nplserver 全量分页导入器
    final fakePlatform = ThirdPartyPlatform(
      id: 'kuwo',
      name: '酷我音乐',
      englishName: 'Kuwo',
      brandColor: const Color(0xFFFFA500),
      supportedMethods: const [],
    );
    final res = await PlatformPlaylistImporter.importFromPlatform(
      platform: fakePlatform,
      rawInput: playlist.id,
      defaultQuality: defaultQuality,
      cookieOrToken: profile.cookie,
      onProgress: onProgress,
    );
    return res.songs;
  }

  static Future<List<SongInfo>> _fetchQishuiPlaylistDetailPaged(
    String playlistId,
    AudioQuality defaultQuality,
  ) async {
    final out = <SongInfo>[];
    final seen = <String>{};
    String cursor = '0';
    for (int page = 0; page < 80; page++) {
      try {
        final url = _https(
          'beta-luna.douyin.com/luna/playlist/detail?playlist_id=$playlistId&cursor=$cursor&count=100',
        );
        final txt = await _httpGetUtf8(
          url,
          headers: const <String, String>{
            'User-Agent': 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
            'Accept': 'application/json, text/plain, */*',
          },
        );
        final dec = jsonDecode(txt);
        if (dec is! Map) break;
        if (dec['status_code'] != null && dec['status_code'] != 0) break;
        final rawList =
            (dec['media_resources'] as List?) ??
            (dec['medias'] as List?) ??
            const <dynamic>[];
        if (rawList.isEmpty) break;
        final compactBatch = <Map<String, dynamic>>[];
        for (final item in rawList) {
          if (item is! Map) continue;
          final entity = item['entity'] is Map
              ? item['entity'] as Map
              : const <String, dynamic>{};
          Map? track;
          if (entity['track'] is Map) {
            track = entity['track'] as Map;
          } else if (entity['track_wrapper'] is Map &&
              (entity['track_wrapper'] as Map)['track'] is Map) {
            track = (entity['track_wrapper'] as Map)['track'] as Map;
          } else if (item['track'] is Map) {
            track = item['track'] as Map;
          }
          if (track == null) continue;
          final name = (track['name'] ?? track['title'] ?? '')
              .toString()
              .trim();
          if (name.isEmpty) continue;
          final tid = (track['id'] ?? item['id'] ?? '').toString().trim();
          String artist = '';
          if (track['artists'] is List) {
            artist = (track['artists'] as List)
                .whereType<Map>()
                .map((a) => (a['name'] ?? '').toString().trim())
                .where((s) => s.isNotEmpty)
                .join(' / ');
          }
          if (artist.isEmpty) artist = '汽水音乐';
          String cover = '';
          final cm = track['url_cover'];
          if (cm is Map) {
            final urls = cm['urls'];
            final uri = (cm['uri'] ?? '').toString();
            if (urls is List && urls.isNotEmpty && uri.isNotEmpty) {
              cover = '${urls.first}$uri';
            } else if ((cm['url'] ?? '').toString().startsWith('http')) {
              cover = cm['url'].toString();
            }
          }
          compactBatch.add({
            'id': tid,
            'name': name,
            'artist': artist,
            'duration': (track['duration'] as num?)?.toInt() ?? 0,
            'cover': cover,
          });
        }
        for (final s in _parseQishuiCompactTracks(
          compactBatch,
          defaultQuality,
        )) {
          if (seen.add(s.id)) out.add(s);
        }
        final nextCur = (dec['next_cursor'] ?? '').toString().trim();
        if (nextCur.isEmpty || nextCur == cursor) break;
        if (dec['has_more'] == false) break;
        cursor = nextCur;
      } catch (_) {
        break;
      }
    }
    return out;
  }

  static Future<List<SongInfo>> _fetchQishuiAuthenticatedPlaylist({
    required PlatformRemotePlaylist playlist,
    required PlatformAccountProfile profile,
    required AudioQuality defaultQuality,
    void Function(int loaded, int total)? onProgress,
  }) async {
    // 本地喜欢回退歌单：直接从官方 media_collect_state + playable 缓存组装
    if (playlist.id == _kQishuiLocalLikedPlaylistId) {
      final local = await readQishuiLocalLibrary();
      final list = local?['likedTracks'] as List? ?? const <dynamic>[];
      final songs = _parseQishuiCompactTracks(list, defaultQuality);
      onProgress?.call(songs.length, songs.length);
      return songs;
    }

    // 1. 优先走免 Cookie 免签名的官方 playlist/detail 游标分页接口（支持数千首全量，避免分享预览仅 6 首截断）
    if (RegExp(r'^\d{6,25}$').hasMatch(playlist.id.trim())) {
      final fetched = await _fetchQishuiPlaylistDetailPaged(
        playlist.id.trim(),
        defaultQuality,
      );
      // 合并官方本地缓存 playlistOrderList 中已缓存的曲目（补齐部分仅本地可见曲目；Web 独立会话跳过防串号）
      final merged = <SongInfo>[...fetched];
      final seenIds = merged.map((e) => e.id).toSet();
      final isWebSess = await isQishuiWebSession(
        cookie: profile.cookie,
        userId: profile.userId,
      );
      if (!isWebSess && Platform.isAndroid) {
        try {
          final local = await readQishuiLocalLibrary();
          final pt = local?['playlistTracks'];
          final rawLocal = pt is Map ? pt[playlist.id.trim()] : null;
          if (rawLocal is List && rawLocal.isNotEmpty) {
            final localSongs = _parseQishuiCompactTracks(
              rawLocal,
              defaultQuality,
            );
            for (final s in localSongs) {
              if (seenIds.add(s.id)) merged.add(s);
            }
          }
        } catch (_) {}
      }
      if (merged.isNotEmpty) {
        onProgress?.call(merged.length, merged.length);
        return merged;
      }
    }

    // 2. 官方分享页 __loader 接口（免签名兜底，网页预览最多前 6 首）
    if (RegExp(r'^\d{6,25}$').hasMatch(playlist.id.trim())) {
      try {
        final loaderUrl =
            'https://music.douyin.com/qishui/share/playlist?playlist_id=${playlist.id.trim()}&__loader=playlist_page';
        final loaderTxt = await _httpGetUtf8(
          loaderUrl,
          headers: const <String, String>{
            'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
            'Accept': 'application/json, text/plain, */*',
          },
        );
        final dec = jsonDecode(loaderTxt);
        if (dec is Map && dec['medias'] is List) {
          final parsed = PlatformPlaylistImporter.parseQishuiShareMedias(
            dec,
            defaultQuality: defaultQuality,
          );
          if (parsed.songs.isNotEmpty) {
            onProgress?.call(parsed.songs.length, parsed.songs.length);
            return parsed.songs;
          }
        }
      } catch (_) {}

      // 兼容少数需要从 HTML _ROUTER_DATA 兜底解析的歌单页
      try {
        final html = await _httpGetUtf8(
          'https://music.douyin.com/qishui/share/playlist?playlist_id=${playlist.id.trim()}',
          headers: const <String, String>{
            'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
          },
        );
        final matches = RegExp(
          r'<script[^>]*>([\s\S]*?_ROUTER_DATA\s*=[\s\S]*?)</script>',
        ).allMatches(html).toList();
        if (matches.isNotEmpty) {
          final body = matches.first.group(1) ?? '';
          final s = body.indexOf('{');
          final e = body.lastIndexOf('}');
          if (s >= 0 && e > s) {
            final dec = jsonDecode(body.substring(s, e + 1));
            if (dec is Map && dec['loaderData'] is Map) {
              final ld = (dec['loaderData'] as Map)['playlist_page'];
              if (ld is Map) {
                final parsed = PlatformPlaylistImporter.parseQishuiShareMedias(
                  ld,
                  defaultQuality: defaultQuality,
                );
                if (parsed.songs.isNotEmpty) {
                  onProgress?.call(parsed.songs.length, parsed.songs.length);
                  return parsed.songs;
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    // 2. 回退原生鉴权接口（适用于个别原生网关在非 1000006 策略下放行的情况）
    final headers = _qishuiHeaders(profile.cookie);
    final out = <SongInfo>[];
    final seen = <String>{};
    String cursor = '';
    int total = playlist.trackCount;

    for (int page = 0; page < 100; page++) {
      final body = jsonEncode(<String, dynamic>{
        'playlistId': playlist.id,
        'cursor': cursor,
        'count': 200,
        'type': 0,
        'sortType': 0,
        'reverse': false,
        'feedPlaylistExtra': <String, dynamic>{},
      });
      try {
        final txt = await _httpPostJsonStr(
          _https('beta-luna.douyin.com/luna/playlist/detail?max_length=300'),
          body,
          headers: headers,
        );
        final decoded = jsonDecode(txt) as Map?;
        if (_qishuiStatusCode(decoded) == 1000016) {
          throw Exception('汽水音乐会话已失效（1000016），请先在官方汽水 App 内登录成功后再执行 Root 一键导入');
        }
        final mapped = parseQishuiTracksJson(decoded, defaultQuality);
        for (final s in mapped) {
          if (seen.add(s.id)) {
            out.add(s);
          }
        }
        onProgress?.call(out.length, total);
        final data = decoded?['data'] is Map
            ? decoded!['data'] as Map
            : decoded;
        final hasMore = data?['has_more'] == true || data?['hasMore'] == true;
        final nextCursor = (data?['next_cursor'] ?? data?['nextCursor'] ?? '')
            .toString()
            .trim();
        if (!hasMore || nextCursor.isEmpty || nextCursor == cursor) break;
        cursor = nextCursor;
      } catch (e) {
        if (e.toString().contains('1000016')) rethrow;
        break;
      }
    }
    return out;
  }

  static Future<List<SongInfo>> _fetchKugouAuthenticatedPlaylist({
    required PlatformRemotePlaylist playlist,
    required PlatformAccountProfile profile,
    required AudioQuality defaultQuality,
    void Function(int loaded, int total)? onProgress,
  }) async {
    final entries = <Map<String, dynamic>>[];
    final seen = <String>{};
    int total = playlist.trackCount;
    const pageSize = 300;

    final meta = _extractKugouClientMeta(profile.cookie);
    final preferLite = meta.appId == '3116';
    final stdVer = (!preferLite && meta.clientVer.isNotEmpty)
        ? meta.clientVer
        : '22009';
    final liteVer = (preferLite && meta.clientVer.isNotEmpty)
        ? meta.clientVer
        : '11440';
    final nofiltModes = <({String appid, String clientver, bool isLite})>[
      if (preferLite) (appid: '3116', clientver: liteVer, isLite: true),
      (appid: '1005', clientver: stdVer, isLite: false),
      if (!preferLite) (appid: '3116', clientver: liteVer, isLite: true),
    ];

    if (playlist.globalCollectionId.isNotEmpty) {
      // 1. 优先按 module/playlist_track_all.js 走无过滤全量接口 get_other_list_file_nofilt（保留无版权变灰曲目）
      for (final mode in nofiltModes) {
        for (int page = 1; page <= 200; page++) {
          try {
            final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
            final params = <String, String>{
              'appid': mode.appid,
              'area_code': '1',
              'begin_idx': '${(page - 1) * pageSize}',
              'clienttime': ts,
              'clientver': mode.clientver,
              'dfid': meta.dfid,
              'extend_fields': 'abtags,hot_cmt,popularization',
              'global_collection_id': playlist.globalCollectionId,
              'mid': meta.mid,
              'mode': '1',
              'pagesize': '$pageSize',
              'personal_switch': '1',
              'plat': '1',
              if (profile.token.isNotEmpty) 'token': profile.token,
              'type': '1',
              if (profile.userId.isNotEmpty) 'userid': profile.userId,
              'uuid': '-',
            };
            final sig = PlatformPlaylistImporter.signKugouParams(
              params,
              isWeb: false,
              isLite: mode.isLite,
            );
            final qs = params.entries
                .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
                .join('&');
            final txt = await _httpGetUtf8(
              _https(
                'gateway.kugou.com/pubsongs/v2/get_other_list_file_nofilt?$qs&signature=$sig',
              ),
              headers: _kugouGatewayHeaders(
                dfid: meta.dfid,
                mid: meta.mid,
                clienttime: ts,
                cookie: profile.cookie,
              ),
            );
            final decoded = jsonDecode(txt) as Map?;
            final dataMap = decoded?['data'] as Map?;
            final list =
                (dataMap?['songs'] ?? dataMap?['info'] ?? const []) as List;
            final count = (dataMap?['count'] as num?)?.toInt() ?? 0;
            if (count > total) total = count;
            if (list.isEmpty) break;
            int added = 0;
            for (final it in list) {
              if (it is! Map) continue;
              final m = Map<String, dynamic>.from(it);
              final h = PlatformPlaylistImporter.extractKugouHash(m);
              final key = h.isNotEmpty
                  ? 'h:$h'
                  : 'n:${(m['name'] ?? m['filename'] ?? '').toString().trim().toLowerCase()}';
              if (key == 'n:' || !seen.add(key)) continue;
              entries.add(m);
              added++;
            }
            onProgress?.call(entries.length, total);
            if (added == 0) break;
            if (total > 0 && entries.length >= total) break;
          } catch (_) {
            break;
          }
        }
        if (entries.isNotEmpty) break;
      }

      // 2. 兜底回退公开 pubsongs v2/get_other_list_file
      if (entries.isEmpty) {
        for (int page = 1; page <= 200; page++) {
          try {
            final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
            final params = <String, String>{
              'appid': '1005',
              'area_code': '1',
              'clienttime': ts,
              'clientver': '11589',
              'global_collection_id': playlist.globalCollectionId,
              'module': 'CloudMusic',
              'need_sort': '1',
              'page': '$page',
              'pagesize': '$pageSize',
              'specialid': '0',
              'type': '0',
              'userid': '0',
            };
            final sig = PlatformPlaylistImporter.signKugouParams(
              params,
              isWeb: false,
            );
            final qs = params.entries
                .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
                .join('&');
            final txt = await _httpGetUtf8(
              _http(
                'pubsongs.kugou.com/v2/get_other_list_file?$qs&signature=$sig',
              ),
            );
            final decoded = jsonDecode(txt) as Map?;
            final dataMap = decoded?['data'] as Map?;
            final list = (dataMap?['info'] as List?) ?? const [];
            final count = (dataMap?['count'] as num?)?.toInt() ?? 0;
            if (count > total) total = count;
            if (list.isEmpty) break;
            int added = 0;
            for (final it in list) {
              if (it is! Map) continue;
              final m = Map<String, dynamic>.from(it);
              final h = PlatformPlaylistImporter.extractKugouHash(m);
              final key = h.isNotEmpty
                  ? 'h:$h'
                  : 'n:${(m['name'] ?? m['filename'] ?? '').toString().trim().toLowerCase()}';
              if (key == 'n:' || !seen.add(key)) continue;
              entries.add(m);
              added++;
            }
            onProgress?.call(entries.length, total);
            if (added == 0) break;
            if (total > 0 && entries.length >= total) break;
          } catch (_) {
            break;
          }
        }
      }
    }

    if (entries.isEmpty) return const [];
    return PlatformPlaylistImporter.buildKugouSongsFromEntries(
      entries,
      defaultQuality,
    );
  }

  static SongInfo? _mapNetEaseSingleTrack(
    Map<dynamic, dynamic> t,
    AudioQuality defaultQuality,
  ) {
    final id = t['id']?.toString() ?? '';
    final title = t['name']?.toString() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final artists = (t['ar'] as List? ?? t['artists'] as List? ?? const [])
        .whereType<Map>()
        .map((a) => a['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .join(' / ');
    final dtMs =
        (t['dt'] as num?)?.toInt() ?? (t['duration'] as num?)?.toInt() ?? 0;
    return SongInfo(
      id: 'wy_$id',
      title: title,
      artist: artists.isEmpty ? '网易云音乐' : artists,
      quality: defaultQuality,
      duration: Duration(milliseconds: dtMs.clamp(0, 36000000)),
      initialPosition: Duration.zero,
      lyrics: [
        LyricLine(
          timestamp: Duration.zero,
          text: '$title - ${artists.isEmpty ? '网易云音乐' : artists}',
        ),
      ],
      formatCode: '网易最近播放',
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
    );
  }

  static Future<Uint8List> _httpGetRawBytes(
    String url, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.persistentConnection = false;
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Dalvik/2.1.0 (Linux; U; Android 16; NX809J Build/BP2A.250605.031.A3)',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return Uint8List.fromList(bytes);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _httpGetUtf8(
    String url, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _httpPostJsonStr(
    String url,
    String body, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      req.add(utf8.encode(body));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }
}
