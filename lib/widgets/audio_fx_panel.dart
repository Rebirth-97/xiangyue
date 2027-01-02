import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../core/spotlight/spotlight_config.dart';
import '../core/spotlight/targets/target_registry.dart';
import '../features/onboarding/guides/equalizer_guide.dart';
import '../models/player_settings.dart';
import '../services/audio_fx_file_codec.dart';
import '../services/audio_fx_service_web.dart'
    if (dart.library.io) '../services/audio_fx_service_io.dart';
import '../services/root_audio_tuner_models.dart';
import '../services/mood_theme_engine.dart';

/// 母带级音频声学工作站控制台（24段32-bit浮点引擎 · 10/20段双模均衡 · 动态去齿音 · 空气泛音激励 · 器材声底匹配 · 口令分享）
class AudioFxPanel extends StatefulWidget {
  const AudioFxPanel({
    super.key,
    required this.fx,
    required this.accentColor,
    required this.onChanged,
    this.onDiscreteChanged,
    this.onTemporaryBypassChanged,
    this.currentMood,
    this.currentSongTitle,
    this.compact = false,
    this.darkSurface = false,
    this.metersActive = true,
  });

  final AudioFxConfig fx;
  final Color accentColor;
  final VoidCallback onChanged;
  final VoidCallback? onDiscreteChanged;
  final ValueChanged<bool>? onTemporaryBypassChanged;
  final SongMood? currentMood;
  final String? currentSongTitle;
  final bool compact;
  final bool darkSurface;

  /// 是否允许实时获取 True Peak 数据并播放电平表动画（侧滑抽屉未滑出或正在收起时自动为 false）
  final bool metersActive;

  @override
  State<AudioFxPanel> createState() => _AudioFxPanelState();
}

/// 均衡器与声学参数单步撤销快照（一次滑动或点击保存为一个完整操作步）
class _EqUndoSnapshot {
  const _EqUndoSnapshot({
    required this.enabled,
    required this.presetId,
    required this.presetName,
    required this.bandGains,
    required this.fineBandGains20,
    required this.useFine20Bands,
    required this.master20BandMode,
    required this.bassBoost,
    required this.virtualizer,
    required this.reverbPreset,
    required this.mbcMode,
    required this.mbcStrength,
    required this.tubeWarmth,
    required this.vocalEnhance,
    required this.toneTilt,
    required this.deEsser,
    required this.airExciter,
    required this.acousticProfile,
    required this.loudnessGainMb,
    required this.limiterEnabled,
    required this.limiterThresholdDb,
    required this.preAmpDb,
    required this.channelBalance,
    required this.playbackSpeed,
    required this.pitchSemitones,
  });

  factory _EqUndoSnapshot.capture(AudioFxConfig fx) {
    return _EqUndoSnapshot(
      enabled: fx.enabled,
      presetId: fx.presetId,
      presetName: fx.presetName,
      bandGains: List<double>.from(fx.bandGains, growable: false),
      fineBandGains20: List<double>.from(fx.fineBandGains20, growable: false),
      useFine20Bands: fx.useFine20Bands,
      master20BandMode: fx.master20BandMode,
      bassBoost: fx.bassBoost,
      virtualizer: fx.virtualizer,
      reverbPreset: fx.reverbPreset,
      mbcMode: fx.mbcMode,
      mbcStrength: fx.mbcStrength,
      tubeWarmth: fx.tubeWarmth,
      vocalEnhance: fx.vocalEnhance,
      toneTilt: fx.toneTilt,
      deEsser: fx.deEsser,
      airExciter: fx.airExciter,
      acousticProfile: fx.acousticProfile,
      loudnessGainMb: fx.loudnessGainMb,
      limiterEnabled: fx.limiterEnabled,
      limiterThresholdDb: fx.limiterThresholdDb,
      preAmpDb: fx.preAmpDb,
      channelBalance: fx.channelBalance,
      playbackSpeed: fx.playbackSpeed,
      pitchSemitones: fx.pitchSemitones,
    );
  }

  final bool enabled;
  final String presetId;
  final String presetName;
  final List<double> bandGains;
  final List<double> fineBandGains20;
  final bool useFine20Bands;
  final bool master20BandMode;
  final int bassBoost;
  final int virtualizer;
  final ReverbRoomPreset reverbPreset;
  final MbcMode mbcMode;
  final double mbcStrength;
  final double tubeWarmth;
  final double vocalEnhance;
  final double toneTilt;
  final double deEsser;
  final double airExciter;
  final HeadphoneAcousticProfile acousticProfile;
  final int loudnessGainMb;
  final bool limiterEnabled;
  final double limiterThresholdDb;
  final double preAmpDb;
  final double channelBalance;
  final double playbackSpeed;
  final double pitchSemitones;

  bool sameAs(AudioFxConfig fx) {
    if (enabled != fx.enabled ||
        presetId != fx.presetId ||
        presetName != fx.presetName ||
        useFine20Bands != fx.useFine20Bands ||
        master20BandMode != fx.master20BandMode ||
        bassBoost != fx.bassBoost ||
        virtualizer != fx.virtualizer ||
        reverbPreset != fx.reverbPreset ||
        mbcMode != fx.mbcMode ||
        acousticProfile != fx.acousticProfile ||
        loudnessGainMb != fx.loudnessGainMb ||
        limiterEnabled != fx.limiterEnabled) {
      return false;
    }
    if ((mbcStrength - fx.mbcStrength).abs() > 1e-4 ||
        (tubeWarmth - fx.tubeWarmth).abs() > 1e-4 ||
        (vocalEnhance - fx.vocalEnhance).abs() > 1e-4 ||
        (toneTilt - fx.toneTilt).abs() > 1e-4 ||
        (deEsser - fx.deEsser).abs() > 1e-4 ||
        (airExciter - fx.airExciter).abs() > 1e-4 ||
        (limiterThresholdDb - fx.limiterThresholdDb).abs() > 1e-4 ||
        (preAmpDb - fx.preAmpDb).abs() > 1e-4 ||
        (channelBalance - fx.channelBalance).abs() > 1e-4 ||
        (playbackSpeed - fx.playbackSpeed).abs() > 1e-4 ||
        (pitchSemitones - fx.pitchSemitones).abs() > 1e-4) {
      return false;
    }
    for (int i = 0; i < 10 && i < fx.bandGains.length; i++) {
      if ((bandGains[i] - fx.bandGains[i]).abs() > 1e-4) return false;
    }
    for (int i = 0; i < 20 && i < fx.fineBandGains20.length; i++) {
      if ((fineBandGains20[i] - fx.fineBandGains20[i]).abs() > 1e-4) return false;
    }
    return true;
  }

  void restoreTo(AudioFxConfig fx) {
    fx.enabled = enabled;
    fx.presetId = presetId;
    fx.presetName = presetName;
    for (int i = 0; i < 10 && i < fx.bandGains.length; i++) {
      fx.bandGains[i] = bandGains[i];
    }
    for (int i = 0; i < 20 && i < fx.fineBandGains20.length; i++) {
      fx.fineBandGains20[i] = fineBandGains20[i];
    }
    fx.useFine20Bands = useFine20Bands;
    fx.master20BandMode = master20BandMode;
    fx.bassBoost = bassBoost;
    fx.virtualizer = virtualizer;
    fx.reverbPreset = reverbPreset;
    fx.mbcMode = mbcMode;
    fx.mbcStrength = mbcStrength;
    fx.tubeWarmth = tubeWarmth;
    fx.vocalEnhance = vocalEnhance;
    fx.toneTilt = toneTilt;
    fx.deEsser = deEsser;
    fx.airExciter = airExciter;
    fx.acousticProfile = acousticProfile;
    fx.loudnessGainMb = loudnessGainMb;
    fx.limiterEnabled = limiterEnabled;
    fx.limiterThresholdDb = limiterThresholdDb;
    fx.preAmpDb = preAmpDb;
    fx.channelBalance = channelBalance;
    fx.playbackSpeed = playbackSpeed;
    fx.pitchSemitones = pitchSemitones;
  }
}

class _AudioFxPanelState extends State<AudioFxPanel> {
  static const int _maxUndoSteps = 30;
  static const List<String> _band10Labels = [
    '31',
    '62',
    '125',
    '250',
    '500',
    '1k',
    '2k',
    '4k',
    '8k',
    '16k',
  ];

  final List<_EqUndoSnapshot> _undoStack = <_EqUndoSnapshot>[];
  final List<_EqUndoSnapshot> _redoStack = <_EqUndoSnapshot>[];
  _EqUndoSnapshot? _pendingGestureSnapshot;
  bool _gestureRecordedUndo = false;

  bool _isHoldingBypass = false;
  int _activeEffectSection = 0; // 0: 毒声·动态, 1: 低频·声场, 2: 母带·播控
  AudioFxPresetCategory _selectedCategory = AudioFxPresetCategory.all;
  String? _inlineBannerTip;
  final GlobalKey _guideMasterHeaderKey = GlobalKey();
  final GlobalKey _guidePresetsStripKey = GlobalKey();
  final GlobalKey _guideEqSectionKey = GlobalKey();
  Timer? _inlineTipTimer;
  Timer? _metersPollTimer;
  bool _metersAcquired = false;

