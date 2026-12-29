import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import '../services/mood_theme_engine.dart';
import 'irregular_islands_painter.dart';

/// 播放界面全屏背景层：
/// - 若用户设置了「自定义界面背景壁纸」且文件可读，最优先展示自定义壁纸（支持高斯模糊与柔和暗化调节）；
/// - 否则若开启「使用歌曲封面作为背景」且音源提供封面，平滑过渡展示封面背景；
/// - 否则按歌曲情绪分析结果自动切换 6 套内置柔和插画风情绪背景；
/// - 底部从红线位置向上叠加情绪专属柔色雾面渐变，确保底部操控岛与歌词区高对比且清爽不刺眼。
class MoodSceneBackground extends StatelessWidget {
  const MoodSceneBackground({
    super.key,
    required this.metrics,
    required this.palette,
    required this.useCoverAsBackground,
    this.coverUri,
    this.customBackgroundPath,
    this.customBackgroundBlur = 1.6,
    this.customBackgroundDim = 0.14,
  });

  final IslandLayoutMetrics metrics;
  final MoodPalette palette;
  final bool useCoverAsBackground;
  final String? coverUri;
  final String? customBackgroundPath;
  final double customBackgroundBlur;
  final double customBackgroundDim;

  @override
  Widget build(BuildContext context) {
    final double h = math.max(1.0, metrics.size.height);
    final double redLineStop = (metrics.mapSvgPoint(0, 293.0).dy / h).clamp(0.55, 0.88);
    final double fadeTopStop = (metrics.mapSvgPoint(0, -360.0).dy / h).clamp(0.22, redLineStop - 0.24);
    final double span = redLineStop - fadeTopStop;

    final customPath = (customBackgroundPath ?? '').trim();
    final hasCustomBg = !kIsWeb && customPath.isNotEmpty;
    final fogStrength = hasCustomBg ? 0.82 : 1.0;

    final baseFog = palette.bottomFogColor;
    final List<double> stops = [
      0.0,
      fadeTopStop,
      fadeTopStop + span * 0.18,
      fadeTopStop + span * 0.36,
      fadeTopStop + span * 0.56,
      fadeTopStop + span * 0.76,
      fadeTopStop + span * 0.90,
      redLineStop,
      1.0,
    ];
    final List<Color> colors = [
      baseFog.withValues(alpha: 0.0),
      baseFog.withValues(alpha: 0.0),
      baseFog.withValues(alpha: 0.07 * fogStrength),
      baseFog.withValues(alpha: 0.22 * fogStrength),
      baseFog.withValues(alpha: 0.46 * fogStrength),
      baseFog.withValues(alpha: 0.74 * fogStrength),
      baseFog.withValues(alpha: 0.91 * fogStrength),
      baseFog.withValues(alpha: 0.96 * fogStrength + (hasCustomBg ? 0.0 : 0.04)),
      baseFog.withValues(alpha: 0.98 * fogStrength + (hasCustomBg ? 0.0 : 0.02)),
    ];

    final hasCover = useCoverAsBackground && coverUri != null && coverUri!.isNotEmpty;
    final bgKey = hasCustomBg
        ? 'custom_bg_$customPath'
        : (hasCover ? 'cover_$coverUri' : 'mood_${palette.mood.name}');

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 650),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: hasCustomBg
                ? _buildCustomImageBackdrop(customPath, key: ValueKey(bgKey))
                : (hasCover
                    ? _buildCoverBackdrop(coverUri!, key: ValueKey(bgKey))
                    : _buildBuiltInMoodScene(palette.mood, key: ValueKey(bgKey))),
          ),
        ),
        // 从图 3 红横线位置开始向上丝滑渐隐至完全透明的情绪柔白渐变
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: colors,
                stops: stops,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCustomImageBackdrop(String filePath, {required Key key}) {
    final blurSigma = customBackgroundBlur.clamp(0.0, 18.0);
    final dimAlpha = customBackgroundDim.clamp(0.0, 0.75);
    Widget content = Image.file(
      File(filePath),
      fit: BoxFit.cover,
      alignment: Alignment.center,
      errorBuilder: (_, _, _) => _buildBuiltInMoodScene(palette.mood),
    );
    if (blurSigma >= 0.15) {
      content = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: content,
      );
    }
    if (dimAlpha >= 0.01) {
      content = ColorFiltered(
        colorFilter: ColorFilter.mode(
          const Color(0xFF0A1422).withValues(alpha: dimAlpha),
          BlendMode.srcOver,
        ),
        child: content,
      );
    }
    return SizedBox.expand(key: key, child: content);
  }

  Widget _buildCoverBackdrop(String uri, {required Key key}) {
    final isNetwork = uri.startsWith('http://') || uri.startsWith('https://');
    Widget img;
    if (isNetwork || kIsWeb) {
      img = Image.network(
        uri,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        errorBuilder: (_, _, _) => _buildBuiltInMoodScene(palette.mood),
      );
    } else {
      img = Image.file(
        File(uri),
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        errorBuilder: (_, _, _) => _buildBuiltInMoodScene(palette.mood),
      );
    }

    return SizedBox.expand(
      key: key,
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 3.4, sigmaY: 3.4),
        child: ColorFiltered(
          colorFilter: ColorFilter.mode(
            palette.bottomFogColor.withValues(alpha: 0.12),
            BlendMode.srcOver,
          ),
          child: img,
        ),
      ),
    );
  }

  Widget _buildBuiltInMoodScene(SongMood mood, {Key? key}) {
    if (mood == SongMood.healing) {
      return SizedBox.expand(
        key: key,
        child: Image.asset(
          'assets/images/sky_bg.png',
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          errorBuilder: (_, _, _) => CustomPaint(
            painter: _MoodIllustrationPainter(mood: mood),
            size: Size.infinite,
          ),
        ),
      );
    }
    return SizedBox.expand(
      key: key,
      child: CustomPaint(
        painter: _MoodIllustrationPainter(mood: mood),
        size: Size.infinite,
      ),
    );
  }
}

