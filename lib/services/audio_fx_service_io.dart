import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import '../models/player_settings.dart';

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

    double attenDb = cfg.limiterEnabled ? 0.35 : 0.0;
    if (cfg.virtualizer > 0) {
      attenDb += (cfg.virtualizer / 1000.0).clamp(0.0, 1.0) * 1.15;
    }
    if (cfg.reverbPreset != ReverbRoomPreset.off) {
      attenDb += 1.35;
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
      if (_supportsDynamicsProcessing && !activeFlip) {
        // 音效持续开启中切换预设：直接从当前实时快照分 4 步平滑插值过渡到目标快照
        final fromSnapshot = _currentSnapshot;
        final double startVol = player.volume.clamp(0.70, 1.0);
        for (final t in const [0.28, 0.56, 0.82]) {
          if (epoch != _fadeEpoch) return;
          final stepSnap = _FxMorphSnapshot.lerp(fromSnapshot, targetSnapshot, t);
          await _invokePayloadImmediate(stepSnap.toPayload());
          _currentSnapshot = stepSnap;
          final stepVol = (startVol + (targetVol - startVol) * t).clamp(0.70, 1.0);
          if ((player.volume - stepVol).abs() > 0.008) {
            await player.setVolume(stepVol);
          }
          await Future<void>.delayed(const Duration(milliseconds: 18));
        }
        if (epoch != _fadeEpoch) return;
        await applyConfigImmediate(config, temporaryBypass: temporaryBypass);
        _currentSnapshot = targetSnapshot;
        _wasEffectivelyActive = targetSnapshot.active;
        await applySpeedAndPitch(player, config, temporaryBypass: temporaryBypass);
        if ((player.volume - targetVol).abs() > 0.005) {
          await player.setVolume(targetVol);
        }
      } else {
        // 开关翻转（开启/关闭音效或进入纯净直通）：短促平滑压低音量 -> 挂载/卸载原生效果器 -> 平滑恢复，彻底无爆音且关闭后 100% 纯净原声
        final double startVol = player.volume.clamp(0.08, 1.0);
        for (final factor in const [0.60, 0.28, 0.08]) {
          if (epoch != _fadeEpoch) return;
          await player.setVolume((startVol * factor).clamp(0.06, 1.0));
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        if (epoch != _fadeEpoch) return;
        await applyConfigImmediate(config, temporaryBypass: temporaryBypass);
        _currentSnapshot = targetSnapshot;
        _wasEffectivelyActive = targetSnapshot.active;
        await applySpeedAndPitch(player, config, temporaryBypass: temporaryBypass);
        await Future<void>.delayed(const Duration(milliseconds: 36));
        for (final ratio in const [0.32, 0.66, 1.0]) {
          if (epoch != _fadeEpoch) return;
          await player.setVolume((targetVol * ratio).clamp(0.08, 1.0));
          await Future<void>.delayed(const Duration(milliseconds: 18));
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
      await _channel.invokeMethod('applyConfig', {
        'configJson': jsonEncode(payload),
      });
    } catch (_) {}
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