  void _syncMetersLifecycle() {
    if (widget.metersActive) {
      if (!_metersAcquired) {
        _metersAcquired = true;
        unawaited(AudioFxService.instance.acquireNativeMeters());
      }
      if (AudioFxService.instance.canPollNativeMeters && _metersPollTimer == null) {
        unawaited(AudioFxService.instance.pollNativeDspMeters());
        _metersPollTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
          if (mounted && widget.metersActive) {
            unawaited(AudioFxService.instance.pollNativeDspMeters());
          }
        });
      }
    } else {
      _metersPollTimer?.cancel();
      _metersPollTimer = null;
      if (_metersAcquired) {
        _metersAcquired = false;
        unawaited(AudioFxService.instance.releaseNativeMeters());
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _syncMetersLifecycle();
    if (widget.darkSurface) {
      _registerEqualizerGuideTargets();
    }
  }

  void _registerEqualizerGuideTargets() {
    final registry = GuideTargetRegistry.instance;
    registry.register(
      id: EqualizerGuideTargets.masterHeader,
      key: _guideMasterHeaderKey,
      route: EqualizerGuideTargets.route,
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 18.0,
      priority: 95,
    );
    registry.register(
      id: EqualizerGuideTargets.presetsStrip,
      key: _guidePresetsStripKey,
      route: EqualizerGuideTargets.route,
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 16.0,
      priority: 85,
    );
    registry.register(
      id: EqualizerGuideTargets.eqSection,
      key: _guideEqSectionKey,
      route: EqualizerGuideTargets.route,
      shape: SpotlightShape.roundedRect,
      padding: 6.0,
      radius: 18.0,
      priority: 75,
    );
  }

  void _unregisterEqualizerGuideTargets() {
    final registry = GuideTargetRegistry.instance;
    registry.unregister(
      EqualizerGuideTargets.masterHeader,
      onlyIfKeyMatches: _guideMasterHeaderKey,
    );
    registry.unregister(
      EqualizerGuideTargets.presetsStrip,
      onlyIfKeyMatches: _guidePresetsStripKey,
    );
    registry.unregister(
      EqualizerGuideTargets.eqSection,
      onlyIfKeyMatches: _guideEqSectionKey,
    );
  }

  @override
  void didUpdateWidget(covariant AudioFxPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.metersActive != oldWidget.metersActive) {
      _syncMetersLifecycle();
    }
  }

  @override
  void dispose() {
    _unregisterEqualizerGuideTargets();
    _inlineTipTimer?.cancel();
    _metersPollTimer?.cancel();
    _metersPollTimer = null;
    if (_metersAcquired) {
      _metersAcquired = false;
      unawaited(AudioFxService.instance.releaseNativeMeters());
    }
    super.dispose();
  }

  bool get _canUndo => _undoStack.isNotEmpty;
  bool get _canRedo => _redoStack.isNotEmpty;

  void _pushUndoSnapshot([_EqUndoSnapshot? explicit]) {
    final snap = explicit ?? _EqUndoSnapshot.capture(widget.fx);
    if (_undoStack.isNotEmpty && _undoStack.last.sameAs(widget.fx) && explicit == null) {
      return;
    }
    _redoStack.clear();
    _undoStack.add(snap);
    if (_undoStack.length > _maxUndoSteps) {
      _undoStack.removeAt(0);
    }
  }

  void _beginContinuousAdjustment() {
    _pendingGestureSnapshot = _EqUndoSnapshot.capture(widget.fx);
    _gestureRecordedUndo = false;
  }

  void _commitContinuousAdjustmentIfNeeded() {
    if (_gestureRecordedUndo) return;
    final snap = _pendingGestureSnapshot;
    if (snap != null) {
      _pushUndoSnapshot(snap);
      _gestureRecordedUndo = true;
    } else {
      _pushUndoSnapshot();
      _gestureRecordedUndo = true;
    }
  }

  void _endContinuousAdjustment() {
    _pendingGestureSnapshot = null;
    _gestureRecordedUndo = false;
  }

  void _undoLastAdjustment() {
    if (_undoStack.isEmpty) return;
    HapticFeedback.selectionClick();
    _redoStack.add(_EqUndoSnapshot.capture(widget.fx));
    if (_redoStack.length > _maxUndoSteps) {
      _redoStack.removeAt(0);
    }
    final prev = _undoStack.removeLast();
    prev.restoreTo(widget.fx);
    _pendingGestureSnapshot = null;
    _gestureRecordedUndo = false;
    setState(() {});
    _emitDiscrete();
  }

  void _redoLastAdjustment() {
    if (_redoStack.isEmpty) return;
    HapticFeedback.selectionClick();
    _undoStack.add(_EqUndoSnapshot.capture(widget.fx));
    if (_undoStack.length > _maxUndoSteps) {
      _undoStack.removeAt(0);
    }
    final next = _redoStack.removeLast();
    next.restoreTo(widget.fx);
    _pendingGestureSnapshot = null;
    _gestureRecordedUndo = false;
    setState(() {});
    _emitDiscrete();
  }

  void _applySmartMoodPreset() {
    final mood = widget.currentMood ?? SongMood.healing;
    final targetId = AudioFxConfig.recommendedPresetIdForMood(mood.name);
    final preset = AudioFxPresets.byId(targetId) ?? AudioFxPresets.all[1];
    HapticFeedback.mediumImpact();
    _pushUndoSnapshot();
    widget.fx.applyPreset(preset);
    setState(() => _selectedCategory = AudioFxPresetCategory.all);
    _showInlineTip('已按当前曲风智能匹配「${preset.name}」');
    _emitDiscrete();
  }

  Color get _inkPrimary =>
      widget.darkSurface ? Colors.white : const Color(0xFF162A40);
  Color get _inkSecondary =>
      widget.darkSurface ? Colors.white70 : const Color(0xFF5D748B);
  Color get _cardBg => widget.darkSurface
      ? Colors.white.withValues(alpha: 0.08)
      : Colors.white;
  Color get _cardBorder => widget.darkSurface
      ? Colors.white.withValues(alpha: 0.14)
      : const Color(0xFFE1ECF5);
  Color get _chipBg => widget.darkSurface
      ? Colors.white.withValues(alpha: 0.07)
      : const Color(0xFFF3F7FB);

  void _showInlineTip(String tip) {
    _inlineTipTimer?.cancel();
    setState(() => _inlineBannerTip = tip);
    _inlineTipTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _inlineBannerTip == tip) {
        setState(() => _inlineBannerTip = null);
      }
    });
  }

  void _emitDiscrete() {
    if (widget.onDiscreteChanged != null) {
      widget.onDiscreteChanged!();
    } else {
      widget.onChanged();
    }
  }

  void _emitChanged({bool markCustom = false, bool discrete = false}) {
    bool implicitlyEnabled = false;
    if (markCustom) {
      widget.fx.presetId = 'custom';
      widget.fx.presetName = '自定义精调';
      if (!widget.fx.enabled) {
        widget.fx.enabled = true;
        implicitlyEnabled = true;
      }
    }
    setState(() {});
    if (discrete || implicitlyEnabled) {
      _emitDiscrete();
    } else {
      widget.onChanged();
    }
  }

  void _applyBuiltInPreset(AudioFxPreset preset) {
    HapticFeedback.selectionClick();
    _pushUndoSnapshot();
    widget.fx.applyPreset(preset);
    setState(() {});
    _emitDiscrete();
  }

  void _applyCustomPreset(CustomEqPreset custom) {
    HapticFeedback.selectionClick();
    _pushUndoSnapshot();
    widget.fx.enabled = true;
    widget.fx.presetId = custom.id;
    widget.fx.presetName = custom.name;
    for (int i = 0; i < 10 && i < custom.bandGains.length; i++) {
      widget.fx.bandGains[i] = custom.bandGains[i].clamp(-12.0, 12.0);
    }
    for (int i = 0; i < 20 && i < custom.fineBandGains20.length; i++) {
      widget.fx.fineBandGains20[i] = custom.fineBandGains20[i].clamp(-12.0, 12.0);
    }
    widget.fx.useFine20Bands = custom.useFine20Bands;
    if (!custom.useFine20Bands) {
      widget.fx.syncFine20From10();
    }
    widget.fx.bassBoost = custom.bassBoost;
    widget.fx.virtualizer = custom.virtualizer;
    widget.fx.reverbPreset = custom.reverbPreset;
    widget.fx.mbcMode = custom.mbcMode;
    widget.fx.mbcStrength = custom.mbcStrength;
    widget.fx.tubeWarmth = custom.tubeWarmth;
    widget.fx.vocalEnhance = custom.vocalEnhance;
    widget.fx.toneTilt = custom.toneTilt;
    widget.fx.deEsser = custom.deEsser;
    widget.fx.airExciter = custom.airExciter;
    widget.fx.acousticProfile = custom.acousticProfile;
    widget.fx.loudnessGainMb = custom.loudnessGainMb;
    widget.fx.preAmpDb = custom.preAmpDb;
    widget.fx.limiterEnabled = custom.limiterEnabled;
    widget.fx.limiterThresholdDb = custom.limiterThresholdDb;
    widget.fx.channelBalance = custom.channelBalance;
    widget.fx.playbackSpeed = custom.playbackSpeed;
    widget.fx.pitchSemitones = custom.pitchSemitones;
    setState(() {});
    _emitDiscrete();
  }

  void _resetAll() {
    HapticFeedback.mediumImpact();
    _pushUndoSnapshot();
    widget.fx.resetToFlat();
    setState(() {});
    _emitDiscrete();
  }

  Future<void> _openSavePresetDialog() async {
    final ctrl = TextEditingController(
      text: widget.fx.presetId == 'custom'
          ? '我的毒声 ${widget.fx.customPresets.length + 1}'
          : '${widget.fx.presetName} 精调',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存为自定义声学预设'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 16,
          decoration: const InputDecoration(
            hintText: '输入预设名称，如：贴耳女毒 / 深夜大耳',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    final id = 'custom_${DateTime.now().millisecondsSinceEpoch}';
    final preset = CustomEqPreset(
      id: id,
      name: name,
      bandGains: List<double>.from(widget.fx.bandGains),
      fineBandGains20: List<double>.from(widget.fx.fineBandGains20),
      useFine20Bands: widget.fx.useFine20Bands,
      bassBoost: widget.fx.bassBoost,
      virtualizer: widget.fx.virtualizer,
      reverbPreset: widget.fx.reverbPreset,
      mbcMode: widget.fx.mbcMode,
      mbcStrength: widget.fx.mbcStrength,
      tubeWarmth: widget.fx.tubeWarmth,
      vocalEnhance: widget.fx.vocalEnhance,
      toneTilt: widget.fx.toneTilt,
      deEsser: widget.fx.deEsser,
      airExciter: widget.fx.airExciter,
      acousticProfile: widget.fx.acousticProfile,
      loudnessGainMb: widget.fx.loudnessGainMb,
      preAmpDb: widget.fx.preAmpDb,
      limiterEnabled: widget.fx.limiterEnabled,
      limiterThresholdDb: widget.fx.limiterThresholdDb,
      channelBalance: widget.fx.channelBalance,
      playbackSpeed: widget.fx.playbackSpeed,
      pitchSemitones: widget.fx.pitchSemitones,
    );
    widget.fx.customPresets.removeWhere((e) => e.name == name);
    widget.fx.customPresets.insert(0, preset);
    widget.fx.presetId = id;
    widget.fx.presetName = name;
    setState(() {});
    _showInlineTip('已保存预设「$name」（长按预设胶囊可删除）');
    widget.onChanged();
  }

  Future<void> _openShareImportDialog() async {
    final fx = widget.fx;
    final shareCode = fx.encodeShareCode();
    final shareMessage = '【享乐母带调音分享】「${fx.presetName}」复制本段口令打开《享乐》右侧调音台即可一键复刻：$shareCode';
    final importCtrl = TextEditingController();
    String? errorMsg;

    final imported = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('调音口令分享与一键导入'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前调音：「${fx.presetName}」',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    shareCode,
                    maxLines: 3,
                    style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('audio_fx_copy_share_code_btn'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: shareMessage));
                      if (ctx.mounted) {
                        Navigator.pop(ctx, false);
                      }
                      _showInlineTip('已复制调音分享口令，可直接发给好友');
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('一键复制当前调音分享口令'),
                  ),
                ),
                const Divider(height: 22),
                const Text(
                  '导入他人调音口令（支持整段分享文案粘贴）',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const ValueKey('audio_fx_import_code_input'),
                  controller: importCtrl,
                  minLines: 2,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: '粘贴包含 XYEQ://v2.... 的调音口令',
                    errorText: errorMsg,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: '从剪贴板粘贴',
                      icon: const Icon(Icons.content_paste_rounded, size: 18),
                      onPressed: () async {
                        final data = await Clipboard.getData(Clipboard.kTextPlain);
                        final text = data?.text?.trim() ?? '';
                        if (text.isNotEmpty) {
                          importCtrl.text = text;
                          setDialogState(() => errorMsg = null);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
            FilledButton(
              key: const ValueKey('audio_fx_confirm_import_btn'),
              onPressed: () {
                final beforeImport = _EqUndoSnapshot.capture(fx);
                final ok = fx.tryImportShareCode(importCtrl.text.trim());
                if (ok) {
                  _pushUndoSnapshot(beforeImport);
                  Navigator.pop(ctx, true);
                } else {
                  setDialogState(() => errorMsg = '未识别到有效的 XYEQ://v2 调音口令');
                }
              },
              child: const Text('导入并应用'),
            ),
          ],
        ),
      ),
    );
    importCtrl.dispose();
    if (imported == true) {
      HapticFeedback.mediumImpact();
      setState(() => _selectedCategory = AudioFxPresetCategory.all);
      _showInlineTip('已导入并应用「${fx.presetName}」调音方案');
      _emitDiscrete();
    }
  }

  void _applyImportedEffectPreset(CustomEqPreset cp) {
    final fx = widget.fx;
    _pushUndoSnapshot();
    fx.customPresets.removeWhere((e) => e.name == cp.name);
    fx.customPresets.insert(0, cp);
    for (int i = 0; i < 10 && i < cp.bandGains.length; i++) {
      fx.bandGains[i] = cp.bandGains[i];
    }
    for (int i = 0; i < 20 && i < cp.fineBandGains20.length; i++) {
      fx.fineBandGains20[i] = cp.fineBandGains20[i];
    }
    fx.useFine20Bands = cp.useFine20Bands;
    fx.bassBoost = cp.bassBoost;
    fx.virtualizer = cp.virtualizer;
    fx.reverbPreset = cp.reverbPreset;
    fx.mbcMode = cp.mbcMode;
    fx.mbcStrength = cp.mbcStrength;
    fx.tubeWarmth = cp.tubeWarmth;
    fx.vocalEnhance = cp.vocalEnhance;
    fx.toneTilt = cp.toneTilt;
    fx.deEsser = cp.deEsser;
    fx.airExciter = cp.airExciter;
    fx.acousticProfile = cp.acousticProfile;
    fx.loudnessGainMb = cp.loudnessGainMb;
    fx.preAmpDb = cp.preAmpDb;
    fx.limiterEnabled = cp.limiterEnabled;
    fx.limiterThresholdDb = cp.limiterThresholdDb;
    fx.channelBalance = cp.channelBalance;
    fx.playbackSpeed = cp.playbackSpeed;
    fx.pitchSemitones = cp.pitchSemitones;
    fx.presetId = cp.id;
    fx.presetName = cp.name;
    fx.enabled = true;
    setState(() => _selectedCategory = AudioFxPresetCategory.all);
    _emitDiscrete();
  }

  Future<void> _openEffectFileCenterDialog() async {
    final fx = widget.fx;
    final hwCaps = await AudioFxService.instance.getHardwareCapabilities();
    if (!mounted) return;

    final appliedResult = await showDialog<AudioFxFileImportResult>(
      context: context,
      builder: (ctx) => _EffectFileCenterDialog(
        fx: fx,
        hwCaps: hwCaps,
        onExportTip: _showInlineTip,
      ),
    );

    if (appliedResult != null &&
        appliedResult.ok &&
        appliedResult.preset != null &&
        mounted) {
      HapticFeedback.mediumImpact();
      _applyImportedEffectPreset(appliedResult.preset!);
      _showInlineTip(
        appliedResult.summary.isNotEmpty
            ? appliedResult.summary
            : '已导入「${appliedResult.presetName}」',
      );
    }
  }

  Future<void> _openManageCustomPresetDialog(CustomEqPreset cp) async {
    final ctrl = TextEditingController(text: cp.name);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('管理自定义声学预设'),
        content: TextField(
          key: const ValueKey('audio_fx_rename_preset_input'),
          controller: ctrl,
          autofocus: true,
          maxLength: 16,
          decoration: const InputDecoration(
            labelText: '预设名称',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('audio_fx_delete_preset_btn'),
            onPressed: () => Navigator.pop(ctx, '__DELETE__'),
            child: const Text('删除预设', style: TextStyle(color: Colors.redAccent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('audio_fx_confirm_rename_preset_btn'),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存名称'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (action == null || !mounted) return;
    final fx = widget.fx;
    if (action == '__DELETE__') {
      HapticFeedback.mediumImpact();
      setState(() {
        fx.customPresets.removeWhere((e) => e.id == cp.id);
        if (fx.presetId == cp.id) {
          fx.presetId = 'custom';
          fx.presetName = '自定义精调';
        }
      });
      _showInlineTip('已删除预设「${cp.name}」');
      widget.onChanged();
      return;
    }
    if (action.isEmpty || action == cp.name) return;
    final idx = fx.customPresets.indexWhere((e) => e.id == cp.id);
    if (idx < 0) return;
    final renamed = CustomEqPreset(
      id: cp.id,
      name: action,
      bandGains: cp.bandGains,
      fineBandGains20: cp.fineBandGains20,
      useFine20Bands: cp.useFine20Bands,
      bassBoost: cp.bassBoost,
      virtualizer: cp.virtualizer,
      reverbPreset: cp.reverbPreset,
      mbcMode: cp.mbcMode,
      mbcStrength: cp.mbcStrength,
      tubeWarmth: cp.tubeWarmth,
      vocalEnhance: cp.vocalEnhance,
      toneTilt: cp.toneTilt,
      deEsser: cp.deEsser,
      airExciter: cp.airExciter,
      acousticProfile: cp.acousticProfile,
      loudnessGainMb: cp.loudnessGainMb,
      preAmpDb: cp.preAmpDb,
      limiterEnabled: cp.limiterEnabled,
      limiterThresholdDb: cp.limiterThresholdDb,
      channelBalance: cp.channelBalance,
      playbackSpeed: cp.playbackSpeed,
      pitchSemitones: cp.pitchSemitones,
    );
    setState(() {
      fx.customPresets[idx] = renamed;
      if (fx.presetId == cp.id) {
        fx.presetName = action;
      }
    });
    _showInlineTip('已将预设重命名为「$action」');
    widget.onChanged();
  }

  Future<void> _openRootAudioLabDialog() async {
    final initialSnap = await AudioFxService.instance.probeRootAudioState();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _RootAudioLabDialog(
        initialSnapshot: initialSnap,
        onStatusTip: _showInlineTip,
      ),
    );
  }

  String _activeSummaryText() {
    final fx = widget.fx;
    if (!fx.enabled) return '0dB 线性常驻直通 · 还原母带本色';
    if (_isHoldingBypass) return 'A/B 原声无损对比中（松手丝滑恢复）';
    final tags = <String>[fx.presetName];
    if (fx.acousticProfile != HeadphoneAcousticProfile.referenceFlat) {
      tags.add(fx.acousticProfile.label);
    }
    if (fx.deEsser >= 0.08) tags.add('柔齿音${(fx.deEsser * 100).round()}%');
    if (fx.airExciter >= 0.08) tags.add('空气${(fx.airExciter * 100).round()}%');
    if (fx.tubeWarmth >= 0.08) tags.add('胆味');
    if (fx.mbcMode != MbcMode.off) tags.add(fx.mbcMode.shortLabel);
    if (fx.bassBoost >= 50) tags.add('低潜${(fx.bassBoost / 10).round()}%');
    if (fx.virtualizer >= 50) tags.add('脱塞3D');
    if (fx.reverbPreset != ReverbRoomPreset.off) tags.add(fx.reverbPreset.label);
    if ((fx.playbackSpeed - 1.0).abs() >= 0.02) {
      tags.add('${fx.playbackSpeed.toStringAsFixed(2)}x');
    }
    if (fx.pitchSemitones.abs() >= 0.1) {
      tags.add('${fx.pitchSemitones > 0 ? '+' : ''}${fx.pitchSemitones.toStringAsFixed(1)}半音');
    }
    return tags.join(' · ');
  }

  String _activePresetSubtitle() {
    final fx = widget.fx;
    if (!fx.enabled) {
      return '24 段浮点滤波器组已处于 0.0dB 透明直通待命，开启瞬间零爆音切换';
    }
    final builtIn = AudioFxPresets.byId(fx.presetId);
    if (builtIn != null) return builtIn.subtitle;
    if (fx.presetId.startsWith('custom_') ||
        fx.presetId.startsWith('fxfile_') ||
        fx.presetId.startsWith('autoeq_') ||
        fx.presetId.startsWith('geq_') ||
        fx.presetId.startsWith('vdc_') ||
        fx.presetId.startsWith('irs_')) {
      return '自定义母带声学预设 · ${fx.useFine20Bands ? "20段精细分频曲线" : "10段均衡曲线"}（长按胶囊可重命名/删除）';
    }
    return '手动精调模式 · 可点上方「存预设」收藏或点「调音码」一键分享';
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor;
    final fx = widget.fx;
    final netCeilingDb = fx.estimateNetSafetyCeilingDb();
    final composite20 = fx.computeCompositeResponse20();

    final filteredPresets = _selectedCategory == AudioFxPresetCategory.all
        ? AudioFxPresets.all
        : AudioFxPresets.all
              .where((p) => p.id == 'flat' || p.category == _selectedCategory)
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 顶部母带总控台 + 实时声学净余量表头 + A/B 对比 + 存预设 + 调音口令 + 重置
        Container(
          key: _guideMasterHeaderKey,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: fx.enabled ? accent.withValues(alpha: 0.48) : _cardBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: fx.enabled
                          ? accent.withValues(alpha: 0.18)
                          : _chipBg,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.equalizer_rounded,
                      color: fx.enabled ? accent : _inkSecondary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '24段 32-bit 母带声学工作站',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _buildHeadroomBadge(fx.enabled, netCeilingDb, accent),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _activeSummaryText(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _isHoldingBypass ? Colors.amber : _inkSecondary,
                            fontSize: 11,
                            fontWeight: _isHoldingBypass
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: const ValueKey('audio_fx_master_switch'),
                    value: fx.enabled,
                    activeThumbColor: accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      fx.enabled = v;
                      setState(() {});
                      _emitDiscrete();
                    },
                  ),
                ],
              ),
              ValueListenableBuilder<AudioFxEngineStatus>(
                valueListenable: AudioFxService.instance.engineStatus,
                builder: (context, status, _) {
                  final showWarn = status.bypassMode == 'spatializer_guard' ||
                      (!status.lastApplySuccess && status.lastErrorMessage.isNotEmpty);
                  if (!showWarn) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      key: const ValueKey('audio_fx_engine_status_banner'),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.withValues(alpha: 0.55)),
                      ),
                      child: Text(
                        status.lastErrorMessage.isNotEmpty
                            ? status.lastErrorMessage
                            : '引擎保护性旁路中（${status.bypassMode}）',
                        style: TextStyle(
                          color: widget.darkSurface
                              ? Colors.amber.shade200
                              : Colors.amber.shade900,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (_inlineBannerTip != null) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _inlineBannerTip!,
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              if (widget.metersActive)
                ValueListenableBuilder<NativeDspMetersSnapshot>(
                  valueListenable: AudioFxService.instance.nativeMeters,
                  builder: (context, meters, _) => _NativeDspMetersBar(
                    meters: meters,
                    fxEnabled: fx.enabled,
                    animate: true,
                    accent: accent,
                    inkPrimary: _inkPrimary,
                    inkSecondary: _inkSecondary,
                    chipBg: _chipBg,
                    cardBorder: _cardBorder,
                  ),
                )
              else
                _NativeDspMetersBar(
                  meters: const NativeDspMetersSnapshot(),
                  fxEnabled: fx.enabled,
                  animate: false,
                  accent: accent,
                  inkPrimary: _inkPrimary,
                  inkSecondary: _inkSecondary,
                  chipBg: _chipBg,
                  cardBorder: _cardBorder,
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: fx.enabled
                          ? (_) {
                              HapticFeedback.lightImpact();
                              setState(() => _isHoldingBypass = true);
                              widget.onTemporaryBypassChanged?.call(true);
                            }
                          : null,
                      onPointerUp: fx.enabled
                          ? (_) {
                              if (_isHoldingBypass) {
                                setState(() => _isHoldingBypass = false);
                                widget.onTemporaryBypassChanged?.call(false);
                              }
                            }
                          : null,
                      onPointerCancel: fx.enabled
                          ? (_) {
                              if (_isHoldingBypass) {
                                setState(() => _isHoldingBypass = false);
                                widget.onTemporaryBypassChanged?.call(false);
                              }
                            }
                          : null,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: _isHoldingBypass
                              ? Colors.amber.withValues(alpha: 0.22)
                              : _chipBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _isHoldingBypass
                                ? Colors.amber
                                : _cardBorder,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.compare_rounded,
                              size: 13.5,
                              color: _isHoldingBypass
                                  ? Colors.amber
                                  : _inkSecondary,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                _isHoldingBypass ? '听原声中...' : '按住对比原声',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _isHoldingBypass
                                      ? Colors.amber
                                      : _inkPrimary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _smallActionBtn(
                    icon: Icons.bookmark_add_outlined,
                    label: '存预设',
                    accent: accent,
                    highlighted: true,
                    onTap: _openSavePresetDialog,
                  ),
                  const SizedBox(width: 6),
                  _smallActionBtn(
                    buttonKey: const ValueKey('audio_fx_share_code_btn'),
                    icon: Icons.qr_code_2_rounded,
                    label: '调音码',
                    accent: accent,
                    highlighted: false,
                    onTap: _openShareImportDialog,
                  ),
                  const SizedBox(width: 6),
                  _smallActionBtn(
                    icon: Icons.refresh_rounded,
                    label: '重置',
                    accent: accent,
                    highlighted: false,
                    onTap: _resetAll,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('audio_fx_file_import_btn'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: _openEffectFileCenterDialog,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: accent.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.audio_file_outlined, size: 13.5, color: accent),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '效果文件兼容',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('audio_fx_root_lab_btn'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: _openRootAudioLabDialog,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.amber.withValues(alpha: 0.42),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.terminal_rounded,
                              size: 13.5,
                              color: Colors.amber.shade700,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                'Root 声学实验室',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: widget.darkSurface
                                      ? Colors.amber.shade300
                                      : Colors.amber.shade800,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                InkWell(
                  key: const ValueKey('audio_fx_smart_mood_btn'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: _applySmartMoodPreset,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF10B981).withValues(alpha: 0.42),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_fix_high_rounded,
                          size: 13.5,
                          color: Color(0xFF10B981),
                        ),
                        SizedBox(width: 3),
                        Text(
                          '智能匹配',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),

        // 2. 输出器材物理声底匹配（AutoEQ 补偿层：耳机 / 真无线 / 动铁 / 大耳 / 手机双扬外放）
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.headphones_rounded, size: 13.5, color: accent),
                  const SizedBox(width: 5),
                  Text(
                    '器材风格预设（快速声底适配）',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    fx.acousticProfile.label,
                    style: TextStyle(
                      color: fx.acousticProfile == HeadphoneAcousticProfile.referenceFlat
                          ? _inkSecondary
                          : accent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 28,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  children: HeadphoneAcousticProfile.values.map((prof) {
                    final active = fx.acousticProfile == prof;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GestureDetector(
                        onTap: () {
                          if (fx.acousticProfile == prof) return;
                          HapticFeedback.selectionClick();
                          _pushUndoSnapshot();
                          fx.acousticProfile = prof;
                          if (prof != HeadphoneAcousticProfile.referenceFlat && !fx.enabled) {
                            fx.enabled = true;
                          }
                          setState(() {});
                          _emitDiscrete();
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: active ? accent.withValues(alpha: 0.18) : _chipBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: active ? accent : _cardBorder,
                            ),
                          ),
                          child: Center(
                            child: Text(
                              prof.label,
                              style: TextStyle(
                                color: active ? accent : _inkPrimary,
                                fontSize: 10.8,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              if (fx.acousticProfile != HeadphoneAcousticProfile.referenceFlat) ...[
                const SizedBox(height: 4),
                Text(
                  fx.acousticProfile.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _inkSecondary, fontSize: 10),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 9),

        // 3. 预设分类胶囊导航 + 24 套大师/殿堂级毒声预设 + 声学听感副标题解读
        SizedBox(
          key: _guidePresetsStripKey,
          height: 28,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            children: AudioFxPresetCategory.values.map((cat) {
              final active = _selectedCategory == cat;
              final label = cat == AudioFxPresetCategory.euphoricVocal
                  ? '✦ ${cat.label}'
                  : cat.label;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: GestureDetector(
                  key: ValueKey('audio_fx_cat_${cat.name}'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedCategory = cat);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: active ? accent.withValues(alpha: 0.20) : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: active ? accent.withValues(alpha: 0.7) : _cardBorder,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: active ? accent : _inkSecondary,
                          fontSize: 11,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 7),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            children: [
              if (_selectedCategory == AudioFxPresetCategory.all)
                ...fx.customPresets.map((cp) {
                  final active = fx.enabled && fx.presetId == cp.id;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      onTap: () => _applyCustomPreset(cp),
                      onLongPress: () => _openManageCustomPresetDialog(cp),
                      child: _presetChip(
                        label: '★ ${cp.name}',
                        active: active,
                        isSignature: false,
                        accent: accent,
                      ),
                    ),
                  );
                }),
              ...filteredPresets.map((p) {
                final active = fx.enabled && fx.presetId == p.id;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    onTap: () => _applyBuiltInPreset(p),
                    child: _presetChip(
                      label: p.isSignature ? '✦ ${p.name}' : p.name,
                      active: active,
                      isSignature: p.isSignature,
                      accent: accent,
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(
                Icons.auto_graph_rounded,
                size: 12.5,
                color: fx.enabled ? accent : _inkSecondary,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  _activePresetSubtitle(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _inkSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),

        // 4. 只读频响曲线预览（防误触，仅底部滑块调节 + 支持多步撤销） + 10段标准 / 20段母带双模均衡器
        Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fx.master20BandMode
                              ? '20 段母带精调分频器（直驱 24 段引擎）'
                              : '10 段图形均衡器（直驱 24 段引擎）',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _inkPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          fx.master20BandMode
                              ? '曲线仅预览防误触 · 请由底部滑块调节（橙6.3k/青12.5k）'
                              : '曲线仅预览防误触 · 请通过底部滑块精细调节各频段',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: _inkSecondary, fontSize: 9.8),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    key: const ValueKey('audio_fx_undo_btn'),
                    onTap: _canUndo ? _undoLastAdjustment : null,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 140),
                      opacity: _canUndo ? 1.0 : 0.42,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _canUndo
                              ? accent.withValues(alpha: 0.16)
                              : _chipBg,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _canUndo
                                ? accent.withValues(alpha: 0.65)
                                : _cardBorder,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.undo_rounded,
                              size: 12.5,
                              color: _canUndo ? accent : _inkSecondary,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              _canUndo
                                  ? '撤销(${_undoStack.length})'
                                  : '撤销',
                              style: TextStyle(
                                color: _canUndo ? accent : _inkSecondary,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_canRedo) ...[
                    const SizedBox(width: 4),
                    GestureDetector(
                      key: const ValueKey('audio_fx_redo_btn'),
                      onTap: _redoLastAdjustment,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.65),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.redo_rounded,
                              size: 12.5,
                              color: accent,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '重做(${_redoStack.length})',
                              style: TextStyle(
                                color: accent,
                                fontSize: 10.2,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  GestureDetector(
                    key: const ValueKey('audio_fx_band_mode_toggle'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        fx.master20BandMode = !fx.master20BandMode;
                      });
                      widget.onChanged();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: fx.master20BandMode
                            ? accent.withValues(alpha: 0.18)
                            : _chipBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: fx.master20BandMode ? accent : _cardBorder,
                        ),
                      ),
                      child: Text(
                        fx.master20BandMode ? '20段母带' : '切换20段',
                        style: TextStyle(
                          color: fx.master20BandMode ? accent : _inkPrimary,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  const h = 94.0;
                  final is20 = fx.master20BandMode;
                  final activeBands = is20 ? fx.fineBandGains20 : fx.bandGains;

                  // 均衡器曲线设为纯展示不可直接触控调节，防止上下滚动面板时误触改乱频响曲线
                  return IgnorePointer(
                    child: SizedBox(
                      key: const ValueKey('audio_fx_eq_curve_preview'),
                      width: w,
                      height: h,
                      child: CustomPaint(
                        painter: _EqCurvePainter(
                          gains: activeBands,
                          composite20: composite20,
                          accent: fx.enabled ? accent : _inkSecondary,
                          darkSurface: widget.darkSurface,
                          is20Band: is20,
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 6),
              KeyedSubtree(
                key: _guideEqSectionKey,
                child: !fx.master20BandMode
                    ? _build10BandSliders(fx, accent)
                    : _build20BandMasterSliders(fx, accent),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 5. 母带效果器机架三段式切换（毒声·动态 / 低频·声场 / 母带·播控）
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _cardBorder),
          ),
          child: Row(
            children: [
              _sectionTab(0, '毒声 · 动态', Icons.auto_awesome_rounded, accent),
              _sectionTab(1, '低频 · 声场', Icons.surround_sound_rounded, accent),
              _sectionTab(2, '母带 · 播控', Icons.tune_rounded, accent),
            ],
          ),
        ),
        const SizedBox(height: 10),

        if (_activeEffectSection == 0)
          _buildDynamicToneCard(accent)
        else if (_activeEffectSection == 1)
          _buildSpatialBassCard(accent)
        else
          _buildMasterPlaybackCard(accent),
      ],
    );
  }

  Widget _buildHeadroomBadge(bool enabled, double netCeilingDb, Color accent) {
    final safe = netCeilingDb <= -0.3;
    final badgeColor = !enabled
        ? _inkSecondary
        : (safe ? const Color(0xFF10B981) : Colors.amber);
    final text = !enabled
        ? '0.0dB 硬直通'
        : '预计余量 ${netCeilingDb.toStringAsFixed(1)}dB';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: badgeColor,
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _smallActionBtn({
    Key? buttonKey,
    required IconData icon,
    required String label,
    required Color accent,
    required bool highlighted,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: buttonKey,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 7),
        decoration: BoxDecoration(
          color: highlighted ? accent.withValues(alpha: 0.14) : _chipBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: highlighted ? accent.withValues(alpha: 0.35) : _cardBorder,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 13.5,
              color: highlighted ? accent : _inkSecondary,
            ),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                color: highlighted ? accent : _inkSecondary,
                fontSize: 11,
                fontWeight: highlighted ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _build10BandSliders(AudioFxConfig fx, Color accent) {
    return SizedBox(
      height: widget.compact ? 124 : 138,
      child: Row(
        children: List.generate(10, (i) {
          final g = fx.bandGains[i];
          return Expanded(
            child: Column(
              children: [
                Text(
                  g == 0
                      ? '0'
                      : (g > 0
                            ? '+${g.toStringAsFixed(0)}'
                            : g.toStringAsFixed(0)),
                  style: TextStyle(
                    color: g == 0 ? _inkSecondary : accent,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Expanded(
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.0,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5.5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 11,
                        ),
                        activeTrackColor: fx.enabled ? accent : _inkSecondary,
                        inactiveTrackColor: _cardBorder,
                        thumbColor: fx.enabled ? accent : _inkSecondary,
                      ),
                      child: Slider(
                        value: g.clamp(-12.0, 12.0),
                        min: -12.0,
                        max: 12.0,
                        onChangeStart: (_) => _beginContinuousAdjustment(),
                        onChanged: (val) {
                          double next = (val * 2).round() / 2.0;
                          if (next.abs() < 0.45 && g != 0) {
                            next = 0.0;
                            HapticFeedback.selectionClick();
                          }
                          if ((fx.bandGains[i] - next).abs() < 0.01) return;
                          _commitContinuousAdjustmentIfNeeded();
                          fx.bandGains[i] = next;
                          fx.syncFine20From10();
                          _emitChanged(markCustom: true);
                        },
                        onChangeEnd: (_) => _endContinuousAdjustment(),
                      ),
                    ),
                  ),
                ),
                Text(
                  _band10Labels[i],
                  style: TextStyle(
                    color: _inkSecondary,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _build20BandMasterSliders(AudioFxConfig fx, Color accent) {
    return SizedBox(
      height: widget.compact ? 136 : 148,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          children: List.generate(20, (i) {
            final g = fx.fineBandGains20[i];
            final isSibilanceBand = i == 13; // 6.3kHz 齿音敏感点
            final isAirBand = i == 16; // 12.5kHz 空气气声点
            final bandColor = isSibilanceBand
                ? Colors.orangeAccent
                : (isAirBand ? Colors.cyanAccent.shade400 : accent);
            return SizedBox(
              width: 34,
              child: Column(
                children: [
                  Text(
                    g == 0
                        ? '0'
                        : (g > 0
                              ? '+${g.toStringAsFixed(1)}'
                              : g.toStringAsFixed(1)),
                    style: TextStyle(
                      color: g == 0 ? _inkSecondary : bandColor,
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Expanded(
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2.8,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 5.0,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 10,
                          ),
                          activeTrackColor: fx.enabled ? bandColor : _inkSecondary,
                          inactiveTrackColor: _cardBorder,
                          thumbColor: fx.enabled ? bandColor : _inkSecondary,
                        ),
                        child: Slider(
                          value: g.clamp(-12.0, 12.0),
                          min: -12.0,
                          max: 12.0,
                          onChangeStart: (_) => _beginContinuousAdjustment(),
                          onChanged: (val) {
                            double next = (val * 2).round() / 2.0;
                            if (next.abs() < 0.45 && g != 0) {
                              next = 0.0;
                              HapticFeedback.selectionClick();
                            }
                            if ((fx.fineBandGains20[i] - next).abs() < 0.01) return;
                            _commitContinuousAdjustmentIfNeeded();
                            fx.fineBandGains20[i] = next;
                            fx.sync10FromFine20();
                            _emitChanged(markCustom: true);
                          },
                          onChangeEnd: (_) => _endContinuousAdjustment(),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    AudioFxConfig.eq20Labels[i],
                    style: TextStyle(
                      color: (isSibilanceBand || isAirBand)
                          ? bandColor
                          : _inkSecondary,
                      fontSize: 8.5,
                      fontWeight: (isSibilanceBand || isAirBand)
                          ? FontWeight.w800
                          : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _presetChip({
    required String label,
    required bool active,
    required bool isSignature,
    required Color accent,
  }) {
    final borderCol = active
        ? accent
        : (isSignature ? accent.withValues(alpha: 0.40) : _cardBorder);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: active
            ? accent
            : (isSignature ? accent.withValues(alpha: 0.10) : _chipBg),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderCol),
      ),
      child: Center(
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : _inkPrimary,
            fontSize: 11.5,
            fontWeight: (active || isSignature) ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _sectionTab(int index, String label, IconData icon, Color accent) {
    final active = _activeEffectSection == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _activeEffectSection = index);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: active ? accent.withValues(alpha: 0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: active ? accent : _inkSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: active ? accent : _inkSecondary,
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDynamicToneCard(Color accent) {
    final fx = widget.fx;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _labeledSlider(
            label: '动态齿音柔化（De-Esser 4.6k~8.8kHz）',
            valueLabel: fx.deEsser < 0.02
                ? '关闭'
                : '柔化 ${(fx.deEsser * 100).round()}%',
            value: fx.deEsser,
            min: 0.0,
            max: 1.0,
            accent: accent,
            onChanged: (v) {
              fx.deEsser = v;
              _emitChanged(markCustom: true);
            },
          ),
          _labeledSlider(
            label: '丝绸空气泛音激励（Air Exciter 12k~19kHz）',
            valueLabel: fx.airExciter < 0.02
                ? '关闭'
                : '呼吸感 +${(fx.airExciter * 100).round()}%',
            value: fx.airExciter,
            min: 0.0,
            max: 1.0,
            accent: accent,
            onChanged: (v) {
              fx.airExciter = v;
              _emitChanged(markCustom: true);
            },
          ),
          _labeledSlider(
            label: '胆机暖声 / 偶次谐波电子管染色',
            valueLabel: '${(fx.tubeWarmth * 100).round()}%',
            value: fx.tubeWarmth,
            min: 0.0,
            max: 1.0,
            accent: accent,
            onChanged: (v) {
              fx.tubeWarmth = v;
              _emitChanged(markCustom: true);
            },
          ),
          _labeledSlider(
            label: '人声贴耳结像 / 伴奏突出',
            valueLabel: fx.vocalEnhance.abs() < 0.03
                ? '均衡'
                : (fx.vocalEnhance > 0
                      ? '贴耳 +${(fx.vocalEnhance * 100).round()}%'
                      : '伴奏 +${(-fx.vocalEnhance * 100).round()}%'),
            value: fx.vocalEnhance,
            min: -1.0,
            max: 1.0,
            accent: accent,
            snapZero: true,
            onChanged: (v) {
              fx.vocalEnhance = v;
              _emitChanged(markCustom: true);
            },
          ),
          _labeledSlider(
            label: '音色冷暖倾角（Tilt）',
            valueLabel: fx.toneTilt.abs() < 0.03
                ? '中性'
                : (fx.toneTilt > 0
                      ? '明亮 +${(fx.toneTilt * 100).round()}%'
                      : '暖厚 +${(-fx.toneTilt * 100).round()}%'),
            value: fx.toneTilt,
            min: -1.0,
            max: 1.0,
            accent: accent,
            snapZero: true,
            onChanged: (v) {
              fx.toneTilt = v;
              _emitChanged(markCustom: true);
            },
          ),
          Divider(color: _cardBorder, height: 18),
          Row(
            children: [
              Text(
                '4 段母带动态压缩（4-Band MBC）',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                fx.mbcMode.label,
                style: TextStyle(
                  color: fx.mbcMode == MbcMode.off ? _inkSecondary : accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: MbcMode.values.map((m) {
              final active = fx.mbcMode == m;
              return GestureDetector(
                onTap: () {
                  if (fx.mbcMode == m) return;
                  HapticFeedback.selectionClick();
                  _pushUndoSnapshot();
                  fx.mbcMode = m;
                  _emitChanged(markCustom: true, discrete: true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: active ? accent : _chipBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: active ? accent : _cardBorder),
                  ),
                  child: Text(
                    m.label,
                    style: TextStyle(
                      color: active ? Colors.white : _inkPrimary,
                      fontSize: 11,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          if (fx.mbcMode != MbcMode.off) ...[
            const SizedBox(height: 6),
            _labeledSlider(
              label: '动态压缩密度',
              valueLabel: '${(fx.mbcStrength * 100).round()}%',
              value: fx.mbcStrength,
              min: 0.0,
              max: 1.0,
              accent: accent,
              onChanged: (v) {
                fx.mbcStrength = v;
                _emitChanged(markCustom: true);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSpatialBassCard(Color accent) {
    final fx = widget.fx;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _labeledSlider(
            label: '深海极低频下潜（32-bit Sub-Bass）',
            valueLabel: '${(fx.bassBoost / 10).round()}%',
            value: fx.bassBoost.toDouble(),
            min: 0,
            max: 1000,
            accent: accent,
            onChanged: (v) {
              fx.bassBoost = v.round();
              _emitChanged(markCustom: true);
            },
          ),
          _labeledSlider(
            label: '3D 头外脱塞环绕 / 声场拓宽',
            valueLabel: '${(fx.virtualizer / 10).round()}%',
            value: fx.virtualizer.toDouble(),
            min: 0,
            max: 1000,
            accent: accent,
            onChanged: (v) {
              fx.virtualizer = v.round();
              _emitChanged(markCustom: true);
            },
          ),
          _labeledSlider(
            label: '夜间等响微动态细节托举',
            valueLabel: fx.loudnessGainMb == 0
                ? '关闭'
                : '等响 +${(fx.loudnessGainMb / 100).toStringAsFixed(1)} 级',
            value: fx.loudnessGainMb.toDouble(),
            min: 0,
            max: 1000,
            accent: accent,
            onChanged: (v) {
              fx.loudnessGainMb = (v / 25).round() * 25;
              _emitChanged(markCustom: true);
            },
          ),
          Divider(color: _cardBorder, height: 18),
          Text(
            '空间混响残响声场（Reverb）',
            style: TextStyle(
              color: _inkPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: ReverbRoomPreset.values.map((r) {
              final active = fx.reverbPreset == r;
              return GestureDetector(
                onTap: () {
                  if (fx.reverbPreset == r) return;
                  HapticFeedback.selectionClick();
                  _pushUndoSnapshot();
                  fx.reverbPreset = r;
                  _emitChanged(markCustom: true, discrete: true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: active ? accent : _chipBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: active ? accent : _cardBorder),
                  ),
                  child: Text(
                    r.label,
                    style: TextStyle(
                      color: active ? Colors.white : _inkPrimary,
                      fontSize: 11,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildMasterPlaybackCard(Color accent) {
    final fx = widget.fx;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '母带零正峰值保护与限幅（Auto Limiter）',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '自动对齐 K 计权听感响度并锁定峰值绝不破音',
                      style: TextStyle(color: _inkSecondary, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Switch(
                value: fx.limiterEnabled,
                activeThumbColor: accent,
                onChanged: (v) {
                  _pushUndoSnapshot();
                  fx.limiterEnabled = v;
                  _emitChanged(discrete: true);
                },
              ),
            ],
          ),
          if (fx.limiterEnabled)
            _labeledSlider(
              label: '限幅天花板阈值（Ceiling）',
              valueLabel: '${fx.limiterThresholdDb.toStringAsFixed(1)} dB',
              value: fx.limiterThresholdDb,
              min: -6.0,
              max: -0.5,
              accent: accent,
              onChanged: (v) {
                fx.limiterThresholdDb = (v * 2).round() / 2.0;
                if (!fx.enabled) {
                  fx.enabled = true;
                  _emitChanged(discrete: true);
                } else {
                  _emitChanged();
                }
              },
            ),
          _labeledSlider(
            label: '前置增益（Pre-amp）',
            valueLabel:
                '${fx.preAmpDb >= 0 ? '+' : ''}${fx.preAmpDb.toStringAsFixed(1)} dB',
            value: fx.preAmpDb,
            min: -12.0,
            max: 6.0,
            accent: accent,
            snapZero: true,
            onChanged: (v) {
              fx.preAmpDb = (v * 2).round() / 2.0;
              if (!fx.enabled && fx.preAmpDb.abs() > 0.05) {
                fx.enabled = true;
                _emitChanged(discrete: true);
              } else {
                _emitChanged();
              }
            },
          ),
          GestureDetector(
            onDoubleTap: () {
              if (fx.channelBalance.abs() < 1e-4) return;
              HapticFeedback.selectionClick();
              _pushUndoSnapshot();
              fx.channelBalance = 0.0;
              _emitChanged();
            },
            child: _labeledSlider(
              label: '左右声道平衡（双击回中）',
              valueLabel: fx.channelBalance.abs() < 0.03
                  ? '居中 C'
                  : (fx.channelBalance < 0
                        ? '左 L ${(-fx.channelBalance * 100).round()}%'
                        : '右 R ${(fx.channelBalance * 100).round()}%'),
              value: fx.channelBalance,
              min: -1.0,
              max: 1.0,
              accent: accent,
              snapZero: true,
              onChanged: (v) {
                fx.channelBalance = v;
                if (!fx.enabled && fx.channelBalance.abs() > 0.02) {
                  fx.enabled = true;
                  _emitChanged(discrete: true);
                } else {
                  _emitChanged();
                }
              },
            ),
          ),
          Divider(color: _cardBorder, height: 18),
          _labeledSlider(
            label: '播放倍速（Speed）',
            valueLabel: '${fx.playbackSpeed.toStringAsFixed(2)}x',
            value: fx.playbackSpeed,
            min: 0.5,
            max: 2.0,
            accent: accent,
            onChanged: (v) {
              fx.playbackSpeed = (v * 20).round() / 20.0;
              if (!fx.enabled && (fx.playbackSpeed - 1.0).abs() > 0.02) {
                fx.enabled = true;
                _emitChanged(discrete: true);
              } else {
                _emitChanged();
              }
            },
          ),
          Wrap(
            spacing: 6,
            children: const [0.75, 1.0, 1.25, 1.5, 2.0].map((sp) {
              final active = (fx.playbackSpeed - sp).abs() < 0.02;
              return GestureDetector(
                onTap: () {
                  if ((fx.playbackSpeed - sp).abs() < 0.01) return;
                  HapticFeedback.selectionClick();
                  _pushUndoSnapshot();
                  fx.playbackSpeed = sp;
                  if (!fx.enabled && (sp - 1.0).abs() > 0.02) {
                    fx.enabled = true;
                  }
                  _emitChanged(discrete: true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: active ? accent : _chipBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: active ? accent : _cardBorder),
                  ),
                  child: Text(
                    '${sp}x',
                    style: TextStyle(
                      color: active ? Colors.white : _inkPrimary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          _labeledSlider(
            label: '升降调微调（Pitch）',
            valueLabel: fx.pitchSemitones == 0
                ? '原调 (0)'
                : '${fx.pitchSemitones > 0 ? '+' : ''}${fx.pitchSemitones.toStringAsFixed(1)} 半音',
            value: fx.pitchSemitones,
            min: -6.0,
            max: 6.0,
            accent: accent,
            snapZero: true,
            onChanged: (v) {
              fx.pitchSemitones = (v * 2).round() / 2.0;
              if (!fx.enabled && fx.pitchSemitones.abs() > 0.05) {
                fx.enabled = true;
                _emitChanged(discrete: true);
              } else {
                _emitChanged();
              }
            },
          ),
          Wrap(
            spacing: 6,
            children: const [-2.0, -1.0, 0.0, 1.0, 2.0].map((pt) {
              final active = (fx.pitchSemitones - pt).abs() < 0.05;
              final label = pt == 0.0
                  ? '原调'
                  : '${pt > 0 ? '+' : ''}${pt.toInt()}半音';
              return GestureDetector(
                onTap: () {
                  if ((fx.pitchSemitones - pt).abs() < 0.05) return;
                  HapticFeedback.selectionClick();
                  _pushUndoSnapshot();
                  fx.pitchSemitones = pt;
                  if (!fx.enabled && pt.abs() > 0.05) {
                    fx.enabled = true;
                  }
                  _emitChanged(discrete: true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: active ? accent : _chipBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: active ? accent : _cardBorder),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: active ? Colors.white : _inkPrimary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _labeledSlider({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required Color accent,
    required ValueChanged<double> onChanged,
    bool snapZero = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 11.3,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              valueLabel,
              style: TextStyle(
                color: accent,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        SizedBox(
          height: 28,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              activeTrackColor: accent,
              inactiveTrackColor: _cardBorder,
              thumbColor: accent,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChangeStart: (_) => _beginContinuousAdjustment(),
              onChanged: (raw) {
                final next = (snapZero && raw.abs() < (max - min) * 0.025)
                    ? 0.0
                    : raw;
                if ((next - value).abs() > 1e-4) {
                  _commitContinuousAdjustmentIfNeeded();
                }
                onChanged(next);
              },
              onChangeEnd: (_) => _endContinuousAdjustment(),
            ),
          ),
        ),
      ],
    );
  }
}

/// 独立弹窗 StatefulWidget，确保 TextEditingController 在退出过渡动画完全结束后再安全释放
class _EffectFileCenterDialog extends StatefulWidget {
  const _EffectFileCenterDialog({
    required this.fx,
    required this.hwCaps,
    required this.onExportTip,
  });

  final AudioFxConfig fx;
  final AudioFxHardwareCapabilities hwCaps;
  final ValueChanged<String> onExportTip;

  @override
  State<_EffectFileCenterDialog> createState() =>
      _EffectFileCenterDialogState();
}

class _EffectFileCenterDialogState extends State<_EffectFileCenterDialog> {
  final TextEditingController _pasteCtrl = TextEditingController();
  String? _errorMsg;
  bool _busy = false;

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  Widget _hwBadge(String label, bool active) {
    final c = active ? const Color(0xFF10B981) : Colors.blueGrey;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.w700),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hwCaps = widget.hwCaps;
    return AlertDialog(
      title: const Text('专业效果文件与品牌声学兼容'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '支持导入柏林之声 / 蝰蛇 V4A / 哈曼卷积核（.irs / .wav）、ViPER-DDC（.vdc）、AutoEQ（.txt）与享乐音效包（.xyfx）。',
              style: TextStyle(fontSize: 11.5, height: 1.4),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _hwBadge(
                  hwCaps.hasSpatializer
                      ? (hwCaps.spatializerEnabled ? '空间音频已开启' : '支持硬件空间音频')
                      : '软件 3D 空间渲染',
                  hwCaps.hasSpatializer,
                ),
                if (hwCaps.nativeDspReady)
                  _hwBadge(
                    hwCaps.nativeIrLoaded ? 'C++20 DSP 就绪 · IR核已加载' : 'C++20 原生 DSP 就绪',
                    true,
                  ),
                if (hwCaps.hasNativeDolby) _hwBadge('检测到原厂杜比引擎', true),
                if (hwCaps.hasNativeHarman) _hwBadge('检测到哈曼声学', true),
                if (hwCaps.hasNativeDirac) _hwBadge('检测到 Dirac/小米声学', true),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('audio_fx_pick_file_btn'),
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() {
                          _busy = true;
                          _errorMsg = null;
                        });
                        final picked = await AudioFxService.instance
                            .pickAndParseEffectFile();
                        if (!context.mounted) return;
                        if (picked.cancelled) {
                          setState(() => _busy = false);
                          return;
                        }
                        final res = picked.result;
                        if (res != null && res.ok && res.preset != null) {
                          Navigator.pop(context, res);
                        } else {
                          setState(() {
                            _busy = false;
                            _errorMsg = picked.error ?? res?.error ?? '解析失败';
                          });
                        }
                      },
                icon: const Icon(Icons.folder_open_rounded, size: 17),
                label: Text(
                  _busy
                      ? '正在解析声学文件...'
                      : '从手机选择效果文件 (.irs/.wav/.vdc/.txt/.xyfx)',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('audio_fx_export_xyfx_btn'),
                onPressed: _busy
                    ? null
                    : () async {
                        final exp = await AudioFxService.instance
                            .exportEffectFile(widget.fx);
                        if (!context.mounted) return;
                        if (exp.ok) {
                          Navigator.pop(context);
                          widget.onExportTip('已导出当前调音为 .xyfx 音效包');
                        } else if (!exp.cancelled) {
                          final jsonStr =
                              AudioFxFileCodec.exportXyfxJson(widget.fx);
                          await Clipboard.setData(ClipboardData(text: jsonStr));
                          if (context.mounted) Navigator.pop(context);
                          widget.onExportTip('已复制 .xyfx 音效包 JSON 到剪贴板');
                        }
                      },
                icon: const Icon(Icons.ios_share_rounded, size: 16),
                label: const Text(
                  '导出当前调音为 .xyfx 音效包',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
            const Divider(height: 20),
            const Text(
              '或直接粘贴 AutoEQ / ViPER-DDC (.vdc) / .xyfx 文本：',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('audio_fx_file_paste_input'),
              controller: _pasteCtrl,
              minLines: 3,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '粘贴 AutoEQ Filter / GraphicEQ / SR_48000 / .xyfx JSON',
                errorText: _errorMsg,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: '从剪贴板粘贴',
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final text = data?.text?.trim() ?? '';
                    if (text.isNotEmpty) {
                      _pasteCtrl.text = text;
                      setState(() => _errorMsg = null);
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        FilledButton(
          key: const ValueKey('audio_fx_file_paste_apply_btn'),
          onPressed: () {
            final res = AudioFxFileCodec.importFromText(_pasteCtrl.text.trim());
            if (res.ok && res.preset != null) {
              Navigator.pop(context, res);
            } else {
              setState(() => _errorMsg = res.error ?? '无法识别的效果文本');
            }
          },
          child: const Text('解析并应用'),
        ),
      ],
    );
  }
}

/// Root 系统级声学实验室弹窗（AudioFlinger 采样率/链路诊断、原厂音效冲突治理、LDAC 990kbps 锁定、Systemless 模块）
class _RootAudioLabDialog extends StatefulWidget {
  const _RootAudioLabDialog({
    required this.initialSnapshot,
    required this.onStatusTip,
  });

  final RootAudioDiagnosticSnapshot initialSnapshot;
  final ValueChanged<String> onStatusTip;

  @override
  State<_RootAudioLabDialog> createState() => _RootAudioLabDialogState();
}

class _RootAudioLabDialogState extends State<_RootAudioLabDialog> {
  late RootAudioDiagnosticSnapshot _snap;
  bool _busy = false;
  String? _statusMessage;
  bool _statusOk = true;

  @override
  void initState() {
    super.initState();
    _snap = widget.initialSnapshot;
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    final next = await AudioFxService.instance.probeRootAudioState();
    if (!mounted) return;
    setState(() {
      _snap = next;
      _busy = false;
    });
  }

  Future<void> _runAction(String action) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    final res = await AudioFxService.instance.executeRootAudioAction(action);
    final refreshed = await AudioFxService.instance.probeRootAudioState();
    if (!mounted) return;
    setState(() {
      _snap = refreshed;
      _busy = false;
      _statusOk = res.ok;
      _statusMessage = res.message;
    });
    if (res.ok) {
      widget.onStatusTip(res.message);
    }
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _infoRow(String k, String v, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            k,
            style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
          ),
          const Spacer(),
          Flexible(
            child: Text(
              v,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rootOk = _snap.rootAvailable;
    return AlertDialog(
      title: Row(
        children: [
          const Expanded(
            child: Text(
              'Root 系统级声学实验室',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            key: const ValueKey('root_audio_refresh_btn'),
            tooltip: '刷新链路诊断',
            onPressed: _busy ? null : _refresh,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _tag(
                  rootOk ? 'Root 已就绪 · ${_snap.rootProvider}' : '未检测到 Root（只读模式）',
                  rootOk ? const Color(0xFF10B981) : Colors.orange,
                ),
                _tag(
                  _snap.isDirectOutput ? 'DIRECT 源码直通' : '${_snap.outputThreadType} 混音路径',
                  _snap.isDirectOutput ? const Color(0xFF10B981) : Colors.blueGrey,
                ),
              ],
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: (_statusOk ? const Color(0xFF10B981) : Colors.redAccent)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _statusMessage!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _statusOk ? const Color(0xFF047857) : Colors.red.shade700,
                  ),
                ),
              ),
            ],
            const Divider(height: 18),
            const Text(
              '1. AudioFlinger 实时链路诊断',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            _infoRow('硬件输出采样率', '${_snap.sampleRateLabel} (${_snap.outputSampleRateHz} Hz)'),
            _infoRow('HAL 采样格式', _snap.outputFormat),
            _infoRow(
              'SRC 重采样评估',
              _snap.isDirectOutput
                  ? '直通无重采样'
                  : (_snap.isLikelySrcResampled ? '48kHz 系统混音（可能存在 SRC）' : '非 48kHz 混音'),
              valueColor: _snap.isDirectOutput ? const Color(0xFF10B981) : Colors.orange.shade800,
            ),
            const Divider(height: 18),
            const Text(
              '2. 原厂系统音效冲突治理',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            if (_snap.detectedSystemEffects.isEmpty)
              const Text(
                '未检测到叠加冲突的原厂系统后处理节点。',
                style: TextStyle(fontSize: 11, color: Colors.blueGrey),
              )
            else
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: _snap.detectedSystemEffects
                    .map((e) => _tag(e, Colors.deepOrange))
                    .toList(),
              ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const ValueKey('root_audio_fx_bypass_btn'),
                onPressed: _busy
                    ? null
                    : () => _runAction(
                          _snap.pureMasterBypassActive
                              ? 'disable_system_fx_bypass'
                              : 'enable_system_fx_bypass',
                        ),
                icon: Icon(
                  _snap.pureMasterBypassActive
                      ? Icons.restore_rounded
                      : Icons.shield_outlined,
                  size: 16,
                ),
                label: Text(
                  _snap.pureMasterBypassActive
                      ? '还原原厂系统音效属性'
                      : '开启纯净母带旁路（抑制系统叠加）',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ),
            const Divider(height: 18),
            const Text(
              '3. 蓝牙 LDAC 990kbps 锁定',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            _infoRow('当前蓝牙编码', _snap.bluetoothCodec),
            _infoRow('LDAC 码率策略', _snap.ldacBitrateMode),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('root_audio_ldac_lock_btn'),
                    onPressed: _busy ? null : () => _runAction('lock_ldac_990'),
                    child: const Text('锁定 990kbps', style: TextStyle(fontSize: 11.5)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('root_audio_ldac_unlock_btn'),
                    onPressed: _busy ? null : () => _runAction('unlock_ldac_abr'),
                    child: const Text('恢复 ABR', style: TextStyle(fontSize: 11.5)),
                  ),
                ),
              ],
            ),
            const Divider(height: 18),
            const Text(
              '4. 音频线程加速 & Systemless 安全模块',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('root_audio_boost_btn'),
                onPressed: _busy
                    ? null
                    : () => _runAction(
                          _snap.audioThreadBoosted
                              ? 'restore_audio_priority'
                              : 'boost_audio_priority',
                        ),
                icon: const Icon(Icons.bolt_rounded, size: 16),
                label: Text(
                  _snap.audioThreadBoosted
                      ? '恢复音频线程默认优先级'
                      : '开启 audioserver 低抖动线程加速',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('root_audio_module_btn'),
                onPressed: _busy
                    ? null
                    : () => _runAction(
                          _snap.systemlessModuleInstalled
                              ? 'remove_systemless_module'
                              : 'install_systemless_module',
                        ),
                icon: Icon(
                  _snap.systemlessModuleInstalled
                      ? Icons.delete_outline_rounded
                      : Icons.extension_outlined,
                  size: 16,
                ),
                label: Text(
                  _snap.systemlessModuleInstalled
                      ? '移除 Systemless 声学模块'
                      : '生成 KernelSU/Magisk Systemless 模块',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              '安全说明：模块仅写入 /data/adb/modules/xiangyue_audio_tuner 并内置 25 秒 audioserver 防无声看门狗，绝不直接改写 /vendor 分区。',
              style: TextStyle(fontSize: 10, color: Colors.blueGrey, height: 1.35),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

/// 实时 True Peak 双声道电平表与立体声相位相关性指示条（直连 C++20 NativeDspEngine 计量接口）
class _NativeDspMetersBar extends StatelessWidget {
  const _NativeDspMetersBar({
    required this.meters,
    required this.fxEnabled,
    required this.animate,
    required this.accent,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.chipBg,
    required this.cardBorder,
  });

  final NativeDspMetersSnapshot meters;
  final bool fxEnabled;
  final bool animate;
  final Color accent;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color chipBg;
  final Color cardBorder;

  double _dbToNorm(double db) {
    if (db <= -60.0) return 0.0;
    if (db >= 0.0) return 1.0;
    return ((db + 60.0) / 60.0).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final tp = meters.truePeakDbtp;
    final hasSignal = tp > -90.0;
    final tpLabel = hasSignal
        ? '${tp >= 0 ? '+' : ''}${tp.toStringAsFixed(1)} dBTP'
        : '-∞ dBTP';
    final tpColor = !hasSignal
        ? inkSecondary
        : (tp > -0.1
              ? Colors.redAccent
              : (tp > -1.0 ? Colors.amber : const Color(0xFF10B981)));

    final lufs = meters.shortTermLufs;
    final lufsLabel = lufs > -69.0 ? '${lufs.toStringAsFixed(1)} LUFS' : '-- LUFS';

    final corr = meters.stereoCorrelation.clamp(-1.0, 1.0);
    final corrLabel = '${corr >= 0 ? '+' : ''}${corr.toStringAsFixed(2)}';
    final String phaseTag;
    final Color phaseColor;
    if (corr < 0.0) {
      phaseTag = '反相预警';
      phaseColor = Colors.redAccent;
    } else if (corr < 0.35) {
      phaseTag = '宽声场';
      phaseColor = Colors.amber;
    } else {
      phaseTag = '同相';
      phaseColor = const Color(0xFF10B981);
    }

    final normL = _dbToNorm(meters.peakLDb);
    final normR = _dbToNorm(meters.peakRDb);
    final normTp = _dbToNorm(tp);

    return Container(
      key: const ValueKey('audio_fx_meters_bar'),
      padding: const EdgeInsets.fromLTRB(9, 6, 9, 7),
      decoration: BoxDecoration(
        color: chipBg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.speed_rounded,
                size: 12,
                color: meters.engineReady ? accent : inkSecondary,
              ),
              const SizedBox(width: 4),
              Text(
                'True Peak',
                style: TextStyle(
                  color: inkSecondary,
                  fontSize: 9.8,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                tpLabel,
                key: const ValueKey('audio_fx_true_peak_text'),
                style: TextStyle(
                  color: tpColor,
                  fontSize: 10.2,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              if (meters.limiterGrDb < -0.05) ...[
                Text(
                  'GR ${meters.limiterGrDb.toStringAsFixed(1)}dB',
                  key: const ValueKey('audio_fx_limiter_gr_text'),
                  style: const TextStyle(
                    color: Colors.amber,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                lufsLabel,
                style: TextStyle(
                  color: inkSecondary,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          _channelBar('L', normL, normTp, tpColor),
          const SizedBox(height: 3),
          _channelBar('R', normR, normTp, tpColor),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '相位',
                style: TextStyle(
                  color: inkSecondary,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '-1',
                style: TextStyle(color: inkSecondary, fontSize: 8.5),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: SizedBox(
                  height: 7,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final w = box.maxWidth;
                      final center = w / 2;
                      final barW = (corr.abs() * center).clamp(2.0, center).toDouble();
                      final leftPos = corr >= 0 ? center : (center - barW);
                      return Stack(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: cardBorder.withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          AnimatedPositioned(
                            duration: animate
                                ? const Duration(milliseconds: 110)
                                : Duration.zero,
                            curve: Curves.easeOutCubic,
                            left: leftPos,
                            top: 0,
                            bottom: 0,
                            width: barW,
                            child: AnimatedContainer(
                              duration: animate
                                  ? const Duration(milliseconds: 110)
                                  : Duration.zero,
                              decoration: BoxDecoration(
                                color: phaseColor,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                          Positioned(
                            left: center - 0.75,
                            top: 0,
                            bottom: 0,
                            width: 1.5,
                            child: Container(
                              color: inkPrimary.withValues(alpha: 0.5),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '+1',
                style: TextStyle(color: inkSecondary, fontSize: 8.5),
              ),
              const SizedBox(width: 6),
              Text(
                '$corrLabel $phaseTag',
                key: const ValueKey('audio_fx_phase_corr_text'),
                style: TextStyle(
                  color: phaseColor,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _channelBar(String label, double norm, double normTp, Color tpColor) {
    return Row(
      children: [
        SizedBox(
          width: 11,
          child: Text(
            label,
            style: TextStyle(
              color: inkSecondary,
              fontSize: 8.8,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: SizedBox(
            height: 5,
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth;
                final fillW = (w * norm).clamp(0.0, w).toDouble();
                final tpX = (w * normTp).clamp(0.0, math.max(0.0, w - 2.0)).toDouble();
                return Stack(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: cardBorder.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    AnimatedContainer(
                      duration: animate
                          ? const Duration(milliseconds: 105)
                          : Duration.zero,
                      curve: Curves.easeOutCubic,
                      width: fillW > 0.5 ? fillW : 0.0,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFF10B981),
                            Color(0xFF34D399),
                            Colors.amber,
                            Colors.redAccent,
                          ],
                          stops: [0.0, 0.72, 0.90, 1.0],
                        ),
                      ),
                    ),
                    if (normTp > 0.01)
                      AnimatedPositioned(
                        duration: animate
                            ? const Duration(milliseconds: 105)
                            : Duration.zero,
                        curve: Curves.easeOutCubic,
                        left: tpX,
                        top: 0,
                        bottom: 0,
                        width: 2,
                        child: Container(color: tpColor),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _EqCurvePainter extends CustomPainter {
  _EqCurvePainter({
    required this.gains,
    required this.composite20,
    required this.accent,
    required this.darkSurface,
    required this.is20Band,
  });

  final List<double> gains;
  final List<double> composite20;
  final Color accent;
  final bool darkSurface;
  final bool is20Band;

  Path _buildSpline(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 0; i < pts.length - 1; i++) {
      final p0 = pts[i];
      final p1 = pts[i + 1];
      final cx = (p0.dx + p1.dx) / 2;
      path.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final midY = h / 2;

    final gridPaint = Paint()
      ..color = (darkSurface ? Colors.white : const Color(0xFF162A40))
          .withValues(alpha: 0.08)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, h * 0.25), Offset(w, h * 0.25), gridPaint);
    canvas.drawLine(Offset(0, h * 0.75), Offset(w, h * 0.75), gridPaint);

    final zeroPaint = Paint()
      ..color = (darkSurface ? Colors.white : const Color(0xFF162A40))
          .withValues(alpha: 0.22)
      ..strokeWidth = 1.1;
    for (double x = 0; x < w; x += 8) {
      canvas.drawLine(Offset(x, midY), Offset(math.min(x + 4, w), midY), zeroPaint);
    }

    // 1. 绘制综合声学合成频响包络（20 点，展示叠加去齿音/空气激励/胆机/器材声底后的真实听感曲线）
    if (composite20.length == 20) {
      final compPts = <Offset>[];
      for (int i = 0; i < 20; i++) {
        final x = (i / 19.0) * (w - 12) + 6;
        final g = composite20[i].clamp(-14.0, 14.0);
        final y = midY - (g / 14.0) * (h * 0.44);
        compPts.add(Offset(x, y));
      }
      final compPath = _buildSpline(compPts);
      final compPaint = Paint()
        ..color = accent.withValues(alpha: 0.36)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3;
      canvas.drawPath(compPath, compPaint);
    }

    // 2. 绘制主交互 EQ 曲线（10 段或 20 段）
    final count = gains.isEmpty ? 10 : gains.length;
    final pts = <Offset>[];
    for (int i = 0; i < count; i++) {
      final x = (i / math.max(1, count - 1)) * (w - 12) + 6;
      final g = gains[i].clamp(-12.0, 12.0);
      final y = midY - (g / 12.0) * (h * 0.42);
      pts.add(Offset(x, y));
    }

    final path = _buildSpline(pts);
    final fillPath = Path.from(path)
      ..lineTo(pts.last.dx, midY)
      ..lineTo(pts.first.dx, midY)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.32),
          accent.withValues(alpha: 0.03),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, strokePaint);

    final dotFill = Paint()..color = Colors.white;
    for (int i = 0; i < pts.length; i++) {
      final p = pts[i];
      Color ringCol = accent;
      if (is20Band && i == 13) {
        ringCol = Colors.orangeAccent; // 6.3kHz 齿音点
      } else if (is20Band && i == 16) {
        ringCol = Colors.cyanAccent.shade400; // 12.5kHz 空气点
      }
      final radius = is20Band ? 2.7 : 3.3;
      canvas.drawCircle(p, radius, dotFill);
      canvas.drawCircle(
        p,
        radius,
        Paint()
          ..color = ringCol
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) {
    if (accent != oldDelegate.accent ||
        darkSurface != oldDelegate.darkSurface ||
        is20Band != oldDelegate.is20Band ||
        gains.length != oldDelegate.gains.length ||
        composite20.length != oldDelegate.composite20.length) {
      return true;
    }
    for (int i = 0; i < gains.length; i++) {
      if ((gains[i] - oldDelegate.gains[i]).abs() > 0.001) return true;
    }
    for (int i = 0; i < composite20.length; i++) {
      if ((composite20[i] - oldDelegate.composite20[i]).abs() > 0.001) return true;
    }
    return false;
  }
}

/// 从音质按钮向屏幕中间滑动呼出的《享乐 · 母带声学调音台》侧滑抽屉
class AudioFxSideDrawer extends StatelessWidget {
  const AudioFxSideDrawer({
    super.key,
    required this.isFromRight,
    required this.palette,
    required this.fx,
    required this.onClose,
    required this.onChanged,
    this.onDiscreteChanged,
    this.onTemporaryBypassChanged,
    this.currentMood,
    this.currentSongTitle,
    this.metersActive = true,
  });

  final bool isFromRight;
  final MoodPalette palette;
  final AudioFxConfig fx;
  final VoidCallback onClose;
  final VoidCallback onChanged;
  final VoidCallback? onDiscreteChanged;
  final ValueChanged<bool>? onTemporaryBypassChanged;
  final SongMood? currentMood;
  final String? currentSongTitle;
  final bool metersActive;

  @override
  Widget build(BuildContext context) {
    final accent = palette.accentColor;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final radius = isFromRight
        ? const BorderRadius.horizontal(left: Radius.circular(28))
        : const BorderRadius.horizontal(right: Radius.circular(28));

    return RepaintBoundary(
      child: Material(
        color: Colors.transparent,
        child: Container(
        key: const ValueKey('audio_fx_side_drawer'),
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF0E1B2A),
              Color(0xFF132638),
              Color(0xFF0A1420),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 28,
              offset: Offset(isFromRight ? -6 : 6, 0),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, topPad + 12, 12, 10),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      color: accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '享乐 · 母带声学调音台',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 1),
                        Text(
                          '24段浮点分频 · 动态去齿音 · 空气激励 · 器材声底',
                          style: TextStyle(
                            color: Colors.white60,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    icon: Icon(
                      isFromRight
                          ? Icons.keyboard_double_arrow_right_rounded
                          : Icons.keyboard_double_arrow_left_rounded,
                      color: Colors.white70,
                    ),
                    tooltip: '收起音效调音台',
                  ),
                ],
              ),
            ),
            Divider(color: Colors.white.withValues(alpha: 0.1), height: 1),
            Expanded(
              child: ScrollConfiguration(
                // 禁用越界弹簧回冲与拉伸残余反向滚动：
                // 1) 用力往下拉到顶松手后，首个 UI 组件顶部严丝合缝固定吸附在顶部原位，绝不向上二次反冲滚动；
                // 2) 用力往上滑到底松手后，最底部 UI 组件严丝合缝固定吸附在父容器底部边界，绝不回退留空或反向回滚。
                behavior: ScrollConfiguration.of(context).copyWith(
                  overscroll: false,
                ),
                child: SingleChildScrollView(
                  key: const ValueKey('audio_fx_drawer_scroll_view'),
                  padding: EdgeInsets.fromLTRB(14, 10, 14, 12 + bottomPad),
                  physics: const ClampingScrollPhysics(),
                  child: RepaintBoundary(
                    child: AudioFxPanel(
                      fx: fx,
                      accentColor: accent,
                      onChanged: onChanged,
                      onDiscreteChanged: onDiscreteChanged,
                      onTemporaryBypassChanged: onTemporaryBypassChanged,
                      currentMood: currentMood,
                      currentSongTitle: currentSongTitle,
                      compact: true,
                      darkSurface: true,
                      metersActive: metersActive,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