/// 6 套内置柔和插画风情绪背景绘制器（高分辨率矢量渲染，零 APK 体积膨胀）
class _MoodIllustrationPainter extends CustomPainter {
  const _MoodIllustrationPainter({required this.mood});

  final SongMood mood;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;

    final List<Color> skyColors = switch (mood) {
      SongMood.healing => const [Color(0xFF7BC4E2), Color(0xFFB5E3DC), Color(0xFFE9F2F8)],
      SongMood.joyful => const [Color(0xFFF3B78E), Color(0xFFFBD5B5), Color(0xFFF7F0EA)],
      SongMood.romantic => const [Color(0xFFE5A4C4), Color(0xFFF4C8DC), Color(0xFFF6EEF4)],
      SongMood.melancholic => const [Color(0xFF6B85AD), Color(0xFF9CB4D4), Color(0xFFECF1F8)],
      SongMood.energetic => const [Color(0xFF56B7BA), Color(0xFF93DDD2), Color(0xFFEAF5F4)],
      SongMood.ethereal => const [Color(0xFF7E9FB0), Color(0xFFB2CFCB), Color(0xFFEEF3F5)],
    };

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: skyColors,
          stops: const [0.0, 0.48, 0.92],
        ).createShader(rect),
    );

    // 柔和阳光/月光氛围光晕
    final glowCenter = switch (mood) {
      SongMood.joyful => Offset(w * 0.78, h * 0.16),
      SongMood.romantic => Offset(w * 0.24, h * 0.20),
      SongMood.ethereal => Offset(w * 0.72, h * 0.18),
      _ => Offset(w * 0.50, h * 0.18),
    };
    final glowColor = switch (mood) {
      SongMood.joyful => const Color(0x88FFF3D1),
      SongMood.romantic => const Color(0x77FFE0EC),
      SongMood.melancholic => const Color(0x44D6E6FF),
      SongMood.energetic => const Color(0x66B8FFF2),
      SongMood.ethereal => const Color(0x77F4F8FF),
      SongMood.healing => const Color(0x66FFFFFF),
    };
    canvas.drawCircle(
      glowCenter,
      w * 0.52,
      Paint()
        ..shader = RadialGradient(
          colors: [glowColor, glowColor.withValues(alpha: 0.0)],
        ).createShader(Rect.fromCircle(center: glowCenter, radius: w * 0.52)),
    );

    // 情绪专属插画装饰元素
    switch (mood) {
      case SongMood.joyful:
        _paintSoftClouds(canvas, w, h, const Color(0xB8FFF8F0));
        _paintSunbeams(canvas, w, h);
        break;
      case SongMood.romantic:
        _paintSoftClouds(canvas, w, h, const Color(0xB0FFF2F7));
        _paintDriftingPetals(canvas, w, h);
        break;
      case SongMood.melancholic:
        _paintSoftClouds(canvas, w, h, const Color(0x80DDE8F8));
        _paintGentleRain(canvas, w, h);
        break;
      case SongMood.energetic:
        _paintAuroraRibbons(canvas, w, h);
        _paintSoftClouds(canvas, w, h, const Color(0x98ECFFFB));
        break;
      case SongMood.ethereal:
        _paintMoonAndStars(canvas, w, h);
        _paintSoftClouds(canvas, w, h, const Color(0xA0F2F8FA));
        break;
      case SongMood.healing:
        _paintSoftClouds(canvas, w, h, const Color(0xB5FFFFFF));
        break;
    }
  }

  void _paintSoftClouds(Canvas canvas, double w, double h, Color cloudColor) {
    final p = Paint()..color = cloudColor;
    void cloud(double cx, double cy, double r) {
      canvas.drawCircle(Offset(cx, cy), r, p);
      canvas.drawCircle(Offset(cx - r * 0.78, cy + r * 0.16), r * 0.72, p);
      canvas.drawCircle(Offset(cx + r * 0.80, cy + r * 0.14), r * 0.76, p);
      canvas.drawCircle(Offset(cx + r * 0.25, cy - r * 0.25), r * 0.68, p);
    }

    cloud(w * 0.14, h * 0.36, w * 0.11);
    cloud(w * 0.88, h * 0.42, w * 0.13);
    cloud(w * 0.20, h * 0.52, w * 0.15);
    cloud(w * 0.80, h * 0.55, w * 0.16);
  }

  void _paintSunbeams(Canvas canvas, double w, double h) {
    final beam = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [Colors.white.withValues(alpha: 0.24), Colors.white.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(0, 0, w, h * 0.65));
    for (int i = 0; i < 3; i++) {
      final path = Path()
        ..moveTo(w * (0.65 + i * 0.12), 0)
        ..lineTo(w * (0.76 + i * 0.12), 0)
        ..lineTo(w * (0.28 + i * 0.16), h * 0.58)
        ..lineTo(w * (0.14 + i * 0.16), h * 0.58)
        ..close();
      canvas.drawPath(path, beam);
    }
  }

  void _paintDriftingPetals(Canvas canvas, double w, double h) {
    const pts = [
      [0.16, 0.22, 0.3],
      [0.82, 0.25, -0.4],
      [0.64, 0.34, 0.5],
      [0.28, 0.42, -0.2],
      [0.74, 0.46, 0.6],
      [0.44, 0.28, -0.5],
    ];
    final p = Paint()..color = const Color(0x99FFF0F6);
    for (final pt in pts) {
      canvas.save();
      canvas.translate(w * pt[0], h * pt[1]);
      canvas.rotate(pt[2]);
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 14, height: 8), p);
      canvas.restore();
    }
  }

  void _paintGentleRain(Canvas canvas, double w, double h) {
    final rain = Paint()
      ..color = Colors.white.withValues(alpha: 0.24)
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 18; i++) {
      final rx = ((i * 67 + 23) % 100) / 100.0 * w;
      final ry = ((i * 41 + 11) % 58) / 100.0 * h;
      final len = 18.0 + (i % 3) * 10.0;
      canvas.drawLine(Offset(rx, ry), Offset(rx - len * 0.22, ry + len), rain);
    }
  }

  void _paintAuroraRibbons(Canvas canvas, double w, double h) {
    final ribbon = Path()
      ..moveTo(-w * 0.1, h * 0.28)
      ..cubicTo(w * 0.25, h * 0.16, w * 0.65, h * 0.36, w * 1.1, h * 0.20)
      ..lineTo(w * 1.1, h * 0.34)
      ..cubicTo(w * 0.65, h * 0.48, w * 0.25, h * 0.28, -w * 0.1, h * 0.40)
      ..close();
    canvas.drawPath(
      ribbon,
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0x40A2FFE9),
            const Color(0x557CE8F8),
            const Color(0x30A6FFCB),
          ],
        ).createShader(Rect.fromLTWH(0, h * 0.15, w, h * 0.35))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
  }

  void _paintMoonAndStars(Canvas canvas, double w, double h) {
    final moonC = Offset(w * 0.76, h * 0.17);
    canvas.drawCircle(moonC, w * 0.085, Paint()..color = const Color(0x99FFFDF6));
    final starP = Paint()..color = Colors.white.withValues(alpha: 0.68);
    const stars = [
      [0.18, 0.16, 2.2],
      [0.34, 0.12, 1.8],
      [0.54, 0.20, 2.5],
      [0.86, 0.28, 2.0],
      [0.24, 0.30, 1.6],
      [0.66, 0.34, 1.9],
    ];
    for (final st in stars) {
      canvas.drawCircle(Offset(w * st[0], h * st[1]), st[2], starP);
    }
  }

  @override
  bool shouldRepaint(covariant _MoodIllustrationPainter oldDelegate) =>
      oldDelegate.mood != mood;
}
