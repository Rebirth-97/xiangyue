import 'package:material_ui/material_ui.dart';
import '../spotlight_config.dart';

/// 已解析的目标控件几何信息（相对于当前 Overlay 坐标系）
class TargetGeometry {
  const TargetGeometry({
    required this.targetId,
    required this.rect,
    required this.shape,
    required this.padding,
    required this.radius,
    required this.isVisibleInViewport,
    this.customPathBuilder,
  });

  final String targetId;
  final Rect rect;
  final SpotlightShape shape;
  final double padding;
  final double radius;
  final bool isVisibleInViewport;
  final Path Function(Rect rect)? customPathBuilder;

  /// 结合外扩距离后的实际镂空矩形
  Rect get spotlightRect => rect.inflate(padding);

  /// 构造该目标对应的镂空 Path
  Path buildHolePath() {
    final inflated = spotlightRect;
    switch (shape) {
      case SpotlightShape.circle:
        final diameter = inflated.longestSide;
        final circleRect = Rect.fromCenter(
          center: inflated.center,
          width: diameter,
          height: diameter,
        );
        return Path()..addOval(circleRect);
      case SpotlightShape.roundedRect:
        return Path()
          ..addRRect(
            RRect.fromRectAndRadius(inflated, Radius.circular(radius)),
          );
      case SpotlightShape.customPath:
        if (customPathBuilder != null) {
          return customPathBuilder!(inflated);
        }
        return Path()
          ..addRRect(
            RRect.fromRectAndRadius(inflated, Radius.circular(radius)),
          );
    }
  }
}
