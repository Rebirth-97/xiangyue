import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import '../targets/target_geometry.dart';

/// M03 / M06：支持镂空区域真实触摸穿透的自定义 HitTest 拦截层
///
/// 规则：
/// - 当 `allowTargetTouch == true` 且点击落在任一镂空 Path 内部（且未被 Tooltip 遮挡）时，
///   `hitTest` 返回 `false`，让指针事件原封不动穿透到底层真实按钮/滑块/手势区，并通知 `onTargetPointerDown`。
/// - 其他遮罩区域返回 `true`，拦截事件并交由子级手势处理（如点击遮罩忽略或推进）。
class SpotlightMaskHitTest extends SingleChildRenderObjectWidget {
  const SpotlightMaskHitTest({
    super.key,
    required this.targets,
    required this.allowTargetTouch,
    this.onTargetPointerDown,
    required super.child,
  });

  final List<TargetGeometry> targets;
  final bool allowTargetTouch;
  final ValueChanged<TargetGeometry>? onTargetPointerDown;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderSpotlightMaskHitTest(
      targets: targets,
      allowTargetTouch: allowTargetTouch,
      onTargetPointerDown: onTargetPointerDown,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    final ro = renderObject as _RenderSpotlightMaskHitTest;
    ro
      ..targets = targets
      ..allowTargetTouch = allowTargetTouch
      ..onTargetPointerDown = onTargetPointerDown;
  }
}

class _RenderSpotlightMaskHitTest extends RenderProxyBox {
  _RenderSpotlightMaskHitTest({
    required List<TargetGeometry> targets,
    required bool allowTargetTouch,
    ValueChanged<TargetGeometry>? onTargetPointerDown,
  })  : _targets = targets,
        _allowTargetTouch = allowTargetTouch,
        _onTargetPointerDown = onTargetPointerDown;

  List<TargetGeometry> _targets;
  bool _allowTargetTouch;
  ValueChanged<TargetGeometry>? _onTargetPointerDown;

  set targets(List<TargetGeometry> value) {
    _targets = value;
  }

  set allowTargetTouch(bool value) {
    _allowTargetTouch = value;
  }

  set onTargetPointerDown(ValueChanged<TargetGeometry>? value) {
    _onTargetPointerDown = value;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;

    if (_allowTargetTouch) {
      for (final target in _targets) {
        if (target.buildHolePath().contains(position)) {
          _onTargetPointerDown?.call(target);
          // 返回 false：放行给底层真实控件接收完整指针事件序列
          return false;
        }
      }
    }

    return super.hitTest(result, position: position);
  }
}
