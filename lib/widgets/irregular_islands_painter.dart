import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';
import '../services/mood_theme_engine.dart';

/// 基于 `底部UI轮廓.svg` (`viewBox="0 0 1242 760.84"`) 与 `1242x2280` 基准尺寸的统一归一化坐标映射表。
/// 支持默认布局 (`isMirrored = false`) 与水平镜像互换布局 (`isMirrored = true`)。
class IslandLayoutMetrics {
  IslandLayoutMetrics(this.size, {this.isMirrored = false})
      : scale = _computeScale(size),
        horizontalOffset = _computeHorizontalOffset(size, _computeScale(size));

  static const double designWidth = 1242.0;
  static const double designHeight = 2280.0;

  /// `底部UI轮廓.svg` 的精确 viewBox 尺寸
  static const double svgWidth = 1242.0;
  static const double svgHeight = 760.84;

  /// 底部红框整体向上抬升至顶部蓝色横线的 SVG 偏移量（精确对应截图标注 37px / 0.35588 ≈ 104.0）
  static const double bottomLiftSvg = 104.0;

  /// 抬升后底部延伸至屏幕最底边对应的 SVG Y 坐标
  static const double svgBottomY = svgHeight + bottomLiftSvg;

  /// 底部异型岛允许占用的最大窗口高度比例（保证小窗/分屏/横屏下上方歌词区至少保留 50% 可用空间）
  static const double maxIslandHeightRatio = 0.50;

  static double _computeScale(Size size) {
    final widthScale = size.width / designWidth;
    final heightCapScale = (size.height * maxIslandHeightRatio) / svgBottomY;
    return math.min(widthScale, heightCapScale);
  }

  static double _computeHorizontalOffset(Size size, double scale) {
    final renderedWidth = svgWidth * scale;
    return math.max(0.0, (size.width - renderedWidth) * 0.5);
  }

  /// 循环按钮外圈等距托弧圆心与半径（与白色操控岛底部循环圆瓣同心，保证四周间距完全一致）
  static const double loopCradleCx = 565.38;
  static const double loopCradleCy = 655.75;
  static const double loopCradleR = 120.5;

  final Size size;
  final double scale;
  final double horizontalOffset;
  final bool isMirrored;

  Path? _cachedCharPath;
  Path? _cachedWhitePath;
  Path? _cachedGreenPath;
  Path? _cachedSmileCornerPath;

  /// 将 `底部UI轮廓.svg` 中的局部坐标 `(svgX, svgY)` 映射到当前容器坐标（镜像态下自动水平翻转 X）
  Offset mapSvgPoint(double svgX, double svgY) {
    final mappedX = isMirrored
        ? horizontalOffset + (svgWidth - svgX) * scale
        : horizontalOffset + svgX * scale;
    return Offset(
      mappedX,
      size.height - (svgBottomY - svgY) * scale,
    );
  }

  /// 将 `1242x2280` 全局基准坐标映射到当前容器坐标（底部锚定）
  Offset mapPoint(double designX, double designY) {
    return Offset(
      horizontalOffset + designX * scale,
      size.height - (designHeight - designY) * scale,
    );
  }

  /// 将基准长度/半径等比缩放
  double mapLength(double value) => value * scale;

  // --- 原始 SVG 路径数据（100% 源自 `底部UI轮廓.svg`）---

  /// 左下角角色展示区深蓝灰不规则弧形色块路径（截断于 (455.45, 710.66)，随后沿与循环按钮同心的等距圆弧平滑连接到中线）
  static const String characterZoneOpenSvgPath =
      'M0,.42s248.02-19.71,418.83,209.56c40.25,54.03,38.66,99.06,55.01,123.57,'
      '16.34,24.51,23.63,69.7-2.92,90.64-16.59,13.08-34.72,56.87-26.55,101.81,'
      '0,0,5.11,28.66,10.21,36.83,5.11,8.17,23.49,48,6.13,69.45,'
      '-17.36,21.45-15.47,53.87-5.26,78.38';

  /// 中央白色异型操控岛路径（SVG line 16）
  static const String whiteIslandSvgPath =
      'M1147.25,5.71c-22.28-2.9-43.46,5.29-57.96,20.3l-.17-.17'
      'c-8.85,9.91-26.43,11.21-36.72,2.38l-.11.13'
      'c-37.83-31.75-101.46-28.07-135.27,6.49l-.27-.29'
      'c-18.34,17.98-49.4,23.98-73.83,12.95l-.17.41'
      'c-186.37-82.25-384.73,119.47-300.85,303.87l-.11.05'
      'c11.29,24.2,4.8,57.35-14.49,75.45l.1.1'
      'c-36.56,34.31-39.63,100.32-6.98,137.76,11.23,10.32,10.87,30.46-1.04,40.13v.02'
      'c-42.53,36.29-19.38,112.7,37.19,118.13,50.54,8.02,92.33-46.96,72.07-93.38l.12-.05'
      'c-16.24-47.02,64.36-29.29,75.06-119.26,2.77-11.7,12.9-20.13,24.71-20.9,'
      '143.96,18.97,271.39-112.1,254.88-253.58.03-.37.06-.74.11-1.11,'
      '1.57-12.01,10.73-21.18,22.03-23.28l-.02-.09'
      'c33.17-5.65,62.85-27.69,76.92-58.88l.12.05'
      'c5.41-13.21,21.77-20.18,35.35-14.44,93.96,26.57,125.74-117.37,29.32-132.81Z';

  /// 右下角翠绿色异型功能区开放上半轮廓路径（截断于 (671.47, 703.24)，随后沿与循环按钮同心的等距圆弧平滑连接到中线）
  static const String greenZoneOpenLeftSvgPath =
      'M1241.81,336.27c-.04.33-.13.59-.26.8v-191.52'
      'c-3.32,16.09-24.54,28.06-40.71,30.94s-33.39,2.22-48.1,9.53'
      'c-21.38,10.61-32.68,35.69-54.08,46.23-10.83,5.33-24.04,6.86-32.27,15.69'
      '-7.7,8.27-8.74,20.5-10.23,31.7-6.67,50.04-52.51,148.57-89.05,183.41,'
      '0,0,.02,0,.04-.02-5.32,4.91-10.52,9.96-15.58,15.15.01-.02.02-.04.02-.04'
      '-47.03,48.7-126.93,73.74-176.97,80.41-11.2,1.49-23.43,2.53-31.7,10.23'
      '-8.83,8.22-10.36,21.44-15.69,32.27-10.54,21.41-35.62,32.71-46.23,54.09'
      '-7.3,14.71-6.87,31.9-9.53,48.1';

