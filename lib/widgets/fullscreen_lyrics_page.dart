import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/player_settings.dart';

/// 完全桌面歌词页实时状态快照
class FullScreenLyricsSnapshot {
  const FullScreenLyricsSnapshot({
    required this.title,
    required this.artist,
    required this.primary,
    required this.secondary,
    required this.windowLines,
    required this.activeIndexInWindow,
    required this.isPlaying,
  });

  final String title;
  final String artist;
  final String primary;
  final String secondary;
  final List<String> windowLines;
  final int activeIndexInWindow;
  final bool isPlaying;
}

/// 完全桌面歌词模式独立全屏页面：
/// - 整页专注展示歌词（支持 App 播放界面多行居中 / 电视 MV 左上右下双行对角 两种样式）
/// - 支持「养鱼模式」（锦鲤动态水潭与涟漪）/「星河微光」/「极简深邃」氛围背景
/// - 单击歌词区域切换隐藏/显示底部功能按钮 UI，双击歌词区域返回 App 播放界面
class FullScreenLyricsPage extends StatefulWidget {
  const FullScreenLyricsPage({
    super.key,
    required this.snapshotListenable,
    required this.config,
    required this.onConfigChanged,
    required this.onOpenPlayer,
    required this.onOpenLyricsSettings,
  });

  final ValueListenable<FullScreenLyricsSnapshot> snapshotListenable;
  final LyricsAdaptConfig config;
  final VoidCallback onConfigChanged;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenLyricsSettings;

  @override
  State<FullScreenLyricsPage> createState() => _FullScreenLyricsPageState();
}

