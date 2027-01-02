import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../spotlight_config.dart';
import '../targets/target_geometry.dart';

/// M03：全屏半透明遮罩 + 单/多目标圆形/圆角矩形/自定义路径镂空 + 聚焦描边绘制器
class SpotlightPainter extends CustomPainter {
  const SpotlightPainter({
    required this.targets,
    required this.theme,
    required this.opacityFactor,
    required this.pulsePhase,
    required this.reduceMotion,
  });

  final List<TargetGeometry> targets;
  final SpotlightThemeConfig theme;
  final double opacityFactor;
  final double pulsePhase;
  final bool reduceMotion;

  @override
  void paint(Canvas canvas, Size size) {
    final clampedOpacity = (theme.maskOpacity * opacityFactor).clamp(0.0, 0.92);
    if (clampedOpacity <= 0.001) return;

    final screenPath = Path()..addRect(Offset.zero & size);
    Path maskPath = screenPath;

    final holePaths = <Path>[];
    for (final target in targets) {
      final hole = target.buildHolePath();
      holePaths.add(hole);
      maskPath = Path.combine(PathOperation.difference, maskPath, hole);
    }

    canvas.drawPath(
      maskPath,
      Paint()
        ..color = theme.maskColor.withValues(alpha: clampedOpacity)
        ..style = PaintingStyle.fill,
    );

    if (holePaths.isEmpty) return;

    final double pulseWave = reduceMotion
        ? 0.0
        : (0.5 - 0.5 * math.cos(pulsePhase * math.pi * 2));
    final strokePaint = Paint()
      ..color = theme.accentColor.withValues(
        alpha: (0.85 * opacityFactor).clamp(0.0, 1.0),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = theme.strokeWidth;

    final haloPaint = Paint()
      ..color = theme.accentColor.withValues(
        alpha: ((0.22 + 0.16 * pulseWave) * opacityFactor).clamp(0.0, 1.0),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = theme.strokeWidth + (reduceMotion ? 1.5 : 2.5 + pulseWave * 2.5);

    for (final hole in holePaths) {
      canvas.drawPath(hole, haloPaint);
      canvas.drawPath(hole, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant SpotlightPainter oldDelegate) {
    return oldDelegate.targets != targets ||
        oldDelegate.opacityFactor != opacityFactor ||
        oldDelegate.pulsePhase != pulsePhase ||
        oldDelegate.reduceMotion != reduceMotion ||
        oldDelegate.theme.accentColor != theme.accentColor ||
        oldDelegate.theme.maskOpacity != theme.maskOpacity;
  }
}
