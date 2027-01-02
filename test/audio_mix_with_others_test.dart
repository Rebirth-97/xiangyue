import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  group('AudioEngineConfig allowMixWithOthers', () {
    test('defaults to true and survives JSON round-trip', () {
      final defaults = AudioEngineConfig();
      expect(defaults.allowMixWithOthers, isTrue);
      expect(defaults.replayGainEnabled, isTrue);
      expect(defaults.skipSilenceEnabled, isTrue);

      final disabled = AudioEngineConfig(
        allowMixWithOthers: false,
        replayGainEnabled: false,
        skipSilenceEnabled: false,
      );
      final restored = AudioEngineConfig.fromJson(disabled.toJson());
      expect(restored.allowMixWithOthers, isFalse);
      expect(restored.replayGainEnabled, isFalse);
      expect(restored.skipSilenceEnabled, isFalse);

      final missingKey = AudioEngineConfig.fromJson(const <String, dynamic>{});
      expect(missingKey.allowMixWithOthers, isTrue);
      expect(missingKey.replayGainEnabled, isTrue);
      expect(missingKey.skipSilenceEnabled, isTrue);
    });

    testWidgets(
      'SettingsSheet toggles allowMixWithOthers and notifies listener',
      (WidgetTester tester) async {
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

        final switchFinder = find.byKey(
          const ValueKey('allow_mix_with_others_switch'),
        );
        await tester.scrollUntilVisible(
          switchFinder,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(switchFinder, findsOneWidget);
        expect(settings.audio.allowMixWithOthers, isTrue);

        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(settings.audio.allowMixWithOthers, isFalse);
        expect(changedCount, 1);

        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(settings.audio.allowMixWithOthers, isTrue);
        expect(changedCount, 2);
      },
    );
  });
}
