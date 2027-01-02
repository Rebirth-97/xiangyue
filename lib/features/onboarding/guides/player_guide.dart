import '../../../core/spotlight/spotlight_config.dart';
import 'equalizer_guide.dart';
import 'immersion_drawer_guide.dart';

/// 播放主界面所有可引导目标 ID 常量（供业务页面注册与剧本引用）
class PlayerGuideTargets {
  PlayerGuideTargets._();

  static const String surface = 'player';
  static const String route = '/player';

  static const String mainPlayRing = 'player.main_play_ring';
  static const String qualityAndFx = 'player.quality_and_fx';
  static const String audioFxDrawerZone = 'player.audio_fx_drawer_zone';
  static const String characterDrawerZone = 'player.character_drawer_zone';
  static const String lyricsViewport = 'player.lyrics_viewport';
  static const String playlistAndFavorite = 'player.playlist_and_favorite';
  static const String favoriteButton = 'player.favorite_button';
  static const String smileCorner = 'player.smile_corner';
  static const String bottomIslandMirror = 'player.bottom_island_mirror';
}

/// 播放界面首次加载跨页面连续引导剧本（V1：主界面 ↔ 专业调音台 ↔ 沉浸侧滑抽屉）
SpotlightFlow buildPlayerFirstUseGuideFlow({bool includeDrawerTours = true}) {
  return SpotlightFlow(
    id: 'player_first_use',
    version: 1,
    title: '播放界面与双侧滑抽屉引导',
    steps: <SpotlightStep>[
      const SpotlightStep(
        id: 'player.play_ring',
        targetId: PlayerGuideTargets.mainPlayRing,
        surfaceId: PlayerGuideTargets.surface,
        title: '播放暂停与环形进度拖拽',
        description: '轻点中心按钮可随时播放或暂停；按住外圈发光环形进度条并沿圆弧拖动，即可顺滑精准地快进或倒退歌曲进度。',
        shape: SpotlightShape.circle,
        padding: 4.0,
        interactionMode: SpotlightInteractionMode.interactive,
        gesture: SpotlightGestureType.drag,
        actionHint: '操作提示：单击中心播停 · 沿外圈圆环拖动调进度（可直接试触）',
      ),
      const SpotlightStep(
        id: 'player.quality_fx',
        targetId: PlayerGuideTargets.audioFxDrawerZone,
        surfaceId: PlayerGuideTargets.surface,
        secondaryTargetIds: <String>[PlayerGuideTargets.qualityAndFx],
        title: '右侧滑调音台与音质切换',
        description: '从右侧边缘侧滑热区（与左侧同高同宽）向屏幕中间轻滑，即可拉出 10/20 段母带声学调音台；轻点底部音质按钮可切换音质。',
        shape: SpotlightShape.roundedRect,
        padding: 6.0,
        radius: 22.0,
        interactionMode: SpotlightInteractionMode.guide,
        gesture: SpotlightGestureType.swipeLeft,
        actionHint: '点击「下一步」将自动展开专业音效调音台进行交互演示',
      ),
      if (includeDrawerTours) ...buildEqualizerGuideSteps(),
      const SpotlightStep(
        id: 'player.side_drawer',
        targetId: PlayerGuideTargets.characterDrawerZone,
        surfaceId: PlayerGuideTargets.surface,
        title: '左侧滑沉浸抽屉与听歌模式',
        description: '从左侧对称侧滑热区（与右侧同高同宽）向屏幕中间轻滑，即可展开「享乐沉浸」侧滑抽屉，随心切换听歌模式、情绪磁场与猜你喜欢。',
        shape: SpotlightShape.roundedRect,
        padding: 6.0,
        radius: 22.0,
        interactionMode: SpotlightInteractionMode.guide,
        gesture: SpotlightGestureType.swipeRight,
        actionHint: '点击「下一步」将自动展开沉浸侧滑抽屉进行交互演示',
      ),
      if (includeDrawerTours) ...buildImmersionDrawerGuideSteps(),
      const SpotlightStep(
        id: 'player.lyrics_seek',
        targetId: PlayerGuideTargets.lyricsViewport,
        surfaceId: PlayerGuideTargets.surface,
        title: '歌词长按滑动跳转',
        description: '长按歌词区域上下滑动可预览时间轴并离手跳转进度；双击歌词可随时进入全屏沉浸歌词视图。',
        shape: SpotlightShape.roundedRect,
        padding: 6.0,
        radius: 20.0,
        interactionMode: SpotlightInteractionMode.guide,
        gesture: SpotlightGestureType.swipeUp,
        actionHint: '手势技巧：长按上下滑精确选句跳转 · 双击进全屏歌词',
      ),
      const SpotlightStep(
        id: 'player.playlist_fav',
        targetId: PlayerGuideTargets.playlistAndFavorite,
        surfaceId: PlayerGuideTargets.surface,
        secondaryTargetIds: <String>[PlayerGuideTargets.favoriteButton],
        title: '播放列表（单击/双击）与收藏',
        description: '单击列表按钮打开当前播放队列与歌单检索；双击列表按钮可直达跨平台「发现推荐 / 猜你喜欢」广场。旁边的红心可随时收藏曲目。',
        shape: SpotlightShape.circle,
        padding: 8.0,
        interactionMode: SpotlightInteractionMode.guide,
        gesture: SpotlightGestureType.doubleTap,
        actionHint: '操作技巧：单击打开播放列表 · 双击进入发现推荐广场',
      ),
      const SpotlightStep(
        id: 'player.smile_corner',
        targetId: PlayerGuideTargets.smileCorner,
        surfaceId: PlayerGuideTargets.surface,
        title: '角落微笑区（单击搜歌 · 双击设置）',
        description: '角落隐藏的微笑弧线区支持单击与双击双操作：单击可快速全网搜歌，双击则直接进入《享乐》全功能设置中心（曲库源、主题、音效与歌词）。',
        shape: SpotlightShape.circle,
        padding: 8.0,
        interactionMode: SpotlightInteractionMode.guide,
        gesture: SpotlightGestureType.doubleTap,
        actionHint: '操作技巧：单击全网搜歌 · 双击进入设置中心',
      ),
      const SpotlightStep(
        id: 'player.mirror_layout',
        targetId: PlayerGuideTargets.bottomIslandMirror,
        surfaceId: PlayerGuideTargets.surface,
        title: '单手友好：双击镜像翻转',
        description: '双击底部异型岛屿的任意空白区域，角色区与操控岛将伴随星轨动效左右互换，左手右手都能舒适盲操。',
        shape: SpotlightShape.roundedRect,
        padding: 6.0,
        radius: 24.0,
        interactionMode: SpotlightInteractionMode.guide,
        gesture: SpotlightGestureType.doubleTap,
        actionHint: '后续可在「设置 → 备份恢复」中随时重放新手引导',
      ),
    ],
  );
}
