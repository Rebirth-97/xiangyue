/// Root 系统级声学诊断快照与纯 Dart 日志解析工具（全平台可测）
class RootAudioDiagnosticSnapshot {
  const RootAudioDiagnosticSnapshot({
    this.rootAvailable = false,
    this.rootProvider = '未检测到 Root',
    this.apiLevel = 0,
    this.outputSampleRateHz = 48000,
    this.outputFramesPerBuffer = 0,
    this.outputFormat = 'PCM_16_BIT',
    this.outputThreadType = 'MIXER',
    this.isDirectOutput = false,
    this.bluetoothCodec = '未连接蓝牙音频',
    this.ldacBitrateMode = '未启用 LDAC',
    this.ldacLocked990 = false,
    this.detectedSystemEffects = const [],
    this.hasFxConflict = false,
    this.pureMasterBypassActive = false,
    this.audioThreadBoosted = false,
    this.systemlessModuleInstalled = false,
    this.audioFlingerSnippet = '',
    this.bluetoothSnippet = '',
  });

  final bool rootAvailable;
  final String rootProvider;
  final int apiLevel;
  final int outputSampleRateHz;
  final int outputFramesPerBuffer;
  final String outputFormat;
  final String outputThreadType;
  final bool isDirectOutput;
  final String bluetoothCodec;
  final String ldacBitrateMode;
  final bool ldacLocked990;
  final List<String> detectedSystemEffects;
  final bool hasFxConflict;
  final bool pureMasterBypassActive;
  final bool audioThreadBoosted;
  final bool systemlessModuleInstalled;
  final String audioFlingerSnippet;
  final String bluetoothSnippet;

  /// 是否疑似处于 Android 48kHz SRC 重采样混音路径
  bool get isLikelySrcResampled => !isDirectOutput && outputSampleRateHz == 48000;

  String get sampleRateLabel =>
      '${(outputSampleRateHz / 1000.0).toStringAsFixed(outputSampleRateHz % 1000 == 0 ? 0 : 1)} kHz';

  factory RootAudioDiagnosticSnapshot.fromMap(Map<dynamic, dynamic> map) {
    final fxRaw = map['detectedSystemEffects'];
    final fxList = fxRaw is List
        ? fxRaw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return RootAudioDiagnosticSnapshot(
      rootAvailable: map['rootAvailable'] == true,
      rootProvider: map['rootProvider']?.toString() ?? '未检测到 Root',
      apiLevel: (map['apiLevel'] as num?)?.toInt() ?? 0,
      outputSampleRateHz: (map['outputSampleRateHz'] as num?)?.toInt() ?? 48000,
      outputFramesPerBuffer: (map['outputFramesPerBuffer'] as num?)?.toInt() ?? 0,
      outputFormat: map['outputFormat']?.toString() ?? 'PCM_16_BIT',
      outputThreadType: map['outputThreadType']?.toString() ?? 'MIXER',
      isDirectOutput: map['isDirectOutput'] == true,
      bluetoothCodec: map['bluetoothCodec']?.toString() ?? '未连接蓝牙音频',
      ldacBitrateMode: map['ldacBitrateMode']?.toString() ?? '未启用 LDAC',
      ldacLocked990: map['ldacLocked990'] == true,
      detectedSystemEffects: fxList,
      hasFxConflict: map['hasFxConflict'] == true || fxList.isNotEmpty,
      pureMasterBypassActive: map['pureMasterBypassActive'] == true,
      audioThreadBoosted: map['audioThreadBoosted'] == true,
      systemlessModuleInstalled: map['systemlessModuleInstalled'] == true,
      audioFlingerSnippet: map['audioFlingerSnippet']?.toString() ?? '',
      bluetoothSnippet: map['bluetoothSnippet']?.toString() ?? '',
    );
  }
}

/// Root 系统级操作执行回执
class RootAudioActionResult {
  const RootAudioActionResult({
    required this.ok,
    required this.message,
  });

  final bool ok;
  final String message;
}

/// 纯 Dart 解析器：解析 dumpsys media.audio_flinger、bluetooth_manager 与 audio_effects.xml
class RootAudioDumpParser {
  RootAudioDumpParser._();

