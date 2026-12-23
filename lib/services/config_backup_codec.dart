import 'dart:convert';
import 'package:flutter/foundation.dart' show compute;
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'app_storage_service.dart';

String _encode(Map<String, dynamic> m) => const JsonEncoder.withIndent('  ').convert(m);
Object? _decode(String raw) => jsonDecode(raw);

/// 《享乐》配置备份文件编解码（schema: xiangyue_config_backup v1）
class ConfigBackupCodec {
  ConfigBackupCodec._();

  static const String schema = 'xiangyue_config_backup';

  static String defaultBackupFileName() {
    final n = DateTime.now();
    String p(int v) => v.toString().padLeft(2, '0');
    return 'XiangYue_Backup_${n.year}${p(n.month)}${p(n.day)}_${p(n.hour)}${p(n.minute)}.json';
  }

  static Future<String> encodeBackup(PersistedAppState state) async {
    final catalogJson = <String, dynamic>{
      for (final entry in state.libraryCatalog.entries)
        entry.key: entry.value.map((s) => s.toJson()).toList(),
    };
    int totalTracks = state.playlist.length;
    for (final list in state.libraryCatalog.values) {
      totalTracks += list.length;
    }
    final map = <String, dynamic>{
      'schema': schema,
      'version': 1,
      'app': '享乐 (XiangYue Music)',
      'exportedAt': DateTime.now().toIso8601String(),
      'summary': {
        'librarySources': state.settings.librarySources.length,
        'customSources': state.settings.customSources.length,
        'customPlaylists': state.settings.customPlaylists.length,
        'tracks': state.playlist.length,
        'favorites': state.favoriteSongIds.length,
      },
      'state': {
        'settings': state.settings.toJson(),
        'playlist': state.playlist.map((s) => s.toJson()).toList(),
        'recentlyPlayed': state.recentlyPlayed.map((s) => s.toJson()).toList(),
        'favoriteSongIds': state.favoriteSongIds.toList(),
        'favoriteSongs': state.favoriteSongs.map((s) => s.toJson()).toList(),
        'libraryCatalog': catalogJson,
        'loopMode': state.loopMode.name,
        'songIndex': state.songIndex,
      },
    };
    // 先做一次往返规整，确保所有嵌套对象都是纯 JSON 结构，可安全跨 Isolate
    if (totalTracks > 300) {
      final plain = jsonDecode(jsonEncode(map)) as Map<String, dynamic>;
      return compute(_encode, plain);
    }
    return _encode(map);
  }

  static Future<PersistedAppState> decodeBackup(String raw) async {
    var text = raw.trim();
    if (text.startsWith('\uFEFF')) text = text.substring(1).trim();
    if (text.isEmpty) throw const FormatException('备份内容为空');
    Object? decoded;
    try {
      decoded = text.length > 200000 ? await compute(_decode, text) : jsonDecode(text);
    } catch (_) {
      throw const FormatException('不是有效的《享乐》配置备份文件（JSON 解析失败）');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('不是有效的《享乐》配置备份文件');
    }
    Map<String, dynamic> body = decoded;
    if (decoded['schema'] == schema && decoded['state'] is Map<String, dynamic>) {
      body = decoded['state'] as Map<String, dynamic>;
    }
    final settingsJson = body['settings'];
    if (settingsJson is! Map<String, dynamic>) {
      throw const FormatException('不是有效的《享乐》配置备份文件（缺少 settings）');
    }
    List<SongInfo> songs(Object? v) => (v as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SongInfo.fromJson)
        .toList();
    final playlist = songs(body['playlist']);
    final idx = (body['songIndex'] as num?)?.toInt() ?? 0;
    return PersistedAppState(
      settings: PlayerSettings.fromJson(settingsJson),
      playlist: playlist,
      recentlyPlayed: songs(body['recentlyPlayed']),
      favoriteSongIds:
          (body['favoriteSongIds'] as List<dynamic>? ?? const []).map((e) => e.toString()).toSet(),
      favoriteSongs: songs(body['favoriteSongs']),
      libraryCatalog: PersistedAppState.parseOrMigrateCatalog(body['libraryCatalog'], playlist),
      loopMode: PlayLoopMode.fromName(body['loopMode'] as String?),
      songIndex: playlist.isEmpty ? 0 : idx.clamp(0, playlist.length - 1),
    );
  }
}
