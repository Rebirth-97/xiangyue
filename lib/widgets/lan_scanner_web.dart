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

/// Web 端局域网设备扫描与连接测试实现（浏览器沙箱限制无法发起原始 SMB Socket，提供规范预览）
class LanNetworkHelper {
  static Future<LanScanResult> scanLanDevices() async {
    await Future<void>.delayed(const Duration(milliseconds: 550));
    return const LanScanResult(
      subnetLabel: '192.168.5.0/24',
      devices: [
        LanDiscoveredDevice(
          ip: '192.168.5.10',
          name: 'Synology-NAS (SMB)',
          protocol: 'SMB3',
          port: 445,
          latencyMs: 3,
        ),
        LanDiscoveredDevice(
          ip: '192.168.5.20',
          name: 'Home-WebDAV',
          protocol: 'WebDAV',
          port: 5005,
          latencyMs: 5,
        ),
        LanDiscoveredDevice(
          ip: '192.168.5.8',
          name: 'Navidrome-Server',
          protocol: 'WebDAV',
          port: 4533,
          latencyMs: 4,
        ),
      ],
      notice: 'Web 预览模式展示示例局域网设备；在 Android 真机上将真实扫描当前 Wi-Fi 局域网段在线设备。',
    );
  }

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
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final validHost = RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(trimmed);
    if (!validHost) {
      return const ConnectionTestResult(success: false, message: '主机地址格式不合法，请检查 IP 或域名');
    }
    return ConnectionTestResult(
      success: true,
      latencyMs: trimmed.startsWith('192.168.') || trimmed.startsWith('10.') ? 4 : 24,
      message: '配置校验通过（Web 端模拟连通），可在手机真机上执行真实 TCP 握手测试',
    );
  }
}
