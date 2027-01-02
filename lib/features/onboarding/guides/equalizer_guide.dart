import '../../../core/spotlight/spotlight_config.dart';

/// 专业音效调音台可引导目标 ID 与表面常量
class EqualizerGuideTargets {
  EqualizerGuideTargets._();

  static const String surface = 'audio_fx_drawer';
  static const String route = '/audio_fx_drawer';

  static const String masterHeader = 'equalizer.master_header';
  static const String presetsStrip = 'equalizer.presets_strip';
  static const String eqSection = 'equalizer.eq_section';
}

/// 专业音效调音台 3 步引导步骤（可单独运行，也可无缝串联进跨页面主引导）
List<SpotlightStep> buildEqualizerGuideSteps() {
  return const <SpotlightStep>[
    SpotlightStep(
      id: 'equalizer.master_header',
      targetId: EqualizerGuideTargets.masterHeader,
      surfaceId: EqualizerGuideTargets.surface,
      title: '母带总控台与原声 A/B 对比',
      description: '打开右上角总开关启用 24 段 32-bit 浮点引擎；中间的 True Peak 电平表与相位条仅用于实时监测、不可点击；下方可长按「按住对比原声」、存预设或分享调音码。',
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 18.0,
      interactionMode: SpotlightInteractionMode.interactive,
      gesture: SpotlightGestureType.none,
      actionHint: '提示：True Peak 仅实时显示不可点击 · 可直接试触总开关或长按对比原声',
    ),
    SpotlightStep(
      id: 'equalizer.presets_strip',
      targetId: EqualizerGuideTargets.presetsStrip,
      surfaceId: EqualizerGuideTargets.surface,
      title: '24 套大师级毒声预设分类',
      description: '左右滑动可按人声、现场、低音等风格快速筛选预设，一键切换即刻生效，并附带声学听感解读。',
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 16.0,
      interactionMode: SpotlightInteractionMode.interactive,
      gesture: SpotlightGestureType.swipeLeft,
      actionHint: '手势技巧：左右滑动挑选预设风格，轻点即刻切换',
    ),
    SpotlightStep(
      id: 'equalizer.eq_section',
      targetId: EqualizerGuideTargets.eqSection,
      surfaceId: EqualizerGuideTargets.surface,
      title: '10/20 段图形均衡器竖条精调',
      description: '按住频响曲线下方的各频段竖条上下滑动，即可精细调节对应频段增益（上方频响曲线仅预览防误触，不可直接拖动）；支持多步撤销与重做。',
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 16.0,
      interactionMode: SpotlightInteractionMode.interactive,
      gesture: SpotlightGestureType.verticalSlider,
      actionHint: '操作技巧：按住曲线下的竖条上下滑动调节 · 下一步将自动收回调音台',
    ),
  ];
}

/// 独立运行的专业音效调音台引导流程
SpotlightFlow buildEqualizerGuideFlow() {
  return SpotlightFlow(
    id: 'equalizer_guide',
    version: 1,
    title: '专业音效调音台引导',
    steps: buildEqualizerGuideSteps(),
  );
}
