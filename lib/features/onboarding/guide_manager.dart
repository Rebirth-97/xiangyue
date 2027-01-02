import 'package:material_ui/material_ui.dart';
import '../../../core/spotlight/navigation/route_coordinator.dart';
import '../../../core/spotlight/spotlight_controller.dart';
import '../../../core/spotlight/storage/guide_storage.dart';
import 'guides/equalizer_guide.dart';
import 'guides/immersion_drawer_guide.dart';
import 'guides/player_guide.dart';

/// 业务侧引导总管理器：对外提供跨页面连续引导、单模块重放与状态重置接口
class OnboardingGuideManager {
  OnboardingGuideManager._();

  static final OnboardingGuideManager instance = OnboardingGuideManager._();

  final SpotlightController controller = SpotlightController();
  final GuideStorage _storage = const GuideStorage();

  bool get isGuideActive => controller.isActive;

  void attachSurfaceCoordinator(GuideSurfaceCoordinator? coordinator) {
    controller.attachSurfaceCoordinator(coordinator);
  }

  Future<bool> startPlayerGuideIfNeeded(
    BuildContext context, {
    Color? accentColor,
  }) async {
    _syncAccentColor(accentColor);
    return controller.start(
      context: context,
      flow: buildPlayerFirstUseGuideFlow(),
      forceReplay: false,
      resumeIfInProgress: true,
    );
  }

  Future<bool> replayPlayerGuide(
    BuildContext context, {
    Color? accentColor,
  }) async {
    _syncAccentColor(accentColor);
    return controller.start(
      context: context,
      flow: buildPlayerFirstUseGuideFlow(),
      forceReplay: true,
      resumeIfInProgress: false,
    );
  }

  Future<bool> replayEqualizerGuide(
    BuildContext context, {
    Color? accentColor,
  }) async {
    _syncAccentColor(accentColor);
    return controller.start(
      context: context,
      flow: buildEqualizerGuideFlow(),
      forceReplay: true,
      resumeIfInProgress: false,
    );
  }

  Future<bool> replayImmersionDrawerGuide(
    BuildContext context, {
    Color? accentColor,
  }) async {
    _syncAccentColor(accentColor);
    return controller.start(
      context: context,
      flow: buildImmersionDrawerGuideFlow(),
      forceReplay: true,
      resumeIfInProgress: false,
    );
  }

  Future<void> resetPlayerGuideProgress() async {
    await _storage.clearProgress('player_first_use');
  }

  void _syncAccentColor(Color? accentColor) {
    if (accentColor == null) return;
    controller.updateTheme(
      controller.theme.copyWith(accentColor: accentColor),
    );
  }
}
