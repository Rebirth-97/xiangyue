import 'dart:math' as math;
import 'dart:ui' show PathMetric, lerpDouble;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'irregular_islands_painter.dart';

/// 基于 PathMetric 的双通道路径约束气泡粒子动画组件。
///
/// 运动分为两阶段：
/// 1. 通道内约束阶段 (`0.0 <= progress <= 1.0`)：
///    通过 `PathMetric.getTangentForOffset` 严格沿左右深色缝隙中心线上升，
///    半径受限于通道宽度（3px ~ 7px 按比例缩放），绝不越界遮挡白色/绿色异型色块。
/// 2. 出口放大与自由飘散阶段 (`progress > 1.0`)：
///    到达顶部出口后解除路径约束，半径通过 `lerpDouble` 平滑放大至 `14px ~ 28px`，
///    叠加 `sin` 正弦左右摆动向上飘升，透明度平滑衰减至 0 后原地回收复用对象（零 GC）。
class BubblePathAnimator extends StatefulWidget {
  const BubblePathAnimator({
    super.key,
    required this.metrics,
    this.isPlaying = true,
    this.bubbleTint = const Color(0xFF4CA8DF),
    this.paletteColors = const [],
    this.fixedThemeMode = false,
  });

  final IslandLayoutMetrics metrics;
  final bool isPlaying;
  final Color bubbleTint;
  final List<Color> paletteColors;
  final bool fixedThemeMode;

  @override
  State<BubblePathAnimator> createState() => _BubblePathAnimatorState();
}

