import 'package:material_ui/material_ui.dart';
import 'app_themes.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'song_list_page.dart';

/// 《享乐》右下角「我的」全功能音乐空间抽屉页面。
class ProfileSheet extends StatefulWidget {
  const ProfileSheet({
    super.key,
    required this.settings,
    required this.playlist,
    required this.libraryCatalog,
    required this.favoriteSongsCatalog,
    required this.recentlyPlayed,
    required this.favoriteSongIds,
    required this.onPlaySong,
    required this.onSwitchActiveLibrary,
    this.onUpdateActiveLibraryKeys,
    required this.onToggleFavoriteById,
    required this.onClearRecentlyPlayed,
    required this.onSettingsChanged,
    required this.onOpenSettings,
    required this.onDownloadSong,
    required this.onRemovePlatformSongs,
    this.initialPlayingSongId,
  });

  final PlayerSettings settings;
  final List<SongInfo> playlist;
  final Map<String, List<SongInfo>> libraryCatalog;
  final List<SongInfo> favoriteSongsCatalog;
  final List<SongInfo> recentlyPlayed;
  final Set<String> favoriteSongIds;
  final ValueChanged<SongInfo> onPlaySong;
  final ValueChanged<String> onSwitchActiveLibrary;
  final ValueChanged<List<String>>? onUpdateActiveLibraryKeys;
  final ValueChanged<String> onToggleFavoriteById;
  final VoidCallback onClearRecentlyPlayed;
  final VoidCallback onSettingsChanged;
  final VoidCallback onOpenSettings;
  final Future<void> Function(SongInfo song, BuildContext dialogContext) onDownloadSong;
  final ValueChanged<String> onRemovePlatformSongs;
  final String? initialPlayingSongId;

