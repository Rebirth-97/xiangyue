import '../models/gitee_service_models.dart';
import 'app_log_service.dart';

/// Web 端 Gitee 反馈与更新推送服务（安全降级，避免 dart:io 依赖）
class GiteeFeedbackUpdateService {
  static Future<DeviceDiagnosticInfo> collectDeviceDiagnostics({
    required String screenMetrics,
    required String appStateSummary,
  }) async {
    return DeviceDiagnosticInfo(
      appName: AppVersionMeta.appName,
      appVersion: AppVersionMeta.currentVersion,
      buildNumber: AppVersionMeta.currentBuildNumber.toString(),
      packageName: AppVersionMeta.packageName,
      platform: 'Web Browser',
      osVersion: 'Web Runtime',
      manufacturer: 'Web',
      brand: 'Browser',
      model: 'Web Client',
      device: 'web',
      supportedAbis: 'wasm/js',
      screenMetrics: screenMetrics,
      memorySummary: 'Browser Managed',
      appStateSummary: appStateSummary,
      collectedAtIso: DateTime.now().toIso8601String(),
    );
  }

  static Future<GiteeActionResult> testConnection(GiteeConfig config) async {
    AppLogService.instance.log('Gitee', 'Web 预览端暂不支持直连 Gitee API (CORS 限制)');
    return const GiteeActionResult(
      ok: false,
      message: 'Web 预览模式受浏览器跨域限制，请在 Android 真机上测试连通性或直接推送',
    );
  }

  static Future<GiteeActionResult> submitFeedback({
    required GiteeConfig config,
    required FeedbackSubmissionPayload payload,
  }) async {
    return const GiteeActionResult(
      ok: false,
      message: 'Web 预览模式请点击「复制并打开」前往 Gitee Issues 粘贴提交，Android 端支持一键直推',
    );
  }

  static Future<GiteeActionResult> checkLatestRelease({
    required GiteeConfig config,
    String currentVersion = AppVersionMeta.currentVersion,
    int currentBuildNumber = AppVersionMeta.currentBuildNumber,
  }) async {
    return const GiteeActionResult(
      ok: false,
      message: 'Web 预览模式受跨域限制，请在 Android 真机上检查 Gitee 更新推送',
    );
  }

  static Future<GiteeActionResult> downloadAndInstallApk({
    required String downloadUrl,
    required String fileName,
    void Function(double progress, String status)? onProgress,
  }) async {
    return const GiteeActionResult(
      ok: false,
      message: '仅 Android 端支持应用内下载并安装 APK',
    );
  }

  static Future<bool> openExternalUrl(String url) async => false;
}