class _BubblePathAnimatorState extends State<BubblePathAnimator>
    with SingleTickerProviderStateMixin {
  static const int _poolSize = 16;

  late final AnimationController _controller;
  final math.Random _rng = math.Random(42);
  late final List<_BubbleParticle> _particles;

  Size _cachedSize = Size.zero;
  bool _cachedMirrored = false;
  PathMetric? _leftMetric;
  PathMetric? _rightMetric;
  int _lastElapsedMs = 0;
  Offset? _tapDownPos;
  DateTime? _tapDownAt;

  void _handlePointerDown(PointerDownEvent e) {
    _tapDownPos = e.localPosition;
    _tapDownAt = DateTime.now();
  }

  void _handlePointerUp(PointerUpEvent e) {
    final downPos = _tapDownPos;
    final downAt = _tapDownAt;
    _tapDownPos = null;
    _tapDownAt = null;
    if (downPos == null || downAt == null) return;
    if (DateTime.now().difference(downAt).inMilliseconds > 300) return;
    if ((e.localPosition - downPos).distance > 20.0) return;
    _tryPopBubbleAt(e.localPosition);
  }

  void _tryPopBubbleAt(Offset tapPos) {
    final lMetric = _leftMetric;
    final rMetric = _rightMetric;
    if (lMetric == null || rMetric == null) return;
    final scale = widget.metrics.scale;

    _BubbleParticle? best;
    double bestDist = double.infinity;
    Offset? bestCenter;
    double bestRadius = 0.0;

    for (final p in _particles) {
      if (p.progress < 0.0) continue;
      final metric = p.isLeftChannel ? lMetric : rMetric;
      if (p.progress > 1.0) {
        final t = p.freeTime / p.maxFreeDuration;
        if (t >= 0.84) continue;
        final geom = _computeFreeGeometry(p, metric, scale);
        if (geom == null) continue;
        final dist = (tapPos - geom.center).distance;
        if (dist <= geom.radius + 14.0 && dist < bestDist) {
          best = p;
          bestDist = dist;
          bestCenter = geom.center;
          bestRadius = geom.radius;
        }
      } else {
        final totalLen = metric.length;
        if (totalLen <= 0) continue;
        final tangent = metric.getTangentForOffset((totalLen * p.progress).clamp(0.0, totalLen));
        if (tangent == null) continue;
        final normal = Offset(-tangent.vector.dy, tangent.vector.dx);
        final pos = tangent.position + normal * (p.normalOffset * scale);
        final radius = p.channelRadius * scale;
        final dist = (tapPos - pos).distance;
        if (dist <= radius + 16.0 && dist < bestDist) {
          best = p;
          bestDist = dist;
          bestCenter = pos;
          bestRadius = math.max(radius * 2.2, 16.0);
        }
      }
    }

    if (best != null && bestCenter != null) {
      HapticFeedback.lightImpact();
      best.progress = math.max(best.progress, 1.02);
      best.freeTime = best.maxFreeDuration * 0.84;
      best.manualPopBoost = true;
      best.manualPopCenter = bestCenter;
      best.manualPopRadius = bestRadius;
    }
  }

  @override
  void initState() {
    super.initState();
    final list = <_BubbleParticle>[];
    for (int i = 0; i < _poolSize; i++) {
      final hasGiant = list.any((other) => other.freeTargetRadius > 190.0);
      final p = _BubbleParticle()
        ..reset(
          _rng,
          isLeftChannel: i.isEven,
          initialSpread: true,
          slotIndex: i,
          totalSlots: _poolSize,
          allowGiant: !hasGiant,
        );
      list.add(p);
    }
    _particles = list;

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..addListener(_onTick);
    _controller.repeat();
  }

  void _ensureMetrics(IslandLayoutMetrics metrics) {
    if (_cachedSize == metrics.size &&
        _cachedMirrored == metrics.isMirrored &&
        _leftMetric != null &&
        _rightMetric != null) {
      return;
    }
    _cachedSize = metrics.size;
    _cachedMirrored = metrics.isMirrored;
    final leftPath = metrics.buildLeftBubbleChannelPath();
    final rightPath = metrics.buildRightBubbleChannelPath();
    final leftIter = leftPath.computeMetrics().iterator;
    final rightIter = rightPath.computeMetrics().iterator;
    _leftMetric = leftIter.moveNext() ? leftIter.current : null;
    _rightMetric = rightIter.moveNext() ? rightIter.current : null;
  }

  void _onTick() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_lastElapsedMs == 0) {
      _lastElapsedMs = nowMs;
      return;
    }
    final rawDt = (nowMs - _lastElapsedMs) / 1000.0;
    _lastElapsedMs = nowMs;
    final dt = rawDt.clamp(0.0, 0.05) * (widget.isPlaying ? 1.0 : 0.35);

    for (final p in _particles) {
      if (p.progress <= 1.0) {
        p.progress += p.channelSpeed * dt;
        if (p.progress > 1.0) {
          p.freeTime = 0.0;
          p.extraOffsetX = 0.0;
        }
      } else {
        p.freeTime += dt;
        p.progress += p.freeSpeed * dt;
        if (p.freeTime >= p.maxFreeDuration) {
          final hasGiant = _particles.any(
            (other) => !identical(other, p) && other.freeTargetRadius > 190.0,
          );
          p.reset(
            _rng,
            isLeftChannel: p.isLeftChannel,
            initialSpread: false,
            allowGiant: !hasGiant,
          );
        }
      }
    }

    final lMetric = _leftMetric;
    final rMetric = _rightMetric;
    if (lMetric == null || rMetric == null) return;

    final scale = widget.metrics.scale;
    final active = <_ActiveFreeBubble>[];
    for (final p in _particles) {
      if (p.progress <= 1.0) continue;
      final t = p.freeTime / p.maxFreeDuration;
      if (t >= 0.84) continue;
      final metric = p.isLeftChannel ? lMetric : rMetric;
      final geom = _computeFreeGeometry(p, metric, scale);
      if (geom != null) {
        active.add(_ActiveFreeBubble(p, geom.center, geom.radius));
      }
    }

    if (active.length < 2) return;

    // 1. 自由飘升阶段柔和横向排斥，降低重叠概率
    for (int i = 0; i < active.length; i++) {
      for (int j = i + 1; j < active.length; j++) {
        final a = active[i];
        final b = active[j];
        final dist = (a.center - b.center).distance;
        final minGap = (a.radius + b.radius) * 1.12;
        if (dist < minGap) {
          final dir = a.center.dx >= b.center.dx ? 1.0 : -1.0;
          a.particle.extraOffsetX += dir * 28.0 * dt;
          b.particle.extraOffsetX -= dir * 28.0 * dt;
        }
      }
    }

    // 更新排斥后的即时位置
    for (final item in active) {
      final metric = item.particle.isLeftChannel ? lMetric : rMetric;
      final geom = _computeFreeGeometry(item.particle, metric, scale);
      if (geom != null) {
        item.center = geom.center;
        item.radius = geom.radius;
      }
    }

    // 2. 严格限制重叠数量不超过 2 个：若任意气泡同时与 >= 2 个其他气泡重叠，立即触发其中生命周期最靠后者提前戳破
    while (active.length >= 3) {
      int worstIdx = -1;
      int maxOverlaps = 0;
      List<int> worstNeighbors = const [];

      for (int i = 0; i < active.length; i++) {
        final neighbors = <int>[];
        for (int j = 0; j < active.length; j++) {
          if (i == j) continue;
          final dist = (active[i].center - active[j].center).distance;
          if (dist < (active[i].radius + active[j].radius) * 0.92) {
            neighbors.add(j);
          }
        }
        if (neighbors.length >= 2 && neighbors.length > maxOverlaps) {
          maxOverlaps = neighbors.length;
          worstIdx = i;
          worstNeighbors = neighbors;
        }
      }

      if (worstIdx == -1) break;

      int victimIdx = worstIdx;
      double highestLife =
          active[worstIdx].particle.freeTime / active[worstIdx].particle.maxFreeDuration;
      for (final nIdx in worstNeighbors) {
        final life = active[nIdx].particle.freeTime / active[nIdx].particle.maxFreeDuration;
        if (life > highestLife) {
          highestLife = life;
          victimIdx = nIdx;
        }
      }

      final victim = active[victimIdx].particle;
      victim.freeTime = victim.maxFreeDuration * 0.84;
      active.removeAt(victimIdx);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _ensureMetrics(widget.metrics);
    return RepaintBoundary(
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePointerDown,
        onPointerUp: _handlePointerUp,
        child: CustomPaint(
          size: widget.metrics.size,
          painter: _BubblePathPainter(
            repaint: _controller,
            particles: _particles,
            leftMetric: _leftMetric,
            rightMetric: _rightMetric,
            scale: widget.metrics.scale,
            bubbleTint: widget.bubbleTint,
            paletteColors: widget.paletteColors,
            fixedThemeMode: widget.fixedThemeMode,
          ),
        ),
      ),
    );
  }
}