  /// 绿色区右下微笑圆弧缺口路径段（从 (1016.78, 760.84) 弧线到 (1241.81, 535.81)）
  static const String smileCornerArcRelSvgPath =
      'c0-9.6.64-19.3,1.91-29.08,1.42-10.92,3.61-21.56,6.49-31.86,'
      '16.33-58.35,55.12-106.04,105.44-134.68,33.11-18.86,71.21-29.46,111.19-29.41';

  /// 右下角绿色微笑圆弧中心与半径
  Offset get smileArcCenter => mapSvgPoint(1124.0, 636.0);
  double get smileArcRadius => mapLength(62.0);

  /// 右下角绿色微笑符号精准圆形触摸热区（紧贴图一红圈，与「我的」按钮保持安全间距零重叠）
  Offset get smileTouchCenter => mapSvgPoint(1134.0, 646.0);
  double get smileTouchRadius => mapLength(72.0);

  // --- 100% 源自 `底部UI轮廓.svg` <circle> 标签的精确按钮圆心与半径 ---

  // 中央白色操控岛内部 5 个圆形按钮（镜像态自动调换上一首/下一首槽位，保证左为上一首 |<、右为下一首 >|）
  Offset get mainPlayCenter => mapSvgPoint(753.74, 260.67);
  Offset get prevTrackCenter =>
      isMirrored ? mapSvgPoint(988.40, 109.73) : mapSvgPoint(600.91, 500.17);
  Offset get loopModeCenter => mapSvgPoint(565.38, 655.75);
  Offset get qualityCenter => mapSvgPoint(1138.43, 73.40);
  Offset get nextTrackCenter =>
      isMirrored ? mapSvgPoint(600.91, 500.17) : mapSvgPoint(988.40, 109.73);

  double get mainDarkRingOuterR => mapLength(176.80);
  double get mainDarkRingInnerR => mapLength(126.0);
  double get mainPlayButtonR => mapLength(124.0);
  double get prevButtonR => mapLength(69.17);
  double get loopButtonR => mapLength(50.86);
  double get qualityButtonR => mapLength(50.86);
  double get nextButtonR => mapLength(69.17);

  // 右下角绿色功能区内部 3 个圆形按钮
  Offset get profileCenter => mapSvgPoint(1020.15, 538.99);
  Offset get playlistCenter => mapSvgPoint(1152.28, 453.82);
  Offset get favoriteCenter => mapSvgPoint(935.50, 668.61);

  double get profileButtonR => mapLength(66.28);
  double get playlistButtonR => mapLength(47.95);
  double get favoriteButtonR => mapLength(47.95);

  // 右下角微笑弧线怀抱中心的设置齿轮按钮
  Offset get settingsGearCenter => mapSvgPoint(1131.5, 642.0);
  double get settingsTouchR => mapLength(66.0);

  /// 角色展示区在当前屏幕中的安全矩形范围（严格位于 SVG 深色弧形区域内部，与边缘保持清晰间距）
  Rect get characterSlotRect {
    final topLeft = mapSvgPoint(16.0, 96.0);
    final bottomRight = mapSvgPoint(422.0, 742.0);
    return Rect.fromPoints(topLeft, bottomRight);
  }

  /// 顶部信息与歌词区域可用的底部截止 Y（避开下方 SVG 顶部轮廓）
  double get upperContentBottomY => mapSvgPoint(0, -40.0).dy;

  /// 构建左下角深色角色区 Path（底部沿与循环按钮外白轮廓等距的同心圆弧延伸至中线，再向下与绿色区无缝相连到底边；超宽屏时自动向屏幕边缘平延防断层）
  Path buildCharacterArcPath() {
    if (_cachedCharPath != null) return _cachedCharPath!;
    final path = SvgPathParser.parse(characterZoneOpenSvgPath, this);
    final arcBottom = mapSvgPoint(loopCradleCx, loopCradleCy + loopCradleR);
    final bottomJoin = mapSvgPoint(loopCradleCx, svgBottomY);
    final outerEdgeX = isMirrored ? size.width : 0.0;
    final bottomOuter = Offset(outerEdgeX, size.height);
    final topOuter = Offset(outerEdgeX, mapSvgPoint(0.0, 0.42).dy);
    final topInner = mapSvgPoint(0.0, 0.42);

    path
      ..arcToPoint(
        arcBottom,
        radius: Radius.circular(mapLength(loopCradleR)),
        clockwise: isMirrored,
      )
      ..lineTo(bottomJoin.dx, bottomJoin.dy)
      ..lineTo(bottomOuter.dx, bottomOuter.dy)
      ..lineTo(topOuter.dx, topOuter.dy)
      ..lineTo(topInner.dx, topInner.dy)
      ..close();
    return _cachedCharPath = path;
  }

  /// 构建中央白色异型操控岛 Path（100% SVG 精确轮廓，缓存避免重复解析）
  Path buildWhiteIslandPath() =>
      _cachedWhitePath ??= SvgPathParser.parse(whiteIslandSvgPath, this);

  /// 构建右下角绿色异型功能区 Path（底部沿与循环按钮外白轮廓等距的同心圆弧与左侧深色区无缝相连到底边；超宽屏时向屏幕边缘平延防断层）
  Path buildGreenZonePath() {
    if (_cachedGreenPath != null) return _cachedGreenPath!;
    final path = SvgPathParser.parse(greenZoneOpenLeftSvgPath, this);
    final arcBottom = mapSvgPoint(loopCradleCx, loopCradleCy + loopCradleR);
    final bottomJoin = mapSvgPoint(loopCradleCx, svgBottomY);
    final smileBottomLeft = mapSvgPoint(1016.78, svgBottomY);
    final smileCutoutStart = mapSvgPoint(1016.78, 760.84);

    path
      ..arcToPoint(
        arcBottom,
        radius: Radius.circular(mapLength(loopCradleR)),
        clockwise: !isMirrored,
      )
      ..lineTo(bottomJoin.dx, bottomJoin.dy)
      ..lineTo(smileBottomLeft.dx, smileBottomLeft.dy)
      ..lineTo(smileCutoutStart.dx, smileCutoutStart.dy);

    final cutoutPath = SvgPathParser.parse(
      'M1016.78,760.84$smileCornerArcRelSvgPath'
      'v-202.5c0,.97-.06,1.96-.19,2.96',
      this,
    );
    path.extendWithPath(cutoutPath, Offset.zero);
    if (horizontalOffset > 0.5) {
      final outerEdgeX = isMirrored ? 0.0 : size.width;
      final rightTop = mapSvgPoint(1241.81, 145.55);
      final rightMid = mapSvgPoint(1241.81, 535.81);
      path
        ..lineTo(outerEdgeX, rightMid.dy)
        ..lineTo(outerEdgeX, rightTop.dy)
        ..lineTo(rightTop.dx, rightTop.dy);
    }
    path.close();
    return _cachedGreenPath = path;
  }

