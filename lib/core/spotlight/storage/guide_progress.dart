/// M08：引导进度持久化数据模型
class GuideProgress {
  const GuideProgress({
    required this.guideId,
    required this.guideVersion,
    required this.status,
    this.lastStepId,
    this.completedStepIds = const <String>[],
    this.skipped = false,
    this.completedAtMillis,
    this.allowReplay = true,
  });

  final String guideId;
  final int guideVersion;

  /// 状态字符串：not_started / in_progress / completed / skipped
  final String status;
  final String? lastStepId;
  final List<String> completedStepIds;
  final bool skipped;
  final int? completedAtMillis;
  final bool allowReplay;

  bool get isFinished => status == 'completed' || status == 'skipped';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'guideId': guideId,
        'guideVersion': guideVersion,
        'status': status,
        'lastStepId': lastStepId,
        'completedStepIds': completedStepIds,
        'skipped': skipped,
        'completedAt': completedAtMillis,
        'allowReplay': allowReplay,
      };

  factory GuideProgress.fromJson(Map<String, dynamic> json) {
    final rawCompleted = json['completedStepIds'];
    final completedList = rawCompleted is List
        ? rawCompleted.map((e) => e.toString()).toList()
        : const <String>[];
    return GuideProgress(
      guideId: (json['guideId'] ?? '').toString(),
      guideVersion: (json['guideVersion'] is int)
          ? json['guideVersion'] as int
          : int.tryParse('${json['guideVersion'] ?? 1}') ?? 1,
      status: (json['status'] ?? 'not_started').toString(),
      lastStepId: json['lastStepId']?.toString(),
      completedStepIds: completedList,
      skipped: json['skipped'] == true,
      completedAtMillis: json['completedAt'] is int
          ? json['completedAt'] as int
          : int.tryParse('${json['completedAt'] ?? ''}'),
      allowReplay: json['allowReplay'] != false,
    );
  }
}