class _ActiveFreeBubble {
  _ActiveFreeBubble(this.particle, this.center, this.radius);

  final _BubbleParticle particle;
  Offset center;
  double radius;
}

({Offset center, double radius})? _computeFreeGeometry(
  _BubbleParticle p,
  PathMetric metric,
  double scale,
) {
  final totalLen = metric.length;
  if (totalLen <= 0) return null;
  final exitTangent = metric.getTangentForOffset(totalLen);
  if (exitTangent == null) return null;

  final t = (p.freeTime / p.maxFreeDuration).clamp(0.0, 1.0);
  // 严格仅在到达上方出口 (progress > 1.0) 后开始随机延迟与随机速率变大
  final rawGrow = ((t - p.growDelayRatio) / p.growDurationRatio).clamp(0.0, 1.0);
  final growT = math.pow(rawGrow, p.growExponent).toDouble();
  final radius = lerpDouble(p.channelRadius, p.freeTargetRadius, growT)! * scale;

  final riseY = p.floatUpSpeed * p.freeTime * scale;
  final swayX = (p.driftX * p.freeTime +
          p.extraOffsetX +
          math.sin(p.freeTime * p.swayFreq + p.swayPhase) * p.swayAmplitude) *
      scale;
  final pos = exitTangent.position + Offset(swayX, -riseY);
  return (center: pos, radius: radius);
}

