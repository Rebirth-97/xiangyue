import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/core/spotlight/spotlight_config.dart';
import 'package:xiangyue_music/core/spotlight/spotlight_controller.dart';
import 'package:xiangyue_music/core/spotlight/spotlight_state_machine.dart';
import 'package:xiangyue_music/core/spotlight/storage/guide_progress.dart';
import 'package:xiangyue_music/core/spotlight/storage/guide_storage.dart';
import 'package:xiangyue_music/core/spotlight/targets/target_registry.dart';
import 'package:xiangyue_music/core/spotlight/tooltip/tooltip_layout.dart';
import 'package:xiangyue_music/features/onboarding/guide_manager.dart';
import 'package:xiangyue_music/main.dart';

void main() {
  group('Spotlight Core Unit Tests', () {
    test('SpotlightStateMachine enforces valid transitions and rejects invalid ones', () {
      final sm = SpotlightStateMachine();
      expect(sm.status, GuideStatus.idle);
      // 非法跳转：idle -> completed 应被拒绝
      expect(sm.transitionTo(GuideStatus.completed), isFalse);
      expect(sm.status, GuideStatus.idle);

      // 合法路径：idle -> preparing -> running -> transitioning -> completed
      expect(sm.transitionTo(GuideStatus.preparing), isTrue);
      expect(sm.transitionTo(GuideStatus.running), isTrue);
      expect(sm.transitionTo(GuideStatus.transitioning), isTrue);
      expect(sm.transitionTo(GuideStatus.completed), isTrue);
      expect(sm.isTerminal, isTrue);
    });

    test('TooltipLayoutCalculator keeps tooltip inside safe area across all edge targets', () {
      const viewport = Size(390, 844);
      const safe = EdgeInsets.only(top: 44, bottom: 34);
      const cardSize = Size(320, 180);

      // 底部目标 → Tooltip 应优先放上方
      final bottomRes = TooltipLayoutCalculator.compute(
        targetRect: const Rect.fromLTWH(240, 680, 100, 100),
        viewportSize: viewport,
        safePadding: safe,
        tooltipSize: cardSize,
      );
      expect(bottomRes.placement, TooltipPlacement.top);
      expect(bottomRes.rect.top, greaterThanOrEqualTo(safe.top));
      expect(bottomRes.rect.right, lessThanOrEqualTo(viewport.width));

      // 顶部目标 → Tooltip 应优先放下方
      final topRes = TooltipLayoutCalculator.compute(
        targetRect: const Rect.fromLTWH(40, 60, 120, 60),
        viewportSize: viewport,
        safePadding: safe,
        tooltipSize: cardSize,
      );
      expect(topRes.placement, TooltipPlacement.bottom);
      expect(topRes.rect.bottom, lessThanOrEqualTo(viewport.height - safe.bottom));
    });

    test('GuideStorage persists progress, handles version upgrade and corrupted JSON', () async {
      SharedPreferences.setMockInitialValues({});
      const storage = GuideStorage();

      expect(
        await storage.shouldShowGuide(guideId: 'player_first_use', currentVersion: 1),
        isTrue,
      );

      await storage.saveProgress(
        const GuideProgress(
          guideId: 'player_first_use',
          guideVersion: 1,
          status: 'completed',
          lastStepId: 'player.mirror_layout',
          completedStepIds: ['player.play_ring'],
        ),
      );

      expect(
        await storage.shouldShowGuide(guideId: 'player_first_use', currentVersion: 1),
        isFalse,
      );
      // 版本升级到 v2 时应重新触发
      expect(
        await storage.shouldShowGuide(guideId: 'player_first_use', currentVersion: 2),
        isTrue,
      );

      // 损坏数据兜底
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('xiangyue_spotlight_guide_v1_corrupt', '{not-json');
      expect(await storage.loadProgress('corrupt'), isNull);
    });
  });

  group('Spotlight Overlay HitTest & Player Onboarding Widget Tests', () {
    testWidgets('Interactive hole allows real pointer tap through to underlying button', (tester) async {
      SharedPreferences.setMockInitialValues({});
      GuideTargetRegistry.instance.clear();
      final btnKey = GlobalKey();
      int tapCount = 0;
      late BuildContext capturedContext;
      final controller = SpotlightController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedContext = ctx;
                return Center(
                  child: ElevatedButton(
                    key: btnKey,
                    onPressed: () => tapCount++,
                    child: const Text('目标按钮'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      GuideTargetRegistry.instance.register(
        id: 'test.btn',
        key: btnKey,
        shape: SpotlightShape.roundedRect,
        padding: 8.0,
      );

      final started = await controller.start(
        context: capturedContext,
        forceReplay: true,
        flow: const SpotlightFlow(
          id: 'test_flow',
          version: 1,
          title: '测试穿透',
          steps: [
            SpotlightStep(
              id: 's1',
              targetId: 'test.btn',
              title: '点击目标',
              description: '测试真实触摸穿透',
              interactionMode: SpotlightInteractionMode.interactive,
            ),
          ],
        ),
      );
      expect(started, isTrue);
      await tester.pump(const Duration(milliseconds: 300));

      // 点击目标中心：应穿透遮罩触发底层 ElevatedButton
      await tester.tap(find.byKey(btnKey));
      await tester.pump();
      expect(tapCount, 1);

      // 点击遮罩角落：应被拦截，不触发按钮
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(tapCount, 1);

      await controller.skip();
      await tester.pump();
      controller.dispose();
    });

    testWidgets('MusicPlayerPage auto-shows first-use guide once and persists completion', (tester) async {
      SharedPreferences.setMockInitialValues({});
      if (OnboardingGuideManager.instance.isGuideActive) {
        await OnboardingGuideManager.instance.controller.skip();
      }
      await OnboardingGuideManager.instance.resetPlayerGuideProgress();

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() async {
        if (OnboardingGuideManager.instance.isGuideActive) {
          await OnboardingGuideManager.instance.controller.skip();
        }
        await tester.binding.setSurfaceSize(null);
      });

      await tester.pumpWidget(const XiangYueApp(enableAutoOnboarding: true));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));

      Future<void> tapNext({bool crossSurface = false}) async {
        await tester.tap(find.byKey(const ValueKey('spotlight_next_btn')));
        if (crossSurface) {
          // 第 1 帧启动 Ticker，第 2 帧完成 240ms 抽屉动画，第 3 帧触发 postFrameCallback，第 4 帧刷新 Overlay
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 280));
          await tester.pump(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        } else {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
        }
      }

      // 首次进入应自动展示第 1 步引导（播放暂停 + 环形进度拖拽）
      expect(find.byKey(const ValueKey('spotlight_guide_overlay')), findsOneWidget);
      expect(find.text('播放暂停与环形进度拖拽'), findsOneWidget);

      // 第 2 步：右侧滑调音台热区（与左侧同高同宽）
      await tapNext();
      expect(find.text('右侧滑调音台与音质切换'), findsOneWidget);
      final rightDrawerRect = OnboardingGuideManager.instance.controller.currentGeometries.first.rect;

      // 第 3 步：跨表面自动展开专业音效调音台抽屉
      await tapNext(crossSurface: true);
      expect(find.byKey(const ValueKey('audio_fx_side_drawer')), findsOneWidget);
      expect(find.text('母带总控台与原声 A/B 对比'), findsOneWidget);

      // 第 4 步：毒声预设分类 → 第 5 步：10/20 段均衡器竖条精调
      await tapNext();
      expect(find.text('24 套大师级毒声预设分类'), findsOneWidget);
      await tapNext();
      expect(find.text('10/20 段图形均衡器竖条精调'), findsOneWidget);
      expect(find.textContaining('按住曲线下的竖条上下滑动调节'), findsOneWidget);

      // 第 6 步：自动收回调音台并回到主界面左侧滑沉浸抽屉热区（校验左右对称）
      await tapNext(crossSurface: true);
      expect(find.text('左侧滑沉浸抽屉与听歌模式'), findsOneWidget);
      final leftDrawerRect = OnboardingGuideManager.instance.controller.currentGeometries.first.rect;
      expect(leftDrawerRect.width, closeTo(rightDrawerRect.width, 0.5));
      expect(leftDrawerRect.height, closeTo(rightDrawerRect.height, 0.5));
      expect(leftDrawerRect.top, closeTo(rightDrawerRect.top, 0.5));

      // 第 7 步：跨表面自动展开沉浸侧滑抽屉
      await tapNext(crossSurface: true);
      expect(find.byKey(const ValueKey('immersion_side_drawer')), findsOneWidget);
      expect(find.text('沉浸流与分类探索切换'), findsOneWidget);

      // 第 8 步：6 大模式矩阵 → 第 9 步：光盘播停与弧线左滑不推
      await tapNext();
      expect(find.text('6 大沉浸听歌模式（2×3 矩阵）'), findsOneWidget);
      await tapNext();
      expect(find.text('光盘播停与弧线左滑不推'), findsOneWidget);
      expect(find.textContaining('点光盘中间图标播停'), findsOneWidget);

      // 第 10 步：自动收起沉浸抽屉回到歌词 → 第 11 步播放列表（单击/双击）
      await tapNext(crossSurface: true);
      expect(find.text('歌词长按滑动跳转'), findsOneWidget);
      await tapNext();
      expect(find.text('播放列表（单击/双击）与收藏'), findsOneWidget);
      expect(find.textContaining('双击进入发现推荐广场'), findsOneWidget);

      // 第 12 步：角落微笑区（单击搜歌 · 双击设置）
      await tapNext();
      expect(find.text('角落微笑区（单击搜歌 · 双击设置）'), findsOneWidget);
      expect(find.textContaining('单击全网搜歌 · 双击进入设置中心'), findsOneWidget);

      // 上一步 → 应回到第 11 步
      await tester.tap(find.byKey(const ValueKey('spotlight_prev_btn')));
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('播放列表（单击/双击）与收藏'), findsOneWidget);

      // 跳过 → 遮罩关闭、抽屉归位并持久化，二次启动不再自动弹出
      await tester.tap(find.byKey(const ValueKey('spotlight_skip_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('spotlight_guide_overlay')), findsNothing);

      final shouldShowAgain = await const GuideStorage().shouldShowGuide(
        guideId: 'player_first_use',
        currentVersion: 1,
      );
      expect(shouldShowAgain, isFalse);
    });
  });
}