  /// 构建右下角微笑白色切角底板 Path（向下延伸至屏幕最底边，超宽屏时同步平延至屏幕边缘）
  Path buildSmileCornerPath() {
    if (_cachedSmileCornerPath != null) return _cachedSmileCornerPath!;
    final fullD =
        'M1016.78,$svgBottomY'
        'L1016.78,760.84'
        '$smileCornerArcRelSvgPath'
        'L1242,$svgBottomY Z';
    final path = SvgPathParser.parse(fullD, this);
    if (horizontalOffset > 0.5) {
      final outerEdgeX = isMirrored ? 0.0 : size.width;
      final edgeInner = mapSvgPoint(1242.0, 535.81);
      final rect = isMirrored
          ? Rect.fromLTRB(outerEdgeX, edgeInner.dy, edgeInner.dx, size.height)
          : Rect.fromLTRB(edgeInner.dx, edgeInner.dy, outerEdgeX, size.height);
      path.addRect(rect);
    }
    return _cachedSmileCornerPath = path;
  }

  /// 构建角落等宽微笑弧线 Path（自动适配默认右下与镜像左下角度）
  Path buildSmileArcPath() {
    final startAngle = isMirrored ? (math.pi - 2.09) : -0.52;
    final p = Path()
      ..addArc(
        Rect.fromCircle(center: smileArcCenter, radius: smileArcRadius),
        startAngle,
        2.61,
      );
    return p;
  }

  /// 左气泡通道中心线 Path（从循环按钮下方等距圆弧底端正中出发，向左上方通道飘升）
  Path buildLeftBubbleChannelPath() {
    const svgPoints = <Offset>[
      Offset(565.38, 748.0),
      Offset(520.0, 736.0),
      Offset(484.0, 702.0),
      Offset(474.0, 658.0),
      Offset(489.0, 600.0),
      Offset(478.0, 565.0),
      Offset(469.0, 525.0),
      Offset(468.0, 480.0),
      Offset(486.0, 450.0),
      Offset(506.0, 420.0),
      Offset(519.0, 385.0),
      Offset(515.0, 335.0),
      Offset(500.0, 290.0),
      Offset(484.0, 240.0),
      Offset(471.0, 198.0),
      Offset(463.0, 155.0),
      Offset(462.0, 118.0),
    ];
    return _buildSmoothPathFromSvgPoints(svgPoints);
  }

  /// 右气泡通道中心线 Path（从循环按钮下方等距圆弧底端正中出发，向右上方通道飘升）
  Path buildRightBubbleChannelPath() {
    const svgPoints = <Offset>[
      Offset(565.38, 748.0),
      Offset(611.0, 736.0),
      Offset(647.0, 702.0),
      Offset(659.0, 658.0),
      Offset(663.0, 628.0),
      Offset(686.0, 600.0),
      Offset(705.0, 568.0),
      Offset(734.0, 538.0),
      Offset(839.0, 510.0),
      Offset(897.0, 480.0),
      Offset(939.0, 450.0),
      Offset(966.0, 420.0),
      Offset(982.0, 390.0),
      Offset(993.0, 358.0),
      Offset(1004.0, 326.0),
      Offset(1013.0, 294.0),
      Offset(1020.0, 265.0),
      Offset(1033.0, 238.0),
      Offset(1078.0, 210.0),
      Offset(1112.0, 180.0),
      Offset(1192.0, 150.0),
      Offset(1217.0, 120.0),
      Offset(1218.0, 82.0),
      Offset(1217.0, 40.0),
      Offset(1214.0, 0.0),
      Offset(1208.0, -28.0),
    ];
    return _buildSmoothPathFromSvgPoints(svgPoints);
  }

  /// 使用 Catmull-Rom 转三次贝塞尔算法生成平滑穿过全部采样点的路径
  Path _buildSmoothPathFromSvgPoints(List<Offset> svgPts) {
    final pts = svgPts.map((p) => mapSvgPoint(p.dx, p.dy)).toList(growable: false);
    final path = Path();
    if (pts.isEmpty) return path;
    path.moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts.last.dx, pts.last.dy);
      return path;
    }
    for (int i = 0; i < pts.length - 1; i++) {
      final p0 = i > 0 ? pts[i - 1] : pts[i];
      final p1 = pts[i];
      final p2 = pts[i + 1];
      final p3 = (i + 2 < pts.length) ? pts[i + 2] : p2;

      final c1 = p1 + (p2 - p0) / 6.0;
      final c2 = p2 - (p3 - p1) / 6.0;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }
}

/// 纯 Dart 零依赖 SVG Path `d` 属性解析器（支持 M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, Z/z）
class SvgPathParser {
  SvgPathParser._();

  static final RegExp _tokenRegex = RegExp(
    r'[MmLlHhVvCcSsQqTtZz]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?',
  );