  static ({int sampleRateHz, String format, String threadType, bool isDirect})
  parseAudioFlingerDump(String dump) {
    final rateMatch = RegExp(r'Sample rate:\s*(\d+)').firstMatch(dump);
    final rate = int.tryParse(rateMatch?.group(1) ?? '') ?? 48000;
    final fmtMatch = RegExp(r'HAL format:\s*([A-Za-z0-9_x]+)').firstMatch(dump);
    final format = fmtMatch?.group(1) ?? 'PCM_16_BIT';
    final upper = dump.toUpperCase();
    final isDirect = upper.contains('DIRECT') || upper.contains('OFFLOAD');
    final threadType = upper.contains('DIRECT')
        ? 'DIRECT'
        : (upper.contains('OFFLOAD')
              ? 'OFFLOAD'
              : (upper.contains('FAST') ? 'FAST_MIXER' : 'MIXER'));
    return (
      sampleRateHz: rate,
      format: format,
      threadType: threadType,
      isDirect: isDirect,
    );
  }

  static ({String codec, String ldacMode, bool locked990})
  parseBluetoothA2dpDump(String dump, {String ldacProp = ''}) {
    final lower = dump.toLowerCase();
    final codec = lower.contains('ldac')
        ? 'LDAC'
        : (lower.contains('lhdc')
              ? 'LHDC'
              : (lower.contains('aptx_adaptive') || lower.contains('aptx adaptive')
                    ? 'aptX Adaptive'
                    : (lower.contains('aptx_hd') || lower.contains('aptx hd')
                          ? 'aptX HD'
                          : (lower.contains('aptx')
                                ? 'aptX'
                                : (lower.contains('aac')
                                      ? 'AAC'
                                      : (lower.contains('sbc')
                                            ? 'SBC'
                                            : '未连接蓝牙音频'))))));
    final prop = ldacProp.trim();
    final locked990 = prop == '990' ||
        lower.contains('990kbps') ||
        lower.contains('codecspecific1=1000');
    final mode = locked990
        ? '990kbps 音质优先'
        : (prop == '660' || lower.contains('codecspecific1=1001')
              ? '660kbps 均衡'
              : (prop == '330' || lower.contains('codecspecific1=1002')
                    ? '330kbps 连接优先'
                    : (codec == 'LDAC' ? 'ABR 自适应码率' : '未启用 LDAC')));
    return (codec: codec, ldacMode: mode, locked990: locked990);
  }

  static List<String> detectSystemFxConflicts(
    String audioFlingerDump,
    String effectsXml,
  ) {
    final combined = '$audioFlingerDump\n$effectsXml'.toLowerCase();
    final found = <String>[];
    if (combined.contains('dolby') || combined.contains('atmos')) {
      found.add('Dolby Atmos');
    }
    if (combined.contains('harman') || combined.contains('jbl')) {
      found.add('Harman Kardon');
    }
    if (combined.contains('misound') || combined.contains('xiaomi')) {
      found.add('Xiaomi Sound / MiSound');
    }
    if (combined.contains('dirac')) {
      found.add('Dirac Audio');
    }
    if (combined.contains('dts')) {
      found.add('DTS:X');
    }
    if (combined.contains('viper')) {
      found.add('ViPER4Android');
    }
    if (combined.contains('jamesdsp')) {
      found.add('JamesDSP');
    }
    return found;
  }

  /// 生成 KernelSU / Magisk Systemless 模块三件套内容（带 audioserver 看门狗保护）
  static Map<String, String> buildSystemlessModuleFiles({
    bool lockLdac990 = true,
  }) {
    return {
      'module.prop': '''id=xiangyue_audio_tuner
name=XiangYue Hi-Fi Audio Tuner
version=v1.3.0
versionCode=130
author=XiangYue Music
description=Systemless Hi-Fi audio tuning for XiangYue: Direct PCM hints, LDAC 990kbps support & safe watchdog.''',
      'system.prop': '''# XiangYue Systemless Hi-Fi Properties (Safe & Reversible)
persist.vendor.audio.ras.enabled=false
vendor.audio.feature.hifi_audio.enable=true
${lockLdac990 ? 'persist.bluetooth.ldac.bitrate=990' : '# persist.bluetooth.ldac.bitrate=0'}''',
      'service.sh': r'''#!/system/bin/sh
# Safe watchdog: if audioserver fails to start within 25s, auto-disable module
MODDIR=${0%/*}
sleep 25
if ! pidof audioserver >/dev/null 2>&1; then
  touch "$MODDIR/disable"
fi''',
    };
  }
}