class _FullScreenLyricsPageState extends State<FullScreenLyricsPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ambientCtrl;
  final List<_WaterRipple> _ripples = <_WaterRipple>[];
  Timer? _singleTapTimer;
  bool _controlsVisible = true;

  @override
  void initState() {
    super.initState();
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    )..repeat();
  }

  @override
  void dispose() {
    _singleTapTimer?.cancel();
    _ambientCtrl.dispose();
    super.dispose();
  }

  void _spawnRipple(Offset pos) {
    if (widget.config.fullScreenLyricsBgMode != 'fish') return;
    _ripples.add(_WaterRipple(center: pos, bornAt: DateTime.now()));
    if (_ripples.length > 8) {
      _ripples.removeAt(0);
    }
  }

  void _handleLyricAreaTapDown(TapDownDetails details) {
    _spawnRipple(details.localPosition);
    if (_singleTapTimer != null && _singleTapTimer!.isActive) {
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      HapticFeedback.lightImpact();
      widget.onOpenPlayer();
      return;
    }
    _singleTapTimer?.cancel();
    _singleTapTimer = Timer(const Duration(milliseconds: 280), () {
      _singleTapTimer = null;
      if (!mounted) return;
      HapticFeedback.selectionClick();
      setState(() => _controlsVisible = !_controlsVisible);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.config;
    final highlightColor = Color(cfg.desktopLyricsHighlightColor);
    final normalColor = Color(cfg.desktopLyricsNormalColor);

    return Scaffold(
      backgroundColor: const Color(0xFF06111D),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. 全屏氛围背景层（养鱼模式 / 星河微光 / 极简深邃）
          AnimatedBuilder(
            animation: _ambientCtrl,
            builder: (context, _) {
              final now = DateTime.now();
              _ripples.removeWhere(
                (r) => now.difference(r.bornAt).inMilliseconds > 1800,
              );
              return CustomPaint(
                painter: _FullScreenAmbientPainter(
                  mode: cfg.fullScreenLyricsBgMode,
                  phase: _ambientCtrl.value,
                  accentColor: highlightColor,
                  ripples: _ripples,
                  now: now,
                ),
                size: Size.infinite,
              );
            },
          ),

          // 2. 整屏歌词交互显示区（单击切换隐藏/显示底部功能按钮 UI，双击返回播放页）
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('fullscreen_lyrics_tap_area'),
              behavior: HitTestBehavior.translucent,
              onTapDown: _handleLyricAreaTapDown,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 44, 26, 92),
                  child: ValueListenableBuilder<FullScreenLyricsSnapshot>(
                    valueListenable: widget.snapshotListenable,
                    builder: (context, snap, _) {
                      if (cfg.desktopLyricsStyle == 'mv_dual') {
                        return _buildMvDualLyrics(
                          snap,
                          cfg,
                          highlightColor,
                          normalColor,
                        );
                      }
                      return _buildPlayerStyleLyrics(
                        snap,
                        cfg,
                        highlightColor,
                        normalColor,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),

          // 3. 底部极简氛围与样式切换浮条（单击空白/歌词区可一键隐藏或恢复显示）
          Positioned(
            left: 16,
            right: 16,
            bottom: 18,
            child: IgnorePointer(
              key: const ValueKey('fs_controls_ignore_pointer'),
              ignoring: !_controlsVisible,
              child: AnimatedSlide(
                offset: _controlsVisible ? Offset.zero : const Offset(0, 0.35),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  key: const ValueKey('fs_controls_bar'),
                  opacity: _controlsVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x990A1828),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _pillChip(
                                key: const ValueKey('fs_bg_fish'),
                                label: '养鱼模式',
                                icon: Icons.water_rounded,
                                active: cfg.fullScreenLyricsBgMode == 'fish',
                                accent: highlightColor,
                                onTap: () {
                                  setState(
                                    () => cfg.fullScreenLyricsBgMode = 'fish',
                                  );
                                  widget.onConfigChanged();
                                },
                              ),
                              const SizedBox(width: 6),
                              _pillChip(
                                key: const ValueKey('fs_bg_aurora'),
                                label: '星河微光',
                                icon: Icons.auto_awesome_rounded,
                                active: cfg.fullScreenLyricsBgMode == 'aurora',
                                accent: highlightColor,
                                onTap: () {
                                  setState(
                                    () => cfg.fullScreenLyricsBgMode = 'aurora',
                                  );
                                  widget.onConfigChanged();
                                },
                              ),
                              const SizedBox(width: 6),
                              _pillChip(
                                key: const ValueKey('fs_bg_pure'),
                                label: '极简',
                                icon: Icons.nightlight_round,
                                active: cfg.fullScreenLyricsBgMode == 'pure',
                                accent: highlightColor,
                                onTap: () {
                                  setState(
                                    () => cfg.fullScreenLyricsBgMode = 'pure',
                                  );
                                  widget.onConfigChanged();
                                },
                              ),
                              Container(
                                width: 1,
                                height: 16,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                color: Colors.white24,
                              ),
                              _pillChip(
                                key: const ValueKey('fs_style_toggle'),
                                label: cfg.desktopLyricsStyle == 'mv_dual'
                                    ? 'MV双行'
                                    : '播放页样式',
                                icon: Icons.subtitles_rounded,
                                active: true,
                                accent: highlightColor,
                                onTap: () {
                                  setState(() {
                                    cfg.desktopLyricsStyle =
                                        cfg.desktopLyricsStyle == 'mv_dual'
                                        ? 'player'
                                        : 'mv_dual';
                                  });
                                  widget.onConfigChanged();
                                },
                              ),
                              const SizedBox(width: 6),
                              _pillChip(
                                key: const ValueKey('fs_lyrics_settings_btn'),
                                label: '设置',
                                icon: Icons.tune_rounded,
                                active: false,
                                accent: highlightColor,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  widget.onOpenLyricsSettings();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMvDualLyrics(
    FullScreenLyricsSnapshot snap,
    LyricsAdaptConfig cfg,
    Color highlightColor,
    Color normalColor,
  ) {
    final mainText = snap.primary.isNotEmpty
        ? snap.primary
        : (snap.title.isNotEmpty ? snap.title : '享乐 · 享受音乐');
    final nextText = snap.secondary.isNotEmpty
        ? snap.secondary
        : (snap.artist.isNotEmpty ? '${snap.title} · ${snap.artist}' : '');
    final mainSize = (cfg.desktopLyricsFontSize * 1.45).clamp(22.0, 42.0);
    final subSize = (cfg.desktopLyricsFontSize * 1.12).clamp(16.0, 32.0);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 28),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            child: Align(
              key: ValueKey('mv_top_$mainText'),
              alignment: Alignment.centerLeft,
              child: Text(
                mainText,
                textAlign: TextAlign.left,
                style: TextStyle(
                  color: highlightColor,
                  fontSize: mainSize,
                  fontWeight: FontWeight.w800,
                  height: 1.32,
                  shadows: [
                    Shadow(
                      color: highlightColor.withValues(alpha: 0.35),
                      blurRadius: 18,
                    ),
                    const Shadow(
                      color: Color(0xB8000000),
                      offset: Offset(0, 2),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 36),
        if (nextText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: Align(
                key: ValueKey('mv_bottom_$nextText'),
                alignment: Alignment.centerRight,
                child: Text(
                  nextText,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: normalColor.withValues(alpha: 0.86),
                    fontSize: subSize,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                    shadows: const [
                      Shadow(
                        color: Color(0xAA000000),
                        offset: Offset(0, 1.5),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPlayerStyleLyrics(
    FullScreenLyricsSnapshot snap,
    LyricsAdaptConfig cfg,
    Color highlightColor,
    Color normalColor,
  ) {
    final lines = snap.windowLines.isNotEmpty
        ? snap.windowLines.take(cfg.desktopLyricsLineCount).toList()
        : <String>[
            snap.primary.isNotEmpty
                ? snap.primary
                : (snap.title.isNotEmpty ? snap.title : '享乐 · 享受音乐'),
          ];
    final activeIdx = snap.activeIndexInWindow.clamp(
      0,
      math.max(0, lines.length - 1),
    );
    final mainSize = (cfg.desktopLyricsFontSize * 1.38).clamp(20.0, 38.0);
    final subSize = (cfg.desktopLyricsFontSize * 0.98).clamp(14.0, 28.0);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (int i = 0; i < lines.length; i++) ...[
          if (i > 0) const SizedBox(height: 18),
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 240),
            style: TextStyle(
              color: i == activeIdx
                  ? highlightColor
                  : normalColor.withValues(alpha: 0.68),
              fontSize: i == activeIdx ? mainSize : subSize,
              fontWeight: i == activeIdx ? FontWeight.w800 : FontWeight.w500,
              height: 1.36,
              shadows: [
                if (i == activeIdx)
                  Shadow(
                    color: highlightColor.withValues(alpha: 0.34),
                    blurRadius: 16,
                  ),
                const Shadow(
                  color: Color(0xA8000000),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ],
            ),
            child: Text(
              lines[i],
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }

  Widget _pillChip({
    Key? key,
    required String label,
    required IconData icon,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? accent.withValues(alpha: 0.7) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: active ? accent : Colors.white70,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : Colors.white70,
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WaterRipple {
  const _WaterRipple({required this.center, required this.bornAt});
  final Offset center;
  final DateTime bornAt;
}

class _FishSpec {
  const _FishSpec({
    required this.bodyColor,
    required this.finColor,
    required this.scale,
    required this.speed,
    required this.phaseOffset,
    required this.orbitX,
    required this.orbitY,
    required this.centerYFrac,
  });

  final Color bodyColor;
  final Color finColor;
  final double scale;
  final double speed;
  final double phaseOffset;
  final double orbitX;
  final double orbitY;
  final double centerYFrac;
}

class _FullScreenAmbientPainter extends CustomPainter {
  const _FullScreenAmbientPainter({
    required this.mode,
    required this.phase,
    required this.accentColor,
    required this.ripples,
    required this.now,
  });

  final String mode;
  final double phase;
  final Color accentColor;
  final List<_WaterRipple> ripples;
  final DateTime now;

  static const List<_FishSpec> _fishes = [
    _FishSpec(
      bodyColor: Color(0xFFFF6B4A),
      finColor: Color(0xFFFFC18A),
      scale: 1.15,
      speed: 1.0,
      phaseOffset: 0.0,
      orbitX: 0.34,
      orbitY: 0.16,
      centerYFrac: 0.28,
    ),
    _FishSpec(
      bodyColor: Color(0xFFFFB84D),
      finColor: Color(0xFFFFE5A3),
      scale: 0.92,
      speed: 1.25,
      phaseOffset: 1.8,
      orbitX: 0.30,
      orbitY: 0.18,
      centerYFrac: 0.72,
    ),
    _FishSpec(
      bodyColor: Color(0xFF56E3B6),
      finColor: Color(0xFFB5FFEE),
      scale: 0.78,
      speed: 1.5,
      phaseOffset: 3.4,
      orbitX: 0.38,
      orbitY: 0.14,
      centerYFrac: 0.50,
    ),
    _FishSpec(
      bodyColor: Color(0xFF6BCBFF),
      finColor: Color(0xFFC9EEFF),
      scale: 0.72,
      speed: 1.35,
      phaseOffset: 4.9,
      orbitX: 0.28,
      orbitY: 0.20,
      centerYFrac: 0.80,
    ),
    _FishSpec(
      bodyColor: Color(0xFFFF85A2),
      finColor: Color(0xFFFFD0DC),
      scale: 0.84,
      speed: 1.1,
      phaseOffset: 2.6,
      orbitX: 0.32,
      orbitY: 0.15,
      centerYFrac: 0.20,
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (mode == 'pure') {
      final bg = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF070D17), Color(0xFF04080F)],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, bg);
      return;
    }

    if (mode == 'aurora') {
      final t = phase * 2 * math.pi;
      final bg = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF061322), Color(0xFF0A1F33), Color(0xFF050C18)],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, bg);

      for (int i = 0; i < 3; i++) {
        final cx = size.width * (0.25 + 0.25 * i + 0.12 * math.sin(t + i * 2));
        final cy = size.height * (0.3 + 0.2 * i + 0.1 * math.cos(t * 0.8 + i));
        final r = size.width * (0.45 + 0.1 * i);
        final blob = Paint()
          ..shader = RadialGradient(
            colors: [
              (i == 0
                      ? accentColor
                      : (i == 1
                          ? const Color(0xFF38BDF8)
                          : const Color(0xFF818CF8)))
                  .withValues(alpha: 0.20),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r));
        canvas.drawCircle(Offset(cx, cy), r, blob);
      }
      return;
    }

    // 默认：养鱼模式（深邃静谧水潭 + 柔光水波 + 游动锦鲤 + 点击涟漪）
    final pondBg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF061926),
          Color(0xFF072230),
          Color(0xFF04131E),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, pondBg);

    final t = phase * 2 * math.pi;
    // 柔和水面焦散光斑
    for (int i = 0; i < 4; i++) {
      final cx =
          size.width * (0.18 + 0.22 * i + 0.08 * math.sin(t * 0.7 + i * 1.5));
      final cy =
          size.height * (0.22 + 0.18 * i + 0.06 * math.cos(t * 0.6 + i * 1.9));
      final r = size.width * 0.36;
      final glow = Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF2DD4BF).withValues(alpha: 0.09),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r));
      canvas.drawCircle(Offset(cx, cy), r, glow);
    }

    // 绘制游动的鱼群
    for (final fish in _fishes) {
      _drawFish(canvas, size, fish, t);
    }

    // 绘制自动与点击产生的柔和涟漪
    final autoWave = (phase * 3) % 1.0;
    final autoCenter = Offset(size.width * 0.52, size.height * 0.46);
    canvas.drawCircle(
      autoCenter,
      20 + autoWave * size.width * 0.36,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: (1 - autoWave) * 0.08),
    );

    for (final ripple in ripples) {
      final p = (now.difference(ripple.bornAt).inMilliseconds / 1800.0)
          .clamp(0.0, 1.0);
      final radius = 12.0 + p * 120.0;
      canvas.drawCircle(
        ripple.center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * (1 - p)
          ..color = const Color(0xFF7DD3FC).withValues(alpha: (1 - p) * 0.36),
      );
    }
  }

  void _drawFish(Canvas canvas, Size size, _FishSpec fish, double t) {
    final a = t * fish.speed + fish.phaseOffset;
    final cx = size.width * 0.5 + math.sin(a) * size.width * fish.orbitX;
    final cy = size.height * fish.centerYFrac +
        math.sin(a * 2) * size.height * fish.orbitY * 0.5;
    final dx = math.cos(a) * size.width * fish.orbitX;
    final dy = math.cos(a * 2) * 2 * size.height * fish.orbitY * 0.5;
    final angle = math.atan2(dy, dx);
    final wag = math.sin(t * 14 * fish.speed + fish.phaseOffset) * 5.0;

    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(angle);
    canvas.scale(fish.scale);

    // 底部水影
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    canvas.drawOval(
      const Rect.fromLTWH(-18, -5 + 6, 36, 12),
      shadowPaint,
    );

    // 尾鳍
    final tailPath = Path()
      ..moveTo(-14, 0)
      ..quadraticBezierTo(-24, -7 + wag * 0.7, -30, -9 + wag)
      ..quadraticBezierTo(-25, wag * 0.5, -30, 9 + wag)
      ..quadraticBezierTo(-24, 7 + wag * 0.7, -14, 0)
      ..close();
    canvas.drawPath(
      tailPath,
      Paint()..color = fish.finColor.withValues(alpha: 0.78),
    );

    // 胸鳍
    final finPaint = Paint()..color = fish.finColor.withValues(alpha: 0.65);
    canvas.drawOval(const Rect.fromLTWH(-2, -12, 10, 6), finPaint);
    canvas.drawOval(const Rect.fromLTWH(-2, 6, 10, 6), finPaint);

    // 鱼身
    final bodyPath = Path()
      ..moveTo(18, 0)
      ..quadraticBezierTo(10, -9, -15, 0)
      ..quadraticBezierTo(10, 9, 18, 0)
      ..close();
    canvas.drawPath(
      bodyPath,
      Paint()
        ..shader = LinearGradient(
          colors: [
            fish.bodyColor.withValues(alpha: 0.92),
            fish.finColor.withValues(alpha: 0.85),
          ],
        ).createShader(const Rect.fromLTWH(-16, -9, 36, 18)),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FullScreenAmbientPainter oldDelegate) => true;
}
