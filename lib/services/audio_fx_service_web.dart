import 'package:just_audio/just_audio.dart';
import '../models/player_settings.dart';

/// Web 端音频音效服务桩实现
class AudioFxService {
  AudioFxService._();

  static final AudioFxService instance = AudioFxService._();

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

  Future<void> release() async {}
}
