import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:material_ui/material_ui.dart';
import '../services/mood_theme_engine.dart';

/// 情绪驱动的 IP 角色分节动作与「悲 · 欢 · 离 · 合」连续五官渐变组件。
///
/// 核心特性：
/// 1. 颈部关节分节绑定（420×655 精确像素坐标）：
///    - 头部 + 耳机围绕颈部关节 `(204, 312)` 轻微摇摆（±1.4° ~ ±2.6°）；
///    - 坐姿身体与双腿保持稳重，仅以极微小幅度（约头部摆角的 12%）与呼吸节奏轻柔跟随。
/// 2. 连续参数化五官渐变引擎：
///    - 所有五官参数（眉角、眼眸开合、眼尾弧度、视线偏移、泪光、腮红、嘴角弧度与轻哼幅度）
///      每帧按指数阻尼平滑过渡，随歌曲与实时歌词的「悲·欢·离·合」自然渐变，绝无生硬跳变。
class AnimatedIpCharacter extends StatefulWidget {
  const AnimatedIpCharacter({
    super.key,
    required this.mood,
    required this.dramaticEmotion,
    required this.palette,
    required this.isPlaying,
    required this.isMirrored,
  });

  final SongMood mood;
  final DramaticEmotion dramaticEmotion;
  final MoodPalette palette;
  final bool isPlaying;
  final bool isMirrored;

  @override
  State<AnimatedIpCharacter> createState() => _AnimatedIpCharacterState();
}

