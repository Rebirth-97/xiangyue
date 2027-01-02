import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'navigation/route_coordinator.dart';
import 'overlay/spotlight_overlay.dart';
import 'spotlight_config.dart';
import 'spotlight_event.dart';
import 'spotlight_state_machine.dart';
import 'storage/guide_progress.dart';
import 'storage/guide_storage.dart';
import 'targets/target_geometry.dart';
import 'targets/target_locator.dart';
import 'targets/target_registry.dart';

/// M01：Spotlight 引导流程控制器（状态机 + 定位 + Overlay 生命周期 + 跨页面协调 + 持久化 + 防连点保护）
class SpotlightController extends ChangeNotifier {
  SpotlightController({
    GuideTargetRegistry? registry,
    GuideStorage? storage,
    GuideSurfaceCoordinator? surfaceCoordinator,
    SpotlightThemeConfig theme = const SpotlightThemeConfig(),
  })  : _registry = registry ?? GuideTargetRegistry.instance,
        _storage = storage ?? const GuideStorage(),
        _surfaceCoordinator = surfaceCoordinator,
        _theme = theme {
    _locator = TargetLocator(registry: _registry);
  }

  final GuideTargetRegistry _registry;
  final GuideStorage _storage;
  GuideSurfaceCoordinator? _surfaceCoordinator;
  late final TargetLocator _locator;
  final SpotlightStateMachine _stateMachine = SpotlightStateMachine();

  SpotlightThemeConfig _theme;
  SpotlightFlow? _activeFlow;
  int _currentStepIndex = -1;
  String? _currentSurfaceId;
  List<TargetGeometry> _currentGeometries = const <TargetGeometry>[];
  final Set<String> _completedStepIds = <String>{};
  OverlayEntry? _overlayEntry;
  BuildContext? _hostContext;
  bool _isStepping = false;
  final List<String> _logs = <String>[];

  GuideStatus get status => _stateMachine.status;
  bool get isActive => _stateMachine.isActive;
  SpotlightThemeConfig get theme => _theme;
  SpotlightFlow? get activeFlow => _activeFlow;
  int get currentStepIndex => _currentStepIndex;
  List<TargetGeometry> get currentGeometries => _currentGeometries;
  List<String> get logs => List<String>.unmodifiable(_logs);

  SpotlightStep? get currentStep {
    final flow = _activeFlow;
    if (flow == null ||
        _currentStepIndex < 0 ||
        _currentStepIndex >= flow.steps.length) {
      return null;
    }
    return flow.steps[_currentStepIndex];
  }

  void updateTheme(SpotlightThemeConfig nextTheme) {
    _theme = nextTheme;
    notifyListeners();
  }

  void attachSurfaceCoordinator(GuideSurfaceCoordinator? coordinator) {
    _surfaceCoordinator = coordinator;
  }

  void _log(String msg) {
    _logs.add('[${DateTime.now().toIso8601String()}] $msg');
    if (_logs.length > 80) {
      _logs.removeRange(0, _logs.length - 80);
    }
  }

  /// 启动引导流程；支持从上次中断处恢复或强制重放
  Future<bool> start({
    required BuildContext context,
    required SpotlightFlow flow,
    bool forceReplay = false,
    bool resumeIfInProgress = true,
  }) async {
    // 验收标准：不允许重复启动同一个正在运行的引导实例
    if (_stateMachine.isActive) {
      _log('Ignored duplicate start for ${flow.id} while status=$status');
      return false;
    }
    if (flow.steps.isEmpty) {
      _log('Flow ${flow.id} has no steps');
      return false;
    }

    if (!forceReplay) {
      final shouldShow = await _storage.shouldShowGuide(
        guideId: flow.id,
        currentVersion: flow.version,
      );
      if (!shouldShow) {
        _log('Skipped auto-start for ${flow.id} (already completed/skipped)');
        return false;
      }
    }

    if (!context.mounted) return false;
    if (!_stateMachine.transitionTo(GuideStatus.preparing)) {
      return false;
    }

    _activeFlow = flow;
    _hostContext = context;
    _completedStepIds.clear();

    int startIndex = 0;
    if (!forceReplay && resumeIfInProgress) {
      final saved = await _storage.loadProgress(flow.id);
      if (saved != null &&
          saved.guideVersion == flow.version &&
          saved.status == 'in_progress') {
        _completedStepIds.addAll(saved.completedStepIds);
        if (saved.lastStepId != null) {
          final idx = flow.steps.indexWhere((s) => s.id == saved.lastStepId);
          if (idx >= 0 && idx < flow.steps.length) {
            startIndex = idx;
          }
        }
      }
    }

    if (!context.mounted) {
      _stateMachine.transitionTo(GuideStatus.failed);
      _cleanupOverlay();
      return false;
    }

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      _log('No root Overlay found in context');
      _stateMachine.transitionTo(GuideStatus.failed);
      return false;
    }

