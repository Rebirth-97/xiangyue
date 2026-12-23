import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';
import '../services/mood_theme_engine.dart';

/// 可拖拽环形发光进度条 + 弧形时间文字 (`01:42 / 04:15`) 组件。
/// 中心区域留给播放/暂停主按钮，外圈环形热区支持沿圆弧顺时针丝滑拖拽调整进度。
class CircularProgressRing extends StatefulWidget {
  const CircularProgressRing({
    super.key,
    required this.scale,
    required this.progress,
    required this.currentPosition,
    required this.totalDuration,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    required this.centerChild,
    this.timeArcCenterAngle = -2.34,
    this.palette,
  });

  final double scale;
  final double progress;
  final Duration currentPosition;
  final Duration totalDuration;
  final VoidCallback onSeekStart;
  final ValueChanged<double> onSeekUpdate;
  final ValueChanged<double> onSeekEnd;
  final Widget centerChild;

  /// 弧形时间文字在圆环外缘的中心角度（默认 -2.34 约 10:30 位置，镜像后平滑滑移至 -0.80 约 1:30 位置）
  final double timeArcCenterAngle;
  final MoodPalette? palette;

  /// 外圈完整绘制区域半径（含左上外缘弧形时间文字）
  double get outerExtentRadius => 222.0 * scale;

  @override
  State<CircularProgressRing> createState() => _CircularProgressRingState();
}

class _CircularProgressRingState extends State<CircularProgressRing> {
  static const double _startAngle = -math.pi / 2 + 0.04;
  bool _isDragging = false;
  double _dragProgress = 0.0;

  /// 拖拽边界锁定：0 = 自由拖拽，-1 = 已抵 00:00 起点边界，+1 = 已抵歌曲结尾边界
  int _boundaryLock = 0;

  double get _ringHitInnerR => 116.0 * widget.scale;
  double get _ringHitOuterR => 220.0 * widget.scale;

  bool _isInsideRingZone(Offset localPos, double radius) {
    final center = Offset(radius, radius);
    final dist = (localPos - center).distance;
    return dist >= _ringHitInnerR && dist <= _ringHitOuterR;
  }

  double _positionToProgress(Offset localPos, double radius) {
    final dx = localPos.dx - radius;
    final dy = localPos.dy - radius;
    var angle = math.atan2(dy, dx) - _startAngle;
    while (angle < 0) {
      angle += math.pi * 2;
    }
    while (angle >= math.pi * 2) {
      angle -= math.pi * 2;
    }
    return (angle / (math.pi * 2)).clamp(0.0, 1.0);
  }

  void _handlePanStart(DragStartDetails details) {
    final r = widget.outerExtentRadius;
    if (!_isInsideRingZone(details.localPosition, r)) return;
    _isDragging = true;
    _boundaryLock = 0;
    _dragProgress = _positionToProgress(details.localPosition, r);
    HapticFeedback.selectionClick();
    widget.onSeekStart();
    widget.onSeekUpdate(_dragProgress);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!_isDragging) return;
    final r = widget.outerExtentRadius;
    final rawP = _positionToProgress(details.localPosition, r);

    if (_boundaryLock == -1) {
      // 已锁死在 00:00 起点：仅当手指顺时针回到 (0.0, 0.35) 区域时解锁，绝不跳到歌曲结尾
      if (rawP > 0.0 && rawP < 0.35) {
        _boundaryLock = 0;
        _dragProgress = rawP;
      } else {
        _dragProgress = 0.0;
      }
    } else if (_boundaryLock == 1) {
      // 已锁死在 100% 结尾：仅当手指逆时针回到 (0.65, 1.0) 区域时解锁，绝不跳回 00:00
      if (rawP < 1.0 && rawP > 0.65) {
        _boundaryLock = 0;
        _dragProgress = rawP;
      } else {
        _dragProgress = 1.0;
      }
    } else {
      final delta = rawP - _dragProgress;
      if (delta > 0.5) {
        // 逆时针跨过 12 点零界点 -> 锁死在 0.0 (00:00)
        _boundaryLock = -1;
        _dragProgress = 0.0;
      } else if (delta < -0.5) {
        // 顺时针跨过 12 点零界点 -> 锁死在 1.0 (歌曲末尾)
        _boundaryLock = 1;
        _dragProgress = 1.0;
      } else {
        _dragProgress = rawP;
      }
    }
    widget.onSeekUpdate(_dragProgress);
  }

  void _handlePanEnd(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    _boundaryLock = 0;
    widget.onSeekEnd(_dragProgress);
  }

  void _handleTapUp(TapUpDetails details) {
    final r = widget.outerExtentRadius;
    if (!_isInsideRingZone(details.localPosition, r)) return;
    final p = _positionToProgress(details.localPosition, r);
    HapticFeedback.selectionClick();
    widget.onSeekStart();
    widget.onSeekUpdate(p);
    widget.onSeekEnd(p);
  }

  @override
  Widget build(BuildContext context) {
    final diameter = widget.outerExtentRadius * 2;
    final totalLabel = widget.totalDuration > Duration.zero
        ? MockMusicData.formatDuration(widget.totalDuration)
        : '--:--';
    final timeLabel =
        '${MockMusicData.formatDuration(widget.currentPosition)} / $totalLabel';

    return SizedBox(
      width: diameter,
      height: diameter,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 环形进度条手势监听层（仅处理外环，中心按钮位于上层不受干扰）
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: _handlePanStart,
              onPanUpdate: _handlePanUpdate,
              onPanEnd: _handlePanEnd,
              onTapUp: _handleTapUp,
              child: CustomPaint(
                size: Size.square(diameter),
                painter: _CircularProgressRingPainter(
                  scale: widget.scale,
                  progress: widget.progress.clamp(0.0, 1.0),
                  startAngle: _startAngle,
                  timeLabel: timeLabel,
                  isDragging: _isDragging,
                  timeArcCenterAngle: widget.timeArcCenterAngle,
                  palette: widget.palette,
                ),
              ),
            ),
          ),
          // 中心播放/暂停主按钮
          widget.centerChild,
        ],
      ),
    );
  }
}

