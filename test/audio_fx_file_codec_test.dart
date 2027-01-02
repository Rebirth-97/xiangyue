import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/audio_fx_file_codec.dart';
import 'package:xiangyue_music/widgets/audio_fx_panel.dart';

/// 构造标准 16-bit 立体声 WAV 脉冲响应卷积核字节（用于单元测试 Goertzel 频谱 + 尾音混响 + 立体声宽提取）
Uint8List _buildTestImpulseWav({
  int sampleRate = 48000,
  int frames = 4096,
  bool stereoWide = true,
  bool withReverbTail = true,
}) {
  const numChannels = 2;
  const bitsPerSample = 16;
  final dataSize = frames * numChannels * (bitsPerSample ~/ 8);
  final bytes = Uint8List(44 + dataSize);
  final bd = ByteData.sublistView(bytes);

  void writeStr(int offset, String s) {
    for (int i = 0; i < s.length; i++) {
      bytes[offset + i] = s.codeUnitAt(i);
    }
  }

  writeStr(0, 'RIFF');
  bd.setUint32(4, 36 + dataSize, Endian.little);
  writeStr(8, 'WAVE');
  writeStr(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, numChannels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * numChannels * 2, Endian.little);
  bd.setUint16(32, numChannels * 2, Endian.little);
  bd.setUint16(34, bitsPerSample, Endian.little);
  writeStr(36, 'data');
  bd.setUint32(40, dataSize, Endian.little);

  for (int f = 0; f < frames; f++) {
    final t = f / sampleRate;
    final env = withReverbTail ? math.exp(-t * 18.0) : math.exp(-t * 220.0);
    double l = (f == 0 ? 0.65 : 0.0) +
        0.22 * env * math.sin(2 * math.pi * 63 * t) +
        0.12 * env * math.sin(2 * math.pi * 1000 * t);
    double r = stereoWide
        ? ((f == 12 ? 0.60 : 0.0) +
            0.22 * env * math.cos(2 * math.pi * 63 * t) -
            0.12 * env * math.sin(2 * math.pi * 1000 * t))
        : l;
    final sL = (l.clamp(-1.0, 1.0) * 32767).round();
    final sR = (r.clamp(-1.0, 1.0) * 32767).round();
    bd.setInt16(44 + f * 4, sL, Endian.little);
    bd.setInt16(44 + f * 4 + 2, sR, Endian.little);
  }
  return bytes;
}

