/// Spotlight 引导引擎统一事件基类
abstract class GuideEvent {
  const GuideEvent();
}

class GuideStartRequested extends GuideEvent {
  const GuideStartRequested(this.flowId);
  final String flowId;
}

class GuidePrepared extends GuideEvent {
  const GuidePrepared();
}

class GuideNext extends GuideEvent {
  const GuideNext();
}

class GuidePrevious extends GuideEvent {
  const GuidePrevious();
}

class GuideSkip extends GuideEvent {
  const GuideSkip();
}

class GuidePause extends GuideEvent {
  const GuidePause();
}

class GuideResume extends GuideEvent {
  const GuideResume();
}

class GuideTargetActivated extends GuideEvent {
  const GuideTargetActivated(this.targetId);
  final String targetId;
}

class GuideInteractionCompleted extends GuideEvent {
  const GuideInteractionCompleted(this.stepId);
  final String stepId;
}

class GuideRouteChanged extends GuideEvent {
  const GuideRouteChanged(this.routeName);
  final String routeName;
}

class GuideTargetUnavailable extends GuideEvent {
  const GuideTargetUnavailable(this.targetId, {this.reason});
  final String targetId;
  final String? reason;
}
