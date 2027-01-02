import 'package:material_ui/material_ui.dart';
import '../gestures/gesture_guide.dart';
import '../spotlight_config.dart';
import '../spotlight_controller.dart';
import '../spotlight_state_machine.dart';
import '../targets/target_geometry.dart';
import '../tooltip/tooltip_layout.dart';
import '../tooltip/tooltip_widget.dart';
import 'spotlight_hit_test.dart';
import 'spotlight_painter.dart';

/// M03 / M09：全局 Spotlight 遮罩浮层（支持渐入渐出、呼吸描边、手势演示、Tooltip 自动避让与触摸穿透）
class SpotlightOverlay extends StatefulWidget {
  const SpotlightOverlay({
    super.key,
    required this.controller,
  });

  final SpotlightController controller;

  @override
  State<SpotlightOverlay> createState() => _SpotlightOverlayState();
}

class _SpotlightOverlayState extends State<SpotlightOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _fadeController;
  late final AnimationController _cycleController;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      vsync: this,
      duration: widget.controller.theme.fadeInDuration,
    )..forward();
    _cycleController = AnimationController(
      vsync: this,
      duration: widget.controller.theme.gestureCycleDuration,
    )..repeat();
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _cycleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bool reduceMotion =
        media.disableAnimations || media.accessibleNavigation;

    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        widget.controller,
        _fadeController,
        _cycleController,
      ]),
      builder: (context, _) {
        final step = widget.controller.currentStep;
        final flow = widget.controller.activeFlow;
        if (step == null || flow == null) {
          return const SizedBox.shrink();
        }

        final targets = widget.controller.currentGeometries;
        final theme = widget.controller.theme;
        final double opacityFactor =
            reduceMotion ? 1.0 : Curves.easeOutCubic.transform(_fadeController.value);

        final TargetGeometry? primaryTarget =
            targets.isNotEmpty ? targets.first : null;

        final bool waitingInteraction =
            widget.controller.status == GuideStatus.waitingInteraction &&
                step.requiresInteraction;

        return Material(
          key: const ValueKey('spotlight_guide_overlay'),
          type: MaterialType.transparency,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final viewportSize = constraints.biggest.isEmpty
                  ? media.size
                  : constraints.biggest;
              final estimatedTooltipHeight =
                  (step.actionHint != null && step.actionHint!.isNotEmpty)
                      ? 210.0
                      : 172.0;
              final estimatedTooltipWidth =
                  (viewportSize.width - 32.0).clamp(240.0, 336.0);

              final TooltipLayoutResult? tooltipLayout = primaryTarget != null
                  ? TooltipLayoutCalculator.compute(
                      targetRect: primaryTarget.spotlightRect,
                      viewportSize: viewportSize,
                      safePadding: media.padding,
                      tooltipSize:
                          Size(estimatedTooltipWidth, estimatedTooltipHeight),
                    )
                  : null;

              return Stack(
                fit: StackFit.expand,
                children: [
                  // 遮罩绘制 + 镂空区精准穿透 HitTest
                  Positioned.fill(
                    child: SpotlightMaskHitTest(
                      targets: targets,
                      allowTargetTouch: step.allowTargetTouch,
                      onTargetPointerDown: (geometry) {
                        widget.controller.notifyTargetActivated(
                          geometry.targetId,
                        );
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (step.allowMaskTapToAdvance &&
                              !waitingInteraction) {
                            widget.controller.next();
                          }
                        },
                        child: CustomPaint(
                          painter: SpotlightPainter(
                            targets: targets,
                            theme: theme,
                            opacityFactor: opacityFactor,
                            pulsePhase: _cycleController.value,
                            reduceMotion: reduceMotion,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // M05：手势演示动画层（与真实触摸完全分离）
                  if (primaryTarget != null &&
                      step.gesture != SpotlightGestureType.none)
                    Positioned.fill(
                      child: SpotlightGestureGuide(
                        gesture: step.gesture,
                        targetRect: primaryTarget.spotlightRect,
                        phase: _cycleController.value,
                        accentColor: theme.accentColor,
                        reduceMotion: reduceMotion,
                      ),
                    ),

                  // M04：自动避让 Tooltip 说明卡片
                  if (tooltipLayout != null)
                    Positioned(
                      left: tooltipLayout.rect.left,
                      top: tooltipLayout.rect.top,
                      width: tooltipLayout.rect.width,
                      child: Opacity(
                        opacity: opacityFactor,
                        child: SpotlightTooltipCard(
                          step: step,
                          stepIndex: widget.controller.currentStepIndex,
                          totalSteps: flow.steps.length,
                          placement: tooltipLayout.placement,
                          arrowOffset: tooltipLayout.arrowOffsetAlongEdge,
                          theme: theme,
                          canGoPrevious: widget.controller.currentStepIndex > 0,
                          isLastStep: widget.controller.currentStepIndex >=
                              flow.steps.length - 1,
                          isWaitingInteraction: waitingInteraction,
                          onPrevious: widget.controller.previous,
                          onNext: widget.controller.next,
                          onSkip: widget.controller.skip,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
