/// 引导流程有限状态机状态
enum GuideStatus {
  idle,
  preparing,
  running,
  waitingInteraction,
  transitioning,
  paused,
  completed,
  skipped,
  failed,
}

/// Spotlight 有限状态机：统一校验合法状态流转，杜绝多布尔变量竞态
class SpotlightStateMachine {
  SpotlightStateMachine({GuideStatus initialStatus = GuideStatus.idle})
      : _status = initialStatus;

  GuideStatus _status;

  GuideStatus get status => _status;

  bool get isActive =>
      _status == GuideStatus.preparing ||
      _status == GuideStatus.running ||
      _status == GuideStatus.waitingInteraction ||
      _status == GuideStatus.transitioning;

  bool get isTerminal =>
      _status == GuideStatus.completed ||
      _status == GuideStatus.skipped ||
      _status == GuideStatus.failed;

  static const Map<GuideStatus, Set<GuideStatus>> _allowedTransitions = {
    GuideStatus.idle: {
      GuideStatus.preparing,
    },
    GuideStatus.preparing: {
      GuideStatus.running,
      GuideStatus.waitingInteraction,
      GuideStatus.failed,
      GuideStatus.skipped,
      GuideStatus.idle,
    },
    GuideStatus.running: {
      GuideStatus.waitingInteraction,
      GuideStatus.transitioning,
      GuideStatus.paused,
      GuideStatus.completed,
      GuideStatus.skipped,
      GuideStatus.failed,
    },
    GuideStatus.waitingInteraction: {
      GuideStatus.running,
      GuideStatus.transitioning,
      GuideStatus.paused,
      GuideStatus.completed,
      GuideStatus.skipped,
      GuideStatus.failed,
    },
    GuideStatus.transitioning: {
      GuideStatus.running,
      GuideStatus.waitingInteraction,
      GuideStatus.completed,
      GuideStatus.skipped,
      GuideStatus.paused,
      GuideStatus.failed,
    },
    GuideStatus.paused: {
      GuideStatus.running,
      GuideStatus.waitingInteraction,
      GuideStatus.skipped,
      GuideStatus.idle,
      GuideStatus.failed,
    },
    GuideStatus.completed: {
      GuideStatus.idle,
      GuideStatus.preparing,
    },
    GuideStatus.skipped: {
      GuideStatus.idle,
      GuideStatus.preparing,
    },
    GuideStatus.failed: {
      GuideStatus.idle,
      GuideStatus.preparing,
    },
  };

  bool canTransitionTo(GuideStatus next) {
    if (_status == next) return true;
    return _allowedTransitions[_status]?.contains(next) ?? false;
  }

  /// 尝试执行状态转换；非法转换直接拒绝并返回 false
  bool transitionTo(GuideStatus next) {
    if (!canTransitionTo(next)) {
      return false;
    }
    _status = next;
    return true;
  }

  void resetToIdle() {
    _status = GuideStatus.idle;
  }
}
