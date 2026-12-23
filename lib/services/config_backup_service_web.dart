import 'package:flutter/services.dart';
import 'app_storage_service.dart';
import 'config_backup_codec.dart';

/// Web 预览端配置备份/恢复：通过剪贴板传递备份 JSON。
class ConfigBackupService {
  ConfigBackupService._();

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
      await Clipboard.setData(ClipboardData(text: payload));
      return (
        ok: true,
        cancelled: false,
        message: 'Web 预览端已将完整配置备份 JSON 复制到剪贴板，可粘贴保存为 .json 文件',
      );
    } catch (e) {
      return (ok: false, cancelled: false, message: '导出失败：$e');
    }
  }

  static Future<({bool ok, bool cancelled, PersistedAppState? state, String message})>
      importBackupFile({String? desktopFilePath}) async {
    try {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text ?? '';
      if (text.trim().isEmpty) {
        return (ok: false, cancelled: true, state: null, message: '剪贴板为空，请先复制备份内容');
      }
      final state = await ConfigBackupCodec.decodeBackup(text);
      return (ok: true, cancelled: false, state: state, message: '备份解析成功');
    } on FormatException catch (e) {
      return (ok: false, cancelled: false, state: null, message: e.message);
    } catch (e) {
      return (ok: false, cancelled: false, state: null, message: '导入失败：$e');
    }
  }
}