  static Path parse(String d, IslandLayoutMetrics metrics) {
    final tokens = _tokenRegex.allMatches(d).map((m) => m.group(0)!).toList(growable: false);
    final path = Path();

    int idx = 0;
    String cmd = '';
    String prevCmd = '';
    double curX = 0.0, curY = 0.0;
    double startX = 0.0, startY = 0.0;
    double lastCtrlX = 0.0, lastCtrlY = 0.0;

    bool isCommand(String token) => token.length == 1 && RegExp(r'[A-Za-z]').hasMatch(token);
    double nextNum() => double.parse(tokens[idx++]);

    Offset map(double x, double y) => metrics.mapSvgPoint(x, y);

    while (idx < tokens.length) {
      if (isCommand(tokens[idx])) {
        cmd = tokens[idx++];
      } else if (cmd.isEmpty) {
        break;
      }

      switch (cmd) {
        case 'M':
        case 'm':
          final isRel = cmd == 'm';
          final x = nextNum() + (isRel ? curX : 0.0);
          final y = nextNum() + (isRel ? curY : 0.0);
          curX = startX = x;
          curY = startY = y;
          final mp = map(curX, curY);
          path.moveTo(mp.dx, mp.dy);
          prevCmd = cmd;
          // 后续若紧跟多组坐标，SVG 规范视为 L/l
          cmd = isRel ? 'l' : 'L';
          break;

        case 'L':
        case 'l':
          final isRel = cmd == 'l';
          final x = nextNum() + (isRel ? curX : 0.0);
          final y = nextNum() + (isRel ? curY : 0.0);
          curX = x;
          curY = y;
          final lp = map(curX, curY);
          path.lineTo(lp.dx, lp.dy);
          prevCmd = cmd;
          break;

        case 'H':
        case 'h':
          final isRel = cmd == 'h';
          curX = nextNum() + (isRel ? curX : 0.0);
          final hp = map(curX, curY);
          path.lineTo(hp.dx, hp.dy);
          prevCmd = cmd;
          break;

        case 'V':
        case 'v':
          final isRel = cmd == 'v';
          curY = nextNum() + (isRel ? curY : 0.0);
          final vp = map(curX, curY);
          path.lineTo(vp.dx, vp.dy);
          prevCmd = cmd;
          break;

        case 'C':
        case 'c':
          final isRel = cmd == 'c';
          final x1 = nextNum() + (isRel ? curX : 0.0);
          final y1 = nextNum() + (isRel ? curY : 0.0);
          final x2 = nextNum() + (isRel ? curX : 0.0);
          final y2 = nextNum() + (isRel ? curY : 0.0);
          final x = nextNum() + (isRel ? curX : 0.0);
          final y = nextNum() + (isRel ? curY : 0.0);
          final p1 = map(x1, y1);
          final p2 = map(x2, y2);
          final p = map(x, y);
          path.cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, p.dx, p.dy);
          lastCtrlX = x2;
          lastCtrlY = y2;
          curX = x;
          curY = y;
          prevCmd = cmd;
          break;

        case 'S':
        case 's':
          final isRel = cmd == 's';
          final hasCubicPrev = prevCmd == 'C' || prevCmd == 'c' || prevCmd == 'S' || prevCmd == 's';
          final x1 = hasCubicPrev ? (2 * curX - lastCtrlX) : curX;
          final y1 = hasCubicPrev ? (2 * curY - lastCtrlY) : curY;
          final x2 = nextNum() + (isRel ? curX : 0.0);
          final y2 = nextNum() + (isRel ? curY : 0.0);
          final x = nextNum() + (isRel ? curX : 0.0);
          final y = nextNum() + (isRel ? curY : 0.0);
          final p1 = map(x1, y1);
          final p2 = map(x2, y2);
          final p = map(x, y);
          path.cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, p.dx, p.dy);
          lastCtrlX = x2;
          lastCtrlY = y2;
          curX = x;
          curY = y;
          prevCmd = cmd;
          break;

        case 'Q':
        case 'q':
          final isRel = cmd == 'q';
          final x1 = nextNum() + (isRel ? curX : 0.0);
          final y1 = nextNum() + (isRel ? curY : 0.0);
          final x = nextNum() + (isRel ? curX : 0.0);
          final y = nextNum() + (isRel ? curY : 0.0);
          final p1 = map(x1, y1);
          final p = map(x, y);
          path.quadraticBezierTo(p1.dx, p1.dy, p.dx, p.dy);
          lastCtrlX = x1;
          lastCtrlY = y1;
          curX = x;
          curY = y;
          prevCmd = cmd;
          break;

        case 'T':
        case 't':
          final isRel = cmd == 't';
          final hasQuadPrev = prevCmd == 'Q' || prevCmd == 'q' || prevCmd == 'T' || prevCmd == 't';
          final x1 = hasQuadPrev ? (2 * curX - lastCtrlX) : curX;
          final y1 = hasQuadPrev ? (2 * curY - lastCtrlY) : curY;
          final x = nextNum() + (isRel ? curX : 0.0);
          final y = nextNum() + (isRel ? curY : 0.0);
          final p1 = map(x1, y1);
          final p = map(x, y);
          path.quadraticBezierTo(p1.dx, p1.dy, p.dx, p.dy);
          lastCtrlX = x1;
          lastCtrlY = y1;
          curX = x;
          curY = y;
          prevCmd = cmd;
          break;

        case 'Z':
        case 'z':
          path.close();
          curX = startX;
          curY = startY;
          prevCmd = cmd;
          cmd = '';
          break;

        default:
          // 不支持的命令跳过
          cmd = '';
          break;
      }
    }

    return path;
  }
}

/// 左下角深色不规则弧形容器裁剪器（严格限制角色不越界遮挡右侧气泡通道）
class CharacterArcClipper extends CustomClipper<Path> {
  const CharacterArcClipper(this.metrics);

  final IslandLayoutMetrics metrics;

  @override
  Path getClip(Size size) => metrics.buildCharacterArcPath();

  @override
  bool shouldReclip(covariant CharacterArcClipper oldClipper) {
    return oldClipper.metrics.size != metrics.size ||
        oldClipper.metrics.isMirrored != metrics.isMirrored;
  }
}

/// 底部白色操控岛 + 柔色功能区组合异型裁剪器（用于为操控岛与功能区组件精准铺贴自定义组件背景纹理）
class ControlIslandsSkinClipper extends CustomClipper<Path> {
  const ControlIslandsSkinClipper(this.metrics);

  final IslandLayoutMetrics metrics;

  @override
  Path getClip(Size size) {
    return Path()
      ..addPath(metrics.buildWhiteIslandPath(), Offset.zero)
      ..addPath(metrics.buildGreenZonePath(), Offset.zero);
  }

  @override
  bool shouldReclip(covariant ControlIslandsSkinClipper oldClipper) {
    return oldClipper.metrics.size != metrics.size ||
        oldClipper.metrics.isMirrored != metrics.isMirrored;
  }
}

/// 角色展示区背景绘制器（轮廓 100% 源自 SVG，支持随歌曲情绪/封面柔和动态配色）
class CharacterZonePainter extends CustomPainter {
  const CharacterZonePainter(this.metrics, {this.palette});

  final IslandLayoutMetrics metrics;
  final MoodPalette? palette;

  @override
  void paint(Canvas canvas, Size size) {
    final path = metrics.buildCharacterArcPath();
    final bounds = path.getBounds();
    final pal = palette ?? MoodPalette.forMood(SongMood.healing);

    // 柔和暗影分离气泡通道
    final shadowDx = metrics.isMirrored ? -metrics.mapLength(4) : metrics.mapLength(4);
    final shadowPaint = Paint()
      ..color = const Color(0x50081426)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, metrics.mapLength(14));
    canvas.drawPath(path.shift(Offset(shadowDx, -metrics.mapLength(2))), shadowPaint);

    // 与 IP 角色高度和谐的低饱和柔和渐变背景
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: metrics.isMirrored ? Alignment.topRight : Alignment.topLeft,
        end: metrics.isMirrored ? Alignment.bottomLeft : Alignment.bottomRight,
        colors: pal.characterZoneGradient,
        stops: const [0.0, 0.45, 1.0],
      ).createShader(bounds);
    canvas.drawPath(path, fillPaint);

    // 顶部柔和微光边线
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = metrics.mapLength(2.2)
      ..shader = LinearGradient(
        begin: metrics.isMirrored ? Alignment.topRight : Alignment.topLeft,
        end: metrics.isMirrored ? Alignment.bottomLeft : Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.24),
          Colors.white.withValues(alpha: 0.03),
        ],
      ).createShader(bounds);
    canvas.drawPath(path, rimPaint);
  }

  @override
  bool shouldRepaint(covariant CharacterZonePainter oldDelegate) {
    return oldDelegate.metrics.size != metrics.size ||
        oldDelegate.metrics.isMirrored != metrics.isMirrored ||
        oldDelegate.palette?.characterZoneGradient.first != palette?.characterZoneGradient.first;
  }
}

