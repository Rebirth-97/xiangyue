import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  group('Idle auto-release / exit settings', () {
    test('PlayerSettings defaults, clamping, and JSON round-trip', () {
      final defaults = PlayerSettings();
      expect(defaults.idleAutoReleaseEnabled, isFalse);
      expect(defaults.idleAutoReleaseMinutes, 30);
      expect(defaults.idleAutoAction, IdleAutoAction.releaseBackground);

      final custom = PlayerSettings(
        idleAutoReleaseEnabled: true,
        idleAutoReleaseMinutes: 60,
        idleAutoAction: IdleAutoAction.exitApp,
      );
      final restored = PlayerSettings.fromJson(custom.toJson());
      expect(restored.idleAutoReleaseEnabled, isTrue);
      expect(restored.idleAutoReleaseMinutes, 60);
      expect(restored.idleAutoAction, IdleAutoAction.exitApp);

      final clampedLow = PlayerSettings.fromJson({
        'idleAutoReleaseEnabled': true,
        'idleAutoReleaseMinutes': 1,
        'idleAutoAction': 'unknown',
      });
      expect(clampedLow.idleAutoReleaseMinutes, 5);
      expect(clampedLow.idleAutoAction, IdleAutoAction.releaseBackground);

      final clampedHigh = PlayerSettings.fromJson({
        'idleAutoReleaseMinutes': 999,
      });
      expect(clampedHigh.idleAutoReleaseMinutes, 240);
    });

    testWidgets(
      'SettingsSheet toggles idle auto-release, switches action and duration',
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
                initialTab: 1,
                onSettingsChanged: () => changedCount++,
                onPlatformSongsImported: (_, _) => 0,
              ),
            ),
          ),
        );
        await tester.pump();

        final switchFinder = find.byKey(
          const ValueKey('settings_idle_auto_release_switch'),
        );
        await tester.scrollUntilVisible(
          switchFinder,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(switchFinder, findsOneWidget);
        expect(find.byKey(const ValueKey('settings_idle_minutes_30')), findsNothing);

        // 开启开关
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(settings.idleAutoReleaseEnabled, isTrue);
        expect(changedCount, 1);

        // 选择「释放后台并退出 App」
        final exitActionFinder = find.byKey(
          const ValueKey('settings_idle_action_exitApp'),
        );
        await tester.scrollUntilVisible(
          exitActionFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(exitActionFinder);
        await tester.pumpAndSettle();
        expect(settings.idleAutoAction, IdleAutoAction.exitApp);
        expect(changedCount, 2);

        // 选择 60 分钟（1小时）
        final min60Finder = find.byKey(
          const ValueKey('settings_idle_minutes_60'),
        );
        await tester.scrollUntilVisible(
          min60Finder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(min60Finder);
        await tester.pumpAndSettle();
        expect(settings.idleAutoReleaseMinutes, 60);
        expect(changedCount, 3);
      },
    );
  });
}
