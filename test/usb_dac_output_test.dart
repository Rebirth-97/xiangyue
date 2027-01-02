import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/usb_dac_service.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  group('USB DAC exclusive output config & planner', () {
    test('AudioEngineConfig USB DAC fields default and round-trip JSON', () {
      final defaults = AudioEngineConfig();
      expect(defaults.usbDacDirectMode, isTrue);
      expect(defaults.usbDacBypassDsp, isTrue);
      expect(defaults.usbDacAutoPauseOnUnplug, isTrue);
      expect(defaults.preferredUsbDacId, isNull);

      final custom = AudioEngineConfig(
        usbDacDirectMode: true,
        usbDacBypassDsp: false,
        usbDacAutoPauseOnUnplug: false,
        preferredUsbDacId: 'usb_1234_5678_9',
      );
      final restored = AudioEngineConfig.fromJson(custom.toJson());
      expect(restored.usbDacDirectMode, isTrue);
      expect(restored.usbDacBypassDsp, isFalse);
      expect(restored.usbDacAutoPauseOnUnplug, isFalse);
      expect(restored.preferredUsbDacId, 'usb_1234_5678_9');

      final legacy = AudioEngineConfig.fromJson(const <String, dynamic>{});
      expect(legacy.usbDacDirectMode, isTrue);
      expect(legacy.usbDacBypassDsp, isTrue);
      expect(legacy.usbDacAutoPauseOnUnplug, isTrue);
      expect(legacy.preferredUsbDacId, isNull);
    });

    test('UsbDacFormatPlanner resolves adaptive and fixed sample rates', () {
      const supported = [44100, 48000, 96000, 192000];
      expect(
        UsbDacFormatPlanner.resolveTargetSampleRate(
          mode: OutputSampleRateMode.adaptive,
          supportedRates: supported,
          trackSampleRate: 44100,
        ),
        44100,
      );
      expect(
        UsbDacFormatPlanner.resolveTargetSampleRate(
          mode: OutputSampleRateMode.adaptive,
          supportedRates: supported,
          trackSampleRate: 88200,
        ),
        96000,
      );
      expect(
        UsbDacFormatPlanner.resolveTargetSampleRate(
          mode: OutputSampleRateMode.hz192,
          supportedRates: supported,
          trackSampleRate: 44100,
        ),
        192000,
      );
      expect(
        UsbDacFormatPlanner.resolveTargetSampleRate(
          mode: OutputSampleRateMode.hz192,
          supportedRates: const [48000, 96000],
        ),
        96000,
      );
      expect(UsbDacFormatPlanner.formatSampleRate(44100), '44.1 kHz');
      expect(UsbDacFormatPlanner.formatSampleRate(192000), '192 kHz');
    });

    test('UsbDacStatus.fromMap parses Bit-Perfect device snapshot cleanly', () {
      final status = UsbDacStatus.fromMap({
        'event': 'usb_dac_attached',
        'apiLevel': 35,
        'supportsAndroidBitPerfect': true,
        'enabled': true,
        'bypassDsp': true,
        'sampleRateMode': 'adaptive',
        'hasConnectedDac': true,
        'bitPerfectActive': true,
        'activeMode': 'bit_perfect',
        'activeSampleRate': 96000,
        'activeBitDepth': 24,
        'statusMessage': '已锁定 Android Bit-Perfect 独占直通 · 96 kHz / 24-bit',
        'activeDevice': {
          'id': 'usb_1046_2048_12',
          'audioDeviceId': 12,
          'productName': 'FiiO KA13',
          'deviceTypeLabel': 'USB-C 解码耳放 / 耳机',
          'vendorId': 0x2972,
          'productId': 0x0085,
          'usbDeviceId': 1002,
          'hasUsbPermission': true,
          'uacVersion': 'UAC 2.0',
          'supportedSampleRates': [44100, 48000, 96000, 192000],
          'supportedBitDepths': [16, 24, 32],
          'supportsBitPerfect': true,
        },
        'devices': [
          {
            'id': 'usb_1046_2048_12',
            'audioDeviceId': 12,
            'productName': 'FiiO KA13',
            'deviceTypeLabel': 'USB-C 解码耳放 / 耳机',
            'vendorId': 0x2972,
            'productId': 0x0085,
            'usbDeviceId': 1002,
            'hasUsbPermission': true,
            'uacVersion': 'UAC 2.0',
            'supportedSampleRates': [44100, 48000, 96000, 192000],
            'supportedBitDepths': [16, 24, 32],
            'supportsBitPerfect': true,
          },
        ],
      });

      expect(status.hasConnectedDac, isTrue);
      expect(status.isExclusiveOutputActive, isTrue);
      expect(status.modeBadgeLabel, 'Bit-Perfect 独占');
      expect(status.activeDevice?.productName, 'FiiO KA13');
      expect(status.activeDevice?.vidPidHex, '2972:0085');
      expect(status.activeDevice?.maxSampleRate, 192000);
      expect(status.activeDevice?.maxBitDepth, 32);
    });

    testWidgets(
      'SettingsSheet displays USB DAC status card and toggles sub-options',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1242, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        UsbDacService.instance.status.value = const UsbDacStatus(
          apiLevel: 35,
          supportsAndroidBitPerfect: true,
          enabled: true,
          bypassDsp: true,
          hasConnectedDac: true,
          bitPerfectActive: true,
          activeMode: 'bit_perfect',
          activeSampleRate: 96000,
          activeBitDepth: 24,
          statusMessage: '已锁定 Android Bit-Perfect 独占直通 · 96 kHz / 24-bit',
          activeDevice: UsbDacDeviceInfo(
            id: 'usb_test_1',
            audioDeviceId: 10,
            productName: 'Moondrop Dawn Pro',
            deviceTypeLabel: 'USB-C 解码耳放 / 耳机',
            vendorId: 0x2FC6,
            productId: 0xF001,
            usbDeviceId: 101,
            hasUsbPermission: true,
            uacVersion: 'UAC 2.0',
            supportedSampleRates: [44100, 48000, 96000, 192000],
            supportedBitDepths: [16, 24, 32],
            supportsBitPerfect: true,
          ),
        );
        addTearDown(() {
          UsbDacService.instance.status.value = const UsbDacStatus();
        });

        final settings = PlayerSettings();
        int changedCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: Scaffold(
              body: SettingsSheet(
                settings: settings,
                currentSong: null,
                initialTab: 2,
                initialAudioLyricsSubTab: 0,
                onSettingsChanged: () => changedCount++,
                onPlatformSongsImported: (_, _) => 0,
              ),
            ),
          ),
        );
        await tester.pump();

        final mainSwitch = find.byKey(
          const ValueKey('usb_dac_direct_mode_switch'),
        );
        await tester.scrollUntilVisible(
          mainSwitch,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(mainSwitch, findsOneWidget);
        expect(find.text('Moondrop Dawn Pro'), findsOneWidget);
        expect(find.text('Bit-Perfect 独占'), findsOneWidget);

        final bypassSwitch = find.byKey(
          const ValueKey('usb_dac_bypass_dsp_switch'),
        );
        await tester.scrollUntilVisible(
          bypassSwitch,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(bypassSwitch, findsOneWidget);
        await tester.tap(bypassSwitch);
        await tester.pumpAndSettle();
        expect(settings.audio.usbDacBypassDsp, isFalse);
        expect(changedCount, 1);

        final autoPauseSwitch = find.byKey(
          const ValueKey('usb_dac_auto_pause_switch'),
        );
        await tester.tap(autoPauseSwitch);
        await tester.pumpAndSettle();
        expect(settings.audio.usbDacAutoPauseOnUnplug, isFalse);
        expect(changedCount, 2);
      },
    );
  });
}
