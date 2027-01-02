import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/player_settings.dart';
import 'audio_fx_file_codec.dart';
import 'root_audio_tuner_models.dart';

/// 实时音频引擎运行状态（Web 桩）
class AudioFxEngineStatus {
  const AudioFxEngineStatus({
    this.sessionAttached = false,
    this.engineReady = false,
    this.activeEffect = false,
    this.bypassMode = 'hard_bypass',
    this.spatializerActive = false,
    this.configVersion = 0,
    this.lastApplySuccess = true,
    this.lastErrorCode = '',
    this.lastErrorMessage = '',
    this.eqBands = 0,
  });

  final bool sessionAttached;
  final bool engineReady;
  final bool activeEffect;
  final String bypassMode;
  final bool spatializerActive;
  final int configVersion;
  final bool lastApplySuccess;
  final String lastErrorCode;
  final String lastErrorMessage;
  final int eqBands;
}

/// 本机硬件空间音频 / 杜比 / 哈曼 / 音效引擎探测快照（Web 桩）
class AudioFxHardwareCapabilities {
  const AudioFxHardwareCapabilities({
    this.apiLevel = 0,
    this.hasSpatializer = false,
    this.spatializerEnabled = false,
    this.headTrackerAvailable = false,
    this.hasNativeDolby = false,
    this.hasNativeHarman = false,
    this.hasNativeDirac = false,
    this.supportsDynamicsProcessing = false,
    this.nativeEffectCount = 0,
    this.nativeDspReady = false,
    this.nativeIrLoaded = false,
  });

  final int apiLevel;
  final bool hasSpatializer;
  final bool spatializerEnabled;
  final bool headTrackerAvailable;
  final bool hasNativeDolby;
  final bool hasNativeHarman;
  final bool hasNativeDirac;
  final bool supportsDynamicsProcessing;
  final int nativeEffectCount;
  final bool nativeDspReady;
  final bool nativeIrLoaded;
}

/// C++20 NativeDspEngine 实时计量快照（Web 桩）
class NativeDspMetersSnapshot {
  const NativeDspMetersSnapshot({
    this.libraryLoaded = false,
    this.engineReady = false,
    this.irLoaded = false,
    this.irTaps = 0,
    this.peakLDb = -96.0,
    this.peakRDb = -96.0,
    this.truePeakDbtp = -96.0,
    this.shortTermLufs = -70.0,
    this.stereoCorrelation = 1.0,
    this.limiterGrDb = 0.0,
  });

  final bool libraryLoaded;
  final bool engineReady;
  final bool irLoaded;
  final int irTaps;
  final double peakLDb;
  final double peakRDb;
  final double truePeakDbtp;
  final double shortTermLufs;
  final double stereoCorrelation;
  final double limiterGrDb;
}

/// Web 端音频音效服务桩实现
class AudioFxService {
  AudioFxService._();

  static final AudioFxService instance = AudioFxService._();

  final ValueNotifier<AudioFxEngineStatus> engineStatus =
      ValueNotifier<AudioFxEngineStatus>(const AudioFxEngineStatus());

  final ValueNotifier<NativeDspMetersSnapshot> nativeMeters =
      ValueNotifier<NativeDspMetersSnapshot>(const NativeDspMetersSnapshot());

  int _metersSubscriberCount = 0;

  bool get isNativeMetersActive => _metersSubscriberCount > 0;

  bool get canPollNativeMeters => false;

  Future<void> acquireNativeMeters() async {
    _metersSubscriberCount++;
  }

  Future<void> releaseNativeMeters() async {
    if (_metersSubscriberCount > 0) {
      _metersSubscriberCount--;
    }
    if (_metersSubscriberCount == 0) {
      nativeMeters.value = const NativeDspMetersSnapshot();
    }
  }

  Future<NativeDspMetersSnapshot> pollNativeDspMeters() async =>
      nativeMeters.value;

  bool get isSupported => false;
  bool get supportsDynamicsProcessing => false;
  bool get supportsBassBoost => false;
  bool get supportsVirtualizer => false;
  bool get supportsReverb => false;
  bool get supportsLoudness => false;
  int get attachedSessionId => 0;

  double recommendedPlayerVolume([
    AudioFxConfig? config,
    bool? temporaryBypass,
  ]) => 1.0;

  void bindPlayer(AudioPlayer? player) {}

  Future<void> attachSession(
    int? sessionId,
    AudioFxConfig currentConfig, {
    bool applyImmediately = true,
    bool temporaryBypass = false,
  }) async {}

  void applyConfig(
    AudioFxConfig config, {
    bool temporaryBypass = false,
    bool smoothTransition = false,
    AudioPlayer? player,
  }) {}

  Future<void> applyConfigImmediate(
    AudioFxConfig config, {
    bool temporaryBypass = false,
  }) async {}

  Future<void> applySpeedAndPitch(
    AudioPlayer? player,
    AudioFxConfig config, {
    bool temporaryBypass = false,
  }) async {}

  Future<AudioFxHardwareCapabilities> getHardwareCapabilities() async =>
      const AudioFxHardwareCapabilities();

  Future<({bool cancelled, AudioFxFileImportResult? result, String? error})>
  pickAndParseEffectFile() async => (
    cancelled: false,
    result: null,
    error: '系统文件选择器仅在 Android 端可用，请在文本框粘贴 AutoEQ / .vdc / .xyfx 内容导入',
  );

  Future<({bool ok, bool cancelled, String? error})> exportEffectFile(
    AudioFxConfig fx,
  ) async => (ok: false, cancelled: false, error: '文件导出仅在 Android 端可用');

  Future<RootAudioDiagnosticSnapshot> probeRootAudioState() async =>
      const RootAudioDiagnosticSnapshot();

  Future<RootAudioActionResult> executeRootAudioAction(String action) async =>
      const RootAudioActionResult(
        ok: false,
        message: 'Root 系统级调教仅在 Android 真机可用',
      );

  Future<void> release() async {}
}
