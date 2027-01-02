import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/root_audio_tuner_models.dart';
import 'package:xiangyue_music/widgets/audio_fx_panel.dart';

void main() {
  group('RootAudioTuner 诊断解析、冲突识别与 Systemless 模块测试', () {
    test('parseAudioFlingerDump 精确识别 MIXER 48kHz 与 DIRECT 192kHz 母带输出', () {
      const mixerDump = '''
Output thread 0xb400007a12, name AudioOut_D, tid 1234, type 0 (MIXER):
  Sample rate: 48000 Hz
  HAL format: 0x5 (AUDIO_FORMAT_PCM_FLOAT)
''';
      final m = RootAudioDumpParser.parseAudioFlingerDump(mixerDump);
      expect(m.sampleRateHz, 48000);
      expect(m.threadType, 'MIXER');
      expect(m.isDirect, isFalse);

      const directDump = '''
Output thread 0xb400007a99, name AudioOut_25, tid 5678, type 1 (DIRECT):
  Sample rate: 192000 Hz
  HAL format: PCM_24_BIT_PACKED
''';
      final d = RootAudioDumpParser.parseAudioFlingerDump(directDump);
      expect(d.sampleRateHz, 192000);
      expect(d.format, 'PCM_24_BIT_PACKED');
      expect(d.threadType, 'DIRECT');
      expect(d.isDirect, isTrue);
    });

    test('parseBluetoothA2dpDump 识别 LDAC 990kbps 锁定、ABR 与 LHDC', () {
      const ldacAbrDump = '''
mCurrentCodecConfig: {codecName:LDAC, mCodecType:4, mCodecSpecific1:1003}
''';
      final abr = RootAudioDumpParser.parseBluetoothA2dpDump(ldacAbrDump);
      expect(abr.codec, 'LDAC');
      expect(abr.locked990, isFalse);
      expect(abr.ldacMode, 'ABR 自适应码率');

      final locked = RootAudioDumpParser.parseBluetoothA2dpDump(
        ldacAbrDump,
        ldacProp: '990',
      );
      expect(locked.codec, 'LDAC');
      expect(locked.locked990, isTrue);
      expect(locked.ldacMode, '990kbps 音质优先');

      const lhdcDump = 'mCurrentCodecConfig: {codecName:LHDC V5, mCodecType:8}';
      final lhdc = RootAudioDumpParser.parseBluetoothA2dpDump(lhdcDump);
      expect(lhdc.codec, 'LHDC');
    });

    test('detectSystemFxConflicts 检测 Dolby / Xiaomi Sound / Dirac / Harman / V4A 节点', () {
      const af = 'Effect chain 0: Dolby Atmos DAP, MiSound Enhancer';
      const xml = '<effect name="dirac" library="libdirac.so"/><effect name="harman_eq"/>';
      final conflicts = RootAudioDumpParser.detectSystemFxConflicts(af, xml);
      expect(conflicts, containsAll([
        'Dolby Atmos',
        'Xiaomi Sound / MiSound',
        'Dirac Audio',
        'Harman Kardon',
      ]));
    });

    test('buildSystemlessModuleFiles 生成完整三件套且内置 audioserver 防无声看门狗', () {
      final files = RootAudioDumpParser.buildSystemlessModuleFiles(
        lockLdac990: true,
      );
      expect(files['module.prop'], contains('id=xiangyue_audio_tuner'));
      expect(files['system.prop'], contains('persist.bluetooth.ldac.bitrate=990'));
      expect(files['service.sh'], contains('pidof audioserver'));
      expect(files['service.sh'], contains('disable'));
    });

    testWidgets('AudioFxPanel 可打开 Root 系统级声学实验室弹窗并完整渲染 4 大诊断区', (tester) async {
      final fx = AudioFxConfig();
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

      final rootBtn = find.byKey(const ValueKey('audio_fx_root_lab_btn'));
      expect(rootBtn, findsOneWidget);
      await tester.tap(rootBtn);
      await tester.pumpAndSettle();

      expect(find.text('Root 系统级声学实验室'), findsOneWidget);
      expect(find.text('1. AudioFlinger 实时链路诊断'), findsOneWidget);
      expect(find.text('2. 原厂系统音效冲突治理'), findsOneWidget);
      expect(find.text('3. 蓝牙 LDAC 990kbps 锁定'), findsOneWidget);
      expect(find.text('4. 音频线程加速 & Systemless 安全模块'), findsOneWidget);
      expect(find.byKey(const ValueKey('root_audio_ldac_lock_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('root_audio_fx_bypass_btn')), findsOneWidget);
    });
  });
}