/// 可复用粒子数据结构，避免动画帧频繁 GC
class _BubbleParticle {
  bool isLeftChannel = true;
  double progress = 0.0;
  double channelSpeed = 0.16;
  double freeSpeed = 0.25;
  double freeTime = 0.0;
  double maxFreeDuration = 3.2;

  /// 通道内小半径（基准像素 3.2 ~ 7.0）
  double channelRadius = 5.0;

  /// 出口放大后目标半径（最大直径可达当前屏幕宽度的 1/2，即基准半径 310.5）
  double freeTargetRadius = 18.0;

  /// 出口后随机变大时间与曲线参数（仅在 progress > 1.0 离开上方出口后生效）
  double growDelayRatio = 0.0;
  double growDurationRatio = 0.45;
  double growExponent = 1.0;

  /// 自由飘升阶段横向排斥累计偏移（用于控制气泡重叠数量 <= 2）
  double extraOffsetX = 0.0;

  /// 通道内极小法向偏移，严格受限于缝隙宽度
  double normalOffset = 0.0;

  /// 出口后飘散速度与正弦摆动参数
  double floatUpSpeed = 110.0;
  double driftX = 0.0;
  double swayAmplitude = 18.0;
  double swayFreq = 2.0;
  double swayPhase = 0.0;
  double baseOpacity = 0.85;
  int colorIndex = 0;
  double colorShiftPhase = 0.0;
  bool hasMusicNote = false;
  bool manualPopBoost = false;
  Offset? manualPopCenter;
  double? manualPopRadius;

  void reset(
    math.Random rng, {
    required bool isLeftChannel,
    required bool initialSpread,
    int slotIndex = 0,
    int totalSlots = 16,
    bool allowGiant = true,
  }) {
    this.isLeftChannel = isLeftChannel;
    channelRadius = 3.2 + rng.nextDouble() * 3.8;
    // 出口后逐渐随机变大：同时最多保留 1 颗超大玻璃泡，其余在中小大泡之间错落分布
    final sizeRoll = rng.nextDouble();
    if (allowGiant && sizeRoll > 0.86) {
      // 超大泡泡：半径 210 ~ 310.5（直径 420 ~ 621，最大达到屏幕宽度的一半）
      freeTargetRadius = 210.0 + rng.nextDouble() * 100.5;
    } else if (sizeRoll > 0.56) {
      // 大泡泡：半径 88 ~ 165
      freeTargetRadius = 88.0 + rng.nextDouble() * 77.0;
    } else if (sizeRoll > 0.28) {
      // 中泡泡：半径 34 ~ 76
      freeTargetRadius = 34.0 + rng.nextDouble() * 42.0;
    } else {
      // 精致小泡泡：半径 16 ~ 30
      freeTargetRadius = 16.0 + rng.nextDouble() * 14.0;
    }

    // 增加到达出口后变大时间点的随机性：部分一出口即膨胀，部分继续飘升一段后再随机加速膨胀
    growDelayRatio = rng.nextDouble() * 0.36;
    growDurationRatio = 0.24 + rng.nextDouble() * 0.50;
    growExponent = 0.65 + rng.nextDouble() * 1.30;
    extraOffsetX = 0.0;

    channelSpeed = 0.11 + rng.nextDouble() * 0.11;
    freeSpeed = 0.18 + rng.nextDouble() * 0.12;
    maxFreeDuration = 3.8 + rng.nextDouble() * 2.6;
    normalOffset = (rng.nextDouble() - 0.5) * 6.0;
    floatUpSpeed = 140.0 + rng.nextDouble() * 90.0;
    // 扩大出口扇形分散角度，减少在屏幕中央扎堆重叠
    driftX = isLeftChannel
        ? (-68.0 + rng.nextDouble() * 138.0)
        : (-128.0 + rng.nextDouble() * 116.0);
    swayAmplitude = 14.0 + rng.nextDouble() * 24.0;
    swayFreq = 1.3 + rng.nextDouble() * 1.5;
    swayPhase = rng.nextDouble() * math.pi * 2;
    baseOpacity = 0.64 + rng.nextDouble() * 0.30;
    colorIndex = rng.nextInt(5);
    colorShiftPhase = rng.nextDouble() * math.pi * 2;
    hasMusicNote = rng.nextDouble() < 0.45;
    manualPopBoost = false;
    manualPopCenter = null;
    manualPopRadius = null;

    if (initialSpread) {
      // 冷启动时所有气泡均位于通道内或待发队列 (progress <= 0.85)，屏幕中央绝不出现预生成的悬浮大气泡
      final frac = totalSlots > 1 ? slotIndex / totalSlots : 0.0;
      progress = -0.95 + frac * 1.80;
      freeTime = 0.0;
    } else {
      progress = -0.15 - rng.nextDouble() * 0.85;
      freeTime = 0.0;
    }
  }
}