/// 异型控制区（白色流体操控岛 + 情绪柔色流体功能区 + 角落微笑设置区）绘制器
class ControlIslandsPainter extends CustomPainter {
  const ControlIslandsPainter(
    this.metrics, {
    this.palette,
    this.smileSweepScale = 1.0,
  });

  final IslandLayoutMetrics metrics;
  final MoodPalette? palette;
  final double smileSweepScale;

  @override
  void paint(Canvas canvas, Size size) {
    final pal = palette ?? MoodPalette.forMood(SongMood.healing);
    _paintWhiteControlIsland(canvas, pal);
    _paintGreenFeatureZone(canvas, pal);
    _paintSmileSettingsCorner(canvas, pal);
  }

  void _paintWhiteControlIsland(Canvas canvas, MoodPalette pal) {
    final path = metrics.buildWhiteIslandPath();
    final bounds = path.getBounds();

    // 柔和弥散悬浮投影，随当前情绪/封面色系微调
    final shadowPaint = Paint()
      ..color = pal.whiteIslandShadow
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, metrics.mapLength(22));
    canvas.drawPath(
      path.shift(Offset(0, metrics.mapLength(8))),
      shadowPaint,
    );

    // 柔和珠光白主填充
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: metrics.isMirrored ? Alignment.topRight : Alignment.topLeft,
        end: metrics.isMirrored ? Alignment.bottomLeft : Alignment.bottomRight,
        colors: pal.whiteIslandGradient,
        stops: const [0.0, 0.72, 1.0],
      ).createShader(bounds);
    canvas.drawPath(path, fillPaint);

    // 清爽柔和轮廓描边
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = metrics.mapLength(2.6)
      ..color = pal.whiteIslandBorder;
    canvas.drawPath(path, borderPaint);

    // 主按钮外圈深色环形底槽
    final mainCenter = metrics.mainPlayCenter;
    final grooveOuterR = metrics.mainDarkRingOuterR;

    final grooveRimPaint = Paint()
      ..color = const Color(0x33162842)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, metrics.mapLength(6));
    canvas.drawCircle(mainCenter, grooveOuterR + metrics.mapLength(3), grooveRimPaint);

    final groovePaint = Paint()
      ..shader = RadialGradient(
        colors: pal.mainGrooveGradient,
        stops: const [0.55, 0.86, 1.0],
      ).createShader(Rect.fromCircle(center: mainCenter, radius: grooveOuterR));
    canvas.drawCircle(mainCenter, grooveOuterR, groovePaint);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = metrics.mapLength(12.0)
      ..color = Color.lerp(pal.mainGrooveGradient.first, Colors.white, 0.10)!;
    canvas.drawCircle(
      mainCenter,
      (grooveOuterR + metrics.mainDarkRingInnerR) * 0.5,
      trackPaint,
    );
  }

  void _paintGreenFeatureZone(Canvas canvas, MoodPalette pal) {
    final path = metrics.buildGreenZonePath();
    final bounds = path.getBounds();

    final shadowDx = metrics.isMirrored ? metrics.mapLength(3) : -metrics.mapLength(3);
    final shadowPaint = Paint()
      ..color = const Color(0x5504141F)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, metrics.mapLength(18));
    canvas.drawPath(
      path.shift(Offset(shadowDx, metrics.mapLength(4))),
      shadowPaint,
    );

    // 情绪柔和清爽主题渐变
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: metrics.isMirrored ? Alignment.topLeft : Alignment.topRight,
        end: metrics.isMirrored ? Alignment.bottomRight : Alignment.bottomLeft,
        colors: pal.featureZoneGradient,
        stops: const [0.0, 0.55, 1.0],
      ).createShader(bounds);
    canvas.drawPath(path, fillPaint);

    // 边缘细腻柔光高光
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = metrics.mapLength(2.6)
      ..color = pal.featureZoneRim;
    canvas.drawPath(path, rimPaint);
  }

  void _paintSmileSettingsCorner(Canvas canvas, MoodPalette pal) {
    final cornerPath = metrics.buildSmileCornerPath();

    // 纯白切角底板（与功能区角落缺口 100% 严丝合缝并延伸到底边）
    final fillPaint = Paint()..color = const Color(0xFFFFFFFF);
    canvas.drawPath(cornerPath, fillPaint);

    // 宽度完全一致的圆弧“微笑”线条（首尾圆头、通体等宽，无文字，镜像态自动翻转弧角）
    final smileCenter = metrics.smileArcCenter;
    final smileRadius = metrics.smileArcRadius;
    final fullSweep = 2.61 * smileSweepScale.clamp(0.08, 1.0);
    final baseMid = metrics.isMirrored ? (math.pi * 0.75) : (math.pi * 0.25);
    final startAngle = baseMid - fullSweep * 0.5;
    final smileStrokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = metrics.mapLength(13.5)
      ..strokeCap = StrokeCap.round
      ..color = pal.accentColor
      ..isAntiAlias = true;
    canvas.drawArc(
      Rect.fromCircle(center: smileCenter, radius: smileRadius),
      startAngle,
      fullSweep,
      false,
      smileStrokePaint,
    );
  }

  @override
  bool shouldRepaint(covariant ControlIslandsPainter oldDelegate) {
    return oldDelegate.metrics.size != metrics.size ||
        oldDelegate.metrics.isMirrored != metrics.isMirrored ||
        oldDelegate.smileSweepScale != smileSweepScale ||
        oldDelegate.palette?.accentColor != palette?.accentColor ||
        oldDelegate.palette?.featureZoneGradient.first != palette?.featureZoneGradient.first;
  }
}

/// 通用圆形矢量图标按钮：精准圆形热区 + AnimatedScale(0.92) + HapticFeedback
/// 已移除左上角白色高光溢出（`showTopLeftGlow` 默认关闭），保证收藏/用户/列表等按钮边缘干净清爽。
class CircularIconButton extends StatefulWidget {
  const CircularIconButton({
    super.key,
    required this.radius,
    required this.icon,
    required this.onTap,
    this.backgroundColor = Colors.white,
    this.showElevation = true,
    this.semanticLabel,
  });

  final double radius;
  final Widget icon;
  final VoidCallback onTap;
  final Color backgroundColor;
  final bool showElevation;
  final String? semanticLabel;

  @override
  State<CircularIconButton> createState() => _CircularIconButtonState();
}

class _CircularIconButtonState extends State<CircularIconButton> {
  bool _pressed = false;

  void _handleTapDown(TapDownDetails _) {
    setState(() => _pressed = true);
  }

