import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/mock_music_data.dart';
import '../models/platform_account_models.dart';
import '../models/player_settings.dart';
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
      if (platformId == 'qishui') {
        final alive = await _checkQishuiSessionAlive(built.cookie);
        if (alive == false) {
          return PlatformWebLoginResult(
            ok: false,
            cookie: built.cookie,
            userId: built.userId,
            token: built.token,
            nickname: built.nickname,
            message: '已提取到本机汽水 Cookie，但服务端判定登录会话已失效（1000016）：官方汽水 App 当前本身处于未登录状态。请先在官方汽水音乐 App 内手动登录成功（抖音一键登录或手机号登录），再回到本页重新点击「Root 一键导入」。',
          );
        }
      }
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
  static Map<String, String> _kugouGatewayHeaders({
    String dfid = '-',
    String mid = '',
    Object? clienttime,
    String cookie = '',
    String userId = '',
    String xRouter = '',
    String clientVer = '22009',
  }) =>
      {
        'User-Agent': 'Android15-1070-11083-46-0-NetMusic-wifi',
        'dfid': dfid.isEmpty ? '-' : dfid,
        if (mid.isNotEmpty) 'mid': mid,
        if (clienttime != null) 'clienttime': '$clienttime',
        if (cookie.isNotEmpty) 'Cookie': cookie,
        if (userId.isNotEmpty) 'userid': userId,
        if (xRouter.isNotEmpty) 'x-router': xRouter,
        'clientver': clientVer,
      };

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

    final headers = _qishuiHeaders(cookie);
    String uid = userId.trim().isNotEmpty ? userId.trim() : creds.userId;
    String nickname = creds.nickname;
    String avatarUrl = '';

    // 原生会话有效性检查：1000016 表示官方会话在服务端已过期，返回 null 交由 UI 提示重新登录官方 App 后导入
    final alive = await _checkQishuiSessionAlive(cookie);
    if (alive == false) return null;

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
      if (_qishuiStatusCode(decoded) == 1000016) return null;
      final parsed = parseQishuiPlaylistsJson(decoded);
      if (parsed.liked != null) {
        liked = parsed.liked;
        seenIds.add(parsed.liked!.id);
      }
      for (final pl in parsed.others) {
        if (seenIds.add(pl.id)) playlists.add(pl);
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
      recentTracks: const <SongInfo>[],
      playlists: playlists,
      statusNote: (liked == null && playlists.isEmpty)
          ? '汽水原生会话校验通过，但暂未读取到自建/收藏歌单（若官方 App 内刚新建歌单，可重新点「提取凭证/刷新」）'
          : '已读取汽水原生歌单；导入的曲目会自动通过已启用的自定义 JS 音源跨平台同名换源播放',
    );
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

  static Future<List<SongInfo>> _fetchQishuiAuthenticatedPlaylist({
    required PlatformRemotePlaylist playlist,
    required PlatformAccountProfile profile,
    required AudioQuality defaultQuality,
    void Function(int loaded, int total)? onProgress,
  }) async {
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
