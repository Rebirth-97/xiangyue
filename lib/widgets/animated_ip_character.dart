import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:material_ui/material_ui.dart';
import '../models/player_settings.dart';
import '../services/mood_theme_engine.dart';

/// 单个 IP 角色（男孩 / 女孩）在 420×655 画幅上的骨骼分节与五官像素规格表
class _CharacterRigSpec {
  const _CharacterRigSpec({
    required this.assetPath,
    required this.neckPivotAlignment,
    required this.neckCushionCenter,
    required this.neckCushionColor,
    required this.faceTilt,
    required this.leftEyeCenter,
    required this.leftEyePatchSize,
    required this.leftEyeHalfW,
    required this.leftSkinTop,
    required this.leftSkinBot,
    required this.rightEyeCenter,
    required this.rightEyePatchSize,
    required this.rightEyeHalfW,
    required this.rightSkinTop,
    required this.rightSkinBot,
    required this.mouthCenter,
    required this.mouthPatchSize,
    required this.mouthSkinTop,
    required this.mouthSkinBot,
    required this.leftBrowCenter,
    required this.leftBrowHalfW,
    required this.rightBrowCenter,
    required this.rightBrowHalfW,
    required this.leftBlushCenter,
    required this.rightBlushCenter,
    required this.isGirl,
  });

  final String assetPath;
  final Alignment neckPivotAlignment;
  final Offset neckCushionCenter;
  final Color neckCushionColor;
  final double faceTilt;

  final Offset leftEyeCenter;
  final Size leftEyePatchSize;
  final double leftEyeHalfW;
  final Color leftSkinTop;
  final Color leftSkinBot;

  final Offset rightEyeCenter;
  final Size rightEyePatchSize;
  final double rightEyeHalfW;
  final Color rightSkinTop;
  final Color rightSkinBot;

  final Offset mouthCenter;
  final Size mouthPatchSize;
  final Color mouthSkinTop;
  final Color mouthSkinBot;

  final Offset leftBrowCenter;
  final double leftBrowHalfW;
  final Offset rightBrowCenter;
  final double rightBrowHalfW;

  final Offset leftBlushCenter;
  final Offset rightBlushCenter;
  final bool isGirl;

  static const _CharacterRigSpec boy = _CharacterRigSpec(
    assetPath: 'assets/images/boy_character.png',
    neckPivotAlignment: Alignment(-0.028, -0.047), // (204, 312)
    neckCushionCenter: Offset(204, 310),
    neckCushionColor: Color(0xFF9EBCD0),
    faceTilt: 0.108,
    leftEyeCenter: Offset(169, 241),
    leftEyePatchSize: Size(50, 22),
    leftEyeHalfW: 19.0,
    leftSkinTop: Color(0xFFF9D7B3),
    leftSkinBot: Color(0xFFF9CEB0),
    rightEyeCenter: Offset(250, 250),
    rightEyePatchSize: Size(42, 20),
    rightEyeHalfW: 16.0,
    rightSkinTop: Color(0xFFFAD8B5),
    rightSkinBot: Color(0xFFF7CDAA),
    mouthCenter: Offset(206, 285),
    mouthPatchSize: Size(48, 22),
    mouthSkinTop: Color(0xFFFBD7B5),
    mouthSkinBot: Color(0xFFFCD9BB),
    leftBrowCenter: Offset(169, 226),
    leftBrowHalfW: 14.0,
    rightBrowCenter: Offset(250, 235),
    rightBrowHalfW: 12.0,
    leftBlushCenter: Offset(152, 260),
    rightBlushCenter: Offset(256, 268),
    isGirl: false,
  );