  void _handleTapUp(TapUpDetails _) {
    setState(() => _pressed = false);
    HapticFeedback.lightImpact();
    widget.onTap();
  }

  void _handleTapCancel() {
    setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final diameter = widget.radius * 2;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: ClipOval(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _handleTapDown,
          onTapUp: _handleTapUp,
          onTapCancel: _handleTapCancel,
          child: AnimatedScale(
            scale: _pressed ? 0.92 : 1.0,
            duration: const Duration(milliseconds: 110),
            curve: Curves.easeOutCubic,
            child: Container(
              width: diameter,
              height: diameter,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.backgroundColor,
                boxShadow: widget.showElevation
                    ? [
                        BoxShadow(
                          color: const Color(0x280B243E),
                          blurRadius: widget.radius * 0.24,
                          offset: Offset(0, widget.radius * 0.08),
                        ),
                      ]
                    : null,
              ),
              alignment: Alignment.center,
              child: widget.icon,
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一的纯矢量图标绘制组件（无文字标签，清晰锐利）
enum PlayerVectorIconType {
  play,
  pause,
  nextTrack,
  prevTrack,
  qualityHr,
  qualitySq,
  qualityHq,
  qualityStd,
  loopList,
  loopSingle,
  loopShuffle,
  playlist,
  profile,
  favoriteFilled,
  favoriteOutline,
  settingsGear,
}

class PlayerVectorIcon extends StatelessWidget {
  const PlayerVectorIcon({
    super.key,
    required this.type,
    required this.size,
    this.color = const Color(0xFF00C83C),
  });

  final PlayerVectorIconType type;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _PlayerVectorIconPainter(type: type, color: color),
    );
  }
}

class _PlayerVectorIconPainter extends CustomPainter {
  const _PlayerVectorIconPainter({
    required this.type,
    required this.color,
  });

  final PlayerVectorIconType type;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    switch (type) {
      case PlayerVectorIconType.pause:
        final barW = s * 0.22;
        final barH = s * 0.62;
        final gap = s * 0.18;
        final top = (s - barH) * 0.5;
        final left1 = (s - barW * 2 - gap) * 0.5;
        final left2 = left1 + barW + gap;
        final r = Radius.circular(barW * 0.45);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left1, top, barW, barH), r), fillPaint);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left2, top, barW, barH), r), fillPaint);
        break;

      case PlayerVectorIconType.play:
        final path = Path()
          ..moveTo(s * 0.28, s * 0.20)
          ..lineTo(s * 0.80, s * 0.50)
          ..lineTo(s * 0.28, s * 0.80)
          ..close();
        final roundPaint = Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..strokeJoin = StrokeJoin.round;
        canvas.drawPath(path, roundPaint);
        canvas.drawPath(
          path,
          strokePaint..strokeWidth = s * 0.11,
        );
        break;

      case PlayerVectorIconType.nextTrack:
        final tri = Path()
          ..moveTo(s * 0.20, s * 0.24)
          ..lineTo(s * 0.60, s * 0.50)
          ..lineTo(s * 0.20, s * 0.76)
          ..close();
        canvas.drawPath(tri, fillPaint);
        canvas.drawPath(tri, strokePaint..strokeWidth = s * 0.07);
        final barW = s * 0.11;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(s * 0.70, s * 0.22, barW, s * 0.56),
            Radius.circular(barW * 0.5),
          ),
          fillPaint,
        );
        break;

      case PlayerVectorIconType.prevTrack:
        final tri = Path()
          ..moveTo(s * 0.80, s * 0.24)
          ..lineTo(s * 0.40, s * 0.50)
          ..lineTo(s * 0.80, s * 0.76)
          ..close();
        canvas.drawPath(tri, fillPaint);
        canvas.drawPath(tri, strokePaint..strokeWidth = s * 0.07);
        final barW = s * 0.11;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(s * 0.19, s * 0.22, barW, s * 0.56),
            Radius.circular(barW * 0.5),
          ),
          fillPaint,
        );
        break;

      case PlayerVectorIconType.qualityHr:
      case PlayerVectorIconType.qualitySq:
      case PlayerVectorIconType.qualityHq:
      case PlayerVectorIconType.qualityStd:
        final code = switch (type) {
          PlayerVectorIconType.qualityHr => 'HR',
          PlayerVectorIconType.qualitySq => 'SQ',
          PlayerVectorIconType.qualityHq => 'HQ',
          _ => 'SD',
        };
        _paintQualityGlyph(canvas, s, code, color);
        break;

      case PlayerVectorIconType.loopList:
      case PlayerVectorIconType.loopSingle:
      case PlayerVectorIconType.loopShuffle:
        _paintLoopIcon(canvas, s, strokePaint, fillPaint);
        break;

      case PlayerVectorIconType.playlist:
        strokePaint.strokeWidth = s * 0.105;
        final ys = [s * 0.28, s * 0.50, s * 0.72];
        for (final y in ys) {
          canvas.drawCircle(Offset(s * 0.22, y), s * 0.058, fillPaint);
          canvas.drawLine(Offset(s * 0.38, y), Offset(s * 0.80, y), strokePaint);
        }
        break;

      case PlayerVectorIconType.profile:
        canvas.drawCircle(Offset(s * 0.50, s * 0.34), s * 0.16, fillPaint);
        final body = Path()
          ..moveTo(s * 0.20, s * 0.79)
          ..cubicTo(s * 0.20, s * 0.56, s * 0.36, s * 0.54, s * 0.50, s * 0.54)
          ..cubicTo(s * 0.64, s * 0.54, s * 0.80, s * 0.56, s * 0.80, s * 0.79)
          ..quadraticBezierTo(s * 0.80, s * 0.84, s * 0.74, s * 0.84)
          ..lineTo(s * 0.26, s * 0.84)
          ..quadraticBezierTo(s * 0.20, s * 0.84, s * 0.20, s * 0.79)
          ..close();
        canvas.drawPath(body, fillPaint);
        break;

      case PlayerVectorIconType.favoriteFilled:
      case PlayerVectorIconType.favoriteOutline:
        final heart = Path()
          ..moveTo(s * 0.50, s * 0.80)
          ..cubicTo(s * 0.14, s * 0.56, s * 0.14, s * 0.24, s * 0.34, s * 0.22)
          ..cubicTo(s * 0.43, s * 0.21, s * 0.48, s * 0.27, s * 0.50, s * 0.32)
          ..cubicTo(s * 0.52, s * 0.27, s * 0.57, s * 0.21, s * 0.66, s * 0.22)
          ..cubicTo(s * 0.86, s * 0.24, s * 0.86, s * 0.56, s * 0.50, s * 0.80)
          ..close();
        if (type == PlayerVectorIconType.favoriteFilled) {
          canvas.drawPath(heart, fillPaint);
        } else {
          canvas.drawPath(heart, strokePaint..strokeWidth = s * 0.09);
        }
        break;

      case PlayerVectorIconType.settingsGear:
        _paintGearIcon(canvas, s, fillPaint);
        break;
    }
  }

  void _paintQualityGlyph(Canvas canvas, double s, String code, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: code,
        style: TextStyle(
          color: color,
          fontSize: s * 0.46,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((s - tp.width) * 0.5, (s - tp.height) * 0.5));
  }

  void _paintLoopIcon(Canvas canvas, double s, Paint strokePaint, Paint fillPaint) {
    strokePaint.strokeWidth = s * 0.095;
    if (type == PlayerVectorIconType.loopShuffle) {
      final p1 = Path()
        ..moveTo(s * 0.18, s * 0.30)
        ..cubicTo(s * 0.44, s * 0.30, s * 0.52, s * 0.70, s * 0.78, s * 0.70);
      final p2 = Path()
        ..moveTo(s * 0.18, s * 0.70)
        ..cubicTo(s * 0.44, s * 0.70, s * 0.52, s * 0.30, s * 0.78, s * 0.30);
      canvas.drawPath(p1, strokePaint);
      canvas.drawPath(p2, strokePaint);
      canvas.drawLine(Offset(s * 0.68, s * 0.21), Offset(s * 0.80, s * 0.30), strokePaint);
      canvas.drawLine(Offset(s * 0.68, s * 0.39), Offset(s * 0.80, s * 0.30), strokePaint);
      canvas.drawLine(Offset(s * 0.68, s * 0.61), Offset(s * 0.80, s * 0.70), strokePaint);
      canvas.drawLine(Offset(s * 0.68, s * 0.79), Offset(s * 0.80, s * 0.70), strokePaint);
      return;
    }

    final top = Path()
      ..moveTo(s * 0.20, s * 0.45)
      ..lineTo(s * 0.20, s * 0.36)
      ..quadraticBezierTo(s * 0.20, s * 0.26, s * 0.32, s * 0.26)
      ..lineTo(s * 0.76, s * 0.26);
    canvas.drawPath(top, strokePaint);
    canvas.drawLine(Offset(s * 0.67, s * 0.17), Offset(s * 0.78, s * 0.26), strokePaint);
    canvas.drawLine(Offset(s * 0.67, s * 0.35), Offset(s * 0.78, s * 0.26), strokePaint);

    final bottom = Path()
      ..moveTo(s * 0.80, s * 0.55)
      ..lineTo(s * 0.80, s * 0.64)
      ..quadraticBezierTo(s * 0.80, s * 0.74, s * 0.68, s * 0.74)
      ..lineTo(s * 0.24, s * 0.74);
    canvas.drawPath(bottom, strokePaint);
    canvas.drawLine(Offset(s * 0.33, s * 0.65), Offset(s * 0.22, s * 0.74), strokePaint);
    canvas.drawLine(Offset(s * 0.33, s * 0.83), Offset(s * 0.22, s * 0.74), strokePaint);

    if (type == PlayerVectorIconType.loopSingle) {
      canvas.drawCircle(Offset(s * 0.50, s * 0.50), s * 0.08, fillPaint);
    }
  }

  void _paintGearIcon(Canvas canvas, double s, Paint fillPaint) {
    final center = Offset(s * 0.5, s * 0.5);
    const teethCount = 8;
    final outerR = s * 0.42;
    final innerR = s * 0.30;
    final holeR = s * 0.185;

    final path = Path();
    for (int i = 0; i < teethCount; i++) {
      final a0 = (i / teethCount) * math.pi * 2;
      final a1 = a0 + (math.pi * 2 / teethCount) * 0.22;
      final a2 = a0 + (math.pi * 2 / teethCount) * 0.50;
      final a3 = a0 + (math.pi * 2 / teethCount) * 0.72;

      final p0 = Offset(center.dx + innerR * math.cos(a0), center.dy + innerR * math.sin(a0));
      final p1 = Offset(center.dx + outerR * math.cos(a1), center.dy + outerR * math.sin(a1));
      final p2 = Offset(center.dx + outerR * math.cos(a2), center.dy + outerR * math.sin(a2));
      final p3 = Offset(center.dx + innerR * math.cos(a3), center.dy + innerR * math.sin(a3));

      if (i == 0) {
        path.moveTo(p0.dx, p0.dy);
      } else {
        path.lineTo(p0.dx, p0.dy);
      }
      path.lineTo(p1.dx, p1.dy);
      path.lineTo(p2.dx, p2.dy);
      path.lineTo(p3.dx, p3.dy);
    }
    path.close();

    final hole = Path()..addOval(Rect.fromCircle(center: center, radius: holeR));
    final gear = Path.combine(PathOperation.difference, path, hole);
    canvas.drawPath(gear, fillPaint);
  }

  @override
  bool shouldRepaint(covariant _PlayerVectorIconPainter oldDelegate) {
    return oldDelegate.type != type || oldDelegate.color != color;
  }
}