    _overlayEntry = OverlayEntry(
      builder: (_) => SpotlightOverlay(controller: this),
    );
    overlay.insert(_overlayEntry!);

    final resolvedIndex = await _findNextAvailableStepIndex(
      startIndex,
      delta: 1,
    );
    if (resolvedIndex == null) {
      _log('No locatable targets found for flow ${flow.id}');
      _stateMachine.transitionTo(GuideStatus.failed);
      _cleanupOverlay();
      return false;
    }

    _enterStep(resolvedIndex);
    _log('Started flow ${flow.id} at step ${flow.steps[resolvedIndex].id}');
    return true;
  }

  /// 屏幕旋转、布局镜像切换或窗口尺寸变化后重新测量当前目标坐标
  void refreshLayout() {
    if (!isActive) return;
    final step = currentStep;
    if (step == null) return;
    final geometries = _locateStepTargets(step);
    if (geometries.isNotEmpty) {
      _currentGeometries = geometries;
      notifyListeners();
    }
  }

  Future<void> next() async {
    if (!_stateMachine.isActive || _isStepping) return;
    final flow = _activeFlow;
    final step = currentStep;
    if (flow == null || step == null) return;

    if (step.requiresInteraction && step.condition != null) {
      final satisfied = await step.condition!.evaluate();
      if (!satisfied) {
        _log('Step ${step.id} interaction condition not yet satisfied');
        return;
      }
    }

    _isStepping = true;
    try {
      _stateMachine.transitionTo(GuideStatus.transitioning);
      step.onExit?.call();
      _completedStepIds.add(step.id);

      final nextIdx = await _findNextAvailableStepIndex(
        _currentStepIndex + 1,
        delta: 1,
      );
      if (nextIdx == null) {
        await _finish(skipped: false);
      } else {
        _enterStep(nextIdx);
      }
    } finally {
      _isStepping = false;
    }
  }

  Future<void> previous() async {
    if (!_stateMachine.isActive || _isStepping) return;
    final step = currentStep;
    if (step == null || _currentStepIndex <= 0) return;

    _isStepping = true;
    try {
      _stateMachine.transitionTo(GuideStatus.transitioning);
      step.onExit?.call();
      final prevIdx = await _findNextAvailableStepIndex(
        _currentStepIndex - 1,
        delta: -1,
      );
      if (prevIdx != null) {
        _enterStep(prevIdx);
      } else {
        _stateMachine.transitionTo(
          step.requiresInteraction
              ? GuideStatus.waitingInteraction
              : GuideStatus.running,
        );
        notifyListeners();
      }
    } finally {
      _isStepping = false;
    }
  }

  Future<void> skip() async {
    if (!_stateMachine.isActive && status != GuideStatus.paused) return;
    currentStep?.onExit?.call();
    await _finish(skipped: true);
  }

  void pause() {
    if (!_stateMachine.isActive) return;
    if (_stateMachine.transitionTo(GuideStatus.paused)) {
      _persistCurrentProgress(statusText: 'in_progress');
      _cleanupOverlay();
      _currentSurfaceId = null;
      final coordinator = _surfaceCoordinator;
      if (coordinator != null) {
        unawaited(coordinator.resetToRootSurface());
      }
      notifyListeners();
    }
  }

  /// 业务控件被真实点击/激活时回调（用于 Interactive / Challenge 步骤监听）
  void notifyTargetActivated(String targetId) {
    if (!_stateMachine.isActive) return;
    final step = currentStep;
    if (step == null) return;
    final matchesTarget =
        step.targetId == targetId || step.secondaryTargetIds.contains(targetId);
    if (!matchesTarget) return;

    _log('Target activated: $targetId on step ${step.id}');
    if (step.requiresInteraction &&
        status == GuideStatus.waitingInteraction &&
        step.condition == null) {
      _stateMachine.transitionTo(GuideStatus.running);
      notifyListeners();
    }
    if (step.autoAdvanceOnTargetActivated) {
      unawaited(next());
    }
  }

  void dispatch(GuideEvent event) {
    if (event is GuideNext) {
      unawaited(next());
    } else if (event is GuidePrevious) {
      unawaited(previous());
    } else if (event is GuideSkip) {
      unawaited(skip());
    } else if (event is GuidePause) {
      pause();
    } else if (event is GuideTargetActivated) {
      notifyTargetActivated(event.targetId);
    } else if (event is GuideInteractionCompleted) {
      if (currentStep?.id == event.stepId) {
        if (status == GuideStatus.waitingInteraction) {
          _stateMachine.transitionTo(GuideStatus.running);
          notifyListeners();
        }
        unawaited(next());
      }
    }
  }

  Future<void> _ensureStepSurface(SpotlightStep step) async {
    final coordinator = _surfaceCoordinator;
    if (coordinator == null) return;
    final desired = step.surfaceId ?? 'player';
    if (_currentSurfaceId == desired) return;
    _log('Switching surface $_currentSurfaceId -> $desired for step ${step.id}');
    await coordinator.ensureSurface(desired);
    _currentSurfaceId = desired;
  }

  Future<int?> _findNextAvailableStepIndex(
    int startIdx, {
    required int delta,
  }) async {
    final flow = _activeFlow;
    if (flow == null) return null;
    int idx = startIdx;
    while (idx >= 0 && idx < flow.steps.length) {
      final step = flow.steps[idx];
      await _ensureStepSurface(step);
      var geometries = _locateStepTargets(step);
      if (geometries.isEmpty && _surfaceCoordinator != null) {
        await Future<void>.delayed(const Duration(milliseconds: 36));
        geometries = _locateStepTargets(step);
      }
      if (geometries.isNotEmpty) {
        return idx;
      }
      _log('Step ${step.id} target unavailable, skipping step');
      idx += delta;
    }
    return null;
  }

  List<TargetGeometry> _locateStepTargets(SpotlightStep step) {
    final ctx = _hostContext;
    if (ctx == null || !ctx.mounted) return const <TargetGeometry>[];
    final overlayContext = Overlay.maybeOf(ctx, rootOverlay: true)?.context ?? ctx;

    final result = <TargetGeometry>[];
    final primary = _locator.locate(
      targetId: step.targetId,
      overlayContext: overlayContext,
      overrideShape: step.shape,
      overridePadding: step.padding,
      overrideRadius: step.radius,
      overrideCustomPathBuilder: step.customPathBuilder,
    );
    if (primary != null) {
      result.add(primary);
    }
    for (final secId in step.secondaryTargetIds) {
      final sec = _locator.locate(
        targetId: secId,
        overlayContext: overlayContext,
      );
      if (sec != null) {
        result.add(sec);
      }
    }
    return result;
  }

  void _enterStep(int index) {
    final flow = _activeFlow!;
    _currentStepIndex = index;
    final step = flow.steps[index];
    _currentGeometries = _locateStepTargets(step);
    _stateMachine.transitionTo(
      step.requiresInteraction
          ? GuideStatus.waitingInteraction
          : GuideStatus.running,
    );
    step.onEnter?.call();
    _persistCurrentProgress(statusText: 'in_progress');
    notifyListeners();
  }

  Future<void> _finish({required bool skipped}) async {
    final flow = _activeFlow;
    final nextStatus = skipped ? GuideStatus.skipped : GuideStatus.completed;
    _stateMachine.transitionTo(nextStatus);
    if (flow != null) {
      await _storage.saveProgress(
        GuideProgress(
          guideId: flow.id,
          guideVersion: flow.version,
          status: skipped ? 'skipped' : 'completed',
          lastStepId: currentStep?.id,
          completedStepIds: _completedStepIds.toList(),
          skipped: skipped,
          completedAtMillis: DateTime.now().millisecondsSinceEpoch,
          allowReplay: flow.allowReplay,
        ),
      );
    }
    _log('Finished flow ${flow?.id} status=$nextStatus');
    _cleanupOverlay();
    _currentSurfaceId = null;
    await _surfaceCoordinator?.resetToRootSurface();
    _activeFlow = null;
    _currentStepIndex = -1;
    _currentGeometries = const <TargetGeometry>[];
    notifyListeners();
  }

  void _persistCurrentProgress({required String statusText}) {
    final flow = _activeFlow;
    if (flow == null) return;
    unawaited(
      _storage.saveProgress(
        GuideProgress(
          guideId: flow.id,
          guideVersion: flow.version,
          status: statusText,
          lastStepId: currentStep?.id,
          completedStepIds: _completedStepIds.toList(),
          skipped: false,
          allowReplay: flow.allowReplay,
        ),
      ),
    );
  }

  void _cleanupOverlay() {
    final entry = _overlayEntry;
    _overlayEntry = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }

  @override
  void dispose() {
    _cleanupOverlay();
    super.dispose();
  }
}
