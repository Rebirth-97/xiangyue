import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueNotifier, VoidCallback, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../models/player_settings.dart';

/// 已接入外置 USB DAC 硬件设备信息快照
class UsbDacDeviceInfo {
  const UsbDacDeviceInfo({
    required this.id,
    required this.audioDeviceId,
    required this.productName,
    required this.deviceTypeLabel,
    required this.vendorId,
    required this.productId,
    required this.usbDeviceId,
    required this.hasUsbPermission,
    required this.uacVersion,
    required this.supportedSampleRates,
    required this.supportedBitDepths,
    required this.supportsBitPerfect,
  });

  final String id;
  final int audioDeviceId;
  final String productName;
  final String deviceTypeLabel;
  final int vendorId;
  final int productId;
  final int usbDeviceId;
  final bool hasUsbPermission;
  final String uacVersion;
  final List<int> supportedSampleRates;
  final List<int> supportedBitDepths;
  final bool supportsBitPerfect;

  String get vidPidHex {
    if (vendorId <= 0 && productId <= 0) return '';
    final v = vendorId.toRadixString(16).toUpperCase().padLeft(4, '0');
    final p = productId.toRadixString(16).toUpperCase().padLeft(4, '0');
    return '$v:$p';
  }

  int get maxSampleRate => supportedSampleRates.isEmpty
      ? 0
      : supportedSampleRates.reduce((a, b) => a > b ? a : b);

  int get maxBitDepth => supportedBitDepths.isEmpty
      ? 0
      : supportedBitDepths.reduce((a, b) => a > b ? a : b);

  factory UsbDacDeviceInfo.fromMap(Map<Object?, Object?> raw) {
    final ratesRaw = raw['supportedSampleRates'];
    final depthsRaw = raw['supportedBitDepths'];
    return UsbDacDeviceInfo(
      id: (raw['id'] as String?) ?? '',
      audioDeviceId: (raw['audioDeviceId'] as num?)?.toInt() ?? 0,
      productName: (raw['productName'] as String?)?.trim().isNotEmpty == true
          ? (raw['productName'] as String).trim()
          : 'USB Audio DAC',
      deviceTypeLabel:
          (raw['deviceTypeLabel'] as String?) ?? 'USB 外置解码器 (DAC)',
      vendorId: (raw['vendorId'] as num?)?.toInt() ?? 0,
      productId: (raw['productId'] as num?)?.toInt() ?? 0,
      usbDeviceId: (raw['usbDeviceId'] as num?)?.toInt() ?? -1,
      hasUsbPermission: (raw['hasUsbPermission'] as bool?) ?? false,
      uacVersion: (raw['uacVersion'] as String?) ?? 'UAC',
      supportedSampleRates: ratesRaw is List
          ? ratesRaw
                .whereType<num>()
                .map((e) => e.toInt())
                .where((e) => e > 0)
                .toList()
          : const <int>[],
      supportedBitDepths: depthsRaw is List
          ? depthsRaw
                .whereType<num>()
                .map((e) => e.toInt())
                .where((e) => e > 0)
                .toList()
          : const <int>[],
      supportsBitPerfect: (raw['supportsBitPerfect'] as bool?) ?? false,
    );
  }
}

/// USB DAC 独占 / 高解析输出实时运行状态快照
class UsbDacStatus {
  const UsbDacStatus({
    this.event = 'init',
    this.apiLevel = 0,
    this.supportsAndroidBitPerfect = false,
    this.enabled = true,
    this.bypassDsp = true,
    this.sampleRateMode = 'adaptive',
    this.hasConnectedDac = false,
    this.bitPerfectActive = false,
    this.activeMode = 'standby',
    this.activeSampleRate = 0,
    this.activeBitDepth = 0,
    this.currentTrackSampleRate = 0,
    this.statusMessage = '等待接入外置 USB DAC / 小尾巴解码耳放',
    this.activeDevice,
    this.devices = const <UsbDacDeviceInfo>[],
  });

