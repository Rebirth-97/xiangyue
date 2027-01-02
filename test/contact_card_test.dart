import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/gitee_service_models.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/widgets/settings_sheet.dart';

void main() {
  testWidgets('SettingsSheet feedback/update tab renders QQ contact and official QQ group entry', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1242, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        copiedText = args?['text']?.toString();
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final settings = PlayerSettings();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SettingsSheet(
            settings: settings,
            initialTab: 5, // 反馈更新
            onSettingsChanged: () {},
            onPlatformSongsImported: (_, _) => 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final qqText = find.byKey(const ValueKey('contact_qq_text'));
    final copyQqBtn = find.byKey(const ValueKey('copy_contact_qq_btn'));
    final joinGroupTile = find.byKey(const ValueKey('join_qq_group_tile'));

    await tester.ensureVisible(qqText);
    expect(qqText, findsOneWidget);
    expect(find.text('官方QQ群号：1129296280'), findsOneWidget);
    expect(find.text('复制群号'), findsOneWidget);
    expect(find.text('【享乐音乐官方交流群】'), findsOneWidget);
    expect(copyQqBtn, findsOneWidget);
    expect(joinGroupTile, findsOneWidget);

    // 点击「复制群号」
    await tester.ensureVisible(copyQqBtn);
    await tester.tap(copyQqBtn);
    await tester.pump();
    expect(copiedText, AppVersionMeta.contactQq);
    expect(find.text('已复制'), findsOneWidget);

    // 点击「【享乐音乐官方交流群】」在测试环境（非 Android）安全降级并复制加群链接
    await tester.ensureVisible(joinGroupTile);
    await tester.tap(joinGroupTile);
    await tester.pump();
    expect(copiedText, AppVersionMeta.qqGroupUrl);
    expect(find.textContaining(AppVersionMeta.qqGroupUrl), findsOneWidget);

    // 释放 2 秒延时计时器，避免挂起定时告警
    await tester.pump(const Duration(seconds: 3));
  });
}