  @override
  State<ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<ProfileSheet> {
  static const Color _bgSurface = Color(0xFFF3F7FB);
  static const Color _cardBg = Colors.white;
  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  static const List<({String label, IconData icon})> _tabs = [
    (label: '自定义歌单', icon: Icons.playlist_add_check_rounded),
    (label: '本地曲库', icon: Icons.folder_special_rounded),
    (label: '最近播放', icon: Icons.history_rounded),
    (label: '收藏夹', icon: Icons.favorite_rounded),
    (label: '下载管理', icon: Icons.download_done_rounded),
    (label: '平台歌单', icon: Icons.cloud_sync_rounded),
  ];

  int _selectedTab = 0;
  String? _playingSongId;

  @override
  void initState() {
    super.initState();
    _playingSongId = widget.initialPlayingSongId;
  }

  PlayerSettings get _settings => widget.settings;

  List<SongInfo> get _allKnownSongs {
    final seen = <String>{};
    final out = <SongInfo>[];
    void collect(Iterable<SongInfo> list) {
      for (final s in list) {
        if (seen.add(s.id)) out.add(s);
      }
    }

    collect(widget.favoriteSongsCatalog);
    collect(widget.playlist);
    for (final list in widget.libraryCatalog.values) {
      collect(list);
    }
    for (final pl in _settings.customPlaylists) {
      collect(pl.tracks);
    }
    collect(widget.recentlyPlayed);
    return out;
  }

  List<SongInfo> get _favoriteSongs {
    final result = <SongInfo>[];
    for (final s in _allKnownSongs) {
      if (widget.favoriteSongIds.contains(s.id)) {
        result.add(s);
      }
    }
    return result;
  }

  List<SongInfo> get _localSongs {
    final localSources =
        _settings.librarySources.where((s) => s.type == LibrarySourceType.localPath).toList();
    final seen = <String>{};
    final result = <SongInfo>[];
    for (final src in localSources) {
      final tracks = widget.libraryCatalog['src:${src.id}'] ?? const <SongInfo>[];
      for (final s in tracks) {
        if (seen.add(s.id)) result.add(s);
      }
    }
    return result;
  }

  List<SongInfo> _songsOfPlatform(String platformId) =>
      List<SongInfo>.unmodifiable(widget.libraryCatalog['plat:$platformId'] ?? const <SongInfo>[]);

  void _handlePlayInPlace(SongInfo song) {
    HapticFeedback.selectionClick();
    setState(() => _playingSongId = song.id);
    widget.onPlaySong(song);
  }

  /// 打开懒加载全量曲目页（点击播放停留在当前列表页，不跳回播放主页面）
  void _openSongListPage({
    required String title,
    required String subtitle,
    required List<SongInfo> songs,
    Color brandColor = _accentGreen,
    VoidCallback? onRemoveAll,
    bool showLocalUndownloadedHint = false,
  }) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => SongListPage(
              title: title,
              subtitle: subtitle,
              songs: songs,
              settings: _settings,
              favoriteSongIds: widget.favoriteSongIds,
              brandColor: brandColor,
              initialPlayingSongId: _playingSongId,
              showLocalUndownloadedHint: showLocalUndownloadedHint,
              onPlaySong: (song) {
                _playingSongId = song.id;
                widget.onPlaySong(song);
              },
              onToggleFavoriteById: widget.onToggleFavoriteById,
              onDownloadSong: widget.onDownloadSong,
              onChanged: _refresh,
              onRemoveAll: onRemoveAll,
            ),
          ),
        )
        .then((_) {
          if (mounted) setState(() {});
        });
  }

  static const int _previewLimit = 50;

  List<Widget> _songPreview(
    List<SongInfo> songs, {
    required String title,
    Widget? Function(SongInfo s)? trailingOf,
    bool showLocalUndownloadedHint = false,
  }) {
    return [
      ...songs.take(_previewLimit).map(
            (s) => _buildSongTile(
              s,
              trailing: trailingOf?.call(s),
              showLocalUndownloadedHint: showLocalUndownloadedHint,
            ),
          ),
      if (songs.length > _previewLimit)
        Center(
          child: TextButton.icon(
            onPressed: () => _openSongListPage(
              title: title,
              subtitle: '全部曲目',
              songs: songs,
              showLocalUndownloadedHint: showLocalUndownloadedHint,
            ),
            icon: const Icon(Icons.unfold_more_rounded, color: _accentGreen, size: 18),
            label: Text(
              '查看全部 ${songs.length} 首',
              style:
                  const TextStyle(color: _accentGreen, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
    ];
  }

  void _refresh() {
    widget.onSettingsChanged();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final sheetHeight = (screenSize.height * 0.88).clamp(440.0, 840.0);

    return Theme(
      data: buildLightSheetTheme(seedColor: _accentGreen),
      child: Container(
        height: sheetHeight,
        decoration: const BoxDecoration(
          color: _bgSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4.5,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD9E6),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              // 顶部栏
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: _accentGreen.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.person_rounded, color: _accentGreen, size: 22),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '我的 · 享乐空间',
                            style: TextStyle(
                              color: _inkPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '当前列表 ${widget.playlist.length} 首 · 收藏 ${_favoriteSongs.length} 首 · 歌单 ${_settings.customPlaylists.length} 个',
                            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: _inkSecondary),
                    ),
                  ],
                ),
              ),

              // 顶部固定卡片：当前正在使用的曲库（支持本地/NAS/公网曲库源与第三方导入平台曲库动态切换展示）
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                child: _buildActiveLibraryBanner(),
              ),

              // 6 大模块横向胶囊导航栏
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  height: 40,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      const double gap = 6.0;
                      final double tabWidth = ((box.maxWidth - gap * 4) / 5.0).clamp(56.0, 140.0);
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: List.generate(_tabs.length, (i) {
                            final tab = _tabs[i];
                            final active = i == _selectedTab;
                            return Padding(
                              padding: EdgeInsets.only(right: i < _tabs.length - 1 ? gap : 0),
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _selectedTab = i);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: tabWidth,
                                  height: 36,
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: active ? _accentGreen : _cardBg,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: active ? _accentGreen : _borderSoft,
                                    ),
                                    boxShadow: active
                                        ? [
                                            BoxShadow(
                                              color: _accentGreen.withValues(alpha: 0.24),
                                              blurRadius: 6,
                                              offset: const Offset(0, 2),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          tab.icon,
                                          size: 13.5,
                                          color: active ? Colors.white : _inkSecondary,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          tab.label,
                                          style: TextStyle(
                                            color: active ? Colors.white : _inkPrimary,
                                            fontSize: 11.5,
                                            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // 当前模块正文
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                  physics: const BouncingScrollPhysics(),
                  child: switch (_selectedTab) {
                    0 => _buildCustomPlaylistsTab(),
                    1 => _buildLocalLibraryTab(),
                    2 => _buildRecentlyPlayedTab(),
                    3 => _buildFavoritesTab(),
                    4 => _buildDownloadsTab(),
                    _ => _buildPlatformPlaylistsTab(),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 顶部卡片：当前正在使用的曲库（支持收藏夹 / 自定义歌单 / 第三方平台 / 曲库源 单选或多库组合显示）
  // ===========================================================================
  Widget _buildActiveLibraryBanner() {
    final keys = _settings.activeLibraryKeys;
    Color accentColor = _accentGreen;
    String badgeText = '曲库源';
    String titleText = '暂未选择播放曲库';
    String subtitleText = '点击右侧「切换/组合」可单选或多选组合歌单与平台曲库';
    Widget leadingIcon = const Icon(Icons.dns_rounded, color: _accentGreen, size: 22);

    if (keys.length > 1) {
      badgeText = '多库组合 (${keys.length}项)';
      titleText = '组合曲库 · 共 ${widget.playlist.length} 首';
      subtitleText = keys.map(_settings.describeLibraryKeyName).join(' + ');
      leadingIcon = const Icon(Icons.layers_rounded, color: _accentGreen, size: 22);
    } else if (keys.length == 1) {
      final key = keys.first;
      if (key == 'fav') {
        accentColor = const Color(0xFFFF4D6D);
        badgeText = '收藏夹';
        titleText = '我喜欢的音乐 (${_favoriteSongs.length} 首)';
        subtitleText = '包含主界面点亮爱心及搜索加入收藏的全部曲目';
        leadingIcon = const Icon(Icons.favorite_rounded, color: Color(0xFFFF4D6D), size: 22);
      } else if (key.startsWith('plat:')) {
        final pid = key.substring(5);
        ThirdPartyPlatform? plat;
        for (final p in _settings.platforms) {
          if (p.id == pid) {
            plat = p;
            break;
          }
        }
        if (plat != null) {
          final count = _songsOfPlatform(plat.id).length;
          accentColor = plat.brandColor;
          badgeText = '第三方平台曲库';
          titleText = '${plat.name} (${count > 0 ? count : plat.importedCount} 首)';
          subtitleText = plat.accountHint.isNotEmpty
              ? '账号/歌单凭证：${plat.accountHint} · ${plat.lastSyncLabel}'
              : '来自 ${plat.name} 导入歌单曲库';
          leadingIcon = Text(
            plat.name.substring(0, 1),
            style: TextStyle(color: plat.brandColor, fontSize: 18, fontWeight: FontWeight.w800),
          );
        }
      } else if (key.startsWith('pl:')) {
        final plId = key.substring(3);
        CustomPlaylist? pl;
        for (final item in _settings.customPlaylists) {
          if (item.id == plId) {
            pl = item;
            break;
          }
        }
        if (pl != null) {
          badgeText = '自定义歌单曲库';
          titleText = '${pl.name} (${pl.tracks.length} 首)';
          subtitleText = pl.description.isNotEmpty ? pl.description : '用户自建精选歌单';
          leadingIcon = const Icon(Icons.queue_music_rounded, color: _accentGreen, size: 22);
        }
      } else {
        final sid = key.startsWith('src:') ? key.substring(4) : key;
        LibrarySource? src;
        for (final s in _settings.librarySources) {
          if (s.id == sid) {
            src = s;
            break;
          }
        }
        src ??= _settings.librarySources.where((s) => s.enabled).firstOrNull ??
            (_settings.librarySources.isNotEmpty ? _settings.librarySources.first : null);
        if (src != null) {
          final count = widget.libraryCatalog['src:${src.id}']?.length ?? src.trackCount;
          badgeText = src.type.label;
          titleText = '${src.name} (${src.protocol}) · $count 首';
          subtitleText = src.displayEndpoint;
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accentColor.withValues(alpha: 0.42)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(12),
            ),
            child: leadingIcon,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '当前正在使用的曲库',
                      style: TextStyle(
                        color: _inkSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          badgeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: accentColor,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  titleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _inkPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  subtitleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _inkSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            style: TextButton.styleFrom(
              backgroundColor: const Color(0xFFF0F5FA),
              foregroundColor: _inkPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _openSwitchActiveLibrarySheet,
            child: const Text('切换/组合', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Future<void> _openSwitchActiveLibrarySheet() async {
    final selected = List<String>.from(_settings.activeLibraryKeys);
    final connectedPlatforms = _settings.platforms
        .where((p) => p.isConnected || _songsOfPlatform(p.id).isNotEmpty)
        .toList();

    void applySelection(List<String> nextKeys) {
      if (widget.onUpdateActiveLibraryKeys != null) {
        widget.onUpdateActiveLibraryKeys!(List<String>.from(nextKeys));
      } else if (nextKeys.isNotEmpty) {
        widget.onSwitchActiveLibrary(nextKeys.first);
      }
      if (mounted) setState(() {});
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          Widget buildCheckRow({
            required String key,
            required Widget icon,
            required String title,
            required String subtitle,
            Color activeColor = _accentGreen,
          }) {
            final checked = selected.contains(key);
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                HapticFeedback.selectionClick();
                setModalState(() {
                  if (checked) {
                    selected.remove(key);
                  } else {
                    selected.add(key);
                  }
                });
                applySelection(selected);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    Checkbox(
                      value: checked,
                      activeColor: activeColor,
                      visualDensity: VisualDensity.compact,
                      onChanged: (_) {
                        HapticFeedback.selectionClick();
                        setModalState(() {
                          if (checked) {
                            selected.remove(key);
                          } else {
                            selected.add(key);
                          }
                        });
                        applySelection(selected);
                      },
                    ),
                    icon,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: checked ? activeColor : _inkPrimary,
                              fontWeight: checked ? FontWeight.w700 : FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _inkSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: activeColor,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setModalState(() {
                          selected
                            ..clear()
                            ..add(key);
                        });
                        applySelection(selected);
                        Navigator.of(ctx).pop();
                      },
                      child: const Text(
                        '仅看',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.76),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '切换 / 多库组合 (${selected.length} 项已选)',
                            style: const TextStyle(
                              color: _inkPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            Navigator.of(context).pop();
                            widget.onOpenSettings();
                          },
                          icon: const Icon(Icons.tune_rounded, size: 16, color: _accentGreen),
                          label: const Text(
                            '管理/新增源',
                            style: TextStyle(
                              color: _accentGreen,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Text(
                      '勾选可同时组合多个歌单、收藏夹与平台曲库；点击「仅看」则清空旧列表仅显示该单一曲库（不删除本地或远程文件）',
                      style: TextStyle(color: _inkSecondary, fontSize: 11.5, height: 1.35),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              '收藏夹与自定义歌单',
                              style: TextStyle(
                                color: _inkSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          buildCheckRow(
                            key: 'fav',
                            icon: const Icon(
                              Icons.favorite_rounded,
                              color: Color(0xFFFF4D6D),
                              size: 20,
                            ),
                            title: '我喜欢的音乐（收藏夹）',
                            subtitle: '${_favoriteSongs.length} 首收藏曲目',
                            activeColor: const Color(0xFFFF4D6D),
                          ),
                          ..._settings.customPlaylists.map((pl) {
                            return buildCheckRow(
                              key: 'pl:${pl.id}',
                              icon: const Icon(
                                Icons.queue_music_rounded,
                                color: _accentGreen,
                                size: 20,
                              ),
                              title: pl.name,
                              subtitle: '${pl.tracks.length} 首曲目 · 自定义歌单',
                            );
                          }),
                          if (connectedPlatforms.isNotEmpty) ...[
                            const Divider(height: 14, color: _borderSoft),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                '已导入的第三方音乐平台曲库',
                                style: TextStyle(
                                  color: _inkSecondary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            ...connectedPlatforms.map((p) {
                              final cnt = _songsOfPlatform(p.id).length;
                              return buildCheckRow(
                                key: 'plat:${p.id}',
                                icon: CircleAvatar(
                                  radius: 12,
                                  backgroundColor: p.brandColor.withValues(alpha: 0.14),
                                  child: Text(
                                    p.name.substring(0, 1),
                                    style: TextStyle(
                                      color: p.brandColor,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                title: '${p.name} · 平台曲库',
                                subtitle: '${cnt > 0 ? cnt : p.importedCount} 首 · ${p.accountHint}',
                                activeColor: p.brandColor,
                              );
                            }),
                          ],
                          const Divider(height: 14, color: _borderSoft),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              '本地 / NAS / 公网曲库源',
                              style: TextStyle(
                                color: _inkSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          ..._settings.librarySources.map((src) {
                            final k = 'src:${src.id}';
                            final cnt = widget.libraryCatalog[k]?.length ?? src.trackCount;
                            return buildCheckRow(
                              key: k,
                              icon: Icon(
                                src.type == LibrarySourceType.localPath
                                    ? Icons.folder_special_rounded
                                    : Icons.dns_rounded,
                                color: _inkSecondary,
                                size: 20,
                              ),
                              title: '${src.name} (${src.type.label})',
                              subtitle: '$cnt 首 · ${src.displayEndpoint}',
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: _accentGreen),
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: Text(
                          '完成（当前播放列表共 ${widget.playlist.length} 首）',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ===========================================================================
  // 1. 自定义歌单
  // ===========================================================================
  Widget _buildCustomPlaylistsTab() {
    final lists = _settings.customPlaylists;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '自定义歌单 (${lists.length})',
          subtitle: '自由创建和整理您的专属无损歌单',
          trailing: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _accentGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: _openCreatePlaylistDialog,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新建歌单', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        ),
        const SizedBox(height: 10),
        if (lists.isEmpty)
          _emptyCard(
            icon: Icons.queue_music_rounded,
            title: '还没有自定义歌单',
            subtitle: '点击右上角「新建歌单」创建一个专属歌单吧',
          )
        else
          ...lists.map(_buildCustomPlaylistCard),
      ],
    );
  }

  Widget _buildCustomPlaylistCard(CustomPlaylist pl) {
    final isCurrentLib = _settings.activeLibraryKey == 'pl:${pl.id}';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isCurrentLib ? _accentGreen.withValues(alpha: 0.5) : _borderSoft),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _accentGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.music_note_rounded, color: _accentGreen, size: 22),
          ),
          title: Text(
            pl.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _inkPrimary, fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            pl.description.isEmpty
                ? '${pl.tracks.length} 首曲目${isCurrentLib ? ' · 当前使用中' : ''}'
                : '${pl.tracks.length} 首 · ${pl.description}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size(30, 34),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
                padding: EdgeInsets.zero,
                tooltip: '设为当前播放曲库',
                onPressed: () {
                  widget.onSwitchActiveLibrary('pl:${pl.id}');
                  setState(() {});
                },
                icon: Icon(
                  isCurrentLib ? Icons.check_circle_rounded : Icons.play_lesson_outlined,
                  color: isCurrentLib ? _accentGreen : _inkSecondary,
                  size: 19,
                ),
              ),
              IconButton(
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size(30, 34),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
                padding: EdgeInsets.zero,
                tooltip: '添加歌曲到歌单',
                onPressed: () => _openAddSongsToPlaylistDialog(pl),
                icon: const Icon(Icons.playlist_add_rounded, color: _accentGreen, size: 20),
              ),
              IconButton(
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size(30, 34),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
                padding: EdgeInsets.zero,
                tooltip: '删除歌单',
                onPressed: () => _confirmDeletePlaylist(pl),
                icon: const Icon(Icons.delete_outline_rounded, color: _inkSecondary, size: 19),
              ),
            ],
          ),
          children: [
            if (pl.tracks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '歌单暂无歌曲，点击右侧「+」或双击设置搜索后可将曲目加入歌单',
                  style: TextStyle(color: _inkSecondary, fontSize: 12),
                ),
              )
            else ...[
              if (pl.tracks.length > _previewLimit)
                TextButton.icon(
                  onPressed: () => _openSongListPage(
                    title: pl.name,
                    subtitle: '自定义歌单',
                    songs: List<SongInfo>.of(pl.tracks),
                  ),
                  icon: const Icon(Icons.unfold_more_rounded, color: _accentGreen, size: 18),
                  label: Text(
                    '查看全部 ${pl.tracks.length} 首',
                    style: const TextStyle(color: _accentGreen, fontSize: 12.5),
                  ),
                ),
              ...pl.tracks.take(_previewLimit).map((song) {
                final playing = _playingSongId == song.id;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    playing ? Icons.equalizer_rounded : Icons.play_circle_outline_rounded,
                    color: _accentGreen,
                    size: 20,
                  ),
                  title: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: playing ? _accentGreen : _inkPrimary,
                      fontSize: 13,
                      fontWeight: playing ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    song.artist,
                    style: const TextStyle(color: _inkSecondary, fontSize: 11),
                  ),
                  trailing: IconButton(
                    tooltip: '从歌单移除',
                    onPressed: () {
                      pl.tracks.removeWhere((t) => t.id == song.id);
                      if (_settings.activeLibraryKey == 'pl:${pl.id}') {
                        widget.onSwitchActiveLibrary('pl:${pl.id}');
                      }
                      _refresh();
                    },
                    icon: const Icon(
                      Icons.remove_circle_outline_rounded,
                      size: 18,
                      color: _inkSecondary,
                    ),
                  ),
                  onTap: () => _handlePlayInPlace(song),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openCreatePlaylistDialog() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => Theme(
        data: kLightDialogTheme,
        child: AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text(
            '新建自定义歌单',
            style: TextStyle(color: _inkPrimary, fontSize: 16.5, fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                style: const TextStyle(color: _inkPrimary, fontSize: 13.5),
                decoration: _inputDeco('歌单名称', '例如：深夜无损精选'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                style: const TextStyle(color: _inkPrimary, fontSize: 13.5),
                decoration: _inputDeco('歌单简介（可选）', '例如：Hi-Res 人声与纯音乐'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消', style: TextStyle(color: _inkSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _accentGreen),
              onPressed: () {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                _settings.customPlaylists.insert(
                  0,
                  CustomPlaylist(
                    id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
                    name: name,
                    description: descCtrl.text.trim(),
                  ),
                );
                Navigator.of(ctx).pop();
                _refresh();
              },
              child: const Text('创建', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeletePlaylist(CustomPlaylist pl) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: kLightDialogTheme,
        child: AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            '删除自定义歌单',
            style: TextStyle(color: _inkPrimary, fontSize: 16, fontWeight: FontWeight.w700),
          ),
          content: Text(
            '确定要删除歌单「${pl.name}」吗？不会删除本地音频文件。',
            style: const TextStyle(color: _inkSecondary, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消', style: TextStyle(color: _inkSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('删除', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      _settings.customPlaylists.removeWhere((e) => e.id == pl.id);
      if (_settings.activeLibraryKey == 'pl:${pl.id}') {
        widget.onSwitchActiveLibrary('src:src_local_default');
      }
      _refresh();
    }
  }

  Future<void> _openAddSongsToPlaylistDialog(CustomPlaylist pl) async {
    final available = _allKnownSongs
        .where((song) => !pl.tracks.any((t) => t.id == song.id))
        .toList(growable: false);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Theme(
        data: kLightDialogTheme,
        child: AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            '添加歌曲到「${pl.name}」',
            style: const TextStyle(color: _inkPrimary, fontSize: 15.5, fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 320,
            height: available.isEmpty ? null : 420,
            child: available.isEmpty
                ? const Text(
                    '暂无可添加的新歌曲，请先在设置中导入曲目或双击微笑按钮搜索歌曲。',
                    style: TextStyle(color: _inkSecondary, fontSize: 13),
                  )
                : ListView.builder(
                    itemExtent: 52,
                    itemCount: available.length,
                    itemBuilder: (context, i) {
                      final song = available[i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.add_circle_outline_rounded, color: _accentGreen),
                        title: Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _inkPrimary, fontSize: 13),
                        ),
                        subtitle: Text(
                          song.artist,
                          style: const TextStyle(color: _inkSecondary, fontSize: 11),
                        ),
                        onTap: () {
                          pl.tracks.add(song);
                          if (_settings.activeLibraryKey == 'pl:${pl.id}') {
                            widget.onSwitchActiveLibrary('pl:${pl.id}');
                          }
                          Navigator.of(ctx).pop();
                          _refresh();
                        },
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('关闭', style: TextStyle(color: _inkSecondary)),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // 2. 本地曲库（含未下载到本地标识与一键切换为当前曲库）
  // ===========================================================================
  Widget _buildLocalLibraryTab() {
    final localSources =
        _settings.librarySources.where((s) => s.type == LibrarySourceType.localPath).toList();
    final songs = _localSongs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '本地曲库 (${songs.length})',
          subtitle: '已配置 ${localSources.length} 个本地目录 · 在线加入未落盘曲目自动提示未下载',
          trailing: TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onOpenSettings();
            },
            child: const Text('管理目录', style: TextStyle(color: _accentGreen, fontSize: 12.5)),
          ),
        ),
        const SizedBox(height: 8),
        ...localSources.map((src) {
          final key = 'src:${src.id}';
          final isCurrent = _settings.activeLibraryKey == key;
          final cnt = widget.libraryCatalog[key]?.length ?? src.trackCount;
          return InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              widget.onSwitchActiveLibrary(key);
              setState(() {});
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isCurrent ? _accentGreen.withValues(alpha: 0.55) : _borderSoft,
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.folder_rounded, color: _accentGreen, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${src.name}${isCurrent ? ' (当前使用)' : ''}',
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          src.hostOrPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _inkSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '$cnt 首',
                    style: const TextStyle(
                      color: _accentGreen,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
        const SizedBox(height: 6),
        if (songs.isEmpty)
          _emptyCard(
            icon: Icons.library_music_outlined,
            title: '本地曲库暂无曲目',
            subtitle: '在设置中心 → 曲库源中浏览选择本地目录即可扫描入库',
          )
        else
          ..._songPreview(
            songs,
            title: '本地曲库',
            showLocalUndownloadedHint: true,
          ),
      ],
    );
  }

  // ===========================================================================
  // 3. 最近播放
  // ===========================================================================
  Widget _buildRecentlyPlayedTab() {
    final recent = widget.recentlyPlayed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '最近播放 (${recent.length})',
          subtitle: '按时间倒序记录您近期收听的无损曲目',
          trailing: recent.isNotEmpty
              ? TextButton(
                  onPressed: () {
                    widget.onClearRecentlyPlayed();
                    setState(() {});
                  },
                  child: const Text('清空', style: TextStyle(color: _inkSecondary, fontSize: 12)),
                )
              : null,
        ),
        const SizedBox(height: 10),
        if (recent.isEmpty)
          _emptyCard(
            icon: Icons.history_rounded,
            title: '暂无最近播放记录',
            subtitle: '导入并播放歌曲后，这里会自动记录您的聆听足迹',
          )
        else
          ..._songPreview(recent, title: '最近播放'),
      ],
    );
  }

  // ===========================================================================
  // 4. 收藏夹
  // ===========================================================================
  Widget _buildFavoritesTab() {
    final favs = _favoriteSongs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '我喜欢的音乐 (${favs.length})',
          subtitle: '与主界面爱心按钮及搜索收藏实时同步',
        ),
        const SizedBox(height: 10),
        if (favs.isEmpty)
          _emptyCard(
            icon: Icons.favorite_border_rounded,
            title: '收藏夹空空如也',
            subtitle: '播放音乐时点亮主界面爱心或在搜索列表中加入收藏夹',
          )
        else
          ..._songPreview(
            favs,
            title: '我喜欢的音乐',
            trailingOf: (s) => IconButton(
              tooltip: '取消收藏',
              onPressed: () {
                widget.onToggleFavoriteById(s.id);
                setState(() {});
              },
              icon: const Icon(Icons.favorite_rounded, color: _accentGreen, size: 20),
            ),
          ),
      ],
    );
  }

  // ===========================================================================
  // 5. 下载管理
  // ===========================================================================
  Widget _buildDownloadsTab() {
    final tasks = _settings.download.tasks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '下载管理 (${tasks.length})',
          subtitle: '保存路径：${_settings.download.saveDirectory}',
          trailing: tasks.isNotEmpty
              ? TextButton(
                  onPressed: () {
                    tasks.clear();
                    _refresh();
                  },
                  child: const Text('清空', style: TextStyle(color: _inkSecondary, fontSize: 12)),
                )
              : null,
        ),
        const SizedBox(height: 10),
        if (tasks.isEmpty)
          _emptyCard(
            icon: Icons.download_for_offline_outlined,
            title: '暂无已下载的音乐',
            subtitle: '离线下载的非加密无损音频将展示在此处',
          )
        else
          ...tasks.map((task) {
            final isDone = task.status == DownloadStatus.completed;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _borderSoft),
              ),
              child: Row(
                children: [
                  Icon(
                    isDone ? Icons.check_circle_rounded : Icons.downloading_rounded,
                    color: isDone ? _accentGreen : const Color(0xFF2563EB),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${task.artist} · ${task.formatSpec}',
                          style: const TextStyle(color: _inkSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    isDone ? task.fileSizeLabel : '${(task.progress * 100).round()}%',
                    style: TextStyle(
                      color: isDone ? _accentGreen : const Color(0xFF2563EB),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  IconButton(
                    tooltip: '删除记录',
                    onPressed: () {
                      tasks.removeWhere((t) => t.id == task.id);
                      _refresh();
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: _inkSecondary),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ===========================================================================
  // 6. 第三方平台歌单管理
  // ===========================================================================
  Widget _buildPlatformPlaylistsTab() {
    final connected = _settings.platforms
        .where((p) => p.isConnected || _songsOfPlatform(p.id).isNotEmpty)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '第三方平台歌单管理',
          subtitle: '已绑定 ${connected.length} 个平台 · 酷狗/QQ/网易云/汽水/酷我统一管理',
          trailing: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _accentGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () {
              Navigator.of(context).pop();
              widget.onOpenSettings();
            },
            icon: const Icon(Icons.sync_rounded, size: 16),
            label: const Text('导入平台', style: TextStyle(fontSize: 12)),
          ),
        ),
        const SizedBox(height: 10),
        if (connected.isEmpty)
          _emptyCard(
            icon: Icons.cloud_sync_outlined,
            title: '暂未导入任何第三方平台歌单',
            subtitle: '点击右上角「导入平台」前往设置中心同步酷狗、QQ、网易云、汽水、酷我歌单',
          )
        else ...[
          ...connected.map((p) {
            final pSongs = _songsOfPlatform(p.id);
            final key = 'plat:${p.id}';
            final isCurrent = _settings.activeLibraryKey == key;
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openSongListPage(
                title: '${p.name} · 歌单',
                subtitle: p.accountHint,
                songs: pSongs,
                brandColor: p.brandColor,
                onRemoveAll: () {
                  widget.onRemovePlatformSongs(p.id);
                  p.isConnected = false;
                  p.importedCount = 0;
                  p.lastSyncLabel = '未导入';
                  _refresh();
                },
              ),
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isCurrent
                        ? p.brandColor.withValues(alpha: 0.75)
                        : p.brandColor.withValues(alpha: 0.30),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: p.brandColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        p.name.substring(0, 1),
                        style: TextStyle(
                          color: p.brandColor,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                p.name,
                                style: const TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (isCurrent) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: p.brandColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '当前使用',
                                    style: TextStyle(
                                      color: p.brandColor,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Text(
                            '${p.accountHint} · 共 ${pSongs.length} 首 · 点击查看歌单',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _inkSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    if (!isCurrent)
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: p.brandColor,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                        ),
                        onPressed: () {
                          widget.onSwitchActiveLibrary(key);
                          setState(() {});
                        },
                        child: const Text('使用此库', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                    IconButton(
                      tooltip: '解除绑定',
                      onPressed: () {
                        widget.onRemovePlatformSongs(p.id);
                        p.isConnected = false;
                        p.importedCount = 0;
                        p.lastSyncLabel = '未导入';
                        _refresh();
                      },
                      icon: const Icon(Icons.link_off_rounded, size: 19, color: _inkSecondary),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: _inkSecondary),
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  // ===========================================================================
  // 通用辅助 UI（点击播放保持留在当前页面，不跳回播放主页）
  // ===========================================================================
  Widget _buildSongTile(
    SongInfo song, {
    Widget? trailing,
    bool showLocalUndownloadedHint = false,
  }) {
    final playing = _playingSongId == song.id;
    final showUndownloaded = showLocalUndownloadedHint && song.isUndownloadedForLocalLibrary;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: playing ? _accentGreen.withValues(alpha: 0.55) : _borderSoft,
        ),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(
          playing ? Icons.equalizer_rounded : Icons.play_circle_fill_rounded,
          color: _accentGreen,
          size: 26,
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: playing ? _accentGreen : _inkPrimary,
                  fontSize: 13.5,
                  fontWeight: playing ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
            if (showUndownloaded) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.45)),
                ),
                child: const Text(
                  '未下载到本地',
                  style: TextStyle(
                    color: Color(0xFFD97706),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          '${song.artist} · ${song.quality.badgeLabel}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _inkSecondary, fontSize: 11),
        ),
        trailing: trailing ??
            Text(
              MockMusicData.formatTrackDuration(song),
              style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
            ),
        onTap: () => _handlePlayInPlace(song),
      ),
    );
  }

  Widget _sectionHeader({
    required String title,
    required String subtitle,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: _inkPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          trailing,
        ],
      ],
    );
  }

  Widget _emptyCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 26),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _borderSoft),
      ),
      child: Column(
        children: [
          Icon(icon, color: const Color(0xFFA6B9CC), size: 36),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(color: _inkPrimary, fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _inkSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDeco(String label, String hint) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      labelStyle: const TextStyle(color: _inkSecondary, fontSize: 12.5),
      hintStyle: const TextStyle(color: Color(0xFF9EB1C4), fontSize: 12.5),
      filled: true,
      fillColor: const Color(0xFFF6F9FC),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _borderSoft),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _borderSoft),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _accentGreen, width: 1.4),
      ),
    );
  }
}