  final String event;
  final int apiLevel;
  final bool supportsAndroidBitPerfect;
  final bool enabled;
  final bool bypassDsp;
  final String sampleRateMode;
  final bool hasConnectedDac;
  final bool bitPerfectActive;

  /// standby | bit_perfect | direct_usb | disabled
  final String activeMode;
  final int activeSampleRate;
  final int activeBitDepth;
  final int currentTrackSampleRate;
  final String statusMessage;
  final UsbDacDeviceInfo? activeDevice;
  final List<UsbDacDeviceInfo> devices;

  bool get isExclusiveOutputActive =>
      enabled && hasConnectedDac && (activeMode == 'bit_perfect' || activeMode == 'direct_usb');

  String get modeBadgeLabel => switch (activeMode) {
    'bit_perfect' => 'Bit-Perfect 独占',
    'direct_usb' => 'USB 高解析直连',
    'disabled' => '系统混音输出',
    _ => '待接入 DAC',
  };

  factory UsbDacStatus.fromMap(Map<Object?, Object?> raw) {
    final activeRaw = raw['activeDevice'];
    final devicesRaw = raw['devices'];
    return UsbDacStatus(
      event: (raw['event'] as String?) ?? 'query',
      apiLevel: (raw['apiLevel'] as num?)?.toInt() ?? 0,
      supportsAndroidBitPerfect:
          (raw['supportsAndroidBitPerfect'] as bool?) ?? false,
      enabled: (raw['enabled'] as bool?) ?? true,
      bypassDsp: (raw['bypassDsp'] as bool?) ?? true,
      sampleRateMode: (raw['sampleRateMode'] as String?) ?? 'adaptive',
      hasConnectedDac: (raw['hasConnectedDac'] as bool?) ?? false,
      bitPerfectActive: (raw['bitPerfectActive'] as bool?) ?? false,
      activeMode: (raw['activeMode'] as String?) ?? 'standby',
      activeSampleRate: (raw['activeSampleRate'] as num?)?.toInt() ?? 0,
      activeBitDepth: (raw['activeBitDepth'] as num?)?.toInt() ?? 0,
      currentTrackSampleRate:
          (raw['currentTrackSampleRate'] as num?)?.toInt() ?? 0,
      statusMessage:
          (raw['statusMessage'] as String?) ?? '等待接入外置 USB DAC / 小尾巴解码耳放',
      activeDevice: activeRaw is Map<Object?, Object?>
          ? UsbDacDeviceInfo.fromMap(activeRaw)
          : null,
      devices: devicesRaw is List
          ? devicesRaw
                .whereType<Map<Object?, Object?>>()
                .map(UsbDacDeviceInfo.fromMap)
                .toList()
          : const <UsbDacDeviceInfo>[],
    );
  }
}

/// 纯 Dart 采样率/位深协商规划器（与 Android 原生 UsbDacOutputManager 算法保持一致，100% 可单测）
class UsbDacFormatPlanner {
  UsbDacFormatPlanner._();

  static int resolveTargetSampleRate({
    required OutputSampleRateMode mode,
    required List<int> supportedRates,
    int trackSampleRate = 0,
  }) {
    final valid = supportedRates.where((r) => r > 0).toSet().toList()..sort();
    final desired = switch (mode) {
      OutputSampleRateMode.hz48 => 48000,
      OutputSampleRateMode.hz96 => 96000,
      OutputSampleRateMode.hz192 => 192000,
      OutputSampleRateMode.adaptive =>
        trackSampleRate > 0 ? trackSampleRate : 48000,
    };
    if (valid.isEmpty) return desired;
    if (valid.contains(desired)) return desired;
    int best = valid.first;
    int bestDiff = (best - desired).abs();
    for (final rate in valid.skip(1)) {
      final diff = (rate - desired).abs();
      if (diff < bestDiff) {
        best = rate;
        bestDiff = diff;
      }
    }
    return best;
  }