class _AnimatedIpCharacterState extends State<AnimatedIpCharacter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late _FaceMorphState _curFace;
  int _lastTickMs = 0;

  @override
  void initState() {
    super.initState();
    _curFace = _targetFaceFor(widget.dramaticEmotion, widget.mood);
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..addListener(_stepMorph);
    _ctrl.repeat();
  }

  void _stepMorph() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastTickMs == 0) {
      _lastTickMs = now;
      return;
    }
    final dt = ((now - _lastTickMs) / 1000.0).clamp(0.0, 0.05);
    _lastTickMs = now;

    final target = _targetFaceFor(widget.dramaticEmotion, widget.mood);
    // 约 1.0 秒平滑阻尼过渡，让五官随歌曲情绪自然逐渐演变
    final alpha = 1.0 - math.exp(-dt * 2.5);
    _curFace = _FaceMorphState.lerp(_curFace, target, alpha);
  }

  static _FaceMorphState _targetFaceFor(DramaticEmotion emo, SongMood mood) {
    switch (emo) {
      case DramaticEmotion.sorrow:
        // 悲：眉心微蹙、眼尾轻垂、眼角微泛晶莹泪光、嘴角微抿下垂、头部微微低垂
        return const _FaceMorphState(
          browSlant: -0.95,
          eyeOpen: 0.12,
          eyeArch: -0.88,
          gazeX: -1.4,
          tearAlpha: 0.92,
          blushAlpha: 0.0,
          mouthCurve: -0.92,
          mouthOpenAmp: 0.22,
          headBiasPitch: 0.022,
          headSwayScale: 0.65,
          emoteType: 1, // 细雨/泪滴
        );
      case DramaticEmotion.parting:
        // 离：淡眉微蹙、半睁望向远方、微泛水光、轻叹小嘴、略带惆怅侧倾
        return const _FaceMorphState(
          browSlant: -0.58,
          eyeOpen: 0.72,
          eyeArch: -0.45,
          gazeX: -3.4,
          tearAlpha: 0.42,
          blushAlpha: 0.10,
          mouthCurve: -0.34,
          mouthOpenAmp: 0.28,
          headBiasPitch: -0.018,
          headSwayScale: 0.78,
          emoteType: 1,
        );
      case DramaticEmotion.joy:
        // 欢：舒展眉梢、月牙弯眼 ^ ^（燃情时闪亮双眸）、暖红腮红、灿烂轻唱、轻快微摇
        final energetic = mood == SongMood.energetic;
        return _FaceMorphState(
          browSlant: 0.85,
          eyeOpen: energetic ? 0.96 : 0.05,
          eyeArch: energetic ? 0.45 : 0.98,
          gazeX: 0.0,
          tearAlpha: 0.0,
          blushAlpha: 0.82,
          mouthCurve: 1.0,
          mouthOpenAmp: 0.82,
          headBiasPitch: -0.008,
          headSwayScale: 1.15,
          emoteType: 2, // 欢快星芒
        );
      case DramaticEmotion.reunion:
        // 合：温柔舒眉、含情暖眸/惬意闭眼、樱粉微醺腮红、温暖相伴微笑、悠然慢摇
        final romantic = mood == SongMood.romantic;
        return _FaceMorphState(
          browSlant: 0.45,
          eyeOpen: romantic ? 0.82 : 0.0,
          eyeArch: romantic ? 0.55 : 0.38,
          gazeX: 0.6,
          tearAlpha: 0.0,
          blushAlpha: romantic ? 0.86 : 0.36,
          mouthCurve: 0.68,
          mouthOpenAmp: 0.48,
          headBiasPitch: 0.0,
          headSwayScale: 0.88,
          emoteType: romantic ? 3 : 0, // 浪漫爱心 / 柔和治愈
        );
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_stepMorph);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseImage = Image.asset(
      'assets/images/boy_character.png',
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const Center(
        child: Icon(Icons.headphones_rounded, size: 140, color: Colors.white24),
      ),
    );

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        final twoPi = math.pi * 2;
        final energy = widget.isPlaying ? 1.0 : 0.32;
        final face = _curFace;

        // 头部轻微摇摆（约 ±1.4° ~ ±2.6°），随情绪节奏微调频率
        final swayFreq = widget.mood == SongMood.energetic
            ? 3.0
            : (widget.mood == SongMood.joyful ? 2.0 : 1.0);
        final headWave = math.sin(t * twoPi * swayFreq);
        final breath = math.sin(t * twoPi);

        final headRot =
            face.headBiasPitch + headWave * 0.036 * face.headSwayScale * energy;
        final headDy = math.sin(t * twoPi * swayFreq * 2).abs() * -1.1 * face.headSwayScale * energy;

        // 身体仅做极轻柔的跟随微动（约为头部摆角的 12%，坐姿稳重绝不大幅晃动）
        final bodyRot = headRot * 0.12;
        final bodyDy = breath * 0.6 * energy;
        final bodyScaleY = 1.0 + breath * 0.0035 * energy;

        return FittedBox(
          fit: BoxFit.contain,
          alignment: widget.isMirrored ? Alignment.bottomRight : Alignment.bottomLeft,
          child: SizedBox(
            width: 420,
            height: 655,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. 下半身与音符层：坐姿稳重，仅随呼吸与头部做极细微联动
                Transform.translate(
                  offset: Offset(0, bodyDy),
                  child: Transform.rotate(
                    angle: bodyRot,
                    alignment: Alignment.bottomCenter,
                    child: Transform.scale(
                      scaleY: bodyScaleY,
                      alignment: Alignment.bottomCenter,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipPath(
                            clipper: const _BodyAndNotesClipper(),
                            child: baseImage,
                          ),
                          // 颈部衣领阴影垫底，防止头部微倾时接缝处露出细缝
                          const IgnorePointer(
                            child: CustomPaint(painter: _NeckShadowCushionPainter()),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // 2. 头部 + 耳机 + 连续渐变五官层：严格绕颈部关节 (204, 312) 轻微摇摆
                Transform.translate(
                  offset: Offset(0, headDy + bodyDy * 0.6),
                  child: Transform.rotate(
                    angle: headRot,
                    alignment: const Alignment(-0.028, -0.047), // 颈部枢轴 (204, 312)
                    child: ClipPath(
                      clipper: const _HeadClipper(),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          baseImage,
                          CustomPaint(
                            painter: _MorphFaceExpressionPainter(
                              face: face,
                              palette: widget.palette,
                              isPlaying: widget.isPlaying,
                              phase: t,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 连续参数化五官状态向量（支持 60fps 任意情绪间无级渐变）
class _FaceMorphState {
  const _FaceMorphState({
    required this.browSlant,
    required this.eyeOpen,
    required this.eyeArch,
    required this.gazeX,
    required this.tearAlpha,
    required this.blushAlpha,
    required this.mouthCurve,
    required this.mouthOpenAmp,
    required this.headBiasPitch,
    required this.headSwayScale,
    required this.emoteType,
  });

  final double browSlant; // -1.0 (悲/离八字微蹙) .. +1.0 (欢/合舒展上扬)
  final double eyeOpen; // 0.0 (闭眼) .. 1.0 (明亮睁眼)
  final double eyeArch; // -1.0 (悲垂眼尾) .. +1.0 (欢弯月牙 ^ ^)
  final double gazeX; // -3.5 (离·远望) .. +1.0 (合·温柔注视)
  final double tearAlpha; // 0.0 .. 1.0 泪光
  final double blushAlpha; // 0.0 .. 1.0 暖腮红
  final double mouthCurve; // -1.0 (悲︵) .. +1.0 (欢◡)
  final double mouthOpenAmp; // 0.0 .. 1.0 播放哼唱幅度
  final double headBiasPitch; // 头部微倾基线角
  final double headSwayScale; // 头部微摇幅度系数
  final int emoteType; // 0=无, 1=雨/泪, 2=星芒, 3=爱心

  static _FaceMorphState lerp(_FaceMorphState a, _FaceMorphState b, double t) {
    return _FaceMorphState(
      browSlant: lerpDouble(a.browSlant, b.browSlant, t)!,
      eyeOpen: lerpDouble(a.eyeOpen, b.eyeOpen, t)!,
      eyeArch: lerpDouble(a.eyeArch, b.eyeArch, t)!,
      gazeX: lerpDouble(a.gazeX, b.gazeX, t)!,
      tearAlpha: lerpDouble(a.tearAlpha, b.tearAlpha, t)!,
      blushAlpha: lerpDouble(a.blushAlpha, b.blushAlpha, t)!,
      mouthCurve: lerpDouble(a.mouthCurve, b.mouthCurve, t)!,
      mouthOpenAmp: lerpDouble(a.mouthOpenAmp, b.mouthOpenAmp, t)!,
      headBiasPitch: lerpDouble(a.headBiasPitch, b.headBiasPitch, t)!,
      headSwayScale: lerpDouble(a.headSwayScale, b.headSwayScale, t)!,
      emoteType: t < 0.5 ? a.emoteType : b.emoteType,
    );
  }
}

/// 头部 + 耳机裁剪路径（避开右侧独立音符并紧贴下颌与耳罩下沿）
class _HeadClipper extends CustomClipper<Path> {
  const _HeadClipper();

  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(0, 0)
      ..lineTo(344, 0)
      ..lineTo(344, 236)
      ..lineTo(304, 294)
      ..cubicTo(258, 314, 232, 324, 205, 325)
      ..cubicTo(176, 324, 148, 312, 118, 294)
      ..lineTo(0, 293)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

/// 下半身与右侧漂浮音符裁剪路径
class _BodyAndNotesClipper extends CustomClipper<Path> {
  const _BodyAndNotesClipper();

  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(0, 290)
      ..lineTo(118, 291)
      ..cubicTo(148, 307, 176, 317, 205, 318)
      ..cubicTo(232, 317, 258, 307, 303, 290)
      ..lineTo(304, 236)
      ..lineTo(420, 236)
      ..lineTo(420, 655)
      ..lineTo(0, 655)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _NeckShadowCushionPainter extends CustomPainter {
  const _NeckShadowCushionPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(204, 310), width: 82, height: 22),
      Paint()..color = const Color(0xFF9EBCD0),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 连续参数化五官渐变绘制器（精确锁定 420×655 脸部像素坐标）
class _MorphFaceExpressionPainter extends CustomPainter {
  const _MorphFaceExpressionPainter({
    required this.face,
    required this.palette,
    required this.isPlaying,
    required this.phase,
  });

  final _FaceMorphState face;
  final MoodPalette palette;
  final bool isPlaying;
  final double phase;

  static const Color _ink = Color(0xFF43231B);
  static const double _faceTilt = 0.108; // +6.2°

  @override
  void paint(Canvas canvas, Size size) {
    final twoPi = math.pi * 2;
    // 自然眨眼包络（每 3 秒柔和眨眼一次）
    final blinkCycle = (phase * 2.0) % 1.0;
    double blinkFactor = 1.0;
    if (blinkCycle > 0.92) {
      final b = (blinkCycle - 0.92) / 0.08;
      blinkFactor = (1.0 - math.sin(b * math.pi)).clamp(0.0, 1.0);
    }
    final effOpen = (face.eyeOpen * blinkFactor).clamp(0.0, 1.0);

    // 播放时的细腻哼唱节奏脉动
    final singWave = isPlaying ? (0.5 + 0.5 * math.sin(phase * twoPi * 5)) : 0.0;
    final singOpen = (singWave * face.mouthOpenAmp).clamp(0.0, 1.0);

    // 1. 始终以平滑渐变肤色无痕覆盖原静态闭眼与嘴角，确保五官每帧连续形变零断层
    _patchSkinOval(canvas, const Offset(169, 241), 50, 22, const Color(0xFFF9D7B3), const Color(0xFFF9CEB0));
    _patchSkinOval(canvas, const Offset(251, 250), 42, 20, const Color(0xFFFAD8B5), const Color(0xFFF7CDAA));
    _patchSkinOval(canvas, const Offset(206, 285), 48, 22, const Color(0xFFFBD7B5), const Color(0xFFFCD9BB));

    // 2. 暖色腮红（随欢/合渐变显现）
    if (face.blushAlpha > 0.02) {
      final blushPaint = Paint()
        ..color = const Color(0xFFFF7FA0).withValues(alpha: 0.45 * face.blushAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawOval(Rect.fromCenter(center: const Offset(152, 260), width: 32, height: 15), blushPaint);
      canvas.drawOval(Rect.fromCenter(center: const Offset(256, 268), width: 24, height: 12), blushPaint);
    }

    // 3. 额头细眉情感弧线（位于刘海下方净肤区 y=226..234，清晰传达悲欢离合）
    _drawExpressiveBrow(canvas, const Offset(169, 226), 14, isLeft: true);
    _drawExpressiveBrow(canvas, const Offset(250, 235), 12, isLeft: false);

    // 4. 连续形变双眸（闭眼弧度 ↔ 睁眼暖琥珀星眸无缝过渡）
    _drawMorphedEye(
      canvas,
      const Offset(169, 241),
      halfW: 19.0,
      openAmt: effOpen,
      showTear: true,
    );
    _drawMorphedEye(
      canvas,
      const Offset(250, 250),
      halfW: 16.0,
      openAmt: effOpen,
      showTear: false,
    );

    // 5. 连续形变嘴型（悲︵ ↔ 离轻叹 ↔ 合温柔微笑 ↔ 欢开心哼唱）
    _drawMorphedMouth(canvas, const Offset(206, 285), singOpen);

    // 6. 情绪微光道具（悲/离细雨光滴、欢星芒、合浪漫小爱心）
    _drawSubtleMoodEmote(canvas);
  }

  void _patchSkinOval(Canvas canvas, Offset center, double w, double h, Color top, Color bot) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(_faceTilt);
    final rect = Rect.fromCenter(center: Offset.zero, width: w, height: h);
    canvas.drawOval(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bot],
        ).createShader(rect),
    );
    canvas.restore();
  }

  void _drawExpressiveBrow(Canvas canvas, Offset center, double halfW, {required bool isLeft}) {
    final slant = face.browSlant;
    // 仅在悲/离蹙眉或欢/合扬眉较明显时显现细眉影，保持柔和二次元画风
    final strength = slant.abs().clamp(0.0, 1.0);
    if (strength < 0.15) return;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(_faceTilt);

    // 悲/离 (slant < 0): 眉心上挑、眉尾下垂形成温柔愁眉 "八"；欢/合 (slant > 0): 轻快舒展上扬弧
    final innerLift = slant < 0 ? slant * 4.5 : -slant * 2.5;
    final outerDrop = slant < 0 ? -slant * 3.2 : -slant * 2.0;
    final leftY = isLeft ? outerDrop : innerLift;
    final rightY = isLeft ? innerLift : outerDrop;
    final ctrlY = slant < 0 ? -2.0 : -5.5 * slant;

    final path = Path()
      ..moveTo(-halfW, leftY)
      ..quadraticBezierTo(0, ctrlY, halfW, rightY);

    canvas.drawPath(
      path,
      Paint()
        ..color = _ink.withValues(alpha: (0.65 * strength).clamp(0.0, 0.72))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  void _drawMorphedEye(
    Canvas canvas,
    Offset center, {
    required double halfW,
    required double openAmt,
    required bool showTear,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(_faceTilt);

    if (openAmt > 0.12) {
      final r = halfW * 0.78;
      final eyeH = r * (0.35 + 1.32 * openAmt);
      final eyeRect = Rect.fromCenter(center: Offset.zero, width: r * 1.95, height: eyeH);

      canvas.save();
      canvas.clipPath(Path()..addOval(eyeRect));
      // 眼白
      canvas.drawOval(eyeRect, Paint()..color = const Color(0xFFFFFDF9));
      // 暖琥珀深棕虹膜（带离别远望视线偏移 gazeX）
      final irisCenter = Offset(1.0 + face.gazeX, 0.5);
      canvas.drawOval(
        Rect.fromCenter(center: irisCenter, width: r * 1.32, height: r * 1.42),
        Paint()..color = const Color(0xFF6B412F),
      );
      canvas.drawCircle(irisCenter + const Offset(0, 1.0), r * 0.42, Paint()..color = _ink);
      // 灵动高光点
      canvas.drawCircle(
        irisCenter + Offset(-r * 0.28, -r * 0.28),
        r * 0.26,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        irisCenter + Offset(r * 0.26, r * 0.28),
        r * 0.13,
        Paint()..color = Colors.white70,
      );
      canvas.restore();

      // 上睫毛随 eyeArch 柔和变化（欢上扬 / 悲略平垂）
      final archLift = -eyeH * 0.62 - face.eyeArch * 2.5;
      final lash = Path()
        ..moveTo(-r * 1.04, -eyeH * 0.08 - face.eyeArch * 1.2)
        ..quadraticBezierTo(0, archLift, r * 1.04, -eyeH * 0.04 + face.eyeArch * 0.8);
      canvas.drawPath(
        lash,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.8
          ..strokeCap = StrokeCap.round,
      );
    } else {
      // 闭眼态连续弧度：eyeArch=+1 为欢快弯月 ^ ^，eyeArch=0 为宁静轻闭，eyeArch=-1 为悲伤微垂
      final midY = lerpDouble(7.5, -10.5, (face.eyeArch + 1.0) * 0.5)!;
      final edgeY = lerpDouble(-1.5, 4.0, (face.eyeArch + 1.0) * 0.5)!;
      final path = Path()
        ..moveTo(-halfW, edgeY)
        ..quadraticBezierTo(0, midY, halfW, edgeY + (face.eyeArch < 0 ? 1.5 : 0.0));
      canvas.drawPath(
        path,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // 悲/离眼角晶莹泪光（随 tearAlpha 渐变显现与消散）
    if (showTear && face.tearAlpha > 0.05) {
      final a = face.tearAlpha.clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset(-halfW * 0.72, 9.5),
        4.0 * (0.7 + 0.3 * a),
        Paint()..color = Color.fromRGBO(186, 230, 255, 0.82 * a),
      );
      canvas.drawCircle(
        Offset(-halfW * 0.78, 8.2),
        1.5,
        Paint()..color = Colors.white.withValues(alpha: 0.9 * a),
      );
    }

    canvas.restore();
  }

  void _drawMorphedMouth(Canvas canvas, Offset center, double singOpen) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(_faceTilt);

    final smile = face.mouthCurve; // -1 (悲) .. +1 (欢)
    final halfW = lerpDouble(11.0, 19.0, (smile + 1.0) * 0.5)!;

    if (singOpen > 0.25 && smile > -0.45) {
      // 轻唱/欢唱渐变张口
      final openH = 4.5 + singOpen * 10.5;
      final topY = -2.5;
      final path = Path()
        ..moveTo(-halfW, topY)
        ..quadraticBezierTo(0, topY - smile * 2.0, halfW, topY)
        ..quadraticBezierTo(halfW * 0.78, openH, 0, openH)
        ..quadraticBezierTo(-halfW * 0.78, openH, -halfW, topY)
        ..close();
      canvas.drawPath(path, Paint()..color = const Color(0xFFDF7373));
      canvas.drawPath(
        path,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.4
          ..strokeJoin = StrokeJoin.round,
      );
    } else if (singOpen > 0.35 && smile <= -0.45) {
      // 悲/离轻叹微张小口
      final r = 4.2 + singOpen * 2.2;
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, 1.0), width: r * 2.1, height: r * 1.45),
        Paint()..color = const Color(0xFFC97B7B),
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, 1.0), width: r * 2.1, height: r * 1.45),
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2,
      );
    } else {
      // 连续嘴角曲线：悲 (-1) 向下撇 ︵ ↔ 欢 (+1) 向上扬 ◡
      final edgeY = lerpDouble(3.5, -3.5, (smile + 1.0) * 0.5)!;
      final ctrlY = lerpDouble(-5.0, 9.5, (smile + 1.0) * 0.5)!;
      final path = Path()
        ..moveTo(-halfW, edgeY)
        ..quadraticBezierTo(0, ctrlY, halfW, edgeY);
      canvas.drawPath(
        path,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.0
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();
  }

  void _drawSubtleMoodEmote(Canvas canvas) {
    final p1 = (phase * 1.5 + 0.1) % 1.0;
    final fade = (p1 < 0.2 ? p1 / 0.2 : (p1 > 0.78 ? (1.0 - p1) / 0.22 : 1.0)).clamp(0.0, 1.0);
    if (face.emoteType == 3) {
      // 浪漫/重逢小爱心
      final pos = Offset(312 + math.sin(p1 * math.pi * 2) * 10, 178 - p1 * 68);
      final heart = Path()
        ..moveTo(pos.dx, pos.dy + 9)
        ..cubicTo(pos.dx - 14, pos.dy - 2, pos.dx - 10, pos.dy - 14, pos.dx, pos.dy - 5)
        ..cubicTo(pos.dx + 10, pos.dy - 14, pos.dx + 14, pos.dy - 2, pos.dx, pos.dy + 9)
        ..close();
      canvas.drawPath(heart, Paint()..color = const Color(0xFFFF8DB8).withValues(alpha: 0.78 * fade));
    } else if (face.emoteType == 1) {
      // 悲/离微雨光丝
      final rainP = Paint()
        ..color = const Color(0xFFB5DCFF).withValues(alpha: 0.55 * fade)
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 2; i++) {
        final rp = (phase * 1.5 + i * 0.45) % 1.0;
        final x = 304.0 + i * 20.0;
        final y = 76.0 + rp * 115.0;
        canvas.drawLine(Offset(x, y), Offset(x - 4, y + 15), rainP);
      }
    } else if (face.emoteType == 2) {
      // 欢快闪耀星芒
      final pos = Offset(318 + math.cos(p1 * math.pi * 2) * 8, 152 - p1 * 56);
      final r = 10.5 * (0.7 + 0.3 * math.sin(p1 * math.pi));
      final star = Path()
        ..moveTo(pos.dx, pos.dy - r)
        ..quadraticBezierTo(pos.dx + 2, pos.dy - 2, pos.dx + r, pos.dy)
        ..quadraticBezierTo(pos.dx + 2, pos.dy + 2, pos.dx, pos.dy + r)
        ..quadraticBezierTo(pos.dx - 2, pos.dy + 2, pos.dx - r, pos.dy)
        ..quadraticBezierTo(pos.dx - 2, pos.dy - 2, pos.dx, pos.dy - r)
        ..close();
      canvas.drawPath(
        star,
        Paint()..color = palette.characterDecorPrimary.withValues(alpha: 0.85 * fade),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MorphFaceExpressionPainter oldDelegate) => true;
}
