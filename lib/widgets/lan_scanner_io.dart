import 'dart:io';

/// 局域网扫描发现的设备信息
class LanDiscoveredDevice {
  const LanDiscoveredDevice({
    required this.ip,
    required this.name,
    required this.protocol,
    required this.port,
    required this.latencyMs,
  });

  final String ip;
  final String name;
  final String protocol;
  final int port;
  final int latencyMs;
}

/// 局域网扫描结果
class LanScanResult {
  const LanScanResult({
    required this.subnetLabel,
    required this.devices,
    this.notice,
  });

  final String subnetLabel;
  final List<LanDiscoveredDevice> devices;
  final String? notice;
}

/// 连通性测试结果
class ConnectionTestResult {
  const ConnectionTestResult({
    required this.success,
    required this.message,
    this.latencyMs,
  });

  final bool success;
  final String message;
  final int? latencyMs;
}

/// Android / 桌面端真实局域网扫描与 TCP 连通性测试服务（基于 dart:io）
class LanNetworkHelper {
  static const List<({int port, String protocol, String tag})> _probePorts = [
    (port: 445, protocol: 'SMB3', tag: 'SMB/NAS'),
    (port: 5005, protocol: 'WebDAV', tag: 'WebDAV'),
    (port: 5000, protocol: 'WebDAV', tag: 'NAS Web'),
    (port: 4533, protocol: 'WebDAV', tag: 'Navidrome'),
    (port: 8096, protocol: 'DLNA', tag: 'Jellyfin'),
    (port: 8080, protocol: 'WebDAV', tag: 'HTTP 媒体'),
  ];

  /// 扫描当前设备所处局域网（Wi-Fi / 以太网 IPv4 子网）中开放 NAS / 媒体服务端口的在线设备
  static Future<LanScanResult> scanLanDevices() async {
    final localIp = await _findLocalLanIpv4();
    if (localIp == null) {
      return const LanScanResult(
        subnetLabel: '未检测到局域网',
        devices: [],
        notice: '未检测到活跃的局域网 IPv4 连接，请确认手机已连接 Wi-Fi。',
      );
    }

    final parts = localIp.split('.');
    if (parts.length != 4) {
      return LanScanResult(
        subnetLabel: localIp,
        devices: const [],
        notice: '无法解析当前子网地址 ($localIp)。',
      );
    }

    final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
    final found = <LanDiscoveredDevice>[];

    // 分批并发探测 1..254，每批 32 个主机避免耗尽 Socket 句柄
    const batchSize = 32;
    for (int start = 1; start <= 254; start += batchSize) {
      final end = (start + batchSize - 1).clamp(1, 254);
      final futures = <Future<LanDiscoveredDevice?>>[];
      for (int hostNum = start; hostNum <= end; hostNum++) {
        final ip = '$prefix.$hostNum';
        if (ip == localIp) continue;
        futures.add(_probeHost(ip));
      }
      final results = await Future.wait(futures);
      for (final dev in results) {
        if (dev != null) found.add(dev);
      }
    }

    found.sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    return LanScanResult(
      subnetLabel: '$prefix.0/24 (本机 $localIp)',
      devices: found,
      notice: found.isEmpty
          ? '已在 $prefix.0/24 网段完成扫描，暂未发现开放 445/5000/5005/4533/8096/8080 端口的 NAS 设备，您也可以手动填写 IP。'
          : '已在 $prefix.0/24 网段发现 ${found.length} 台可用服务设备，点击即可选中。',
    );
  }

  static Future<LanDiscoveredDevice?> _probeHost(String ip) async {
    for (final spec in _probePorts) {
      final sw = Stopwatch()..start();
      try {
        final socket = await Socket.connect(
          ip,
          spec.port,
          timeout: const Duration(milliseconds: 160),
        );
        sw.stop();
        socket.destroy();
        return LanDiscoveredDevice(
          ip: ip,
          name: '${spec.tag} ($ip)',
          protocol: spec.protocol,
          port: spec.port,
          latencyMs: sw.elapsedMilliseconds.clamp(1, 999),
        );
      } catch (_) {
        // 当前端口未开放，继续探测下一个常见服务端口
      }
    }
    return null;
  }

  static Future<String?> _findLocalLanIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
            return ip;
          }
          if (ip.startsWith('172.')) {
            fallback ??= ip;
          }
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  /// 对公网 IP/域名或局域网 NAS 执行真实 TCP 握手连通性测试
  static Future<ConnectionTestResult> testConnection({
    required String host,
    required int port,
  }) async {
    final trimmed = host.trim();
    if (trimmed.isEmpty) {
      return const ConnectionTestResult(success: false, message: '请先输入服务器 IP 或域名');
    }
    if (port <= 0 || port > 65535) {
      return const ConnectionTestResult(success: false, message: '端口范围应为 1 ~ 65535');
    }

    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(
        trimmed,
        port,
        timeout: const Duration(seconds: 3),
      );
      sw.stop();
      socket.destroy();
      final ms = sw.elapsedMilliseconds.clamp(1, 9999);
      return ConnectionTestResult(
        success: true,
        latencyMs: ms,
        message: '连接成功 · TCP 握手耗时 ${ms}ms',
      );
    } on SocketException catch (e) {
      return ConnectionTestResult(
        success: false,
        message: '连接失败：${e.message.isEmpty ? '目标不可达或端口未开放' : e.message}',
      );
    } catch (e) {
      return ConnectionTestResult(
        success: false,
        message: '连接超时或网络异常：$e',
      );
    }
  }
}
