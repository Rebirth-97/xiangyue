/// 《享乐》当前应用版本元数据（与 pubspec.yaml 保持同步）
class AppVersionMeta {
  static const String appName = '享乐 (XiangYue)';
  static const String packageName = 'com.xiangyue.daoyan.music';
  static const String currentVersion = '1.4.7';
  static const int currentBuildNumber = 12;
  static const String authorName = 'Rebirth-97';
  static const String contactQq = '1129296280';
  static const String qqGroupName = '享乐音乐官方交流群';
  static const String qqGroupUrl = 'https://qm.qq.com/q/AvgbylwZWM';
  static const String githubRepoPath = 'Rebirth-97/xiangyue';
  static const String githubUrl = 'https://' 'github.com/$githubRepoPath';
  static const String licenseName = 'Apache License 2.0';
}

/// Gitee 反馈与更新推送配置模型（持久化在 PlayerSettings 中）
class GiteeConfig {
  static const String defaultOwner = 'dream-feather-97';
  static const String defaultRepo = 'xiangyue';
  static const String defaultAccessToken = 'ea2b572dbc192ef21209879c4e2243f8';
  static const String defaultFeedbackDir = 'feedback';

  GiteeConfig({
    this.owner = defaultOwner,
    this.repo = defaultRepo,
    this.accessToken = defaultAccessToken,
    this.feedbackDir = defaultFeedbackDir,
    this.autoCheckUpdateOnLaunch = true,
    this.enableUpdatePushDialog = true,
    this.ignoredVersion = '',
    this.lastCheckedAt = '',
    this.lastKnownLatestVersion = '',
  });

  String owner;
  String repo;
  String accessToken;
  String feedbackDir;
  bool autoCheckUpdateOnLaunch;
  bool enableUpdatePushDialog;
  String ignoredVersion;
  String lastCheckedAt;
  String lastKnownLatestVersion;

  String get normalizedFeedbackDir {
    final cleaned = feedbackDir
        .trim()
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'^/+|/+$'), '');
    return cleaned.isEmpty ? defaultFeedbackDir : cleaned;
  }

  String get repoFullPath => '${owner.trim()}/${repo.trim()}';
  String get repoWebUrl => 'https://gitee.com/${owner.trim()}/${repo.trim()}';
  String get newIssueWebUrl => '$repoWebUrl/issues/new';
  String get releasesWebUrl => '$repoWebUrl/releases';
  bool get hasValidRepo => owner.trim().isNotEmpty && repo.trim().isNotEmpty;
  bool get hasAccessToken => accessToken.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'owner': owner,
        'repo': repo,
        'accessToken': accessToken,
        'feedbackDir': feedbackDir,
        'autoCheckUpdateOnLaunch': autoCheckUpdateOnLaunch,
        'enableUpdatePushDialog': enableUpdatePushDialog,
        'ignoredVersion': ignoredVersion,
        'lastCheckedAt': lastCheckedAt,
        'lastKnownLatestVersion': lastKnownLatestVersion,
      };

  factory GiteeConfig.fromJson(Map<String, dynamic> json) => GiteeConfig(
        owner: (json['owner'] as String?)?.trim().isNotEmpty == true
            ? (json['owner'] as String).trim()
            : defaultOwner,
        repo: (json['repo'] as String?)?.trim().isNotEmpty == true
            ? (json['repo'] as String).trim()
            : defaultRepo,
        accessToken: (json['accessToken'] as String?)?.trim().isNotEmpty == true
            ? (json['accessToken'] as String).trim()
            : defaultAccessToken,
        feedbackDir: (json['feedbackDir'] as String?)?.trim().isNotEmpty == true
            ? (json['feedbackDir'] as String).trim()
            : defaultFeedbackDir,
        autoCheckUpdateOnLaunch: (json['autoCheckUpdateOnLaunch'] as bool?) ?? true,
        enableUpdatePushDialog: (json['enableUpdatePushDialog'] as bool?) ?? true,
        ignoredVersion: (json['ignoredVersion'] as String?) ?? '',
        lastCheckedAt: (json['lastCheckedAt'] as String?) ?? '',
        lastKnownLatestVersion: (json['lastKnownLatestVersion'] as String?) ?? '',
      );
}

/// 反馈需求类型
enum FeedbackCategory {
  featureRequest('功能开发需求', 'feature', '需求'),
  bugReport('Bug 问题反馈', 'bug', '缺陷'),
  uxSuggestion('体验优化建议', 'enhancement', '建议');

  const FeedbackCategory(this.label, this.giteeLabel, this.giteeIssueType);
  final String label;
  final String giteeLabel;
  final String giteeIssueType;
}

/// 当前设备必要诊断参数（已脱敏，不含账号密码与私人令牌）
class DeviceDiagnosticInfo {
  const DeviceDiagnosticInfo({
    required this.appName,
    required this.appVersion,
    required this.buildNumber,
    required this.packageName,
    required this.platform,
    required this.osVersion,
    required this.manufacturer,
    required this.brand,
    required this.model,
    required this.device,
    required this.supportedAbis,
    required this.screenMetrics,
    required this.memorySummary,
    required this.appStateSummary,
    required this.collectedAtIso,
    this.nativeLogcatExcerpt = '',
  });

