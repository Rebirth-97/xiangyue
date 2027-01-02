import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/audio_fx_service_io.dart';
import 'package:xiangyue_music/widgets/audio_fx_panel.dart';

void main() {
  tearDown(() async {
    while (AudioFxService.instance.isNativeMetersActive) {
      await AudioFxService.instance.releaseNativeMeters();
    }
    AudioFxService.instance.nativeMeters.value = const NativeDspMetersSnapshot();
  });

  group('NativeDspEngine 实时 True Peak 电平表与相位相关性指示条测试', () {
    test('NativeDspMetersSnapshot.fromMap 正确解析并限幅全部计量字段', () {
      final snap = NativeDspMetersSnapshot.fromMap({
        'libraryLoaded': true,
        'engineReady': true,
        'irLoaded': true,
        'irTaps': 2048,
        'peakLDb': -3.2,
        'peakRDb': -2.8,
        'truePeakDbtp': -1.4,
        'shortTermLufs': -14.1,
        'stereoCorrelation': 0.86,
        'limiterGrDb': -1.2,
      });
      expect(snap.libraryLoaded, isTrue);
      expect(snap.engineReady, isTrue);
      expect(snap.irLoaded, isTrue);
      expect(snap.irTaps, 2048);
      expect(snap.peakLDb, closeTo(-3.2, 0.01));
      expect(snap.peakRDb, closeTo(-2.8, 0.01));
      expect(snap.truePeakDbtp, closeTo(-1.4, 0.01));
      expect(snap.shortTermLufs, closeTo(-14.1, 0.01));
      expect(snap.stereoCorrelation, closeTo(0.86, 0.01));
      expect(snap.limiterGrDb, closeTo(-1.2, 0.01));
    });

    testWidgets('AudioFxPanel 顶部实时响应 True Peak、LUFS、Limiter GR 与相位相关性状态', (
      tester,
    ) async {
      final fx = AudioFxConfig()..enabled = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AudioFxPanel(
                fx: fx,
                accentColor: const Color(0xFF00C83C),
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(AudioFxService.instance.isNativeMetersActive, isTrue);
      expect(find.byKey(const ValueKey('audio_fx_meters_bar')), findsOneWidget);
      expect(find.text('-∞ dBTP'), findsOneWidget);

      // 模拟正常同相立体声信号
      AudioFxService.instance.nativeMeters.value = const NativeDspMetersSnapshot(
        libraryLoaded: true,
        engineReady: true,
        peakLDb: -4.0,
        peakRDb: -3.5,
        truePeakDbtp: -1.8,
        shortTermLufs: -14.3,
        stereoCorrelation: 0.82,
        limiterGrDb: 0.0,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('-1.8 dBTP'), findsOneWidget);
      expect(find.text('-14.3 LUFS'), findsOneWidget);
      expect(find.text('+0.82 同相'), findsOneWidget);
      expect(find.byKey(const ValueKey('audio_fx_limiter_gr_text')), findsNothing);

      // 模拟削波 + 反相预警 + Limiter 压限介入
      AudioFxService.instance.nativeMeters.value = const NativeDspMetersSnapshot(
        libraryLoaded: true,
        engineReady: true,
        peakLDb: 0.0,
        peakRDb: -0.2,
        truePeakDbtp: 0.2,
        shortTermLufs: -8.5,
        stereoCorrelation: -0.45,
        limiterGrDb: -2.4,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('+0.2 dBTP'), findsOneWidget);
      expect(find.text('-0.45 反相预警'), findsOneWidget);
      expect(find.text('GR -2.4dB'), findsOneWidget);
    });

    testWidgets('侧滑抽屉未展开(metersActive=false)时自动停止数据订阅与动画，滑出后再恢复展示', (
      tester,
    ) async {
      final fx = AudioFxConfig()..enabled = true;
      Widget buildHost({required bool active}) {
        return MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AudioFxPanel(
                fx: fx,
                accentColor: const Color(0xFF00C83C),
                metersActive: active,
                onChanged: () {},
              ),
            ),
          ),
        );
      }

      // 1. 初始未侧滑展开：不订阅原生计量，即便底层有快照变动 UI 也保持静默停止动画
      await tester.pumpWidget(buildHost(active: false));
      await tester.pump();
      expect(AudioFxService.instance.isNativeMetersActive, isFalse);

      AudioFxService.instance.nativeMeters.value = const NativeDspMetersSnapshot(
        libraryLoaded: true,
        engineReady: true,
        peakLDb: -2.0,
        peakRDb: -2.0,
        truePeakDbtp: -1.1,
        shortTermLufs: -12.0,
        stereoCorrelation: 0.90,
      );
      await tester.pump();
      expect(find.text('-∞ dBTP'), findsOneWidget);
      expect(find.text('-1.1 dBTP'), findsNothing);

      // 2. 侧滑抽屉滑出展开：激活原生计量并恢复实时动画与数据展示
      await tester.pumpWidget(buildHost(active: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(AudioFxService.instance.isNativeMetersActive, isTrue);
      expect(find.text('-1.1 dBTP'), findsOneWidget);

      // 3. 侧滑抽屉收起：自动释放底层计量、重置快照并停止动画
      await tester.pumpWidget(buildHost(active: false));
      await tester.pump();
      expect(AudioFxService.instance.isNativeMetersActive, isFalse);
      expect(find.text('-∞ dBTP'), findsOneWidget);
      expect(AudioFxService.instance.nativeMeters.value.truePeakDbtp, closeTo(-96.0, 0.01));
    });
  });
}
