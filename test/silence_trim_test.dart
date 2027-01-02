import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/silence_trim_service.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  group('SilenceTrimPlanner & AudioEngineConfig', () {
    test('computeLeadingSeekMs trims long intro silence while preserving configured gap', () {
      // 片头 6.0s 才出声，保留 1.5s -> 跳到 4.5s
      expect(
        SilenceTrimPlanner.computeLeadingSeekMs(
          firstSoundMs: 6000,
          gapSeconds: 1.5,
          durationMs: 210000,
        ),
        4500,
      );

      // 片头 1.6s 就出声，保留 1.5s（仅省 100ms < 250ms 阈值）-> 不跳
      expect(
        SilenceTrimPlanner.computeLeadingSeekMs(
          firstSoundMs: 1600,
          gapSeconds: 1.5,
          durationMs: 210000,
        ),
        0,
      );

      // 超过 15s 上限自动截断至 15s，避免极端纯静音曲目跳太远
      expect(
        SilenceTrimPlanner.computeLeadingSeekMs(
          firstSoundMs: 22000,
          gapSeconds: 1.5,
          durationMs: 240000,
        ),
        15000,
      );
    });

    test('shouldCutTrailingByScan triggers only after lastSoundMs + gapSeconds and ignores mid-track pauses', () {
      // 总长 200s，尾音在 185s 结束，保留 1.5s -> 186.5s 才切歌
      expect(
        SilenceTrimPlanner.shouldCutTrailingByScan(
          position: const Duration(milliseconds: 186000),
          duration: const Duration(seconds: 200),
          lastSoundMs: 185000,
          gapSeconds: 1.5,
        ),
        isFalse,
      );
      expect(
        SilenceTrimPlanner.shouldCutTrailingByScan(
          position: const Duration(milliseconds: 186600),
          duration: const Duration(seconds: 200),
          lastSoundMs: 185000,
          gapSeconds: 1.5,
        ),
        isTrue,
      );
      // 防止异常扫描把中段当成尾音误切（< 55% 总时长直接忽略）
      expect(
        SilenceTrimPlanner.shouldCutTrailingByScan(
          position: const Duration(seconds: 90),
          duration: const Duration(seconds: 200),
          lastSoundMs: 80000,
          gapSeconds: 1.5,
        ),
        isFalse,
      );
    });

    test('shouldCutTrailingByRealtime protects mid-song silence and triggers only in tail zone after audio detected', () {
      // 歌曲中段（50% 位置）即使连续静音 3s 也绝不误切
      expect(
        SilenceTrimPlanner.shouldCutTrailingByRealtime(
          position: const Duration(seconds: 100),
          duration: const Duration(seconds: 200),
          hasDetectedAudio: true,
          consecutiveSilenceMs: 3000,
          gapSeconds: 1.5,
        ),
        isFalse,
      );

      // 末尾区间但从未检测到有效音频（如加载缓冲中）-> 不切
      expect(
        SilenceTrimPlanner.shouldCutTrailingByRealtime(
          position: const Duration(seconds: 188),
          duration: const Duration(seconds: 200),
          hasDetectedAudio: false,
          consecutiveSilenceMs: 2000,
          gapSeconds: 1.5,
        ),
        isFalse,
      );

      // 末尾区间（剩余 12s <= 25s）且已出声，静音未满 1.5s -> 不切
      expect(
        SilenceTrimPlanner.shouldCutTrailingByRealtime(
          position: const Duration(seconds: 188),
          duration: const Duration(seconds: 200),
          hasDetectedAudio: true,
          consecutiveSilenceMs: 1200,
          gapSeconds: 1.5,
        ),
        isFalse,
      );

      // 末尾区间且已出声，连续静音 >= 1.5s -> 触发平滑淡出切歌
      expect(
        SilenceTrimPlanner.shouldCutTrailingByRealtime(
          position: const Duration(seconds: 188),
          duration: const Duration(seconds: 200),
          hasDetectedAudio: true,
          consecutiveSilenceMs: 1550,
          gapSeconds: 1.5,
        ),
        isTrue,
      );
    });

    test('AudioEngineConfig persists skipSilenceEnabled, silenceGapSeconds, and silenceThresholdDb with clamping', () {
      final legacy = AudioEngineConfig.fromJson(const {});
      expect(legacy.skipSilenceEnabled, isTrue);
      expect(legacy.silenceGapSeconds, 1.5);
      expect(legacy.silenceThresholdDb, -45);

      final custom = AudioEngineConfig(
        skipSilenceEnabled: true,
        silenceGapSeconds: 2.0,
        silenceThresholdDb: -38,
      );
      final restored = AudioEngineConfig.fromJson(custom.toJson());
      expect(restored.skipSilenceEnabled, isTrue);
      expect(restored.silenceGapSeconds, 2.0);
      expect(restored.silenceThresholdDb, -38);

      final clamped = AudioEngineConfig.fromJson(const {
        'skipSilenceEnabled': true,
        'silenceGapSeconds': 9.0,
        'silenceThresholdDb': -5,
      });
      expect(clamped.silenceGapSeconds, 3.0);
      expect(clamped.silenceThresholdDb, -25);
    });

    testWidgets('SettingsSheet audio tab toggles skipSilenceEnabled and shows gap slider + sensitivity chips', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1242, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = PlayerSettings();
      int changedCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: SettingsSheet(
              settings: settings,
              initialTab: 2,
              onSettingsChanged: () => changedCount++,
              onPlatformSongsImported: (_, _) => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('skip_silence_enabled_switch'));
      final gapSlider = find.byKey(const ValueKey('silence_gap_seconds_slider'));
      final chipAggressive = find.byKey(const ValueKey('silence_threshold_chip_-38'));

      await tester.ensureVisible(toggle);
      expect(toggle, findsOneWidget);
      expect(settings.audio.skipSilenceEnabled, isTrue);
      await tester.ensureVisible(gapSlider);
      expect(gapSlider, findsOneWidget);
      expect(find.text('1.5 秒'), findsOneWidget);

      // 关闭开关后收起间隔滑块
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.audio.skipSilenceEnabled, isFalse);
      expect(gapSlider, findsNothing);

      // 重新开启开关后展开 0.5-3.0s 保留间隔滑块和三档灵敏度
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.audio.skipSilenceEnabled, isTrue);
      expect(changedCount, greaterThanOrEqualTo(2));
      await tester.ensureVisible(gapSlider);
      expect(gapSlider, findsOneWidget);
      expect(find.text('1.5 秒'), findsOneWidget);

      await tester.ensureVisible(chipAggressive);
      await tester.tap(chipAggressive);
      await tester.pumpAndSettle();
      expect(settings.audio.silenceThresholdDb, -38);
    });
  });
}