  static String formatSampleRate(int rateHz) {
    if (rateHz <= 0) return '--';
    if (rateHz % 1000 == 0) {
      return '${rateHz ~/ 1000} kHz';
    }
    return '${(rateHz / 1000.0).toStringAsFixed(1)} kHz';
  }
}

/// 跨平台 USB DAC 独占源码直通输出服务
class UsbDacService {
  UsbDacService._();

  static final UsbDacService instance = UsbDacService._();
  static const MethodChannel _channel = MethodChannel('com.xiangyue.music/usb_dac');

  final ValueNotifier<UsbDacStatus> status = ValueNotifier<UsbDacStatus>(
    const UsbDacStatus(),
  );

  VoidCallback? onUsbDacUnplugged;
  bool _initialized = false;

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void init() {
    if (_initialized) return;
    _initialized = true;
    if (!isSupported) return;
    _channel.setMethodCallHandler(_handleNativeCall);
    unawaited(refreshStatus());
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onUsbDacStateChanged' &&
        call.arguments is Map<Object?, Object?>) {
      final next = UsbDacStatus.fromMap(call.arguments as Map<Object?, Object?>);
      status.value = next;
      if (next.event == 'usb_dac_unplugged') {
        onUsbDacUnplugged?.call();
      }
    }
    return null;
  }

  Future<UsbDacStatus> refreshStatus() async {
    if (!isSupported) return status.value;
    try {
      final raw = await _channel.invokeMethod<dynamic>('getState');
      if (raw is Map<Object?, Object?>) {
        final next = UsbDacStatus.fromMap(raw);
        status.value = next;
        return next;
      }
    } catch (_) {}
    return status.value;
  }

  Future<UsbDacStatus> rescan() async {
    if (!isSupported) return status.value;
    try {
      final raw = await _channel.invokeMethod<dynamic>('rescan');
      if (raw is Map<Object?, Object?>) {
        final next = UsbDacStatus.fromMap(raw);
        status.value = next;
        return next;
      }
    } catch (_) {}
    return status.value;
  }

  Future<UsbDacStatus> applyConfig({
    required bool enabled,
    required bool bypassDsp,
    required OutputSampleRateMode sampleRateMode,
    String? preferredDeviceId,
  }) async {
    if (!isSupported) {
      final next = UsbDacStatus(
        enabled: enabled,
        bypassDsp: bypassDsp,
        sampleRateMode: sampleRateMode.name,
        activeMode: enabled ? 'standby' : 'disabled',
        statusMessage: enabled
            ? '当前平台不支持原生 USB DAC 直通'
            : '已关闭 USB DAC 独占源码直通',
      );
      status.value = next;
      return next;
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('configure', {
        'enabled': enabled,
        'bypassDsp': bypassDsp,
        'sampleRateMode': sampleRateMode.name,
        'preferredDeviceId': preferredDeviceId ?? '',
      });
      if (raw is Map<Object?, Object?>) {
        final next = UsbDacStatus.fromMap(raw);
        status.value = next;
        return next;
      }
    } catch (_) {}
    return status.value;
  }

  Future<UsbDacStatus> selectDevice(String? deviceId) async {
    if (!isSupported) return status.value;
    try {
      final raw = await _channel.invokeMethod<dynamic>('selectDevice', {
        'deviceId': deviceId ?? '',
      });
      if (raw is Map<Object?, Object?>) {
        final next = UsbDacStatus.fromMap(raw);
        status.value = next;
        return next;
      }
    } catch (_) {}
    return status.value;
  }

  Future<UsbDacStatus> requestUsbPermission({int? usbDeviceId}) async {
    if (!isSupported) return status.value;
    try {
      final raw = await _channel.invokeMethod<dynamic>('requestUsbPermission', {
        'usbDeviceId': usbDeviceId,
      });
      if (raw is Map<Object?, Object?>) {
        final next = UsbDacStatus.fromMap(raw);
        status.value = next;
        return next;
      }
    } catch (_) {}
    return status.value;
  }
}
