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
    this.libraryCatalog = const {},
    this.favoriteSongs = const [],
    this.tempQueueTitle = '临时播放歌单',
    this.activeSideModeBadge,
  });

  final PlayerSettings settings;
  final List<SongInfo> playlist;
  final List<SongInfo> recentlyPlayed;
  final Set<String> favoriteSongIds;
  final PlayLoopMode loopMode;
  final int songIndex;

  /// 各独立曲库（`src:<id>` / `plat:<id>`）各自持有的曲目目录缓存，切换曲库时只清空当前播放列表，不丢失各曲库自身曲目列表
  final Map<String, List<SongInfo>> libraryCatalog;

  /// 收藏夹完整歌曲对象快照（确保未加入当前播放列表或切换曲库后，收藏夹曲目依然完整保留）
  final List<SongInfo> favoriteSongs;

  /// 临时歌单标题与侧滑模式悬浮标签（重启后仍可识别上次来源）
  final String tempQueueTitle;
  final String? activeSideModeBadge;

  static const Map<String, String> _legacySourceToPlatform = {
    'kg': 'kugou',
    'tx': 'qqmusic',
    'wy': 'netease',
    'kw': 'kuwo',
  };

  /// 从旧版单一 playlist 自动推断并回填各独立曲库目录，保证无缝升级
  static Map<String, List<SongInfo>> parseOrMigrateCatalog(
    Object? rawCatalog,
    List<SongInfo> fallbackPlaylist,
  ) {
    final result = <String, List<SongInfo>>{};
    if (rawCatalog is Map) {
      rawCatalog.forEach((key, val) {
        final k = key.toString();
        if (val is List) {
          result[k] = val
              .whereType<Map<String, dynamic>>()
              .map(SongInfo.fromJson)
              .toList();
        }
      });
    }
    if (result.isEmpty && fallbackPlaylist.isNotEmpty) {
      for (final s in fallbackPlaylist) {
        final pid = s.importPlatformId ?? _legacySourceToPlatform[s.onlineSource];
        if (pid != null && pid.isNotEmpty) {
          (result['plat:$pid'] ??= <SongInfo>[]).add(s);
        } else if (s.sourceId != null && s.sourceId!.isNotEmpty) {
          (result['src:${s.sourceId}'] ??= <SongInfo>[]).add(s);
        } else {
          (result['src:src_local_default'] ??= <SongInfo>[]).add(s);
        }
      }
    }
    return result;
  }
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

      final favoriteSongs = (decoded['favoriteSongs'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SongInfo.fromJson)
          .toList();

      final libraryCatalog = PersistedAppState.parseOrMigrateCatalog(
        decoded['libraryCatalog'],
        playlist,
      );

      final loopMode = PlayLoopMode.fromName(decoded['loopMode'] as String?);
      final songIndex = (decoded['songIndex'] as num?)?.toInt() ?? 0;
      final rawTempTitle = (decoded['tempQueueTitle'] as String?)?.trim();
      final rawSideBadge = (decoded['activeSideModeBadge'] as String?)?.trim();

      return PersistedAppState(
        settings: settings,
        playlist: playlist,
        recentlyPlayed: recentlyPlayed,
        favoriteSongIds: favoriteSongIds,
        loopMode: loopMode,
        songIndex: songIndex,
        libraryCatalog: libraryCatalog,
        favoriteSongs: favoriteSongs,
        tempQueueTitle:
            (rawTempTitle != null && rawTempTitle.isNotEmpty) ? rawTempTitle : '临时播放歌单',
        activeSideModeBadge:
            (rawSideBadge != null && rawSideBadge.isNotEmpty) ? rawSideBadge : null,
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
    Map<String, List<SongInfo>> libraryCatalog = const {},
    List<SongInfo> favoriteSongs = const [],
    String tempQueueTitle = '临时播放歌单',
    String? activeSideModeBadge,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final catalogJson = <String, dynamic>{
        for (final entry in libraryCatalog.entries)
          entry.key: entry.value.map((s) => s.toJson()).toList(),
      };
      int totalTracks = playlist.length;
      for (final list in libraryCatalog.values) {
        totalTracks += list.length;
      }
      final map = <String, dynamic>{
        'settings': settings.toJson(),
        'playlist': playlist.map((s) => s.toJson()).toList(),
        'recentlyPlayed': recentlyPlayed.map((s) => s.toJson()).toList(),
        'favoriteSongIds': favoriteSongIds.toList(),
        'favoriteSongs': favoriteSongs.map((s) => s.toJson()).toList(),
        'libraryCatalog': catalogJson,
        'loopMode': loopMode.name,
        'songIndex': songIndex,
        'tempQueueTitle': tempQueueTitle,
        if (activeSideModeBadge != null && activeSideModeBadge.isNotEmpty)
          'activeSideModeBadge': activeSideModeBadge,
      };
      // 数千首曲目时在后台 Isolate 序列化，避免主线程长时间阻塞导致卡顿 / ANR 闪退
      final payload = totalTracks > 300 ? await compute(_encodeJson, map) : jsonEncode(map);
      await prefs.setString(_storageKey, payload);
    } catch (_) {
      // 测试环境或受限沙箱静默忽略写入失败
    }
  }
}
