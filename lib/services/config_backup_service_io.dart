import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'app_storage_service.dart';
import 'config_backup_codec.dart';

/// 原生端配置备份/恢复：Android 使用系统存储访问框架（SAF），卸载重装后仍可读取备份文件。
class ConfigBackupService {
  ConfigBackupService._();

  static const MethodChannel _channel = MethodChannel('com.xiangyue.music/local_media');

  static Future<String> exportToJsonText(PersistedAppState state) =>
      ConfigBackupCodec.encodeBackup(state);

  static Future<PersistedAppState> importFromJsonText(String raw) =>
      ConfigBackupCodec.decodeBackup(raw);

  static Future<({bool ok, bool cancelled, String message})> exportBackupFile(
    PersistedAppState state, {
    String? fallbackDirPath,
  }) async {
    try {
      final payload = await ConfigBackupCodec.encodeBackup(state);
      final fileName = ConfigBackupCodec.defaultBackupFileName();
      if (Platform.isAndroid) {
        final raw = await _channel.invokeMethod<String>(
          'exportBackupFile',
          {'fileName': fileName, 'content': payload},
        );
        final res = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
        if (res['ok'] == true) {
          return (ok: true, cancelled: false, message: '备份已保存：$fileName');
        }
        if (res['cancelled'] == true) {
          return (ok: false, cancelled: true, message: '已取消导出');
        }
        return (ok: false, cancelled: false, message: '导出失败：${res['error'] ?? '未知错误'}');
      }
      final dir = fallbackDirPath ??
          (Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? Directory.current.path);
      final f = File('$dir${Platform.pathSeparator}$fileName');
      await f.writeAsString(payload);
      return (ok: true, cancelled: false, message: '备份已保存：${f.path}');
    } catch (e) {
      return (ok: false, cancelled: false, message: '导出失败：$e');
    }
  }

  static Future<({bool ok, bool cancelled, PersistedAppState? state, String message})>
      importBackupFile({String? desktopFilePath}) async {
    try {
      String content;
      if (Platform.isAndroid) {
        final raw = await _channel.invokeMethod<String>('importBackupFile');
        final res = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
        if (res['cancelled'] == true) {
          return (ok: false, cancelled: true, state: null, message: '已取消导入');
        }
        if (res['ok'] != true) {
          return (ok: false, cancelled: false, state: null, message: '读取失败：${res['error'] ?? '未知错误'}');
        }
        content = res['content'] as String? ?? '';
      } else {
        if (desktopFilePath == null || desktopFilePath.trim().isEmpty) {
          return (ok: false, cancelled: true, state: null, message: '请使用「粘贴配置码恢复」');
        }
        content = await File(desktopFilePath.trim()).readAsString();
      }
      final state = await ConfigBackupCodec.decodeBackup(content);
      return (ok: true, cancelled: false, state: state, message: '备份文件解析成功');
    } on FormatException catch (e) {
      return (ok: false, cancelled: false, state: null, message: e.message);
    } catch (e) {
      return (ok: false, cancelled: false, state: null, message: '导入失败：$e');
    }
  }
}