/// 将 [PlayLoopMode] 映射为矢量图标类型
PlayerVectorIconType loopModeToIconType(PlayLoopMode mode) {
  switch (mode) {
    case PlayLoopMode.listLoop:
      return PlayerVectorIconType.loopList;
    case PlayLoopMode.singleLoop:
      return PlayerVectorIconType.loopSingle;
    case PlayLoopMode.shuffle:
      return PlayerVectorIconType.loopShuffle;
  }
}

/// 左下角人物角色背景的动态装饰元素组件（声波呼吸同心环 + 漂浮矢量音符 + 闪烁微星 + 柔光光斑）。
/// 放置于 `CharacterArcClipper` 裁剪区内、人物插画下层，绝不越界遮挡右侧气泡通道。
class CharacterAmbientDecor extends StatefulWidget {
  const CharacterAmbientDecor({
    super.key,
    required this.metrics,
    this.isPlaying = true,
    this.palette,
  });

  final IslandLayoutMetrics metrics;
  final bool isPlaying;
  final MoodPalette? palette;

  @override
  State<CharacterAmbientDecor> createState() => _CharacterAmbientDecorState();
}

class _CharacterAmbientDecorState extends State<CharacterAmbientDecor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: CustomPaint(
          size: widget.metrics.size,
          painter: _CharacterAmbientDecorPainter(
            animation: _controller,
            metrics: widget.metrics,
            isPlaying: widget.isPlaying,
            palette: widget.palette,
          ),
        ),
      ),
    );
  }
}