  final String appName;
  final String appVersion;
  final String buildNumber;
  final String packageName;
  final String platform;
  final String osVersion;
  final String manufacturer;
  final String brand;
  final String model;
  final String device;
  final String supportedAbis;
  final String screenMetrics;
  final String memorySummary;
  final String appStateSummary;
  final String collectedAtIso;
  final String nativeLogcatExcerpt;

  String toMarkdownTable() {
    final buf = StringBuffer()
      ..writeln('| 参数项 | 当前值 |')
      ..writeln('| --- | --- |')
      ..writeln('| 应用名称 | $appName |')
      ..writeln('| 应用版本 | v$appVersion (Build $buildNumber) |')
      ..writeln('| 包名 | `$packageName` |')
      ..writeln('| 运行平台 | $platform |')
      ..writeln('| 系统版本 | $osVersion |')
      ..writeln('| 设备品牌/厂商 | $brand / $manufacturer |')
      ..writeln('| 设备型号/代号 | $model ($device) |')
      ..writeln('| CPU ABI | $supportedAbis |')
      ..writeln('| 屏幕参数 | $screenMetrics |')
      ..writeln('| 内存占用 | $memorySummary |')
      ..writeln('| 曲库与状态 | $appStateSummary |')
      ..writeln('| 采集时间 | $collectedAtIso |');
    return buf.toString().trimRight();
  }
}

/// 反馈推送载荷
class FeedbackSubmissionPayload {
  const FeedbackSubmissionPayload({
    required this.category,
    required this.title,
    required this.description,
    this.contact = '',
    this.includeDeviceInfo = true,
    this.includeRuntimeLogs = true,
    this.deviceInfo,
    this.runtimeLogs = '',
  });

  final FeedbackCategory category;
  final String title;
  final String description;
  final String contact;
  final bool includeDeviceInfo;
  final bool includeRuntimeLogs;
  final DeviceDiagnosticInfo? deviceInfo;
  final String runtimeLogs;

  String buildIssueTitle() => '[${category.label}] ${title.trim()}';

  String buildIssueBody() {
    final buf = StringBuffer();
    buf.writeln('### 反馈类型');
    buf.writeln('- ${category.label}');
    if (contact.trim().isNotEmpty) {
      buf.writeln('- 联系方式：${contact.trim()}');
    }
    buf.writeln();
    buf.writeln('### 需求 / 问题描述');
    buf.writeln(description.trim().isEmpty ? '(未填写详细描述)' : description.trim());
    buf.writeln();

    if (includeDeviceInfo && deviceInfo != null) {
      buf.writeln('### 当前设备必要参数');
      buf.writeln(deviceInfo!.toMarkdownTable());
      buf.writeln();
    }

    if (includeRuntimeLogs) {
      buf.writeln('### App 运行时日志');
      buf.writeln('<details>');
      buf.writeln('<summary>点击展开应用运行时日志</summary>');
      buf.writeln();
      buf.writeln('```log');
      buf.writeln(runtimeLogs.trim().isEmpty ? '(暂无应用运行时日志)' : runtimeLogs.trim());
      buf.writeln('```');
      if (deviceInfo != null && deviceInfo!.nativeLogcatExcerpt.trim().isNotEmpty) {
        buf.writeln();
        buf.writeln('#### Android 进程 Logcat 节选');
        buf.writeln('```log');
        buf.writeln(deviceInfo!.nativeLogcatExcerpt.trim());
        buf.writeln('```');
      }
      buf.writeln('</details>');
    }
    return buf.toString().trimRight();
  }
}

/// Gitee 版本更新信息（支持仓库根目录 version.json 与 Gitee Releases 双源）
class GiteeReleaseInfo {
  const GiteeReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.publishedAt,
    required this.htmlUrl,
    required this.hasNewerVersion,
    this.versionCode,
    this.apkDownloadUrl,
    this.apkFileName,
    this.apkSizeBytes,
    this.directDownload = true,
    this.forceUpdate = false,
    this.sha256 = '',
    this.sourceType = 'release',
  });

  final String tagName;
  final String version;
  final String name;
  final String body;
  final String publishedAt;
  final String htmlUrl;
  final bool hasNewerVersion;
  final int? versionCode;
  final String? apkDownloadUrl;
  final String? apkFileName;
  final int? apkSizeBytes;
  final bool directDownload;
  final bool forceUpdate;
  final String sha256;
  final String sourceType;

  String get apkSizeLabel {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return '';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
}

/// Gitee API 操作通用结果
class GiteeActionResult {
  const GiteeActionResult({
    required this.ok,
    required this.message,
    this.issueNumber,
    this.issueUrl,
    this.filePath,
    this.release,
    this.httpStatus,
  });

  final bool ok;
  final String message;
  final String? issueNumber;
  final String? issueUrl;
  final String? filePath;
  final GiteeReleaseInfo? release;
  final int? httpStatus;
}

/// 语义化版本号规范化与比较工具（如 v1.0.3 vs 1.0.10 -> 1.0.10 > 1.0.3）
class SemVerUtils {
  static String normalize(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(r'(\d+(?:\.\d+){1,3})').firstMatch(trimmed);
    if (match != null) return match.group(1)!;
    return trimmed.replaceFirst(RegExp(r'^[vV]'), '');
  }

  /// 返回 > 0 表示 a > b，0 表示相等，< 0 表示 a < b
  static int compare(String a, String b) {
    final pa = normalize(a).split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = normalize(b).split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