  static const _CharacterRigSpec girl = _CharacterRigSpec(
    assetPath: 'assets/images/girl_character.png',
    neckPivotAlignment: Alignment(0.0, -0.157), // (210, 276)
    neckCushionCenter: Offset(208, 274),
    neckCushionColor: Color(0xFFEAC2B2),
    faceTilt: 0.132,
    leftEyeCenter: Offset(185.3, 198.2),
    leftEyePatchSize: Size(46, 21),
    leftEyeHalfW: 17.5,
    leftSkinTop: Color(0xFFFFE8D4),
    leftSkinBot: Color(0xFFFCD6BE),
    rightEyeCenter: Offset(261.2, 208.4),
    rightEyePatchSize: Size(38, 21),
    rightEyeHalfW: 14.8,
    rightSkinTop: Color(0xFFFEE5D0),
    rightSkinBot: Color(0xFFFBD3BC),
    mouthCenter: Offset(215.5, 243.0),
    mouthPatchSize: Size(42, 19),
    mouthSkinTop: Color(0xFFFEECD9),
    mouthSkinBot: Color(0xFFFDE1CA),
    leftBrowCenter: Offset(185.5, 183.0),
    leftBrowHalfW: 13.0,
    rightBrowCenter: Offset(261.0, 193.0),
    rightBrowHalfW: 11.2,
    leftBlushCenter: Offset(168, 218),
    rightBlushCenter: Offset(263, 227),
    isGirl: true,
  );

  static _CharacterRigSpec forRole(IpCharacterRole role) =>
      role == IpCharacterRole.girl ? girl : boy;
}

