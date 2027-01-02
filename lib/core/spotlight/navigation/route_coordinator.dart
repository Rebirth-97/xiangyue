/// M07：跨页面 / 跨抽屉表面协调器接口
///
/// 负责在引导步骤跨越不同视图表面（例如主播放器 ↔ 调音台侧滑抽屉 ↔ 沉浸侧滑抽屉）时，
/// 统一调度目标界面展开/收起并等待动画及布局稳定，确保 GlobalKey 坐标测量零偏差。
abstract class GuideSurfaceCoordinator {
  const GuideSurfaceCoordinator();

  /// 确保指定 surfaceId 已展示并完成过渡动画
  Future<void> ensureSurface(String surfaceId);

  /// 引导完成、跳过或异常退出时恢复到根播放界面（自动收起已展开的侧滑抽屉）
  Future<void> resetToRootSurface();
}

/// 基于回调的轻量协调器实现，方便宿主页面注入抽屉/路由控制逻辑
class CallbackSurfaceCoordinator extends GuideSurfaceCoordinator {
  const CallbackSurfaceCoordinator({
    required this.onEnsureSurface,
    required this.onResetToRootSurface,
  });

  final Future<void> Function(String surfaceId) onEnsureSurface;
  final Future<void> Function() onResetToRootSurface;

  @override
  Future<void> ensureSurface(String surfaceId) => onEnsureSurface(surfaceId);

  @override
  Future<void> resetToRootSurface() => onResetToRootSurface();
}