class _CircularProgressRingPainter extends CustomPainter {
  const _CircularProgressRingPainter({
    required this.scale,
    required this.progress,
    required this.startAngle,
    required this.timeLabel,
    required this.isDragging,
    required this.timeArcCenterAngle,
    this.palette,
  });

  final double scale;
  final double progress;
  final double startAngle;
  final String timeLabel;
  final bool isDragging;
  final double timeArcCenterAngle;
  final MoodPalette? palette;

  @override
  void paint(Canvas canvas, Size size) {
    final pal = palette ?? MoodPalette.forMood(SongMood.healing);
    final ringColors = pal.ringGradient;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final ringRadius = 151.5 * scale;
    final strokeW = 12.0 * scale;
    final sweepAngle = math.max(0.02, progress * math.pi * 2);
    final rect = Rect.fromCircle(center: center, radius: ringRadius);

    // 1. 发光渐变外光晕
    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW * (isDragging ? 2.1 : 1.7)
      ..strokeCap = StrokeCap.round
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8.0 * scale)
      ..shader = SweepGradient(
        startAngle: 0.0,
        endAngle: math.pi * 2,
        transform: GradientRotation(startAngle - 0.12),
        colors: ringColors.map((c) => c.withValues(alpha: 0.65)).toList(growable: false),
      ).createShader(rect);
    canvas.drawArc(rect, startAngle, sweepAngle, false, glowPaint);

    // 2. 主进度柔和渐变圆弧
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0.0,
        endAngle: math.pi * 2,
        transform: GradientRotation(startAngle - 0.12),
        colors: ringColors,
      ).createShader(rect);
    canvas.drawArc(rect, startAngle, sweepAngle, false, arcPaint);

    // 3. 进度末端白色发光滑块圆点
    final endAngle = startAngle + sweepAngle;
    final thumbCenter = Offset(
      center.dx + ringRadius * math.cos(endAngle),
      center.dy + ringRadius * math.sin(endAngle),
    );
    final thumbOuterR = (isDragging ? 18.0 : 14.5) * scale;

    canvas.drawCircle(
      thumbCenter,
      thumbOuterR * 1.45,
      Paint()
        ..color = pal.accentLightColor.withValues(alpha: 0.55)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 10.0 * scale),
    );
    canvas.drawCircle(
      thumbCenter,
      thumbOuterR,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      thumbCenter,
      thumbOuterR * 0.50,
      Paint()..color = pal.accentColor,
    );

    // 4. 沿主按钮外缘圆弧绘制弧形时间文字 `01:42 / 04:15`
    _paintCurvedTimeText(canvas, center, pal);
  }

  void _paintCurvedTimeText(Canvas canvas, Offset center, MoodPalette pal) {
    final textRadius = 199.0 * scale;
    final fontSize = 24.5 * scale;
    final style = TextStyle(
      color: pal.lyricInactiveColor.withValues(alpha: 0.82),
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.0,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final glyphs = <TextPainter>[];
    final charWidths = <double>[];
    double totalArcLength = 0.0;
    final extraSpacing = 1.6 * scale;

    for (int i = 0; i < timeLabel.length; i++) {
      final tp = TextPainter(
        text: TextSpan(text: timeLabel[i], style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      glyphs.add(tp);
      final w = tp.width + extraSpacing;
      charWidths.add(w);
      totalArcLength += w;
    }

    final totalAngle = totalArcLength / textRadius;
    double currentAngle = timeArcCenterAngle - totalAngle * 0.5;

    for (int i = 0; i < glyphs.length; i++) {
      final tp = glyphs[i];
      final charAngle = charWidths[i] / textRadius;
      final midAngle = currentAngle + charAngle * 0.5;

      final pos = Offset(
        center.dx + textRadius * math.cos(midAngle),
        center.dy + textRadius * math.sin(midAngle),
      );

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(midAngle + math.pi / 2);
      tp.paint(canvas, Offset(-tp.width * 0.5, -tp.height * 0.5));
      canvas.restore();

      currentAngle += charAngle;
    }
  }

  @override
  bool shouldRepaint(covariant _CircularProgressRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.timeLabel != timeLabel ||
        oldDelegate.scale != scale ||
        oldDelegate.isDragging != isDragging ||
        oldDelegate.timeArcCenterAngle != timeArcCenterAngle ||
        oldDelegate.palette?.accentColor != palette?.accentColor;
  }
}
