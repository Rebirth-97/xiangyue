import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import '../models/player_settings.dart';
import 'audio_fx_file_codec.dart';
import 'root_audio_tuner_models.dart';

/// 实时音频引擎运行状态（替代静默吞错，向 UI 真实反馈会话、硬旁路与 12 声道空间音频保护状态）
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

  factory AudioFxEngineStatus.fromMap(Map<dynamic, dynamic> map) {
    return AudioFxEngineStatus(
      sessionAttached: map['sessionAttached'] == true,
      engineReady: map['engineReady'] == true,
      activeEffect: map['activeEffect'] == true,
      bypassMode: map['bypassMode']?.toString() ?? 'hard_bypass',
      spatializerActive: map['spatializerActive'] == true,
      configVersion: (map['configVersion'] as num?)?.toInt() ?? 0,
      lastApplySuccess: map['ok'] != false,
      lastErrorCode: map['errorCode']?.toString() ?? '',
      lastErrorMessage: map['errorMessage']?.toString() ?? '',
      eqBands: (map['eqBands'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 本机硬件空间音频 / 杜比 / 哈曼 / 音效引擎探测快照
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

/// C++20 NativeDspEngine 实时计量快照（True Peak / L-R Peak / 短时 LUFS / 立体声相位相关性 / Limiter GR）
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

  factory NativeDspMetersSnapshot.fromMap(Map<dynamic, dynamic> map) {
    double numOr(String key, double fallback, double minV, double maxV) {
      final v = (map[key] as num?)?.toDouble();
      if (v == null || v.isNaN || v.isInfinite) return fallback;
      return v.clamp(minV, maxV);
    }

    return NativeDspMetersSnapshot(
      libraryLoaded: map['libraryLoaded'] == true,
      engineReady: map['engineReady'] == true,
      irLoaded: map['irLoaded'] == true,
      irTaps: (map['irTaps'] as num?)?.toInt() ?? 0,
      peakLDb: numOr('peakLDb', -96.0, -96.0, 6.0),
      peakRDb: numOr('peakRDb', -96.0, -96.0, 6.0),
      truePeakDbtp: numOr('truePeakDbtp', -96.0, -96.0, 6.0),
      shortTermLufs: numOr('shortTermLufs', -70.0, -70.0, 0.0),
      stereoCorrelation: numOr('stereoCorrelation', 1.0, -1.0, 1.0),
      limiterGrDb: numOr('limiterGrDb', 0.0, -36.0, 0.0),
    );
  }
}

/// 用于无断流原位交叉渐变（Morph）的实时 DSP 参数快照
class _FxMorphSnapshot {
  const _FxMorphSnapshot({
    required this.active,
    required this.bandGains,
    required this.fineBandGains20,
    required this.acousticComp20,
    required this.acousticProfile,
    required this.preAmpDb,
    required this.limiterEnabled,
    required this.limiterThresholdDb,
    required this.channelBalance,
    required this.mbcMode,
    required this.mbcStrength,
    required this.tubeWarmth,
    required this.vocalEnhance,
    required this.toneTilt,
    required this.deEsser,
    required this.airExciter,
    required this.bassBoost,
    required this.virtualizer,
    required this.reverbPreset,
    required this.loudnessGainMb,
  });

  static const _FxMorphSnapshot flatBypass = _FxMorphSnapshot(
    active: false,
    bandGains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    fineBandGains20: [
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ],
    acousticComp20: [
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ],
    acousticProfile: 'referenceFlat',
    preAmpDb: 0.0,
    limiterEnabled: false,
    limiterThresholdDb: -3.5,
    channelBalance: 0.0,
    mbcMode: 'off',
    mbcStrength: 0.0,
    tubeWarmth: 0.0,
    vocalEnhance: 0.0,
    toneTilt: 0.0,
    deEsser: 0.0,
    airExciter: 0.0,
    bassBoost: 0,
    virtualizer: 0,
    reverbPreset: 0,
    loudnessGainMb: 0,
  );

  factory _FxMorphSnapshot.fromConfig(
    AudioFxConfig config, {
    required bool temporaryBypass,
  }) {
    final active = config.enabled && !temporaryBypass;
    if (!active) return flatBypass;
    return _FxMorphSnapshot(
      active: true,
      bandGains: List<double>.generate(
        10,
        (i) => i < config.bandGains.length
            ? config.bandGains[i].clamp(-12.0, 12.0)
            : 0.0,
      ),
      fineBandGains20: config.effective20Bands,
      acousticComp20: List<double>.from(config.acousticProfile.compensation20),
      acousticProfile: config.acousticProfile.name,
      preAmpDb: config.preAmpDb,
      limiterEnabled: config.limiterEnabled,
      limiterThresholdDb: config.limiterThresholdDb,
      channelBalance: config.channelBalance,
      mbcMode: config.mbcMode.name,
      mbcStrength: config.mbcStrength,
      tubeWarmth: config.tubeWarmth,
      vocalEnhance: config.vocalEnhance,
      toneTilt: config.toneTilt,
      deEsser: config.deEsser,
      airExciter: config.airExciter,
      bassBoost: config.bassBoost,
      virtualizer: config.virtualizer,
      reverbPreset: config.reverbPreset.nativeCode,
      loudnessGainMb: config.loudnessGainMb,
    );
  }

  final bool active;
  final List<double> bandGains;
  final List<double> fineBandGains20;
  final List<double> acousticComp20;
  final String acousticProfile;
  final double preAmpDb;
  final bool limiterEnabled;
  final double limiterThresholdDb;
  final double channelBalance;
  final String mbcMode;
  final double mbcStrength;
  final double tubeWarmth;
  final double vocalEnhance;
  final double toneTilt;
  final double deEsser;
  final double airExciter;
  final int bassBoost;
  final int virtualizer;
  final int reverbPreset;
  final int loudnessGainMb;

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  /// 在两个快照之间做平滑线性插值（过渡帧始终保持 enabled=true，由末帧落定最终 active 状态）
  static _FxMorphSnapshot lerp(
    _FxMorphSnapshot a,
    _FxMorphSnapshot b,
    double t,
  ) {
    final clamped = t.clamp(0.0, 1.0);
    final turningOff = a.active && !b.active;
    final activeMbcMode = b.mbcMode != 'off' ? b.mbcMode : a.mbcMode;
    return _FxMorphSnapshot(
      active: clamped >= 0.999 ? b.active : true,
      bandGains: List<double>.generate(
        10,
        (i) => _lerp(a.bandGains[i], b.bandGains[i], clamped),
      ),
      fineBandGains20: List<double>.generate(
        20,
        (i) => _lerp(a.fineBandGains20[i], b.fineBandGains20[i], clamped),
      ),
      acousticComp20: List<double>.generate(
        20,
        (i) => _lerp(a.acousticComp20[i], b.acousticComp20[i], clamped),
      ),
      acousticProfile: clamped >= 0.5 ? b.acousticProfile : a.acousticProfile,
      preAmpDb: _lerp(a.preAmpDb, b.preAmpDb, clamped),
      limiterEnabled: b.active ? b.limiterEnabled : (clamped < 0.85 && a.limiterEnabled),
      limiterThresholdDb: _lerp(a.limiterThresholdDb, b.limiterThresholdDb, clamped),
      channelBalance: _lerp(a.channelBalance, b.channelBalance, clamped),
      mbcMode: activeMbcMode,
      mbcStrength: _lerp(
        a.mbcMode == 'off' ? 0.0 : a.mbcStrength,
        b.mbcMode == 'off' ? 0.0 : b.mbcStrength,
        clamped,
      ),
      tubeWarmth: _lerp(a.tubeWarmth, b.tubeWarmth, clamped),
      vocalEnhance: _lerp(a.vocalEnhance, b.vocalEnhance, clamped),
      toneTilt: _lerp(a.toneTilt, b.toneTilt, clamped),
      deEsser: _lerp(a.deEsser, b.deEsser, clamped),
      airExciter: _lerp(a.airExciter, b.airExciter, clamped),
      bassBoost: _lerp(a.bassBoost.toDouble(), b.bassBoost.toDouble(), clamped).round(),
      virtualizer: _lerp(a.virtualizer.toDouble(), b.virtualizer.toDouble(), clamped).round(),
      reverbPreset: turningOff ? 0 : (clamped >= 0.999 ? b.reverbPreset : a.reverbPreset),
      loudnessGainMb: _lerp(
        a.loudnessGainMb.toDouble(),
        b.loudnessGainMb.toDouble(),
        clamped,
      ).round(),
    );
  }

  Map<String, dynamic> toPayload() => {
    'enabled': active,
    'bypass': !active,
    'bandGains': bandGains,
    'fineBandGains20': fineBandGains20,
    'acousticComp20': acousticComp20,
    'acousticProfile': acousticProfile,
    'preAmpDb': preAmpDb,
    'limiterEnabled': limiterEnabled,
    'limiterThresholdDb': limiterThresholdDb,
    'channelBalance': channelBalance,
    'mbcMode': active ? mbcMode : 'off',
    'mbcStrength': active ? mbcStrength : 0.0,
    'tubeWarmth': tubeWarmth,
    'vocalEnhance': vocalEnhance,
    'toneTilt': toneTilt,
    'deEsser': active ? deEsser : 0.0,
    'airExciter': active ? airExciter : 0.0,
    'bassBoost': bassBoost,
    'virtualizer': virtualizer,
    'reverbPreset': reverbPreset,
    'loudnessGainMb': loudnessGainMb,
  };
}

/// Android / IO 端专业音频 DSP 音效与均衡器服务（常驻直通 · 无断流平滑渐变防爆音版）
class AudioFxService {
  AudioFxService._();

  static final AudioFxService instance = AudioFxService._();
  static const MethodChannel _channel = MethodChannel('com.xiangyue.music/audio_fx');
  static const MethodChannel _localMediaChannel = MethodChannel('com.xiangyue.music/local_media');

  /// 实时引擎状态通知器（供调音台显示真实旁路/空间音频保护/错误回执）
  final ValueNotifier<AudioFxEngineStatus> engineStatus =
      ValueNotifier<AudioFxEngineStatus>(const AudioFxEngineStatus());

  /// C++20 NativeDspEngine 实时计量通知器（True Peak / L-R Peak / LUFS / 相位相关性）
  final ValueNotifier<NativeDspMetersSnapshot> nativeMeters =
      ValueNotifier<NativeDspMetersSnapshot>(const NativeDspMetersSnapshot());

  int _metersSubscriberCount = 0;

  /// 当前是否有已展开的调音台面板正在消费实时 True Peak 计量数据
  bool get isNativeMetersActive => _metersSubscriberCount > 0;

  bool get canPollNativeMeters =>
      Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST');

  /// 调音台侧滑展开时按需开启底层 C++20 实时 True Peak / 相位计量
  Future<void> acquireNativeMeters() async {
    _metersSubscriberCount++;
    if (_metersSubscriberCount != 1) return;
    if (!canPollNativeMeters) return;
    try {
      await _channel.invokeMethod<dynamic>('setNativeMetersEnabled', {
        'enabled': true,
      });
    } catch (_) {}
  }

  /// 调音台收起或关闭时自动停止底层 C++20 计量并重置缓存快照，零后台 CPU/动画开销
  Future<void> releaseNativeMeters() async {
    if (_metersSubscriberCount > 0) {
      _metersSubscriberCount--;
    }
    if (_metersSubscriberCount > 0) return;
    nativeMeters.value = const NativeDspMetersSnapshot();
    if (!canPollNativeMeters) return;
    try {
      await _channel.invokeMethod<dynamic>('setNativeMetersEnabled', {
        'enabled': false,
      });
    } catch (_) {}
  }

  AudioPlayer? _boundPlayer;
  int _attachedSessionId = 0;
  bool _supportsDynamicsProcessing = true;
  bool _supportsBassBoost = true;
  bool _supportsVirtualizer = true;
  bool _supportsReverb = true;
  bool _supportsLoudness = true;
  Timer? _debounce;
  AudioFxConfig? _pendingConfig;
  bool _pendingBypass = false;
  int _fadeEpoch = 0;
  bool _isFading = false;
  bool? _wasEffectivelyActive;
  _FxMorphSnapshot _currentSnapshot = _FxMorphSnapshot.flatBypass;
  double _lastSpeed = 1.0;
  double _lastPitch = 1.0;

  bool get isSupported => Platform.isAndroid;
  bool get supportsDynamicsProcessing => _supportsDynamicsProcessing;
  bool get supportsBassBoost => _supportsBassBoost;
  bool get supportsVirtualizer => _supportsVirtualizer;
  bool get supportsReverb => _supportsReverb;
  bool get supportsLoudness => _supportsLoudness;
  int get attachedSessionId => _attachedSessionId;

  /// 计算播放器进入 Android EffectChain 前的安全软件余量音量（0.0 ~ 1.0）：
  /// - 音效关闭或旁路时严格返回 1.0（原声 0dB 直出）；
  /// - 音效开启时为前置 Virtualizer / PresetReverb 及频域滤波器组采样间峰值预留温和余量。
  double recommendedPlayerVolume([
    AudioFxConfig? config,
    bool? temporaryBypass,
  ]) {
    final cfg = config ?? _pendingConfig;
    final bypass = temporaryBypass ?? _pendingBypass;
    if (cfg == null || !cfg.enabled || bypass) return 1.0;
    if (!Platform.isAndroid) return 1.0;

    double attenDb = cfg.limiterEnabled ? 0.45 : 0.0;
    if (cfg.virtualizer > 0) {
      attenDb += (cfg.virtualizer / 1000.0).clamp(0.0, 1.0) * 1.45;
    }
    if (cfg.reverbPreset != ReverbRoomPreset.off) {
      attenDb += 1.65;
    }
    if (!_supportsDynamicsProcessing) {
      double maxBand = 0.0;
      for (final g in cfg.bandGains) {
        if (g > maxBand) maxBand = g;
      }
      if (maxBand > 0 || cfg.bassBoost > 0 || cfg.loudnessGainMb > 0) {
        attenDb += 0.9;
      }
    }
    final linear = math.pow(10.0, -attenDb / 20.0).toDouble();
    return linear.clamp(0.72, 1.0);
  }

  void bindPlayer(AudioPlayer? player) {
    _boundPlayer = player;
    if (player == null) {
      _lastSpeed = 1.0;
      _lastPitch = 1.0;
    }
  }

  Future<void> _ensurePlayerSessionAttached(
    AudioPlayer? player,
    AudioFxConfig config, {
    bool applyAfterAttach = false,
    bool temporaryBypass = false,
  }) async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final sid = player?.androidAudioSessionId;
    if (sid == null || sid <= 0 || sid == _attachedSessionId) return;
    await attachSession(
      sid,
      config,
      applyImmediately: applyAfterAttach,
      temporaryBypass: temporaryBypass,
    );
  }

  Future<void> attachSession(
    int? sessionId,
    AudioFxConfig currentConfig, {
    bool applyImmediately = true,
    bool temporaryBypass = false,
  }) async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    if (sessionId == null || sessionId <= 0) return;
    final isNewSession = sessionId != _attachedSessionId;
    if (isNewSession) {
      _lastSpeed = 1.0;
      _lastPitch = 1.0;
    }
    _pendingConfig = currentConfig;
    _pendingBypass = temporaryBypass;
    final bool shouldBeActive = currentConfig.enabled && !temporaryBypass;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('attachSession', {
        'sessionId': sessionId,
      });
      if (res != null) {
        _attachedSessionId = (res['sessionId'] as num?)?.toInt() ?? sessionId;
        _supportsDynamicsProcessing = (res['supportsDynamicsProcessing'] as bool?) ?? true;
        _supportsBassBoost = (res['supportsBassBoost'] as bool?) ?? true;
        _supportsVirtualizer = (res['supportsVirtualizer'] as bool?) ?? true;
        _supportsReverb = (res['supportsReverb'] as bool?) ?? true;
        _supportsLoudness = (res['supportsLoudness'] as bool?) ?? true;
      }
      if (applyImmediately) {
        if (shouldBeActive) {
          await applyConfigImmediate(currentConfig, temporaryBypass: temporaryBypass);
        } else {
          await applyConfigImmediate(currentConfig, temporaryBypass: true);
        }
        _currentSnapshot = _FxMorphSnapshot.fromConfig(
          currentConfig,
          temporaryBypass: temporaryBypass,
        );
        _wasEffectivelyActive = _currentSnapshot.active;
        final player = _boundPlayer;
        if (player != null && !_isFading) {
          final targetVol = recommendedPlayerVolume(currentConfig, temporaryBypass);
          if ((player.volume - targetVol).abs() > 0.015) {
            try {
              await player.setVolume(targetVol);
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  /// 应用音效配置：
  /// - API 28+ 下底层 DynamicsProcessing 始终常驻启用（不触发 AudioFlinger 音量接管切换），
  ///   离散开关/预设切换采用 4 步 ~64ms 原位频段参数平滑插值渐变（不将音量归零，无播放断流，反复连点亦丝滑无爆音）；
  /// - 连续拖动滑块 / 手绘曲线采用 32ms 节流原位差量更新。
  void applyConfig(
    AudioFxConfig config, {
    bool temporaryBypass = false,
    bool smoothTransition = false,
    AudioPlayer? player,
  }) {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final activePlayer = player ?? _boundPlayer;
    _pendingConfig = config;
    _pendingBypass = temporaryBypass;
    final nextActive = config.enabled && !temporaryBypass;
    final activeStateFlipped =
        _wasEffectivelyActive != null && _wasEffectivelyActive != nextActive;

    if (smoothTransition || temporaryBypass || activeStateFlipped) {
      _debounce?.cancel();
      unawaited(
        _applyWithSmoothMorph(
          player: activePlayer,
          config: config,
          temporaryBypass: temporaryBypass,
        ),
      );
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 32), () async {
      final cfg = _pendingConfig;
      if (cfg != null) {
        final bypass = _pendingBypass;
        await _ensurePlayerSessionAttached(
          activePlayer,
          cfg,
          applyAfterAttach: false,
          temporaryBypass: bypass,
        );
        await applyConfigImmediate(cfg, temporaryBypass: bypass);
        _currentSnapshot = _FxMorphSnapshot.fromConfig(cfg, temporaryBypass: bypass);
        _wasEffectivelyActive = _currentSnapshot.active;
        await applySpeedAndPitch(activePlayer, cfg, temporaryBypass: bypass);
        if (activePlayer != null && !_isFading) {
          final targetVol = recommendedPlayerVolume(cfg, bypass);
          if ((activePlayer.volume - targetVol).abs() > 0.015) {
            try {
              await activePlayer.setVolume(targetVol);
            } catch (_) {}
          }
        }
      }
    });
  }

  Future<void> _applyWithSmoothMorph({
    required AudioPlayer? player,
    required AudioFxConfig config,
    required bool temporaryBypass,
  }) async {
    final epoch = ++_fadeEpoch;
    final targetVol = recommendedPlayerVolume(config, temporaryBypass);
    final targetSnapshot = _FxMorphSnapshot.fromConfig(
      config,
      temporaryBypass: temporaryBypass,
    );
    final bool canMorph = player != null && player.playing;

    if (!canMorph) {
      await _ensurePlayerSessionAttached(
        player,
        config,
        applyAfterAttach: false,
        temporaryBypass: temporaryBypass,
      );
      await applyConfigImmediate(config, temporaryBypass: temporaryBypass);
      _currentSnapshot = targetSnapshot;
      _wasEffectivelyActive = targetSnapshot.active;
      await applySpeedAndPitch(player, config, temporaryBypass: temporaryBypass);
      if (player != null) {
        try {
          await player.setVolume(targetVol);
        } catch (_) {}
      }
      return;
    }

    _isFading = true;
    try {
      await _ensurePlayerSessionAttached(
        player,
        config,
        applyAfterAttach: false,
        temporaryBypass: temporaryBypass,
      );
      if (epoch != _fadeEpoch) return;

      final bool activeFlip = _currentSnapshot.active != targetSnapshot.active;
      final bool involvesReverb =
          _currentSnapshot.reverbPreset != 0 || targetSnapshot.reverbPreset != 0;
      if (_supportsDynamicsProcessing && !activeFlip && !involvesReverb) {
        // 同为开启态的预设切换：分 4 步平滑插值过渡（不强行抬高低于 0.70 的场景音量，兼容睡眠渐弱）
        final fromSnapshot = _currentSnapshot;
        final double currentVol = player.volume.clamp(0.0, 1.0);
        final double startVol = currentVol;
        final double endVol = currentVol < 0.68 ? currentVol : targetVol;
        for (final t in const [0.28, 0.56, 0.82]) {
          if (epoch != _fadeEpoch) return;
          final stepSnap = _FxMorphSnapshot.lerp(fromSnapshot, targetSnapshot, t);
          await _invokePayloadImmediate(stepSnap.toPayload());
          _currentSnapshot = stepSnap;
          final stepVol = (startVol + (endVol - startVol) * t).clamp(0.0, 1.0);
          if ((player.volume - stepVol).abs() > 0.008) {
            await player.setVolume(stepVol);
          }
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        if (epoch != _fadeEpoch) return;
        await applyConfigImmediate(config, temporaryBypass: temporaryBypass);
        _currentSnapshot = targetSnapshot;
        _wasEffectivelyActive = targetSnapshot.active;
        await applySpeedAndPitch(player, config, temporaryBypass: temporaryBypass);
        if ((player.volume - endVol).abs() > 0.005) {
          await player.setVolume(endVol);
        }
      } else {
        // P0 真硬旁路切换（总开关翻转 / A/B 对比 / 混响挂载卸载）：
        // 短促平滑微淡出 (~45ms) -> 真正启用/停用原生效果器 -> 平滑恢复，绝不强行抬高睡眠渐弱低音量
        final double currentVol = player.volume.clamp(0.0, 1.0);
        final double restoreVol = currentVol < 0.68 ? currentVol : targetVol;
        if (currentVol > 0.04) {
          for (final factor in const [0.55, 0.22, 0.05]) {
            if (epoch != _fadeEpoch) return;
            await player.setVolume((currentVol * factor).clamp(0.0, 1.0));
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        }
        if (epoch != _fadeEpoch) return;
        await applyConfigImmediate(config, temporaryBypass: temporaryBypass);
        _currentSnapshot = targetSnapshot;
        _wasEffectivelyActive = targetSnapshot.active;
        await applySpeedAndPitch(player, config, temporaryBypass: temporaryBypass);
        await Future<void>.delayed(const Duration(milliseconds: 24));
        if (restoreVol > 0.04) {
          for (final ratio in const [0.35, 0.70, 1.0]) {
            if (epoch != _fadeEpoch) return;
            await player.setVolume((restoreVol * ratio).clamp(0.0, 1.0));
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        }
      }
    } catch (_) {
      try {
        if (epoch == _fadeEpoch) {
          await player.setVolume(targetVol);
        }
      } catch (_) {}
    } finally {
      if (epoch == _fadeEpoch) {
        _isFading = false;
        if ((player.volume - targetVol).abs() > 0.01) {
          try {
            await player.setVolume(targetVol);
          } catch (_) {}
        }
      }
    }
  }

  Future<void> _invokePayloadImmediate(Map<String, dynamic> payload) async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    try {
      final res = await _channel.invokeMethod<dynamic>('applyConfig', {
        'configJson': jsonEncode(payload),
      });
      if (res is Map && res['coalesced'] != true) {
        engineStatus.value = AudioFxEngineStatus.fromMap(res);
      }
    } catch (e) {
      engineStatus.value = AudioFxEngineStatus(
        sessionAttached: _attachedSessionId > 0,
        engineReady: false,
        activeEffect: false,
        bypassMode: 'error',
        lastApplySuccess: false,
        lastErrorCode: 'CHANNEL_EXCEPTION',
        lastErrorMessage: e.toString(),
      );
    }
  }

  Future<void> applyConfigImmediate(
    AudioFxConfig config, {
    bool temporaryBypass = false,
  }) async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    await _invokePayloadImmediate(config.toNativePayload(bypass: temporaryBypass));
  }

  /// 仅当倍速或变调真实变化时才调用 ExoPlayer setSpeed/setPitch，彻底消除 Sonic 重置爆音
  Future<void> applySpeedAndPitch(
    AudioPlayer? player,
    AudioFxConfig config, {
    bool temporaryBypass = false,
  }) async {
    final targetPlayer = player ?? _boundPlayer;
    if (targetPlayer == null || Platform.environment.containsKey('FLUTTER_TEST')) return;
    final active = config.enabled && !temporaryBypass;
    final double targetSpeed = active ? config.playbackSpeed.clamp(0.5, 2.0) : 1.0;
    final double targetPitch = active
        ? math.pow(2.0, config.pitchSemitones.clamp(-6.0, 6.0) / 12.0).toDouble()
        : 1.0;
    if ((targetSpeed - _lastSpeed).abs() > 0.001) {
      try {
        await targetPlayer.setSpeed(targetSpeed);
        _lastSpeed = targetSpeed;
      } catch (_) {}
    }
    if ((targetPitch - _lastPitch).abs() > 0.001) {
      try {
        await targetPlayer.setPitch(targetPitch);
        _lastPitch = targetPitch;
      } catch (_) {}
    }
  }

  Future<AudioFxHardwareCapabilities> getHardwareCapabilities() async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return const AudioFxHardwareCapabilities();
    }
    try {
      final res = await _channel.invokeMethod<dynamic>('getHardwareCapabilities');
      if (res is Map) {
        return AudioFxHardwareCapabilities(
          apiLevel: (res['apiLevel'] as num?)?.toInt() ?? 0,
          hasSpatializer: res['hasSpatializer'] == true,
          spatializerEnabled: res['spatializerEnabled'] == true,
          headTrackerAvailable: res['headTrackerAvailable'] == true,
          hasNativeDolby: res['hasNativeDolby'] == true,
          hasNativeHarman: res['hasNativeHarman'] == true,
          hasNativeDirac: res['hasNativeDirac'] == true,
          supportsDynamicsProcessing: res['supportsDynamicsProcessing'] == true,
          nativeEffectCount: (res['nativeEffectCount'] as num?)?.toInt() ?? 0,
          nativeDspReady: res['nativeDspReady'] == true,
          nativeIrLoaded: res['nativeIrLoaded'] == true,
        );
      }
    } catch (_) {}
    return const AudioFxHardwareCapabilities();
  }

  /// 轮询 C++20 NativeDspEngine 实时 True Peak、LUFS 与立体声相位相关性（仅在面板展开激活时读取）
  Future<NativeDspMetersSnapshot> pollNativeDspMeters() async {
    if (!canPollNativeMeters || !isNativeMetersActive) {
      return nativeMeters.value;
    }
    try {
      final res = await _channel.invokeMethod<dynamic>('getNativeDspStatus');
      if (res is Map) {
        final snap = NativeDspMetersSnapshot.fromMap(res);
        nativeMeters.value = snap;
        return snap;
      }
    } catch (_) {}
    return nativeMeters.value;
  }

  /// 调用 Android 系统文件选择器（SAF）选取 .irs / .wav / .vdc / .txt / .xyfx 效果文件并解析
  Future<({bool cancelled, AudioFxFileImportResult? result, String? error})>
  pickAndParseEffectFile() async {
    if (!Platform.isAndroid) {
      return (
        cancelled: false,
        result: null,
        error: '系统文件选择器仅在 Android 端可用，请在下方文本框直接粘贴 AutoEQ / .vdc / .xyfx 内容导入',
      );
    }
    try {
      final raw = await _localMediaChannel.invokeMethod<String>('pickAudioFxFile');
      if (raw == null || raw.isEmpty) {
        return (cancelled: true, result: null, error: null);
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['cancelled'] == true) {
        return (cancelled: true, result: null, error: null);
      }
      if (map['ok'] != true) {
        return (
          cancelled: false,
          result: null,
          error: map['error']?.toString() ?? '读取效果文件失败',
        );
      }
      final fileName = map['fileName']?.toString() ?? 'effect.txt';
      final savedPath = map['savedPath']?.toString() ?? '';
      final b64 = map['base64']?.toString() ?? '';
      final bytes = Uint8List.fromList(base64Decode(b64));
      final parsed = AudioFxFileCodec.importFromBytes(bytes, fileName: fileName);
      if (parsed.ok &&
          parsed.format == AudioFxFileFormat.impulseResponseWav &&
          savedPath.isNotEmpty) {
        try {
          await _channel.invokeMethod<dynamic>('loadNativeIrKernel', {
            'path': savedPath,
            'wetMix': 0.55,
          });
        } catch (_) {}
      }
      return (cancelled: false, result: parsed, error: parsed.ok ? null : parsed.error);
    } catch (e) {
      return (cancelled: false, result: null, error: '导入效果文件失败：$e');
    }
  }

  /// 将当前音效配置导出为 .xyfx 效果文件
  Future<({bool ok, bool cancelled, String? error})> exportEffectFile(
    AudioFxConfig fx,
  ) async {
    if (!Platform.isAndroid) {
      return (ok: false, cancelled: false, error: '文件导出仅在 Android 端可用');
    }
    try {
      final safeName = fx.presetName
          .trim()
          .replaceAll(RegExp(r'[^\w\u4e00-\u9fa5\-]+'), '_');
      final fileName = '${safeName.isEmpty ? 'XiangYue_Preset' : safeName}.xyfx';
      final content = AudioFxFileCodec.exportXyfxJson(fx);
      final raw = await _localMediaChannel.invokeMethod<String>(
        'exportAudioFxFile',
        <String, dynamic>{'fileName': fileName, 'content': content},
      );
      if (raw == null || raw.isEmpty) {
        return (ok: false, cancelled: true, error: null);
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['cancelled'] == true) {
        return (ok: false, cancelled: true, error: null);
      }
      return (
        ok: map['ok'] == true,
        cancelled: false,
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (ok: false, cancelled: false, error: '导出失败：$e');
    }
  }

  /// 探测本机 Root 状态、AudioFlinger 实时采样率/线程、原厂音效冲突及蓝牙 LDAC 码率
  Future<RootAudioDiagnosticSnapshot> probeRootAudioState() async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return const RootAudioDiagnosticSnapshot();
    }
    try {
      final res = await _channel.invokeMethod<dynamic>('probeRootAudioState');
      if (res is Map) {
        return RootAudioDiagnosticSnapshot.fromMap(res);
      }
    } catch (_) {}
    return const RootAudioDiagnosticSnapshot();
  }

  /// 执行 Root 系统级声学调教指令（LDAC 990k 锁定 / 原厂音效旁路 / 音频线程加速 / Systemless 模块）
  Future<RootAudioActionResult> executeRootAudioAction(String action) async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return const RootAudioActionResult(
        ok: false,
        message: 'Root 系统级调教仅在已授权 Root 的 Android 真机可用',
      );
    }
    try {
      final res = await _channel.invokeMethod<dynamic>(
        'executeRootAudioAction',
        <String, dynamic>{'action': action},
      );
      if (res is Map) {
        return RootAudioActionResult(
          ok: res['ok'] == true,
          message: res['message']?.toString() ?? '执行完成',
        );
      }
    } catch (e) {
      return RootAudioActionResult(ok: false, message: '执行失败：$e');
    }
    return const RootAudioActionResult(ok: false, message: '未收到原生通道响应');
  }

  Future<void> release() async {
    _fadeEpoch++;
    _isFading = false;
    _wasEffectivelyActive = null;
    _currentSnapshot = _FxMorphSnapshot.flatBypass;
    _debounce?.cancel();
    _boundPlayer = null;
    _lastSpeed = 1.0;
    _lastPitch = 1.0;
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    try {
      await _channel.invokeMethod('release');
    } catch (_) {}
    _attachedSessionId = 0;
  }
}
