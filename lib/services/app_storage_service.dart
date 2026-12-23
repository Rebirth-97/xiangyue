import 'dart:convert';
import 'package:flutter/foundation.dart' show compute;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 持久化的应用状态快照
class PersistedAppState {
  const PersistedAppState({
    required this.settings,
    required this.playlist,
    required this.recentlyPlayed,
    required this.favoriteSongIds,
    required this.loopMode,
    required this.songIndex,
  });

  final PlayerSettings settings;
  final List<SongInfo> playlist;
  final List<SongInfo> recentlyPlayed;
  final Set<String> favoriteSongIds;
  final PlayLoopMode loopMode;
  final int songIndex;
}

String _encodeJson(Map<String, dynamic> map) => jsonEncode(map);
Object? _decodeJson(String raw) => jsonDecode(raw);

/// 《享乐》本地持久化存储服务（基于 SharedPreferences，兼容 Android / Web / 桌面端）。
class AppStorageService {
  AppStorageService._();

  static const String _storageKey = 'xiangyue_app_state_v1';
  static const String _legacyStorageKey = 'xiangle_app_state_v1';

  /// 加载上次保存的完整配置、曲库列表、自定义歌单、收藏与播放状态
  static Future<PersistedAppState?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey) ?? prefs.getString(_legacyStorageKey);
      if (raw == null || raw.isEmpty) return null;
      // 大歌单（数千首）在后台 Isolate 解析，避免启动卡顿
      final decoded = raw.length > 200000 ? await compute(_decodeJson, raw) : jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;

      final settingsJson = decoded['settings'];
      final settings = settingsJson is Map<String, dynamic>
          ? PlayerSettings.fromJson(settingsJson)
          : PlayerSettings();

      final playlist = (decoded['playlist'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SongInfo.fromJson)
          .toList();

      final recentlyPlayed = (decoded['recentlyPlayed'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SongInfo.fromJson)
          .toList();

      final favoriteSongIds = (decoded['favoriteSongIds'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toSet();

      final loopMode = PlayLoopMode.fromName(decoded['loopMode'] as String?);
      final songIndex = (decoded['songIndex'] as num?)?.toInt() ?? 0;

      return PersistedAppState(
        settings: settings,
        playlist: playlist,
        recentlyPlayed: recentlyPlayed,
        favoriteSongIds: favoriteSongIds,
        loopMode: loopMode,
        songIndex: songIndex,
      );
    } catch (_) {
      return null;
    }
  }

  /// 将最新配置与曲库状态实时写入本地存储
  static Future<void> save({
    required PlayerSettings settings,
    required List<SongInfo> playlist,
    required List<SongInfo> recentlyPlayed,
    required Set<String> favoriteSongIds,
    required PlayLoopMode loopMode,
    required int songIndex,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, dynamic>{
        'settings': settings.toJson(),
        'playlist': playlist.map((s) => s.toJson()).toList(),
        'recentlyPlayed': recentlyPlayed.map((s) => s.toJson()).toList(),
        'favoriteSongIds': favoriteSongIds.toList(),
        'loopMode': loopMode.name,
        'songIndex': songIndex,
      };
      // 数千首曲目时在后台 Isolate 序列化，避免主线程长时间阻塞导致卡顿 / ANR 闪退
      final payload = playlist.length > 300 ? await compute(_encodeJson, map) : jsonEncode(map);
      await prefs.setString(_storageKey, payload);
    } catch (_) {
      // 测试环境或受限沙箱静默忽略写入失败
    }
  }
}
