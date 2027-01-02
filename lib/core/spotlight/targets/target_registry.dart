import 'package:material_ui/material_ui.dart';
import '../spotlight_config.dart';

/// 已注册的可引导控件描述符
class GuideTargetDescriptor {
  const GuideTargetDescriptor({
    required this.targetId,
    required this.key,
    this.routeName = '/player',
    this.shape = SpotlightShape.roundedRect,
    this.padding = 8.0,
    this.radius = 16.0,
    this.enabled = true,
    this.visible = true,
    this.priority = 0,
    this.customPathBuilder,
    this.fallbackRectResolver,
  });

  final String targetId;
  final GlobalKey key;
  final String routeName;
  final SpotlightShape shape;
  final double padding;
  final double radius;
  final bool enabled;
  final bool visible;
  final int priority;
  final Path Function(Rect rect)? customPathBuilder;

  /// 对于纯 CustomPainter 区域（如底部异型岛空白区），提供基于视口尺寸的精确几何回调兜底
  final Rect? Function(Size viewportSize)? fallbackRectResolver;
}

/// M02：目标控件全局注册中心（业务页面仅注册目标，不感知遮罩细节）
class GuideTargetRegistry {
  GuideTargetRegistry._();

  static final GuideTargetRegistry instance = GuideTargetRegistry._();

  final Map<String, GuideTargetDescriptor> _targets =
      <String, GuideTargetDescriptor>{};

  void register({
    required String id,
    required GlobalKey key,
    String route = '/player',
    SpotlightShape shape = SpotlightShape.roundedRect,
    double padding = 8.0,
    double radius = 16.0,
    bool enabled = true,
    bool visible = true,
    int priority = 0,
    Path Function(Rect rect)? customPathBuilder,
    Rect? Function(Size viewportSize)? fallbackRectResolver,
  }) {
    _targets[id] = GuideTargetDescriptor(
      targetId: id,
      key: key,
      routeName: route,
      shape: shape,
      padding: padding,
      radius: radius,
      enabled: enabled,
      visible: visible,
      priority: priority,
      customPathBuilder: customPathBuilder,
      fallbackRectResolver: fallbackRectResolver,
    );
  }

  void unregister(String id, {GlobalKey? onlyIfKeyMatches}) {
    if (onlyIfKeyMatches != null) {
      final existing = _targets[id];
      if (existing == null || existing.key != onlyIfKeyMatches) {
        return;
      }
    }
    _targets.remove(id);
  }

  void unregisterRoute(String routeName) {
    _targets.removeWhere((_, desc) => desc.routeName == routeName);
  }

  GuideTargetDescriptor? getTarget(String id) => _targets[id];

  List<GuideTargetDescriptor> listTargets({String? routeName}) {
    final values = _targets.values.where((d) {
      if (routeName != null && d.routeName != routeName) return false;
      return true;
    }).toList();
    values.sort((a, b) => b.priority.compareTo(a.priority));
    return values;
  }

  void clear() => _targets.clear();
}
