import '../../../core/spotlight/spotlight_config.dart';

/// 沉浸侧滑抽屉（享乐 · 律动空间）可引导目标 ID 与表面常量
class ImmersionDrawerGuideTargets {
  ImmersionDrawerGuideTargets._();

  static const String surface = 'immersion_drawer';
  static const String route = '/immersion_drawer';

  static const String segmentSwitch = 'immersion.segment_switch';
  static const String modeGrid = 'immersion.mode_grid';
  static const String vibeDeck = 'immersion.vibe_deck';
}

/// 沉浸侧滑抽屉 3 步引导步骤（可单独运行，也可无缝串联进跨页面主引导）
List<SpotlightStep> buildImmersionDrawerGuideSteps() {
  return const <SpotlightStep>[
    SpotlightStep(
      id: 'immersion.segment_switch',
      targetId: ImmersionDrawerGuideTargets.segmentSwitch,
      surfaceId: ImmersionDrawerGuideTargets.surface,
      title: '沉浸流与分类探索切换',
      description: '在这里一键切换「享乐沉浸流」与「分类 · 模式探索」，后者还内置睡眠定时渐弱停播、听歌识曲与多维场景电台。',
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 20.0,
      interactionMode: SpotlightInteractionMode.guide,
      gesture: SpotlightGestureType.tap,
      actionHint: '轻点顶部分段即可在沉浸流与探索页之间切换',
    ),
    SpotlightStep(
      id: 'immersion.mode_grid',
      targetId: ImmersionDrawerGuideTargets.modeGrid,
      surfaceId: ImmersionDrawerGuideTargets.surface,
      title: '6 大沉浸听歌模式（2×3 矩阵）',
      description: '涵盖熟悉、探索、精选等六大智能推荐模式，点击任意模式即可实时刷新下方沉浸歌单流，越听越懂你。',
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 16.0,
      interactionMode: SpotlightInteractionMode.interactive,
      gesture: SpotlightGestureType.tap,
      actionHint: '可以直接点选任意模式试试，或点击「下一步」',
    ),
    SpotlightStep(
      id: 'immersion.vibe_deck',
      targetId: ImmersionDrawerGuideTargets.vibeDeck,
      surfaceId: ImmersionDrawerGuideTargets.surface,
      title: '光盘播停与弧线左滑不推',
      description: '点击光盘中间的图标可直接播放或暂停歌曲；按住圆形光盘向左上角划向左侧即可丢弃不再推荐（下一首自动补位上推），上下滑动卡片可无缝切歌。',
      shape: SpotlightShape.circle,
      padding: 8.0,
      interactionMode: SpotlightInteractionMode.interactive,
      gesture: SpotlightGestureType.swipeLeftArc,
      actionHint: '操作技巧：点光盘中间图标播停 · 按住光盘向左上弧线左滑丢弃不推',
    ),
  ];
}

/// 独立运行的沉浸侧滑抽屉引导流程
SpotlightFlow buildImmersionDrawerGuideFlow() {
  return SpotlightFlow(
    id: 'immersion_drawer_guide',
    version: 1,
    title: '沉浸侧滑抽屉引导',
    steps: buildImmersionDrawerGuideSteps(),
  );
}
