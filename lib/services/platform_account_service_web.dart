import 'dart:typed_data';

import '../models/mock_music_data.dart';
import '../models/platform_account_models.dart';
import '../models/player_settings.dart';

/// Web 端占位实现（受浏览器同源策略限制，扫码/手机号登录与账号同步仅在 Android 端运行）
class PlatformAccountService {
  PlatformAccountService._();

  static const Set<String> supportedAccountPlatforms = {
    'kugou',
    'netease',
    'qqmusic',
    'kuwo',
  };

  static bool supportsAccountLogin(String platformId) =>
      supportedAccountPlatforms.contains(platformId);

  static PlatformWebLoginResult buildManualMobileSession({
    required String platformId,
    required String rawCredential,
    String userId = '',
    String appId = '',
  }) {
    return const PlatformWebLoginResult(ok: false, message: 'Web 端暂不支持凭证导入');
  }

  static Future<PlatformWebLoginResult> extractMobileAppAuthWithRoot(
    String platformId, {
    bool preferLite = false,
  }) async {
    return const PlatformWebLoginResult(
      ok: false,
      message: 'Root 一键获取移动端认证仅在 Android 手机端支持',
    );
  }

  static Future<({bool ok, String message})> sendKugouSmsCode(
    String mobile, {
    bool isLite = false,
  }) async {
    return (ok: false, message: '请在 Android 手机端使用手机号验证码登录');
  }

  static Future<PlatformWebLoginResult> loginKugouWithSmsCode({
    required String mobile,
    required String code,
    bool isLite = false,
  }) async {
    return const PlatformWebLoginResult(
      ok: false,
      message: '请在 Android 手机端使用手机号验证码登录',
    );
  }

  static Future<({bool ok, String message})> saveQrImageToGallery(
    Uint8List bytes,
  ) async {
    return (ok: false, message: 'Web 端不支持保存到相册');
  }

  static Future<void> logout(ThirdPartyPlatform platform) async {}

  static Future<PlatformAccountOverview?> fetchAccountOverview({
    required String platformId,
    required String cookie,
    String userId = '',
    String token = '',
    AudioQuality defaultQuality = AudioQuality.hiRes,
  }) async {
    return null;
  }

  static Future<AccountBatchImportResult> importSelectedData({
    required ThirdPartyPlatform platform,
    required PlatformAccountOverview overview,
    required AccountImportSelection selection,
    required AudioQuality defaultQuality,
    void Function(String stage, int loaded, int total)? onProgress,
  }) async {
    return const AccountBatchImportResult(
      success: false,
      message: 'Web 端暂不支持账号数据批量同步',
    );
  }
}
