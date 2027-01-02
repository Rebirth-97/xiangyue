import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../spotlight_config.dart';

/// M05：动态手势教学动画层（纯视觉演示，IgnorePointer 不干扰底层真实交互）
class SpotlightGestureGuide extends StatelessWidget {
  const SpotlightGestureGuide({
    super.key,
    required this.gesture,
    required this.targetRect,
    required this.phase,
    required this.accentColor,
    required this.reduceMotion,
  });

  final SpotlightGestureType gesture;
  final Rect targetRect;
  final double phase;
  final Color accentColor;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    if (gesture == SpotlightGestureType.none) {
      return const SizedBox.shrink();
    }

    final double t = reduceMotion ? 0.5 : phase.clamp(0.0, 1.0);
    final Offset center = targetRect.center;
    final double travel = math.min(56.0, math.max(32.0, targetRect.shortestSide * 0.45));

    Offset indicatorPos = center;
    double rippleScale = 1.0;
    double rippleAlpha = 0.0;
    double dotScale = 1.0;

    double? dragOrbitR;
    double? dragStartAngle;
    double? dragSweepAngle;
    Offset? vSliderTop;
    Offset? vSliderBottom;
    Offset? arcStart;
    Offset? arcControl;
    Offset? arcEnd;
    double? arcProgress;

    switch (gesture) {
      case SpotlightGestureType.none:
        break;
      case SpotlightGestureType.tap:
        final press = math.sin(t * math.pi);
        dotScale = 1.0 - press * 0.22;
        rippleScale = 1.0 + t * 1.4;
        rippleAlpha = (1.0 - t) * 0.65;
        break;
      case SpotlightGestureType.doubleTap:
        final double localT = (t * 2) % 1.0;
        final press = math.sin(localT * math.pi);
        dotScale = 1.0 - press * 0.24;
        rippleScale = 1.0 + localT * 1.3;
        rippleAlpha = (1.0 - localT) * 0.65;
        break;
      case SpotlightGestureType.longPress:
        dotScale = t < 0.7 ? 0.82 : 1.0;
        rippleScale = 1.0 + math.min(1.0, t / 0.75) * 1.5;
        rippleAlpha = t < 0.85 ? 0.55 : (1.0 - t) * 3.0;
        break;
      case SpotlightGestureType.swipeLeft:
        final ease = Curves.easeInOutCubic.transform(t);
        indicatorPos = center + Offset(travel * 0.45 - ease * travel, 0);
        rippleAlpha = (1.0 - (t - 0.5).abs() * 2).clamp(0.0, 0.5);
        break;
      case SpotlightGestureType.swipeLeftArc:
        // 按住光盘向左上角抬升再划向左边的二次贝塞尔弧线轨迹
        final ease = Curves.easeInOutCubic.transform(t);
        final spanX = math.max(54.0, math.min(92.0, targetRect.width * 0.62));
        final liftY = math.max(24.0, math.min(44.0, targetRect.height * 0.26));
        final p0 = center + Offset(spanX * 0.14, liftY * 0.12);
        final p1 = center + Offset(-spanX * 0.34, -liftY);
        final p2 = center + Offset(-spanX * 0.86, -liftY * 0.14);
        final inv = 1.0 - ease;
        indicatorPos = Offset(
          inv * inv * p0.dx + 2 * inv * ease * p1.dx + ease * ease * p2.dx,
          inv * inv * p0.dy + 2 * inv * ease * p1.dy + ease * ease * p2.dy,
        );
        arcStart = p0;
        arcControl = p1;
        arcEnd = p2;
        arcProgress = ease;
        dotScale = 0.90;
        rippleAlpha = (1.0 - (t - 0.45).abs() * 1.8).clamp(0.15, 0.55);
        break;
      case SpotlightGestureType.swipeRight:
        final ease = Curves.easeInOutCubic.transform(t);
        indicatorPos = center + Offset(-travel * 0.45 + ease * travel, 0);
        rippleAlpha = (1.0 - (t - 0.5).abs() * 2).clamp(0.0, 0.5);
        break;
      case SpotlightGestureType.swipeUp:
        final ease = Curves.easeInOutCubic.transform(t);
        indicatorPos = center + Offset(0, travel * 0.45 - ease * travel);
        rippleAlpha = (1.0 - (t - 0.5).abs() * 2).clamp(0.0, 0.5);
        break;
      case SpotlightGestureType.swipeDown:
        final ease = Curves.easeInOutCubic.transform(t);
        indicatorPos = center + Offset(0, -travel * 0.45 + ease * travel);
        rippleAlpha = (1.0 - (t - 0.5).abs() * 2).clamp(0.0, 0.5);
        break;
      case SpotlightGestureType.verticalSlider:
        // 均衡器竖条上下往复滑动演示
        final halfTrack = math.max(22.0, math.min(44.0, targetRect.height * 0.34));
        final wave = math.sin(t * math.pi * 2);
        final sliderX = center.dx;
        vSliderTop = Offset(sliderX, center.dy - halfTrack);
        vSliderBottom = Offset(sliderX, center.dy + halfTrack);
        indicatorPos = Offset(sliderX, center.dy - wave * halfTrack * 0.85);
        dotScale = 0.92;
        rippleAlpha = 0.42;
        break;
      case SpotlightGestureType.drag:
        final ease = Curves.easeInOutCubic.transform(t);
        const startA = -math.pi * 0.82;
        const maxSweep = math.pi * 1.15;
        final curSweep = maxSweep * ease;
        final angle = startA + curSweep;
        final orbitR = math.max(26.0, targetRect.shortestSide * 0.40);
        dragOrbitR = orbitR;
        dragStartAngle = startA;
        dragSweepAngle = curSweep;
        indicatorPos =
            center + Offset(math.cos(angle) * orbitR, math.sin(angle) * orbitR);
        rippleAlpha = 0.5;
        break;
    }

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (dragOrbitR != null &&
              dragStartAngle != null &&
              dragSweepAngle != null)
            Positioned.fill(
              child: CustomPaint(
                painter: _DragArcTrailPainter(
                  center: center,
                  radius: dragOrbitR,
                  startAngle: dragStartAngle,
                  sweepAngle: dragSweepAngle,
                  color: accentColor,
                ),
              ),
            ),
          if (vSliderTop != null && vSliderBottom != null)
            Positioned.fill(
              child: CustomPaint(
                painter: _VerticalSliderTrailPainter(
                  top: vSliderTop,
                  bottom: vSliderBottom,
                  thumb: indicatorPos,
                  color: accentColor,
                ),
              ),
            ),
          if (arcStart != null &&
              arcControl != null &&
              arcEnd != null &&
              arcProgress != null)
            Positioned.fill(
              child: CustomPaint(
                painter: _CurvedSwipeTrailPainter(
                  start: arcStart,
                  control: arcControl,
                  end: arcEnd,
                  progress: arcProgress,
                  color: accentColor,
                ),
              ),
            ),
          Positioned(
            left: indicatorPos.dx - 22,
            top: indicatorPos.dy - 22,
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (rippleAlpha > 0.01)
                  Transform.scale(
                    scale: rippleScale,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: accentColor.withValues(alpha: rippleAlpha),
                          width: 2.0,
                        ),
                      ),
                    ),
                  ),
                Transform.scale(
                  scale: dotScale,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      shape: BoxShape.circle,
                      border: Border.all(color: accentColor, width: 2.0),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Icon(
                      _iconForGesture(gesture),
                      size: 16,
                      color: accentColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  IconData _iconForGesture(SpotlightGestureType type) {
    switch (type) {
      case SpotlightGestureType.none:
      case SpotlightGestureType.tap:
      case SpotlightGestureType.doubleTap:
      case SpotlightGestureType.longPress:
        return Icons.touch_app_rounded;
      case SpotlightGestureType.swipeLeft:
      case SpotlightGestureType.swipeLeftArc:
        return Icons.west_rounded;
      case SpotlightGestureType.swipeRight:
        return Icons.east_rounded;
      case SpotlightGestureType.swipeUp:
        return Icons.north_rounded;
      case SpotlightGestureType.swipeDown:
        return Icons.south_rounded;
      case SpotlightGestureType.verticalSlider:
        return Icons.swap_vert_rounded;
      case SpotlightGestureType.drag:
        return Icons.pan_tool_alt_rounded;
    }
  }
}

/// 均衡器竖条滑块上下拖动演示轨迹绘制器
class _VerticalSliderTrailPainter extends CustomPainter {
  const _VerticalSliderTrailPainter({
    required this.top,
    required this.bottom,
    required this.thumb,
    required this.color,
  });

  final Offset top;
  final Offset bottom;
  final Offset thumb;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5.0;
    canvas.drawLine(top, bottom, trackPaint);

    final mid = Offset(top.dx, (top.dy + bottom.dy) * 0.5);
    final activePaint = Paint()
      ..color = color.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5.0;
    canvas.drawLine(mid, thumb, activePaint);
  }

  @override
  bool shouldRepaint(covariant _VerticalSliderTrailPainter oldDelegate) {
    return oldDelegate.top != top ||
        oldDelegate.bottom != bottom ||
        oldDelegate.thumb != thumb ||
        oldDelegate.color != color;
  }
}