/// 情绪驱动的 IP 角色（男孩 / 女孩双角色）分节动作与「悲 · 欢 · 离 · 合」连续五官渐变组件。
///
/// 核心特性：
/// 1. 颈部关节分节绑定（420×655 精确像素坐标）：
///    - 头部 + 耳机围绕颈部关节轻微摇摆（±1.4° ~ ±2.6°）；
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
    this.role = IpCharacterRole.boy,
  });

  final SongMood mood;
  final DramaticEmotion dramaticEmotion;
  final MoodPalette palette;
  final bool isPlaying;
  final bool isMirrored;
  final IpCharacterRole role;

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
          emoteType: 1,
        );
      case DramaticEmotion.parting:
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
          emoteType: 2,
        );
      case DramaticEmotion.reunion:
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
          emoteType: romantic ? 3 : 0,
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
    final spec = _CharacterRigSpec.forRole(widget.role);
    final baseImage = Image.asset(
      spec.assetPath,
      key: ValueKey(spec.assetPath),
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const Center(
        child: Icon(Icons.headphones_rounded, size: 140, color: Colors.white24),
      ),
    );

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      child: AnimatedBuilder(
        key: ValueKey(widget.role),
        animation: _ctrl,
        builder: (context, _) {
          final t = _ctrl.value;
          final twoPi = math.pi * 2;
          final energy = widget.isPlaying ? 1.0 : 0.32;
          final face = _curFace;

          final swayFreq = widget.mood == SongMood.energetic
              ? 3.0
              : (widget.mood == SongMood.joyful ? 2.0 : 1.0);
          final headWave = math.sin(t * twoPi * swayFreq);
          final breath = math.sin(t * twoPi);

          // 女孩双麻花辫连接肩部，头部微摆幅度略微收敛更显灵动自然
          final roleAmp = spec.isGirl ? 0.028 : 0.036;
          final headRot =
              face.headBiasPitch + headWave * roleAmp * face.headSwayScale * energy;
          final headDy =
              math.sin(t * twoPi * swayFreq * 2).abs() * -1.0 * face.headSwayScale * energy;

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
                              clipper: _BodyAndNotesClipper(isGirl: spec.isGirl),
                              child: baseImage,
                            ),
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _NeckShadowCushionPainter(
                                  center: spec.neckCushionCenter,
                                  color: spec.neckCushionColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // 2. 头部 + 耳机 + 连续渐变五官层：严格绕颈部关节轻微摇摆
                  Transform.translate(
                    offset: Offset(0, headDy + bodyDy * 0.6),
                    child: Transform.rotate(
                      angle: headRot,
                      alignment: spec.neckPivotAlignment,
                      child: ClipPath(
                        clipper: _HeadClipper(isGirl: spec.isGirl),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            baseImage,
                            CustomPaint(
                              painter: _MorphFaceExpressionPainter(
                                spec: spec,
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
      ),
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

  final double browSlant;
  final double eyeOpen;
  final double eyeArch;
  final double gazeX;
  final double tearAlpha;
  final double blushAlpha;
  final double mouthCurve;
  final double mouthOpenAmp;
  final double headBiasPitch;
  final double headSwayScale;
  final int emoteType;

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

/// 头部 + 耳机裁剪路径（分别针对男孩与女孩下颌/耳罩/漂浮音符边界精确裁剪）
class _HeadClipper extends CustomClipper<Path> {
  const _HeadClipper({required this.isGirl});

  final bool isGirl;

  @override
  Path getClip(Size size) {
    if (isGirl) {
      return Path()
        ..moveTo(0, 0)
        ..lineTo(314, 0)
        ..lineTo(314, 248)
        ..lineTo(298, 266)
        ..cubicTo(270, 277, 246, 282, 220, 282)
        ..cubicTo(188, 281, 152, 268, 118, 250)
        ..lineTo(0, 248)
        ..close();
    }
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
  bool shouldReclip(covariant _HeadClipper oldClipper) => oldClipper.isGirl != isGirl;
}

/// 下半身与右侧漂浮音符裁剪路径
class _BodyAndNotesClipper extends CustomClipper<Path> {
  const _BodyAndNotesClipper({required this.isGirl});

  final bool isGirl;

  @override
  Path getClip(Size size) {
    if (isGirl) {
      return Path()
        ..moveTo(0, 245)
        ..lineTo(118, 247)
        ..cubicTo(152, 264, 188, 276, 220, 277)
        ..cubicTo(246, 277, 270, 272, 298, 262)
        ..lineTo(314, 245)
        ..lineTo(314, 120)
        ..lineTo(420, 120)
        ..lineTo(420, 655)
        ..lineTo(0, 655)
        ..close();
    }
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
  bool shouldReclip(covariant _BodyAndNotesClipper oldClipper) => oldClipper.isGirl != isGirl;
}

class _NeckShadowCushionPainter extends CustomPainter {
  const _NeckShadowCushionPainter({
    required this.center,
    required this.color,
  });

  final Offset center;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawOval(
      Rect.fromCenter(center: center, width: 76, height: 20),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _NeckShadowCushionPainter oldDelegate) =>
      oldDelegate.center != center || oldDelegate.color != color;
}

/// 连续参数化五官渐变绘制器（支持男孩 / 女孩两套精确像素坐标）
class _MorphFaceExpressionPainter extends CustomPainter {
  const _MorphFaceExpressionPainter({
    required this.spec,
    required this.face,
    required this.palette,
    required this.isPlaying,
    required this.phase,
  });

  final _CharacterRigSpec spec;
  final _FaceMorphState face;
  final MoodPalette palette;
  final bool isPlaying;
  final double phase;

  static const Color _ink = Color(0xFF43231B);

  @override
  void paint(Canvas canvas, Size size) {
    final twoPi = math.pi * 2;
    final blinkCycle = (phase * 2.0) % 1.0;
    double blinkFactor = 1.0;
    if (blinkCycle > 0.92) {
      final b = (blinkCycle - 0.92) / 0.08;
      blinkFactor = (1.0 - math.sin(b * math.pi)).clamp(0.0, 1.0);
    }
    final effOpen = (face.eyeOpen * blinkFactor).clamp(0.0, 1.0);

    final singWave = isPlaying ? (0.5 + 0.5 * math.sin(phase * twoPi * 5)) : 0.0;
    final singOpen = (singWave * face.mouthOpenAmp).clamp(0.0, 1.0);

    // 1. 始终以平滑渐变肤色无痕覆盖原静态闭眼与嘴角
    _patchSkinOval(
      canvas,
      spec.leftEyeCenter,
      spec.leftEyePatchSize.width,
      spec.leftEyePatchSize.height,
      spec.leftSkinTop,
      spec.leftSkinBot,
    );
    _patchSkinOval(
      canvas,
      spec.rightEyeCenter,
      spec.rightEyePatchSize.width,
      spec.rightEyePatchSize.height,
      spec.rightSkinTop,
      spec.rightSkinBot,
    );
    _patchSkinOval(
      canvas,
      spec.mouthCenter,
      spec.mouthPatchSize.width,
      spec.mouthPatchSize.height,
      spec.mouthSkinTop,
      spec.mouthSkinBot,
    );

    // 2. 暖色腮红（随欢/合渐变显现）
    if (face.blushAlpha > 0.02) {
      final blushPaint = Paint()
        ..color = const Color(0xFFFF7FA0).withValues(alpha: 0.45 * face.blushAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawOval(
        Rect.fromCenter(center: spec.leftBlushCenter, width: 32, height: 15),
        blushPaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: spec.rightBlushCenter, width: 24, height: 12),
        blushPaint,
      );
    }

    // 3. 额头细眉情感弧线
    _drawExpressiveBrow(canvas, spec.leftBrowCenter, spec.leftBrowHalfW, isLeft: true);
    _drawExpressiveBrow(canvas, spec.rightBrowCenter, spec.rightBrowHalfW, isLeft: false);

    // 4. 连续形变双眸（闭眼弧度 ↔ 睁眼暖琥珀星眸无缝过渡）
    _drawMorphedEye(
      canvas,
      spec.leftEyeCenter,
      halfW: spec.leftEyeHalfW,
      openAmt: effOpen,
      showTear: true,
    );
    _drawMorphedEye(
      canvas,
      spec.rightEyeCenter,
      halfW: spec.rightEyeHalfW,
      openAmt: effOpen,
      showTear: false,
    );

    // 5. 连续形变嘴型
    _drawMorphedMouth(canvas, spec.mouthCenter, singOpen);

    // 6. 情绪微光道具
    _drawSubtleMoodEmote(canvas);
  }

  void _patchSkinOval(Canvas canvas, Offset center, double w, double h, Color top, Color bot) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(spec.faceTilt);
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
    final strength = slant.abs().clamp(0.0, 1.0);
    if (strength < 0.15) return;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(spec.faceTilt);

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
        ..strokeWidth = spec.isGirl ? 2.6 : 3.0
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
    canvas.rotate(spec.faceTilt);

    if (openAmt > 0.12) {
      final r = halfW * 0.78;
      final eyeH = r * (0.35 + 1.32 * openAmt);
      final eyeRect = Rect.fromCenter(center: Offset.zero, width: r * 1.95, height: eyeH);

      canvas.save();
      canvas.clipPath(Path()..addOval(eyeRect));
      canvas.drawOval(eyeRect, Paint()..color = const Color(0xFFFFFDF9));
      final irisCenter = Offset(1.0 + face.gazeX, 0.5);
      canvas.drawOval(
        Rect.fromCenter(center: irisCenter, width: r * 1.32, height: r * 1.42),
        Paint()..color = spec.isGirl ? const Color(0xFF7B4836) : const Color(0xFF6B412F),
      );
      canvas.drawCircle(irisCenter + const Offset(0, 1.0), r * 0.42, Paint()..color = _ink);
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

      final archLift = -eyeH * 0.62 - face.eyeArch * 2.5;
      final lash = Path()
        ..moveTo(-r * 1.04, -eyeH * 0.08 - face.eyeArch * 1.2)
        ..quadraticBezierTo(0, archLift, r * 1.04, -eyeH * 0.04 + face.eyeArch * 0.8);
      canvas.drawPath(
        lash,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = spec.isGirl ? 4.3 : 4.8
          ..strokeCap = StrokeCap.round,
      );
      if (spec.isGirl) {
        // 女孩轻巧灵动眼尾睫毛挑尖
        canvas.drawLine(
          Offset(r * 0.96, -eyeH * 0.10),
          Offset(r * 1.22, -eyeH * 0.26),
          Paint()
            ..color = _ink
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round,
        );
      }
    } else {
      final midY = lerpDouble(7.2, -9.8, (face.eyeArch + 1.0) * 0.5)!;
      final edgeY = lerpDouble(-1.4, 3.8, (face.eyeArch + 1.0) * 0.5)!;
      final path = Path()
        ..moveTo(-halfW, edgeY)
        ..quadraticBezierTo(0, midY, halfW, edgeY + (face.eyeArch < 0 ? 1.5 : 0.0));
      canvas.drawPath(
        path,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = spec.isGirl ? 4.4 : 5.0
          ..strokeCap = StrokeCap.round,
      );
      if (spec.isGirl) {
        final lashTipY = edgeY + (face.eyeArch < 0 ? 1.5 : 0.0);
        canvas.drawLine(
          Offset(halfW * 0.88, lashTipY - 0.5),
          Offset(halfW * 1.12, lashTipY - 2.6),
          Paint()
            ..color = _ink
            ..strokeWidth = 2.3
            ..strokeCap = StrokeCap.round,
        );
      }
    }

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
    canvas.rotate(spec.faceTilt);

    final smile = face.mouthCurve;
    final halfW = lerpDouble(spec.isGirl ? 9.5 : 11.0, spec.isGirl ? 16.5 : 19.0, (smile + 1.0) * 0.5)!;

    if (singOpen > 0.25 && smile > -0.45) {
      final openH = 4.2 + singOpen * (spec.isGirl ? 9.2 : 10.5);
      const topY = -2.2;
      final path = Path()
        ..moveTo(-halfW, topY)
        ..quadraticBezierTo(0, topY - smile * 1.8, halfW, topY)
        ..quadraticBezierTo(halfW * 0.78, openH, 0, openH)
        ..quadraticBezierTo(-halfW * 0.78, openH, -halfW, topY)
        ..close();
      canvas.drawPath(path, Paint()..color = const Color(0xFFE57A84));
      canvas.drawPath(
        path,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = spec.isGirl ? 3.0 : 3.4
          ..strokeJoin = StrokeJoin.round,
      );
    } else if (singOpen > 0.35 && smile <= -0.45) {
      final r = 4.0 + singOpen * 2.0;
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, 1.0), width: r * 2.0, height: r * 1.4),
        Paint()..color = const Color(0xFFC97B7B),
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, 1.0), width: r * 2.0, height: r * 1.4),
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = spec.isGirl ? 2.8 : 3.2,
      );
    } else {
      final edgeY = lerpDouble(3.2, -3.2, (smile + 1.0) * 0.5)!;
      final ctrlY = lerpDouble(-4.6, 8.8, (smile + 1.0) * 0.5)!;
      final path = Path()
        ..moveTo(-halfW, edgeY)
        ..quadraticBezierTo(0, ctrlY, halfW, edgeY);
      canvas.drawPath(
        path,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = spec.isGirl ? 3.4 : 4.0
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();
  }

  void _drawSubtleMoodEmote(Canvas canvas) {
    final p1 = (phase * 1.5 + 0.1) % 1.0;
    final fade = (p1 < 0.2 ? p1 / 0.2 : (p1 > 0.78 ? (1.0 - p1) / 0.22 : 1.0)).clamp(0.0, 1.0);
    if (face.emoteType == 3) {
      final pos = Offset(312 + math.sin(p1 * math.pi * 2) * 10, 178 - p1 * 68);
      final heart = Path()
        ..moveTo(pos.dx, pos.dy + 9)
        ..cubicTo(pos.dx - 14, pos.dy - 2, pos.dx - 10, pos.dy - 14, pos.dx, pos.dy - 5)
        ..cubicTo(pos.dx + 10, pos.dy - 14, pos.dx + 14, pos.dy - 2, pos.dx, pos.dy + 9)
        ..close();
      canvas.drawPath(
        heart,
        Paint()..color = const Color(0xFFFF8DB8).withValues(alpha: 0.78 * fade),
      );
    } else if (face.emoteType == 1) {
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
