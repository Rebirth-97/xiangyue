import '../models/gitee_service_models.dart';

/// Web 端静默上报占位
class UsageAnalyticsService {
  UsageAnalyticsService._();

  static Future<void> recordAppLaunch({
    required GiteeConfig giteeConfig,
  }) async {}
}
