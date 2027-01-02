import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiangyue_music/models/discovery_ui_models.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/mood_theme_engine.dart';
import 'package:xiangyue_music/widgets/recommendation_hub_sheet.dart';

void main() {
  testWidgets(
    'RecommendationHubSheet 在 320×704 dp 窄屏（DPR 3.75, Material 3）下歌名清晰可见且操作按钮紧凑不挤压',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      // 严格复现 HONOR MTN-AN00 反馈设备参数：320×704 dp (DPR 3.75)
      tester.view.physicalSize = const Size(1200, 2640);
      tester.view.devicePixelRatio = 3.75;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = PlayerSettings();
      final curPlayingSong = SongInfo(
        id: 'cur_narrow_1',
        title: '尘埃',
        artist: '测试歌手',
        quality: AudioQuality.hiRes,
        duration: const Duration(minutes: 4, seconds: 12),
        initialPosition: Duration.zero,
        lyrics: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            useMaterial3: true,
          ),
          home: Scaffold(
            body: RecommendationHubSheet(
              palette: MoodPalette.forMood(SongMood.healing),
              settings: settings,
              initialPlatform: DiscoveryPlatform.xiangyue,
              favorites: const [],
              currentSong: curPlayingSong,
              onEnqueueNextSong: (_) {},
              onToggleFavoriteSong: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 1. 确认无溢出或渲染异常
      expect(tester.takeException(), isNull);

      // 2. 顶部标题「享乐 · 发现推荐」在 320dp 窄屏下应保持充足显示宽度（不再被挤成「享乐 · ...」）
      final headerTitleFinder = find.text('享乐 · 发现推荐');
      expect(headerTitleFinder, findsOneWidget);
      final headerTitleSize = tester.getSize(headerTitleFinder);
      expect(headerTitleSize.width, greaterThanOrEqualTo(96.0));

      // 3. 切到「猜你喜欢」查看单曲列表行
      await tester.tap(find.text('猜你喜欢'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);

      // 4. 找到所有带 hub_track_title_ Key 的歌名组件，验证宽度充足（修复前被挤至 0 dp）
      final trackTitleFinder = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('hub_track_title_'),
      );
      expect(trackTitleFinder, findsWidgets);
      final firstTitleSize = tester.getSize(trackTitleFinder.first);
      expect(firstTitleSize.width, greaterThanOrEqualTo(110.0));
      expect(firstTitleSize.height, greaterThan(10.0));

      // 5. 验证右侧操作按钮不再被 Material 3 默认 48dp 热区撑宽
      final enqueueBtnFinder = find.byWidgetPredicate(
        (w) =>
            w is IconButton &&
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('hub_enqueue_next_'),
      );
      expect(enqueueBtnFinder, findsWidgets);
      final enqueueBtnSize = tester.getSize(enqueueBtnFinder.first);
      expect(enqueueBtnSize.width, lessThanOrEqualTo(36.0));
    },
  );
}
