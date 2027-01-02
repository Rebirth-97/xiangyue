import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'guide_progress.dart';

/// M08：基于 SharedPreferences 的引导状态持久化服务（兼容版本演进与损坏兜底）
class GuideStorage {
  const GuideStorage();

  static const String _keyPrefix = 'xiangyue_spotlight_guide_v1_';

  String _storageKey(String guideId) => '$_keyPrefix$guideId';

  Future<GuideProgress?> loadProgress(String guideId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey(guideId));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final progress = GuideProgress.fromJson(decoded);
      if (progress.guideId.isEmpty) return null;
      return progress;
    } catch (_) {
      // 存储数据损坏时静默降级为未完成，避免阻塞主界面启动
      return null;
    }
  }

  Future<void> saveProgress(GuideProgress progress) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey(progress.guideId),
        jsonEncode(progress.toJson()),
      );
    } catch (_) {
      // 忽略存储写入异常
    }
  }

  /// 判断某引导流程是否需要自动弹出：
  /// - 无记录 → 需要弹出
  /// - 未完成（in_progress）→ 需要恢复
  /// - 已完成但当前流程版本更高 → 重新触发该增量流程
  Future<bool> shouldShowGuide({
    required String guideId,
    required int currentVersion,
  }) async {
    final saved = await loadProgress(guideId);
    if (saved == null) return true;
    if (saved.guideVersion < currentVersion) return true;
    return !saved.isFinished;
  }

  Future<void> clearProgress(String guideId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey(guideId));
    } catch (_) {}
  }
}