class _CharacterAmbientDecorPainter extends CustomPainter {
  _CharacterAmbientDecorPainter({
    required this.animation,
    required this.metrics,
    required this.isPlaying,
    this.palette,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final IslandLayoutMetrics metrics;
  final bool isPlaying;
  final MoodPalette? palette;

  @override
  void paint(Canvas canvas, Size size) {
    final t = animation.value;
    final twoPi = math.pi * 2;
    final s = metrics.scale;
    final energy = isPlaying ? 1.0 : 0.45;
    final pal = palette ?? MoodPalette.forMood(SongMood.healing);
    final decorPrimary = pal.characterDecorPrimary;
    final decorSecondary = pal.characterDecorSecondary;

    // 1. 柔和缓慢游移的背景极光光斑（2 团）
    final orb1Center = metrics.mapSvgPoint(
      150 + math.sin(t * twoPi) * 32,
      240 + math.cos(t * twoPi) * 26,
    );
    final orb1R = 170 * s;
    canvas.drawCircle(
      orb1Center,
      orb1R,
      Paint()
        ..shader = RadialGradient(
          colors: [
            decorPrimary.withValues(alpha: 0.18 * energy),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: orb1Center, radius: orb1R)),
    );

    final orb2Center = metrics.mapSvgPoint(
      320 + math.cos(t * twoPi + 1.2) * 28,
      460 + math.sin(t * twoPi + 1.2) * 34,
    );
    final orb2R = 145 * s;
    canvas.drawCircle(
      orb2Center,
      orb2R,
      Paint()
        ..shader = RadialGradient(
          colors: [
            decorSecondary.withValues(alpha: 0.16 * energy),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: orb2Center, radius: orb2R)),
    );

    // 2. 以男孩耳机区域为中心的 3 圈声波律动同心涟漪环
    final waveOrigin = metrics.mapSvgPoint(198, 338);
    final ringPaint = Paint()..style = PaintingStyle.stroke;
    for (int i = 0; i < 3; i++) {
      final phase = (t * (isPlaying ? 2.0 : 1.0) + i / 3.0) % 1.0;
      final radius = (68.0 + phase * 195.0) * s;
      final alpha = (1.0 - phase) * (0.28 * energy);
      ringPaint
        ..strokeWidth = (2.6 - phase * 1.4) * s
        ..color = Color.lerp(decorPrimary, decorSecondary, phase)!.withValues(alpha: alpha);
      canvas.drawCircle(waveOrigin, radius, ringPaint);
    }

    // 3. 闪烁四角星芒（5 颗分布在角色上方与两侧空隙）
    const starCoords = <List<double>>[
      [78, 128, 13.0, 0.0],
      [215, 118, 16.0, 1.4],
      [338, 225, 12.0, 2.7],
      [395, 356, 14.5, 4.1],
      [62, 340, 11.0, 5.2],
    ];
    for (final st in starCoords) {
      final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * twoPi * 2 + st[3]));
      final floatY = math.sin(t * twoPi + st[3]) * 8.0;
      final center = metrics.mapSvgPoint(st[0], st[1] + floatY);
      _drawFourPointStar(
        canvas,
        center,
        st[2] * s * (0.85 + 0.25 * twinkle),
        Colors.white.withValues(alpha: 0.58 * twinkle * energy),
      );
    }

    // 4. 漂浮律动矢量音符（4 枚在角色背后缓缓上升并轻柔摆动）
    const noteSpecs = <List<double>>[
      [96, 0.0, 19.0, 0.0],
      [252, 0.32, 22.0, 1.0],
      [362, 0.61, 17.5, 0.0],
      [158, 0.82, 16.0, 1.0],
    ];
    for (final ns in noteSpecs) {
      final progress = (t + ns[1]) % 1.0;
      final svgX = ns[0] + math.sin(progress * twoPi * 1.5 + ns[1] * 6.0) * 18.0;
      final svgY = 470.0 - progress * 390.0;
      final fade = (progress < 0.18
              ? progress / 0.18
              : (progress > 0.78 ? (1.0 - progress) / 0.22 : 1.0))
          .clamp(0.0, 1.0);
      final pos = metrics.mapSvgPoint(svgX, svgY);
      final noteColor = (ns[3] > 0.5 ? decorPrimary : decorSecondary)
          .withValues(alpha: 0.54 * fade * energy);
      _drawFloatingNote(canvas, pos, ns[2] * s, noteColor, isDouble: ns[3] > 0.5);
    }
  }

  void _drawFourPointStar(Canvas canvas, Offset c, double r, Color color) {
    final inner = r * 0.26;
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + inner * 0.6, c.dy - inner * 0.6, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx + inner * 0.6, c.dy + inner * 0.6, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - inner * 0.6, c.dy + inner * 0.6, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx - inner * 0.6, c.dy - inner * 0.6, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawFloatingNote(
    Canvas canvas,
    Offset center,
    double size,
    Color color, {
    required bool isDouble,
  }) {
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, size * 0.14)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (!isDouble) {
      // 单个八分音符
      final head = Offset(center.dx - size * 0.16, center.dy + size * 0.30);
      canvas.drawOval(
        Rect.fromCenter(center: head, width: size * 0.44, height: size * 0.32),
        fill,
      );
      final stemTop = Offset(head.dx + size * 0.18, center.dy - size * 0.46);
      canvas.drawLine(Offset(head.dx + size * 0.18, head.dy), stemTop, stroke);
      final flag = Path()
        ..moveTo(stemTop.dx, stemTop.dy)
        ..quadraticBezierTo(
          stemTop.dx + size * 0.42,
          stemTop.dy + size * 0.14,
          stemTop.dx + size * 0.24,
          stemTop.dy + size * 0.44,
        );
      canvas.drawPath(flag, stroke);
    } else {
      // 双连音符
      final h1 = Offset(center.dx - size * 0.30, center.dy + size * 0.32);
      final h2 = Offset(center.dx + size * 0.26, center.dy + size * 0.22);
      canvas.drawOval(Rect.fromCenter(center: h1, width: size * 0.38, height: size * 0.28), fill);
      canvas.drawOval(Rect.fromCenter(center: h2, width: size * 0.38, height: size * 0.28), fill);
      final t1 = Offset(h1.dx + size * 0.16, center.dy - size * 0.38);
      final t2 = Offset(h2.dx + size * 0.16, center.dy - size * 0.48);
      canvas.drawLine(Offset(h1.dx + size * 0.16, h1.dy), t1, stroke);
      canvas.drawLine(Offset(h2.dx + size * 0.16, h2.dy), t2, stroke);
      canvas.drawLine(t1, t2, stroke..strokeWidth = math.max(1.6, size * 0.20));
    }
  }

  @override
  bool shouldRepaint(covariant _CharacterAmbientDecorPainter oldDelegate) {
    return oldDelegate.metrics.size != metrics.size ||
        oldDelegate.metrics.isMirrored != metrics.isMirrored ||
        oldDelegate.isPlaying != isPlaying ||
        oldDelegate.palette?.characterDecorPrimary != palette?.characterDecorPrimary;
  }
}
