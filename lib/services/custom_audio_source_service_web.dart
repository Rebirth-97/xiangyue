import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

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
}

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

/// 在线音源仓库只读全平台探测结果（Web 端兼容模型）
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

  bool get isHighQuality =>
      valid && (okPlatformCount >= 3 || (okPlatformCount >= 2 && sqPlatformCount >= 2));
}

/// Web 端占位实现（浏览器跨域与安全限制，自定义 JS 音源引擎在 Android 手机端完整运行）
class CustomAudioSourceService {
  CustomAudioSourceService._();

  static Future<CustomAudioSource> importFromUrl(
    String url, {
    String? hintName,
    bool isBuiltInRepoOrigin = false,
  }) async {
    throw UnsupportedError('Web 端受浏览器跨域限制，请在 Android 手机端导入自定义 JS 音源');
  }

  static Future<CustomAudioSource> importFromLocalFile(String filePath) async {
    throw UnsupportedError('Web 端不支持直接读取本地文件路径，请在 Android 手机端操作');
  }

  static Future<CustomAudioSource> importFromScriptText({
    required String rawScript,
    required String sourceUrl,
    required String fallbackName,
  }) async {
    throw UnsupportedError('Web 端不支持导入本地自定义 JS 音源，请在 Android 手机端操作');
  }

  static Future<({bool ok, bool cancelled, String? fileName, String? uri, String? content, String? error})>
      pickLocalJsFileWithSystemPicker() async => (
        ok: false,
        cancelled: false,
        fileName: null,
        uri: null,
        content: null,
        error: 'Web 端不支持系统本地文件选择器',
      );

  static Future<List<({String name, String path, int sizeBytes})>>
      listLocalJsFilesInDirectory(String dirPath) async => const [];

  static Map<String, dynamic> buildNormalizedLxMusicInfo({
    required String platformCode,
    required Map<String, dynamic> rawMusicInfo,
  }) =>
      Map<String, dynamic>.from(rawMusicInfo);

  static int computeStrictTrackMatchScore({
    required String expectedTitle,
    required String expectedArtist,
    required String candidateTitle,
    required String candidateArtist,
  }) =>
      expectedTitle.trim().toLowerCase() == candidateTitle.trim().toLowerCase() ? 10 : 0;

  static Future<ResolveUrlResult> resolvePlayableUrl({
    required CustomAudioSource source,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
  }) async {
    return const ResolveUrlResult(
      success: false,
      message: 'Web 端不支持原生 JS 音源取链，请在 Android 手机端试听',
    );
  }

  static Future<({ResolveUrlResult result, CustomAudioSource? winner})> raceFastestPlayableUrl({
    required List<CustomAudioSource> sources,
    required String platformCode,
    required AudioQuality quality,
    required Map<String, dynamic> musicInfo,
    bool probeUrl = true,
  }) async {
    return (
      result: const ResolveUrlResult(success: false, message: 'Web 端不支持原生 JS 音源取链'),
      winner: null,
    );
  }

  static Future<SourceUpdateCheckResult> checkAndUpdateSource(
    CustomAudioSource source,
  ) async => const SourceUpdateCheckResult(
    checked: false,
    updated: false,
    message: 'Web 端不支持远程检查更新音源',
  );

  static Future<({int checkedCount, int updatedCount, int failedCount, List<String> details})>
      checkAndUpdateAllSources(List<CustomAudioSource> sources) async =>
      (checkedCount: 0, updatedCount: 0, failedCount: 0, details: const <String>[]);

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

  static bool moveSourceOrder(
    List<CustomAudioSource> sources,
    String sourceId, {
    required bool moveUp,
  }) => false;

  static ({int restoredSources, int clearedUrls}) restoreAllInvalidSources(
    PlayerSettings settings,
  ) {
    int restored = 0;
    for (final s in settings.customSources) {
      if (s.isInvalid) {
        s.isInvalid = false;
        restored++;
      }
    }
    final cleared = settings.invalidSourceUrls.length;
    settings.invalidSourceUrls.clear();
    return (restoredSources: restored, clearedUrls: cleared);
  }

  static bool restoreSingleInvalidSource(
    PlayerSettings settings,
    String sourceId,
  ) => false;