/// 律动光盘向左上角再向左划出的弧线轨迹绘制器
class _CurvedSwipeTrailPainter extends CustomPainter {
  const _CurvedSwipeTrailPainter({
    required this.start,
    required this.control,
    required this.end,
    required this.progress,
    required this.color,
  });

  final Offset start;
  final Offset control;
  final Offset end;
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fullPath = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);

    // 柔和弧线导轨
    canvas.drawPath(
      fullPath,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.24)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3.5,
    );

    // 动态跟随手势推进的高亮弧线
    final metrics = fullPath.computeMetrics();
    for (final m in metrics) {
      final len = m.length * progress.clamp(0.0, 1.0);
      if (len > 1.0) {
        final partial = m.extractPath(0.0, len);
        canvas.drawPath(
          partial,
          Paint()
            ..color = color.withValues(alpha: 0.92)
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 4.2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CurvedSwipeTrailPainter oldDelegate) {
    return oldDelegate.start != start ||
        oldDelegate.control != control ||
        oldDelegate.end != end ||
        oldDelegate.progress != progress ||
        oldDelegate.color != color;
  }
}

/// 环形进度条拖拽演示弧线轨迹绘制器
class _DragArcTrailPainter extends CustomPainter {
  const _DragArcTrailPainter({
    required this.center,
    required this.radius,
    required this.startAngle,
    required this.sweepAngle,
    required this.color,
  });

  final Offset center;
  final double radius;
  final double startAngle;
  final double sweepAngle;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    // 外圈虚影轨道
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    // 动态拖动高亮弧线
    if (sweepAngle.abs() > 0.01) {
      canvas.drawArc(
        rect,
        startAngle,
        sweepAngle,
        false,
        Paint()
          ..color = color.withValues(alpha: 0.90)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 4.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DragArcTrailPainter oldDelegate) {
    return oldDelegate.center != center ||
        oldDelegate.radius != radius ||
        oldDelegate.startAngle != startAngle ||
        oldDelegate.sweepAngle != sweepAngle ||
        oldDelegate.color != color;
  }
}