class _BubblePathPainter extends CustomPainter {
  _BubblePathPainter({
    required super.repaint,
    required this.particles,
    required this.leftMetric,
    required this.rightMetric,
    required this.scale,
    required this.bubbleTint,
    required this.paletteColors,
    required this.fixedThemeMode,
  });

  final List<_BubbleParticle> particles;
  final PathMetric? leftMetric;
  final PathMetric? rightMetric;
  final double scale;
  final Color bubbleTint;
  final List<Color> paletteColors;
  final bool fixedThemeMode;

  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;
  final Paint _highlightPaint = Paint()..style = PaintingStyle.fill;

  Color _resolveBubbleColor(_BubbleParticle p) {
    if (fixedThemeMode) return bubbleTint;
    final hsl = HSLColor.fromColor(bubbleTint);
    final colors = paletteColors.isNotEmpty
        ? paletteColors
        : <Color>[
            bubbleTint,
            hsl.withHue((hsl.hue + 28) % 360).toColor(),
            hsl.withHue((hsl.hue + 64) % 360).toColor(),
            hsl.withHue((hsl.hue + 324) % 360).toColor(),
            hsl.withLightness((hsl.lightness + 0.12).clamp(0.35, 0.78)).toColor(),
          ];
    final cA = colors[p.colorIndex % colors.length];
    final cB = colors[(p.colorIndex + 1) % colors.length];
    final blend = 0.5 + 0.5 * math.sin(p.freeTime * 1.35 + p.colorShiftPhase);
    return Color.lerp(cA, cB, blend) ?? bubbleTint;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final lMetric = leftMetric;
    final rMetric = rightMetric;
    if (lMetric == null || rMetric == null) return;

    for (final p in particles) {
      if (p.progress < 0.0) continue;

      final metric = p.isLeftChannel ? lMetric : rMetric;
      final totalLen = metric.length;
      if (totalLen <= 0) continue;

      if (p.progress <= 1.0) {
        // --- 阶段 1：严格约束在深色弯曲通道内 ---
        final dist = (totalLen * p.progress).clamp(0.0, totalLen);
        final tangent = metric.getTangentForOffset(dist);
        if (tangent == null) continue;

        final normal = Offset(-tangent.vector.dy, tangent.vector.dx);
        final pos = tangent.position + normal * (p.normalOffset * scale);
        final radius = p.channelRadius * scale;

        // 底部淡入，通道中段清晰可见
        final entryFade = (p.progress / 0.12).clamp(0.0, 1.0);
        final alpha = p.baseOpacity * entryFade * 0.92;
        final tint = _resolveBubbleColor(p);
        _drawGlassBubble(canvas, pos, radius, alpha, tint, isInsideChannel: true);
      } else {
        // --- 阶段 2 & 3：出口后随机延迟变大飘至歌词区，末尾执行戳破消失动画 ---
        final geom = _computeFreeGeometry(p, metric, scale);
        if (geom == null && p.manualPopCenter == null) continue;
        final center = p.manualPopCenter ?? geom!.center;
        final radius = p.manualPopRadius ?? geom!.radius;
        final tint = _resolveBubbleColor(p);

        final t = (p.freeTime / p.maxFreeDuration).clamp(0.0, 1.0);
        // 上升飘向歌词区过程中不透明度从不透明平滑过渡到接近透明
        final riseFade =
            1.0 - 0.78 * Curves.easeInOut.transform((t / 0.84).clamp(0.0, 1.0));
        if (t < 0.84) {
          // 正常飘升放大阶段
          final alpha = p.baseOpacity * 0.86 * riseFade;
          _drawGlassBubble(
            canvas,
            center,
            radius,
            alpha,
            tint,
            isInsideChannel: false,
            drawMusicNote: p.hasMusicNote && radius >= 18.0,
          );
        } else {
          // 末尾 16%：气泡被戳破爆裂消失动画（弹胀波纹环 + 球体瞬碎 + 水珠飞溅消散）
          final popT = ((t - 0.84) / 0.16).clamp(0.0, 1.0);
          _drawPoppingBubble(
            canvas,
            center,
            radius,
            popT,
            p.manualPopBoost ? 0.95 : p.baseOpacity * 0.22 * 1.6,
            p.swayPhase,
            tint,
            isManualPop: p.manualPopBoost,
          );
        }
      }
    }
  }

