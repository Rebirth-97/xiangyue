import 'dart:collection';
import 'package:flutter/foundation.dart';

/// 单条应用运行时日志记录
class AppLogEntry {
  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
  });

  final DateTime timestamp;
  final String level;
  final String tag;
  final String message;

  String formatLine() {
    final t = timestamp.toLocal();
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final ss = t.second.toString().padLeft(2, '0');
    final ms = t.millisecond.toString().padLeft(3, '0');
    return '[$hh:$mm:$ss.$ms][$level][$tag] $message';
  }
}

/// 《享乐》全局运行时日志环形采集器（供反馈需求时随设备参数一并推送至 Gitee）
class AppLogService {
  AppLogService._();

  static final AppLogService instance = AppLogService._();
  static const int maxEntries = 400;

  final ListQueue<AppLogEntry> _entries = ListQueue<AppLogEntry>();
  bool _hooksInstalled = false;

  int get count => _entries.length;

  List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_entries);

  /// 安装全局异常与 debugPrint 钩子（幂等，多次调用安全）
  static void installGlobalHooks() {
    final svc = instance;
    if (svc._hooksInstalled) return;
    svc._hooksInstalled = true;

    final prevDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.trim().isNotEmpty) {
        svc.log('Flutter', message.trim(), level: 'DEBUG');
      }
      prevDebugPrint(message, wrapWidth: wrapWidth);
    };

    final prevFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      svc.log(
        'FlutterError',
        '${details.exceptionAsString()}\n${details.stack?.toString().split('\n').take(8).join('\n') ?? ''}',
        level: 'ERROR',
      );
      if (prevFlutterError != null) {
        prevFlutterError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    final prevPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      svc.log(
        'Uncaught',
        '$error\n${stack.toString().split('\n').take(8).join('\n')}',
        level: 'ERROR',
      );
      if (prevPlatformError != null) {
        return prevPlatformError(error, stack);
      }
      return false;
    };

    svc.log('App', '享乐运行时日志采集器已启动');
  }

  /// 写入一条结构化运行日志（自动脱敏敏感令牌）
  void log(String tag, String message, {String level = 'INFO'}) {
    final sanitized = sanitizeSensitiveText(message);
    if (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      AppLogEntry(
        timestamp: DateTime.now(),
        level: level,
        tag: tag,
        message: sanitized,
      ),
    );
  }

  /// 脱敏：防止将 Gitee access_token / Basic Auth / Cookie 意外带入日志
  static String sanitizeSensitiveText(String raw) {
    return raw
        .replaceAllMapped(
          RegExp(r'(access_token|token|password|cookie)\s*[=:]\s*[^\s&",}]+', caseSensitive: false),
          (m) => '${m[1]}=***',
        )
        .replaceAll(
          RegExp(r'Authorization:\s*\S+\s+\S+', caseSensitive: false),
          'Authorization: ***',
        );
  }

  static const List<String> _noisyLogcatMarkers = <String>[
    'MIUIInput',
    'ViewRootImplStubImpl',
    'ViewRootImpl',
    'InsetsController',
    'InsetsAnimationCtrlImpl',
    'RenderInspector',
    'VRI[',
    'ImeTracker',
    'HandWritingStubImpl',
    'Choreographer',
    'InteractionJankMonitor',
    'InputMethodManager',
    'AutofillManager',
    'AssetManager2',
    'DynamicFramerate',
    'OplusViewDragTouchViewHelper',
    'OplusWindowManager',
    'PowerHalMgrImpl',
    'ScrollIdentify',
    'PipelineWatcher',
    'AidlBufferPool',
    'VelocityTracker',
    'WindowOnBackDispatcher',
  ];

  /// 过滤 Android Logcat 中小米/系统输入法、触摸与动画刷屏噪声，保留 ExoPlayer/AudioPlayer/Flutter 等核心运行日志
  static String filterNoisyLogcat(String raw, {int maxLines = 90}) {
    if (raw.trim().isEmpty) return '';
    final kept = <String>[];
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      if (line.trim().isEmpty) continue;
      bool isNoise = false;
      for (final marker in _noisyLogcatMarkers) {
        if (line.contains(marker)) {
          isNoise = true;
          break;
        }
      }
      if (!isNoise) {
        kept.add(line);
      }
    }
    if (kept.isEmpty) return '';
    final start = kept.length > maxLines ? kept.length - maxLines : 0;
    return kept.sublist(start).join('\n');
  }

  /// 导出最近 N 条运行时日志文本
  String exportRecentLogs({int maxLines = 120}) {
    if (_entries.isEmpty) {
      return '(暂无应用运行时日志)';
    }
    final list = _entries.toList(growable: false);
    final start = list.length > maxLines ? list.length - maxLines : 0;
    return list.sublist(start).map((e) => e.formatLine()).join('\n');
  }

  void clear() {
    _entries.clear();
  }
}
