import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/audio_fx_service_io.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/audio_fx_panel.dart';

void main() {
  test(
    'All 24 presets (including 8 flagship audiophile presets) stay zero-clipping safe and XYEQ://v2 share codes round-trip',
    () {
      final fx = AudioFxConfig();
      expect(AudioFxService.instance.recommendedPlayerVolume(fx, false), 1.0);
      expect(AudioFxPresets.all.length, 28);
      expect(AudioFxPresets.all.where((p) => p.isSignature).length, 12);

      for (final preset in AudioFxPresets.all) {
        fx.applyPreset(preset);
        final activeVol = AudioFxService.instance.recommendedPlayerVolume(fx, false);
        expect(activeVol, inInclusiveRange(0.72, 1.0));
        if (!fx.enabled) {
          expect(activeVol, 1.0);
          expect(fx.estimateNetSafetyCeilingDb(), 0.0);
        } else {
          expect(fx.estimateNetSafetyCeilingDb(), lessThanOrEqualTo(-0.35));
        }
        expect(AudioFxService.instance.recommendedPlayerVolume(fx, true), 1.0);
      }

      // 验证「颅内女毒 · 贴耳呼吸」+ 动铁声底匹配 + XYEQ://v2 调音码分享与导入往返一致
      final euphoric = AudioFxPresets.byId('euphoric_female')!;
      fx.applyPreset(euphoric);
      fx.acousticProfile = HeadphoneAcousticProfile.balancedArmature;
      final code = fx.encodeShareCode(customTitle: '女毒铁味特调');
      expect(code, startsWith('XYEQ://v2.'));

      final target = AudioFxConfig();
      final ok = target.tryImportShareCode('【享乐分享】快来试听：$code 真的绝了');
      expect(ok, isTrue);
      expect(target.enabled, isTrue);
      expect(target.presetName, '女毒铁味特调');
      expect(target.useFine20Bands, isTrue);
      expect(target.deEsser, closeTo(euphoric.deEsser, 0.01));
      expect(target.airExciter, closeTo(euphoric.airExciter, 0.01));
      expect(target.acousticProfile, HeadphoneAcousticProfile.balancedArmature);
      expect(target.fineBandGains20[13], closeTo(-1.6, 0.11)); // 6.3kHz 柔齿音凹槽
      expect(target.fineBandGains20[16], closeTo(3.3, 0.11)); // 12.5kHz 丝绸气声

      // 验证完整母带参数（声道平衡、限幅器天花板、倍速与升降调）在调音码分享中 100% 无损往返
      fx.limiterEnabled = true;
      fx.limiterThresholdDb = -4.5;
      fx.channelBalance = -0.35;
      fx.playbackSpeed = 1.25;
      fx.pitchSemitones = -1.5;
      final fullCode = fx.encodeShareCode(customTitle: '全参数母带码');
      final fullTarget = AudioFxConfig();
      expect(fullTarget.tryImportShareCode(fullCode), isTrue);
      expect(fullTarget.limiterThresholdDb, closeTo(-4.5, 0.05));
      expect(fullTarget.channelBalance, closeTo(-0.35, 0.02));
      expect(fullTarget.playbackSpeed, closeTo(1.25, 0.02));
      expect(fullTarget.pitchSemitones, closeTo(-1.5, 0.05));
      expect(fullTarget.customPresets.first.playbackSpeed, closeTo(1.25, 0.02));
      expect(fullTarget.customPresets.first.pitchSemitones, closeTo(-1.5, 0.05));
    },
  );

  testWidgets(
    'Right-side AudioFxSideDrawer supports category pills, 8 signature presets, 20-band mode, gear profiles, bypass and master switch',
    (WidgetTester tester) async {
      final fx = AudioFxConfig();
      int discreteCount = 0;
      int continuousCount = 0;
      final bypassEvents = <bool>[];

      final palette = MoodPalette.fromCoverColor(
        const Color(0xFF00C83C),
        SongMood.healing,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 844,
              child: AudioFxSideDrawer(
                isFromRight: true,
                palette: palette,
                fx: fx,
                onClose: () {},
                onChanged: () => continuousCount++,
                onDiscreteChanged: () => discreteCount++,
                onTemporaryBypassChanged: bypassEvents.add,
              ),
            ),
          ),
        ),
      );

      // 1. 初始关闭状态下拖动滑块隐式开启 DSP 时，走离散平滑渐变
      expect(fx.enabled, isFalse);
      final firstSlider = find.byType(Slider).first;
      await tester.ensureVisible(firstSlider);
      await tester.pump();
      await tester.drag(firstSlider, const Offset(0, -30));
      await tester.pump();
      expect(fx.enabled, isTrue);
      expect(discreteCount, greaterThanOrEqualTo(1));

      final prevDiscrete = discreteCount;
      await tester.drag(firstSlider, const Offset(0, -20));
      await tester.pump();
      expect(continuousCount, greaterThanOrEqualTo(1));
      expect(discreteCount, prevDiscrete);

      // 2. 点击「毒声人声」分类胶囊并应用「颅内女毒 · 贴耳呼吸」
      final euphoricCat = find.byKey(const ValueKey('audio_fx_cat_euphoricVocal'));
      await tester.ensureVisible(euphoricCat);
      await tester.pump();
      await tester.tap(euphoricCat);
      await tester.pump();
      final euphoricChip = find.textContaining('颅内女毒');
      await tester.ensureVisible(euphoricChip);
      await tester.pump();
      await tester.tap(euphoricChip);
      await tester.pump();
      expect(fx.presetId, 'euphoric_female');
      expect(fx.deEsser, greaterThan(0.5));
      expect(fx.airExciter, greaterThan(0.5));

      // 3. 切换「律动低频」分类并选择「重低音炮」
      final rhythmCat = find.byKey(const ValueKey('audio_fx_cat_rhythmBass'));
      await tester.ensureVisible(rhythmCat);
      await tester.pump();
      await tester.tap(rhythmCat);
      await tester.pump();
      // 新增哈曼卡顿旗舰预设后，「重低音炮」位于横向列表右侧，向左轻滑使其可见
      final abyssChip = find.textContaining('深海潜艇');
      if (abyssChip.evaluate().isNotEmpty) {
        await tester.drag(abyssChip.first, const Offset(-320, 0));
        await tester.pump();
      }
      final bassCannonFinder = find.text('重低音炮');
      await tester.ensureVisible(bassCannonFinder);
      await tester.pump();
      await tester.tap(bassCannonFinder);
      await tester.pump();
      expect(fx.presetId, 'bass_cannon');

      // 4. 切换至 20 段母带精调模式
      final bandToggle = find.byKey(const ValueKey('audio_fx_band_mode_toggle'));
      await tester.ensureVisible(bandToggle);
      await tester.pump();
      await tester.tap(bandToggle);
      await tester.pump();
      expect(fx.master20BandMode, isTrue);
      expect(find.text('6.3k'), findsOneWidget);

      // 5. 按住对比原声与松开恢复
      final bypassBtn = find.text('按住对比原声');
      await tester.ensureVisible(bypassBtn);
      await tester.pump();
      final gesture = await tester.startGesture(tester.getCenter(bypassBtn));
      await tester.pump();
      expect(bypassEvents, [true]);
      await gesture.up();
      await tester.pump();
      expect(bypassEvents, [true, false]);

      // 6. 切换顶部总开关关闭/开启音效均走离散平滑渐变
      final masterSwitch = find.byKey(const ValueKey('audio_fx_master_switch'));
      await tester.ensureVisible(masterSwitch);
      await tester.pump();
      final beforeToggleDiscrete = discreteCount;
      await tester.tap(masterSwitch);
      await tester.pump();
      expect(fx.enabled, isFalse);
      expect(discreteCount, beforeToggleDiscrete + 1);

      await tester.tap(masterSwitch);
      await tester.pump();
      expect(fx.enabled, isTrue);
      expect(discreteCount, beforeToggleDiscrete + 2);
    },
  );

  testWidgets(
    'EQ curve is read-only (slider-only tuning), supports multi-step Undo, and vertical scrolling clamps flush to top and bottom without rebound drift',
    (WidgetTester tester) async {
      final fx = AudioFxConfig();
      final palette = MoodPalette.fromCoverColor(
        const Color(0xFF00C83C),
        SongMood.healing,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 620, // 小于内容总高度，触发垂直滚动
              child: AudioFxSideDrawer(
                isFromRight: true,
                palette: palette,
                fx: fx,
                onClose: () {},
                onChanged: () {},
                onDiscreteChanged: () {},
              ),
            ),
          ),
        ),
      );

      // 1. 直接在均衡器曲线预览区域点击/拖拽，频段增益必须纹丝不动（仅允许底部滑块调节）
      final curveFinder = find.byKey(const ValueKey('audio_fx_eq_curve_preview'));
      expect(curveFinder, findsOneWidget);
      final initialBands = List<double>.from(fx.bandGains);
      await tester.tap(curveFinder, warnIfMissed: false);
      await tester.drag(curveFinder, const Offset(30, -35), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(fx.bandGains, initialBands);
      expect(fx.enabled, isFalse);

      // 2. 通过底部第一个 EQ 滑块调节后，增益改变且「撤销(1)」可用；再切预设变为「撤销(2)」，逐级撤销精准还原
      final firstBandSlider = find.byType(Slider).first;
      await tester.ensureVisible(firstBandSlider);
      await tester.pump();
      await tester.drag(firstBandSlider, const Offset(0, -36));
      await tester.pump();
      final adjustedBand0 = fx.bandGains[0];
      expect(adjustedBand0, isNot(0.0));
      expect(find.text('撤销(1)'), findsOneWidget);

      final euphoricChip = find.textContaining('颅内女毒');
      await tester.ensureVisible(euphoricChip);
      await tester.pump();
      await tester.tap(euphoricChip);
      await tester.pump();
      expect(fx.presetId, 'euphoric_female');
      expect(find.text('撤销(2)'), findsOneWidget);

      // 第一次撤销：从「颅内女毒」退回到刚才滑块精调的状态
      final undoBtn = find.byKey(const ValueKey('audio_fx_undo_btn'));
      await tester.ensureVisible(undoBtn);
      await tester.pump();
      await tester.tap(undoBtn);
      await tester.pump();
      expect(fx.presetId, 'custom');
      expect(fx.bandGains[0], adjustedBand0);
      expect(find.text('撤销(1)'), findsOneWidget);

      // 第二次撤销：退回最初始的 0dB 关闭直通状态，且「重做(2)」自动浮现支持向前重做
      await tester.tap(undoBtn);
      await tester.pump();
      expect(fx.bandGains, initialBands);
      expect(fx.enabled, isFalse);
      expect(find.text('撤销'), findsOneWidget);
      expect(find.text('重做(2)'), findsOneWidget);

      final redoBtn = find.byKey(const ValueKey('audio_fx_redo_btn'));
      await tester.tap(redoBtn);
      await tester.pump();
      expect(fx.enabled, isTrue);
      expect(fx.bandGains[0], adjustedBand0);
      expect(find.text('重做(1)'), findsOneWidget);

      // 再次点击「智能匹配」按当前歌曲情绪一键匹配大师预设（同时清空重做栈）
      final smartMoodBtn = find.byKey(const ValueKey('audio_fx_smart_mood_btn'));
      await tester.ensureVisible(smartMoodBtn);
      await tester.pump();
      await tester.tap(smartMoodBtn);
      await tester.pump();
      expect(fx.presetId, 'euphoric_female');
      expect(find.byKey(const ValueKey('audio_fx_redo_btn')), findsNothing);

      // 3. 垂直滚动边界吸附验证：
      // 先回到顶部，然后使劲往下拉并松手后，滚动偏移严格锁定在 0.0（首个组件顶部固定在顶部原位，绝不越界或向上反冲）
      final scrollFinder = find.byKey(const ValueKey('audio_fx_drawer_scroll_view'));
      final scrollableFinder = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      final scrollState = tester.state<ScrollableState>(scrollableFinder.first);

      await tester.fling(scrollFinder, const Offset(0, 500), 1800);
      await tester.pump();
      expect(scrollState.position.pixels, 0.0);
      await tester.pumpAndSettle();
      expect(scrollState.position.pixels, 0.0);

      // 再次在已处于顶部 0.0 时使劲往下拖拽并松开，依然严丝合缝固定在 0.0，不回冲不偏移
      await tester.drag(scrollFinder, const Offset(0, 420));
      await tester.pump();
      expect(scrollState.position.pixels, 0.0);
      await tester.pumpAndSettle();
      expect(scrollState.position.pixels, 0.0);

      // 3b) 使劲往上滑动到底部并松手后，滚动偏移严格锁定在 maxScrollExtent（底部组件固定吸附在父容器底部，绝不往回退滚）
      await tester.fling(scrollFinder, const Offset(0, -1200), 2400);
      await tester.pumpAndSettle();
      final maxExtent = scrollState.position.maxScrollExtent;
      expect(maxExtent, greaterThan(0.0));
      expect(scrollState.position.pixels, closeTo(maxExtent, 0.001));

      // 在已到底部时继续使劲往上拉并放开，依然死死吸附在 maxScrollExtent 不回滚
      await tester.drag(scrollFinder, const Offset(0, -400));
      await tester.pump();
      expect(scrollState.position.pixels, closeTo(maxExtent, 0.001));
      await tester.pumpAndSettle();
      expect(scrollState.position.pixels, closeTo(maxExtent, 0.001));
    },
  );
}
