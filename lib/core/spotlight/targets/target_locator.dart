import 'package:material_ui/material_ui.dart';
import '../spotlight_config.dart';
import 'target_geometry.dart';
import 'target_registry.dart';

/// M02：基于 GlobalKey 与 Overlay 参照系的精准控件定位器
class TargetLocator {
  const TargetLocator({GuideTargetRegistry? registry}) : _registry = registry;

  final GuideTargetRegistry? _registry;

  GuideTargetRegistry get _effectiveRegistry =>
      _registry ?? GuideTargetRegistry.instance;

  /// 将目标控件局部坐标严格换算到 Overlay 坐标系（避免默认屏幕坐标偏差）
  TargetGeometry? locate({
    required String targetId,
    required BuildContext overlayContext,
    SpotlightShape? overrideShape,
    double? overridePadding,
    double? overrideRadius,
    Path Function(Rect rect)? overrideCustomPathBuilder,
  }) {
    final desc = _effectiveRegistry.getTarget(targetId);
    if (desc == null || !desc.enabled || !desc.visible) {
      return null;
    }

    final overlayRenderObj = overlayContext.findRenderObject();
    final overlayBox = overlayRenderObj is RenderBox && overlayRenderObj.hasSize
        ? overlayRenderObj
        : null;
    final viewportSize = overlayBox?.size ?? MediaQuery.sizeOf(overlayContext);

    Rect? resolvedRect;
    final targetContext = desc.key.currentContext;
    if (targetContext != null && targetContext.mounted) {
      final renderObj = targetContext.findRenderObject();
      if (renderObj is RenderBox &&
          renderObj.attached &&
          renderObj.hasSize &&
          !renderObj.size.isEmpty) {
        final topLeft = renderObj.localToGlobal(
          Offset.zero,
          ancestor: overlayBox,
        );
        if (topLeft.dx.isFinite && topLeft.dy.isFinite) {
          resolvedRect = topLeft & renderObj.size;
        }
      }
    }

    // 纯 CustomPainter 区域（无独立 RenderBox 或临时未挂载）回退到精确几何函数
    resolvedRect ??= desc.fallbackRectResolver?.call(viewportSize);
    if (resolvedRect == null || resolvedRect.isEmpty) {
      return null;
    }

    final viewportRect = Offset.zero & viewportSize;
    final isVisible = viewportRect.overlaps(resolvedRect);

    return TargetGeometry(
      targetId: targetId,
      rect: resolvedRect,
      shape: overrideShape ?? desc.shape,
      padding: overridePadding ?? desc.padding,
      radius: overrideRadius ?? desc.radius,
      isVisibleInViewport: isVisible,
      customPathBuilder: overrideCustomPathBuilder ?? desc.customPathBuilder,
    );
  }
}