void main() {
  group('AudioFxFileCodec 专业效果文件与品牌声学兼容测试', () {
    test('内置柏林之声 / 蝰蛇 V4A / 杜比全景声 / 哈曼卡顿预设完整存在且处于零削波安全余量', () {
      for (final id in const [
        'burmester_3d',
        'viper_clarity',
        'dolby_atmos',
        'harman_kardon',
      ]) {
        final preset = AudioFxPresets.byId(id);
        expect(preset, isNotNull, reason: '缺少内置品牌预设 $id');
        expect(preset!.fineBandGains20?.length, 20);
        final fx = AudioFxConfig()..applyPreset(preset);
        expect(fx.enabled, isTrue);
        expect(fx.useFine20Bands, isTrue);
        expect(fx.estimateNetSafetyCeilingDb(), lessThanOrEqualTo(-0.35));
      }
    });

    test('解析 AutoEQ Parametric EQ (.txt) 精确映射 20 段频响与 Preamp', () {
      const sampleAutoEq = '''
Preamp: -5.4 dB
Filter 1: ON LSC Fc 105 Hz Gain 4.5 dB Q 0.70
Filter 2: ON PK Fc 1000 Hz Gain -2.5 dB Q 1.40
Filter 3: ON HSC Fc 10000 Hz Gain 3.0 dB Q 0.70
''';
      final res = AudioFxFileCodec.importFromText(
        sampleAutoEq,
        fileName: 'Sony_WF1000XM5_AutoEQ.txt',
      );
      expect(res.ok, isTrue);
      expect(res.format, AudioFxFileFormat.autoEqParametric);
      expect(res.preset, isNotNull);
      expect(res.preset!.preAmpDb, closeTo(-5.4, 0.1));
      expect(res.preset!.fineBandGains20[1], greaterThan(2.5));
      expect(res.preset!.fineBandGains20[8], lessThan(-1.5));
      expect(res.preset!.fineBandGains20[18], greaterThan(1.5));
    });

    test('解析 AutoEQ GraphicEQ (.txt) 对数插值重采样至 20 段', () {
      const sampleGraphic =
          'GraphicEQ: 20 3.0; 63 2.0; 250 -1.5; 1000 0.0; 4000 2.5; 16000 4.0';
      final res = AudioFxFileCodec.importFromText(
        sampleGraphic,
        fileName: 'Harman_Target.txt',
      );
      expect(res.ok, isTrue);
      expect(res.format, AudioFxFileFormat.autoEqGraphic);
      expect(res.preset!.fineBandGains20[2], closeTo(2.0, 0.2));
      expect(res.preset!.fineBandGains20[5], closeTo(-1.5, 0.2));
      expect(res.preset!.fineBandGains20[8], closeTo(0.0, 0.2));
    });

    test('解析蝰蛇 ViPER-DDC (.vdc) 双二阶滤波器系数并求解幅频响应', () {
      const vdc = 'SR_48000:1.5,0.0,0.0,0.0,0.0\nSR_44100:1.5,0.0,0.0,0.0,0.0';
      final res = AudioFxFileCodec.importFromText(
        vdc,
        fileName: 'Burmester_Car_DDC.vdc',
      );
      expect(res.ok, isTrue);
      expect(res.format, AudioFxFileFormat.viperVdc);
      expect(res.preset!.fineBandGains20[8], closeTo(3.5, 0.2));
    });

    test('解析二进制 .irs / .wav 脉冲响应卷积核提取 20 段频谱、混响与声场宽度', () {
      final wavBytes = _buildTestImpulseWav(
        stereoWide: true,
        withReverbTail: true,
      );
      final res = AudioFxFileCodec.importFromBytes(
        wavBytes,
        fileName: 'Burmester_3D_Hall.irs',
      );
      expect(res.ok, isTrue);
      expect(res.format, AudioFxFileFormat.impulseResponseWav);
      expect(res.preset, isNotNull);
      expect(res.preset!.fineBandGains20.length, 20);
      expect(res.preset!.virtualizer, greaterThan(100));
      expect(res.preset!.reverbPreset, isNot(ReverbRoomPreset.off));
    });

    test('.xyfx 音效包完整往返导出与导入无损一致', () {
      final src = AudioFxConfig()
        ..applyPreset(AudioFxPresets.byId('burmester_3d')!)
        ..acousticProfile = HeadphoneAcousticProfile.harmanIem
        ..preAmpDb = -1.5
        ..limiterThresholdDb = -4.0
        ..channelBalance = 0.25
        ..playbackSpeed = 1.15
        ..pitchSemitones = 1.0;
      final exported = AudioFxFileCodec.exportXyfxJson(src, customName: '我的柏林特调');
      final res = AudioFxFileCodec.importFromText(exported, fileName: 'my.xyfx');
      expect(res.ok, isTrue);
      expect(res.format, AudioFxFileFormat.xiangYueXyfx);
      expect(res.presetName, '我的柏林特调');
      expect(res.preset!.bassBoost, src.bassBoost);
      expect(res.preset!.virtualizer, src.virtualizer);
      expect(res.preset!.reverbPreset, src.reverbPreset);
      expect(res.preset!.acousticProfile, HeadphoneAcousticProfile.harmanIem);
      expect(res.preset!.preAmpDb, closeTo(-1.5, 0.05));
      expect(res.preset!.limiterThresholdDb, closeTo(-4.0, 0.05));
      expect(res.preset!.channelBalance, closeTo(0.25, 0.02));
      expect(res.preset!.playbackSpeed, closeTo(1.15, 0.02));
      expect(res.preset!.pitchSemitones, closeTo(1.0, 0.05));
    });

    testWidgets('AudioFxPanel 效果文件按钮可打开弹窗并粘贴导入 AutoEQ 曲线', (tester) async {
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

      final fileBtn = find.byKey(const ValueKey('audio_fx_file_import_btn'));
      expect(fileBtn, findsOneWidget);
      await tester.tap(fileBtn);
      await tester.pumpAndSettle();

      expect(find.text('专业效果文件与品牌声学兼容'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('audio_fx_file_paste_input')),
        'Preamp: -2.0 dB\nFilter 1: ON PK Fc 63 Hz Gain 4.0 dB Q 1.0',
      );
      await tester.tap(find.byKey(const ValueKey('audio_fx_file_paste_apply_btn')));
      await tester.pumpAndSettle();

      expect(fx.enabled, isTrue);
      expect(fx.useFine20Bands, isTrue);
      expect(fx.fineBandGains20[2], greaterThan(3.0));
      expect(fx.customPresets.isNotEmpty, isTrue);
    });
  });
}
