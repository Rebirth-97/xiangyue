import 'package:material_ui/material_ui.dart';
import '../spotlight_config.dart';
import 'tooltip_layout.dart';

/// M04：引导说明卡片（带方向箭头、进度、上一步/下一步/跳过与交互模式徽标）
class SpotlightTooltipCard extends StatelessWidget {
  const SpotlightTooltipCard({
    super.key,
    required this.step,
    required this.stepIndex,
    required this.totalSteps,
    required this.placement,
    required this.arrowOffset,
    required this.theme,
    required this.canGoPrevious,
    required this.isLastStep,
    required this.isWaitingInteraction,
    required this.onPrevious,
    required this.onNext,
    required this.onSkip,
  });

  final SpotlightStep step;
  final int stepIndex;
  final int totalSteps;
  final TooltipPlacement placement;
  final double arrowOffset;
  final SpotlightThemeConfig theme;
  final bool canGoPrevious;
  final bool isLastStep;
  final bool isWaitingInteraction;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final accent = theme.accentColor;

    return Semantics(
      container: true,
      label: '引导步骤 ${stepIndex + 1} / $totalSteps：${step.title}',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              color: theme.tooltipBackgroundColor.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: accent.withValues(alpha: 0.45),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.36),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.55),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        '${stepIndex + 1} / $totalSteps',
                        style: TextStyle(
                          color: accent,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        step.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.tooltipTextColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('spotlight_skip_btn'),
                      onPressed: onSkip,
                      style: TextButton.styleFrom(
                        foregroundColor: theme.tooltipSecondaryTextColor,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        minimumSize: const Size(36, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '跳过',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  step.description,
                  style: TextStyle(
                    color: theme.tooltipSecondaryTextColor,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                if (step.actionHint != null && step.actionHint!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          step.allowTargetTouch
                              ? Icons.touch_app_rounded
                              : Icons.tips_and_updates_rounded,
                          size: 14,
                          color: accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            step.actionHint!,
                            style: TextStyle(
                              color: theme.tooltipTextColor.withValues(alpha: 0.92),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    // 进度圆点
                    Expanded(
                      child: Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: List<Widget>.generate(totalSteps, (i) {
                          final active = i == stepIndex;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: active ? 16 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: active
                                  ? accent
                                  : theme.tooltipTextColor.withValues(alpha: 0.24),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          );
                        }),
                      ),
                    ),
                    if (canGoPrevious) ...[
                      OutlinedButton(
                        key: const ValueKey('spotlight_prev_btn'),
                        onPressed: onPrevious,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.tooltipTextColor,
                          side: BorderSide(
                            color: theme.tooltipTextColor.withValues(alpha: 0.28),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          minimumSize: const Size(0, 32),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          '上一步',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    FilledButton(
                      key: const ValueKey('spotlight_next_btn'),
                      onPressed: isWaitingInteraction ? null : onNext,
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: accent.withValues(alpha: 0.35),
                        disabledForegroundColor: Colors.white70,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        minimumSize: const Size(0, 32),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        isWaitingInteraction
                            ? '请先操作目标'
                            : (isLastStep ? '完成体验' : '下一步'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          _buildArrow(accent),
        ],
      ),
    );
  }

  Widget _buildArrow(Color borderColor) {
    const double arrowW = 14.0;
    const double arrowH = 8.0;
    switch (placement) {
      case TooltipPlacement.top:
        return Positioned(
          left: arrowOffset - arrowW / 2,
          bottom: -arrowH + 1,
          child: CustomPaint(
            size: const Size(arrowW, arrowH),
            painter: _TooltipArrowPainter(
              color: theme.tooltipBackgroundColor.withValues(alpha: 0.96),
              borderColor: borderColor.withValues(alpha: 0.45),
              direction: _ArrowDirection.down,
            ),
          ),
        );
      case TooltipPlacement.bottom:
        return Positioned(
          left: arrowOffset - arrowW / 2,
          top: -arrowH + 1,
          child: CustomPaint(
            size: const Size(arrowW, arrowH),
            painter: _TooltipArrowPainter(
              color: theme.tooltipBackgroundColor.withValues(alpha: 0.96),
              borderColor: borderColor.withValues(alpha: 0.45),
              direction: _ArrowDirection.up,
            ),
          ),
        );
      case TooltipPlacement.left:
        return Positioned(
          right: -arrowH + 1,
          top: arrowOffset - arrowW / 2,
          child: CustomPaint(
            size: const Size(arrowH, arrowW),
            painter: _TooltipArrowPainter(
              color: theme.tooltipBackgroundColor.withValues(alpha: 0.96),
              borderColor: borderColor.withValues(alpha: 0.45),
              direction: _ArrowDirection.right,
            ),
          ),
        );
      case TooltipPlacement.right:
        return Positioned(
          left: -arrowH + 1,
          top: arrowOffset - arrowW / 2,
          child: CustomPaint(
            size: const Size(arrowH, arrowW),
            painter: _TooltipArrowPainter(
              color: theme.tooltipBackgroundColor.withValues(alpha: 0.96),
              borderColor: borderColor.withValues(alpha: 0.45),
              direction: _ArrowDirection.left,
            ),
          ),
        );
    }
  }
}

enum _ArrowDirection { up, down, left, right }

class _TooltipArrowPainter extends CustomPainter {
  const _TooltipArrowPainter({
    required this.color,
    required this.borderColor,
    required this.direction,
  });

  final Color color;
  final Color borderColor;
  final _ArrowDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    switch (direction) {
      case _ArrowDirection.down:
        path
          ..moveTo(0, 0)
          ..lineTo(size.width / 2, size.height)
          ..lineTo(size.width, 0)
          ..close();
        break;
      case _ArrowDirection.up:
        path
          ..moveTo(0, size.height)
          ..lineTo(size.width / 2, 0)
          ..lineTo(size.width, size.height)
          ..close();
        break;
      case _ArrowDirection.right:
        path
          ..moveTo(0, 0)
          ..lineTo(size.width, size.height / 2)
          ..lineTo(0, size.height)
          ..close();
        break;
      case _ArrowDirection.left:
        path
          ..moveTo(size.width, 0)
          ..lineTo(0, size.height / 2)
          ..lineTo(size.width, size.height)
          ..close();
        break;
    }

    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _TooltipArrowPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.direction != direction;
  }
}
