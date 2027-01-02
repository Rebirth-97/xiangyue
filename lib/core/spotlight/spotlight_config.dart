import 'package:material_ui/material_ui.dart';

/// 聚焦镂空形状
enum SpotlightShape {
  circle,
  roundedRect,
  customPath,
}

/// 步骤交互模式
enum SpotlightInteractionMode {
  /// 仅展示说明，用户通过 Tooltip 按钮继续
  guide,

  /// 允许穿透点击真实控件，同时也允许直接点「下一步」
  interactive,

  /// 必须完成指定真实交互条件才可进入下一步（仍保留跳过兜底）
  challenge,
}

/// 引导手势演示类型
enum SpotlightGestureType {
  none,
  tap,
  doubleTap,
  longPress,
  swipeLeft,
  swipeLeftArc,
  swipeRight,
  swipeUp,
  swipeDown,
  verticalSlider,
  drag,
}

/// 引导交互完成条件接口
abstract class GuideCondition {
  const GuideCondition();

  Future<bool> evaluate();
}

/// 基于布尔回调的交互完成条件
class CallbackGuideCondition extends GuideCondition {
  const CallbackGuideCondition(this.predicate);

  final Future<bool> Function() predicate;

  @override
  Future<bool> evaluate() => predicate();
}

/// Spotlight 全局视觉与动效配置（默认值与 V1.0 规划一致）
class SpotlightThemeConfig {
  const SpotlightThemeConfig({
    this.maskColor = Colors.black,
    this.maskOpacity = 0.72,
    this.defaultPadding = 8.0,
    this.defaultRadius = 16.0,
    this.strokeWidth = 1.5,
    this.accentColor = const Color(0xFF00C83C),
    this.tooltipBackgroundColor = const Color(0xFF132234),
    this.tooltipTextColor = Colors.white,
    this.tooltipSecondaryTextColor = const Color(0xCCDAE7F5),
    this.fadeInDuration = const Duration(milliseconds: 220),
    this.tooltipFadeDuration = const Duration(milliseconds: 200),
    this.stepTransitionDuration = const Duration(milliseconds: 250),
    this.gestureCycleDuration = const Duration(milliseconds: 1500),
    this.fadeOutDuration = const Duration(milliseconds: 180),
  });

  final Color maskColor;
  final double maskOpacity;
  final double defaultPadding;
  final double defaultRadius;
  final double strokeWidth;
  final Color accentColor;
  final Color tooltipBackgroundColor;
  final Color tooltipTextColor;
  final Color tooltipSecondaryTextColor;
  final Duration fadeInDuration;
  final Duration tooltipFadeDuration;
  final Duration stepTransitionDuration;
  final Duration gestureCycleDuration;
  final Duration fadeOutDuration;

  SpotlightThemeConfig copyWith({
    Color? maskColor,
    double? maskOpacity,
    double? defaultPadding,
    double? defaultRadius,
    double? strokeWidth,
    Color? accentColor,
    Color? tooltipBackgroundColor,
    Color? tooltipTextColor,
    Color? tooltipSecondaryTextColor,
    Duration? fadeInDuration,
    Duration? tooltipFadeDuration,
    Duration? stepTransitionDuration,
    Duration? gestureCycleDuration,
    Duration? fadeOutDuration,
  }) {
    return SpotlightThemeConfig(
      maskColor: maskColor ?? this.maskColor,
      maskOpacity: maskOpacity ?? this.maskOpacity,
      defaultPadding: defaultPadding ?? this.defaultPadding,
      defaultRadius: defaultRadius ?? this.defaultRadius,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      accentColor: accentColor ?? this.accentColor,
      tooltipBackgroundColor:
          tooltipBackgroundColor ?? this.tooltipBackgroundColor,
      tooltipTextColor: tooltipTextColor ?? this.tooltipTextColor,
      tooltipSecondaryTextColor:
          tooltipSecondaryTextColor ?? this.tooltipSecondaryTextColor,
      fadeInDuration: fadeInDuration ?? this.fadeInDuration,
      tooltipFadeDuration: tooltipFadeDuration ?? this.tooltipFadeDuration,
      stepTransitionDuration:
          stepTransitionDuration ?? this.stepTransitionDuration,
      gestureCycleDuration: gestureCycleDuration ?? this.gestureCycleDuration,
      fadeOutDuration: fadeOutDuration ?? this.fadeOutDuration,
    );
  }
}

/// 单个引导步骤描述
class SpotlightStep {
  const SpotlightStep({
    required this.id,
    required this.targetId,
    required this.title,
    required this.description,
    this.surfaceId,
    this.secondaryTargetIds = const <String>[],
    this.shape,
    this.padding,
    this.radius,
    this.customPathBuilder,
    this.interactionMode = SpotlightInteractionMode.guide,
    this.gesture = SpotlightGestureType.none,
    this.actionHint,
    this.condition,
    this.autoAdvanceOnTargetActivated = false,
    this.allowMaskTapToAdvance = false,
    this.onEnter,
    this.onExit,
  });

  final String id;
  final String targetId;
  final String? surfaceId;
  final List<String> secondaryTargetIds;
  final String title;
  final String description;
  final SpotlightShape? shape;
  final double? padding;
  final double? radius;
  final Path Function(Rect rect)? customPathBuilder;
  final SpotlightInteractionMode interactionMode;
  final SpotlightGestureType gesture;
  final String? actionHint;
  final GuideCondition? condition;
  final bool autoAdvanceOnTargetActivated;
  final bool allowMaskTapToAdvance;
  final VoidCallback? onEnter;
  final VoidCallback? onExit;

  bool get allowTargetTouch =>
      interactionMode == SpotlightInteractionMode.interactive ||
      interactionMode == SpotlightInteractionMode.challenge;

  bool get requiresInteraction =>
      interactionMode == SpotlightInteractionMode.challenge;
}

/// 完整引导流程定义
class SpotlightFlow {
  const SpotlightFlow({
    required this.id,
    required this.version,
    required this.title,
    required this.steps,
    this.allowReplay = true,
  });

  final String id;
  final int version;
  final String title;
  final List<SpotlightStep> steps;
  final bool allowReplay;
}