  static Future<FullPlatformCheckupResult> testCustomSourceAllPlatforms(
    CustomAudioSource source, {
    bool probeUrl = true,
  }) async => const FullPlatformCheckupResult(
    items: [],
    anySuccess: false,
    summaryLine: 'Web 端不支持全平台体检',
    badgesMap: {},
  );

  static Future<({CustomAudioSource? imported, bool valid, int? latencyMs, String message})>
      validateAndImportRepoItem(
    RepoAudioSourceItem item, {
    bool isBuiltInRepo = true,
  }) async {
    return (imported: null, valid: false, latencyMs: null, message: '请在 Android 手机端检测');
  }

  static Future<int> ensureBuiltInAudioSourcesLoaded(
    PlayerSettings settings, {
    Future<String> Function(String assetPath)? assetLoader,
  }) async => 0;

  static int scoreSourceForRanking(CustomAudioSource source) => 0;

  static CustomAudioSource? sortSourcesByHealthAndQuality(
    List<CustomAudioSource> sources,
  ) => sources.isNotEmpty ? sources.first : null;

  static bool isPeriodicSourceCheckupDue(
    PlayerSettings settings, {
    Duration interval = const Duration(hours: 24),
    DateTime? now,
  }) => false;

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
  }) async => (
    executed: false,
    checkedCount: 0,
    validCount: 0,
    bestSource: null,
  );

  static Future<void> clearCachedRepoProbeResults() async {}

  static Future<Map<String, RepoSourceProbeResult>> loadCachedRepoProbeResults({
    DateTime? now,
  }) async => const {};

  static Future<void> saveRepoProbeResults(
    Map<String, RepoSourceProbeResult> updates,
  ) async {}

  static Future<RepoSourceProbeResult> probeOnlineRepoItemReadOnly(
    RepoAudioSourceItem item, {
    String repoId = '',
    String repoName = '',
    DateTime? now,
  }) async => RepoSourceProbeResult(
    downloadUrl: item.downloadUrl,
    name: item.name,
    repoId: repoId,
    repoName: repoName,
    valid: false,
    okPlatformCount: 0,
    sqPlatformCount: 0,
    badgesMap: const {},
    summaryLine: 'Web 端不支持在线探测',
    score: -1000000,
    probedAtMs: 0,
  );

  static bool isOnlineRepoProbeDue(
    PlayerSettings settings, {
    Duration interval = const Duration(hours: 24),
    DateTime? now,
  }) => false;

  static bool isOnlineSourceBetterThanLocalDefault(
    RepoSourceProbeResult online,
    CustomAudioSource? localDefault,
  ) => false;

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
  }) async => (
    executed: false,
    probedCount: 0,
    validCount: 0,
    recommended: const <RepoSourceProbeResult>[],
    autoUpgradedSource: null,
  );

  static List<RepoSourceProbeResult> getRecommendedOnlineRepoSources(
    PlayerSettings settings, {
    Map<String, RepoSourceProbeResult>? probesOverride,
  }) => const [];

  static List<RepoAudioSourceItem> sortRepoItemsWithProbes(
    List<RepoAudioSourceItem> items,
    Map<String, RepoSourceProbeResult> probes,
  ) => List<RepoAudioSourceItem>.from(items);

  static Future<CustomAudioSource?> autoDetectAndDownloadBestMultiPlatformSource(
    PlayerSettings settings,
  ) async =>
      null;

  static Future<ResolveUrlResult> testCustomSource(CustomAudioSource source) async {
    return const ResolveUrlResult(
      success: false,
      message: '请在 Android 手机端测试 JS 音源取链',
    );
  }

  static Future<List<RepoAudioSourceItem>> fetchRepository(
    AudioSourceRepoConfig repo, {
    bool forceRefresh = false,
  }) async =>
      const [];

  static Future<List<RepoAudioSourceItem>> fetchLx77Repository() async => const [];

  static Future<List<RepoAudioSourceItem>> fetchNairocyRepository() async => const [];

  static Future<List<SongInfo>> searchOnlineSongs({
    required String keyword,
    required String platformCode,
    required AudioQuality defaultQuality,
    Future<String> Function(String url, String body, Map<String, String> headers)?
        qqPostOverride,
  }) async =>
      const [];
}