  void _drawGlassBubble(
    Canvas canvas,
    Offset center,
    double radius,
    double alpha,
    Color tint, {
    required bool isInsideChannel,
    bool drawMusicNote = false,
  }) {
    if (radius <= 0.5 || alpha <= 0.01) return;

    final rect = Rect.fromCircle(center: center, radius: radius);
    // 超大泡泡自动降低内部填充不透明度，呈现通透晶莹肥皂泡质感且绝不遮挡歌词文字
    final double giantDamp = isInsideChannel
        ? 1.0
        : (1.0 - ((radius / (scale * 310.0)).clamp(0.0, 1.0) * 0.58));

    // 1. 适配浅冰白与晴空背景的水润玻璃径向渐变球体
    _fillPaint.shader = RadialGradient(
      center: const Alignment(-0.34, -0.36),
      radius: 0.95,
      colors: [
        Colors.white.withValues(alpha: (isInsideChannel ? 0.65 : 0.34 * giantDamp) * alpha),
        Color.lerp(tint, Colors.white, 0.45)!
            .withValues(alpha: (isInsideChannel ? 0.34 : 0.18 * giantDamp) * alpha),
        tint.withValues(alpha: (isInsideChannel ? 0.42 : 0.24 * giantDamp) * alpha),
      ],
      stops: const [0.0, 0.56, 1.0],
    ).createShader(rect);
    canvas.drawCircle(center, radius, _fillPaint);

    // 2. 晶莹玻璃描边（随情绪/封面/全局主题色系柔滑调色）
    _strokePaint
      ..shader = null
      ..strokeWidth = isInsideChannel
          ? math.max(0.95, radius * 0.17)
          : (radius * 0.055).clamp(1.0, 2.6)
      ..color = tint
          .withValues(alpha: (isInsideChannel ? 0.68 : 0.46 * (0.65 + 0.35 * giantDamp)) * alpha);
    canvas.drawCircle(center, radius, _strokePaint);

    // 3. 左上角纯净高光白点
    final hiCenter = center + Offset(-radius * 0.34, -radius * 0.34);
    final hiRadius = isInsideChannel
        ? math.max(0.8, radius * 0.27)
        : (radius * 0.15).clamp(1.2, 12.0);
    _highlightPaint.color = Colors.white.withValues(alpha: (0.88 * (0.6 + 0.4 * giantDamp)) * alpha);
    canvas.drawCircle(hiCenter, hiRadius, _highlightPaint);

    // 4. 音乐气泡内置半透明音符微徽章
    if (drawMusicNote && !isInsideChannel) {
      final noteSize = (radius * 0.46).clamp(10.0, 26.0);
      final tp = TextPainter(
        text: TextSpan(
          text: radius > 34.0 ? '♫' : '♪',
          style: TextStyle(
            color: Colors.white.withValues(alpha: (0.62 * giantDamp * alpha).clamp(0.0, 0.85)),
            fontSize: noteSize,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }

    // 5. 大泡泡右下角柔和反光弧
    if (!isInsideChannel && radius > 7.0) {
      _strokePaint
        ..strokeWidth = (radius * 0.045).clamp(0.9, 2.4)
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.68 * alpha);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius * 0.78),
        0.35,
        0.95,
        false,
        _strokePaint,
      );
    }
  }

