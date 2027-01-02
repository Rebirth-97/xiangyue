import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Tooltip 相对目标控件的四个放置方向
enum TooltipPlacement {
  top,
  bottom,
  left,
  right,
}

/// Tooltip 自动布局计算结果
class TooltipLayoutResult {
  const TooltipLayoutResult({
    required this.placement,
    required this.rect,
    required this.arrowOffsetAlongEdge,
  });

  final TooltipPlacement placement;
  final Rect rect;

  /// 箭头沿紧贴目标那条边上的相对偏移（用于绘制指向目标中心的三角指示器）
  final double arrowOffsetAlongEdge;
}

/// M04：Tooltip 四方向自动避让布局算法
class TooltipLayoutCalculator {
  const TooltipLayoutCalculator._();

  static const double margin = 16.0;
  static const double gap = 14.0;
  static const double arrowSize = 10.0;

  /// 根据目标控件矩形、屏幕尺寸、安全区域和预估 Tooltip 尺寸，自动选择最佳方向并确保绝不超出安全区
  static TooltipLayoutResult compute({
    required Rect targetRect,
    required Size viewportSize,
    required EdgeInsets safePadding,
    required Size tooltipSize,
  }) {
    final safeRect = Rect.fromLTRB(
      safePadding.left + margin,
      safePadding.top + margin,
      math.max(safePadding.left + margin + 120.0, viewportSize.width - safePadding.right - margin),
      math.max(safePadding.top + margin + 120.0, viewportSize.height - safePadding.bottom - margin),
    );

    final double cardW = math.min(tooltipSize.width, safeRect.width);
    final double cardH = math.min(tooltipSize.height, safeRect.height);

    final double spaceAbove = targetRect.top - safeRect.top - gap;
    final double spaceBelow = safeRect.bottom - targetRect.bottom - gap;
    final double spaceLeft = targetRect.left - safeRect.left - gap;
    final double spaceRight = safeRect.right - targetRect.right - gap;

    final candidates = <({TooltipPlacement placement, double space, double needed})>[
      (placement: TooltipPlacement.top, space: spaceAbove, needed: cardH),
      (placement: TooltipPlacement.bottom, space: spaceBelow, needed: cardH),
      (placement: TooltipPlacement.left, space: spaceLeft, needed: cardW),
      (placement: TooltipPlacement.right, space: spaceRight, needed: cardW),
    ];

    TooltipPlacement chosen;
    final fitting = candidates.where((c) => c.space >= c.needed).toList();
    if (fitting.isNotEmpty) {
      // 优先选择上下方空间更充裕的方向（竖屏音乐播放器上下排布阅读最自然）
      fitting.sort((a, b) {
        final aVert = a.placement == TooltipPlacement.top || a.placement == TooltipPlacement.bottom ? 1 : 0;
        final bVert = b.placement == TooltipPlacement.top || b.placement == TooltipPlacement.bottom ? 1 : 0;
        if (aVert != bVert) return bVert.compareTo(aVert);
        return b.space.compareTo(a.space);
      });
      chosen = fitting.first.placement;
    } else {
      // 四方向均紧张时，选择绝对空间最大的方向并夹逼在安全区内
      candidates.sort((a, b) => b.space.compareTo(a.space));
      chosen = candidates.first.placement;
    }

    double left;
    double top;
    switch (chosen) {
      case TooltipPlacement.top:
        left = (targetRect.center.dx - cardW / 2)
            .clamp(safeRect.left, safeRect.right - cardW);
        top = (targetRect.top - gap - cardH)
            .clamp(safeRect.top, safeRect.bottom - cardH);
        break;
      case TooltipPlacement.bottom:
        left = (targetRect.center.dx - cardW / 2)
            .clamp(safeRect.left, safeRect.right - cardW);
        top = (targetRect.bottom + gap)
            .clamp(safeRect.top, safeRect.bottom - cardH);
        break;
      case TooltipPlacement.left:
        left = (targetRect.left - gap - cardW)
            .clamp(safeRect.left, safeRect.right - cardW);
        top = (targetRect.center.dy - cardH / 2)
            .clamp(safeRect.top, safeRect.bottom - cardH);
        break;
      case TooltipPlacement.right:
        left = (targetRect.right + gap)
            .clamp(safeRect.left, safeRect.right - cardW);
        top = (targetRect.center.dy - cardH / 2)
            .clamp(safeRect.top, safeRect.bottom - cardH);
        break;
    }

    final rect = Rect.fromLTWH(left, top, cardW, cardH);
    final double arrowOffset;
    if (chosen == TooltipPlacement.top || chosen == TooltipPlacement.bottom) {
      arrowOffset = (targetRect.center.dx - rect.left)
          .clamp(22.0, math.max(22.0, rect.width - 22.0));
    } else {
      arrowOffset = (targetRect.center.dy - rect.top)
          .clamp(22.0, math.max(22.0, rect.height - 22.0));
    }

    return TooltipLayoutResult(
      placement: chosen,
      rect: rect,
      arrowOffsetAlongEdge: arrowOffset,
    );
  }
}