  void _drawPoppingBubble(
    Canvas canvas,
    Offset center,
    double radius,
    double popT,
    double baseOpacity,
    double seedAngle,
    Color tint, {
    bool isManualPop = false,
  }) {
    if (radius <= 0.5) return;
    final fade = (1.0 - popT).clamp(0.0, 1.0);
    if (fade <= 0.01) return;

    // 1. 球体在戳破前 30% 瞬间弹胀破裂消隐
    if (popT < 0.32) {
      final bodyFade = (1.0 - popT / 0.32).clamp(0.0, 1.0);
      _drawGlassBubble(
        canvas,
        center,
        radius * (1.0 + 0.16 * (popT / 0.32)),
        baseOpacity * bodyFade * 0.78,
        tint,
        isInsideChannel: false,
      );
    }

    // 2. 外扩破碎冲击波细环（4 段断弧模拟泡膜裂开）
    final ringR = radius * (1.0 + (isManualPop ? 0.52 : 0.38) * Curves.easeOut.transform(popT));
    _strokePaint
      ..shader = null
      ..strokeWidth = math.max(isManualPop ? 1.4 : 0.7, radius * 0.075 * fade)
      ..strokeCap = StrokeCap.round
      ..color = tint.withValues(alpha: (isManualPop ? 0.86 : 0.62) * fade * baseOpacity);
    final ringRect = Rect.fromCircle(center: center, radius: ringR);
    for (int i = 0; i < 4; i++) {
      final a = seedAngle + i * (math.pi / 2) + popT * 0.25;
      canvas.drawArc(ringRect, a, 0.76 * fade, false, _strokePaint);
    }

    // 3. 晶莹水珠沿径向飞溅并逐渐缩小消失（手动戳破时水珠更多更明显）
    final int droplets = isManualPop ? 14 : (radius > 35.0 ? 10 : 7);
    final splashDist = radius * (0.85 + (isManualPop ? 0.78 : 0.58) * Curves.easeOutCubic.transform(popT));
    final dropR = (radius * (isManualPop ? 0.11 : 0.09) * fade).clamp(1.0, 5.8);
    for (int i = 0; i < droplets; i++) {
      final ang = seedAngle + (i * math.pi * 2 / droplets);
      final pt = center + Offset(math.cos(ang) * splashDist, math.sin(ang) * splashDist);
      _highlightPaint.color = (i.isEven ? Colors.white : tint)
          .withValues(alpha: (isManualPop ? 0.94 : 0.90) * fade * baseOpacity);
      canvas.drawCircle(pt, dropR, _highlightPaint);
    }
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(covariant _BubblePathPainter oldDelegate) {
    return oldDelegate.leftMetric != leftMetric ||
        oldDelegate.rightMetric != rightMetric ||
        oldDelegate.scale != scale ||
        oldDelegate.bubbleTint != bubbleTint ||
        oldDelegate.fixedThemeMode != fixedThemeMode;
  }
}
