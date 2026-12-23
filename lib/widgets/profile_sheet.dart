import 'package:material_ui/material_ui.dart';
import 'app_themes.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'song_list_page.dart';

/// 《享乐》右下角「我的」全功能音乐空间抽屉页面。
/// 包含：
/// 1. 当前正在使用的曲库（实时展示已启用的本地/NAS/公网曲库源）
/// 2. 自定义歌单（支持创建歌单、删除歌单、向歌单添加曲目与点击播放）
/// 3. 本地曲库
/// 4. 最近播放
/// 5. 收藏夹
/// 6. 下载管理（展示已下载的音乐）
/// 7. 第三方平台歌单管理
class ProfileSheet extends StatefulWidget {
  const ProfileSheet({
    super.key,
    required this.settings,
    required this.playlist,
    required this.recentlyPlayed,
    required this.favoriteSongIds,
    required this.onPlaySong,
    required this.onToggleFavoriteById,
    required this.onClearRecentlyPlayed,
    required this.onSettingsChanged,
    required this.onOpenSettings,
    required this.onDownloadSong,
    required this.onRemoveSongs,
  });

  final PlayerSettings settings;
  final List<SongInfo> playlist;
  final List<SongInfo> recentlyPlayed;
  final Set<String> favoriteSongIds;
  final ValueChanged<SongInfo> onPlaySong;
  final ValueChanged<String> onToggleFavoriteById;
  final VoidCallback onClearRecentlyPlayed;
  final VoidCallback onSettingsChanged;
  final VoidCallback onOpenSettings;
  final Future<void> Function(SongInfo song, BuildContext dialogContext) onDownloadSong;
  final void Function(Set<String> ids) onRemoveSongs;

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

  PlayerSettings get _settings => widget.settings;

  List<SongInfo> get _favoriteSongs {
    final seen = <String>{};
    final result = <SongInfo>[];
    for (final s in [...widget.playlist, ...widget.recentlyPlayed]) {
      if (widget.favoriteSongIds.contains(s.id) && seen.add(s.id)) {
        result.add(s);
      }
    }
    return result;
  }

  List<SongInfo> get _localSongs =>
      widget.playlist.where((s) => !s.isSwitchableOnlineTrack).toList(growable: false);

  static const Map<String, String> _legacySourceToPlatform = {
    'kg': 'kugou',
    'tx': 'qqmusic',
    'wy': 'netease',
    'kw': 'kuwo',
  };

  List<SongInfo> _songsOfPlatform(String platformId) => widget.playlist
      .where((s) =>
          (s.importPlatformId ?? _legacySourceToPlatform[s.onlineSource]) == platformId)
      .toList(growable: false);

  /// 打开懒加载全量曲目页（支持搜索/收藏/加入歌单/下载）
  void _openSongListPage({
    required String title,
    required String subtitle,
    required List<SongInfo> songs,
    Color brandColor = _accentGreen,
    VoidCallback? onRemoveAll,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SongListPage(
          title: title,
          subtitle: subtitle,
          songs: songs,
          settings: _settings,
          favoriteSongIds: widget.favoriteSongIds,
          brandColor: brandColor,
          onPlaySong: (song) {
            Navigator.of(context).popUntil((r) => r.isFirst);
            widget.onPlaySong(song);
          },
          onToggleFavoriteById: widget.onToggleFavoriteById,
          onDownloadSong: widget.onDownloadSong,
          onChanged: _refresh,
          onRemoveAll: onRemoveAll,
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  static const int _previewLimit = 50;

  /// 长列表只渲染前 50 首预览，其余通过「查看全部」进入懒加载页，避免数千首曲目一次性构建导致卡顿/闪退
  List<Widget> _songPreview(
    List<SongInfo> songs, {
    required String title,
    Widget? Function(SongInfo s)? trailingOf,
  }) {
    return [
      ...songs.take(_previewLimit).map((s) => _buildSongTile(s, trailing: trailingOf?.call(s))),
      if (songs.length > _previewLimit)
        Center(
          child: TextButton.icon(
            onPressed: () => _openSongListPage(title: title, subtitle: '全部曲目', songs: songs),
            icon: const Icon(Icons.unfold_more_rounded, color: _accentGreen, size: 18),
            label: Text(
              '查看全部 ${songs.length} 首',
              style: const TextStyle(color: _accentGreen, fontSize: 12.5, fontWeight: FontWeight.w600),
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
      data: ThemeData.light(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accentGreen,
          brightness: Brightness.light,
        ),
      ),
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
                            '曲库 ${widget.playlist.length} 首 · 收藏 ${_favoriteSongs.length} 首 · 歌单 ${_settings.customPlaylists.length} 个',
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

              // 顶部固定卡片：当前正在使用的曲库
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                child: _buildActiveLibraryBanner(),
              ),

              // 6 大模块横向胶囊导航栏：前 5 个标签总宽度精确对齐上方曲库卡片宽度，仍支持滑动查看第 6 个「平台歌单」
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
  // 顶部卡片：当前正在使用的曲库
  // ===========================================================================
  Widget _buildActiveLibraryBanner() {
    final enabledSources = _settings.librarySources.where((s) => s.enabled).toList();
    final primary = enabledSources.isNotEmpty ? enabledSources.first : null;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _accentGreen.withValues(alpha: 0.38)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _accentGreen.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.dns_rounded, color: _accentGreen, size: 22),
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
                    if (enabledSources.length > 1)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: _accentGreen.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '共 ${enabledSources.length} 个源已启用',
                          style: const TextStyle(
                            color: _accentGreen,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  primary != null
                      ? '${primary.name} (${primary.protocol})'
                      : '暂未启用任何曲库源',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _inkPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (primary != null)
                  Text(
                    primary.displayEndpoint,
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
            onPressed: () {
              Navigator.of(context).pop();
              widget.onOpenSettings();
            },
            child: const Text('切换源', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 1. 自定义歌单（创建歌单、删除歌单、向歌单添加歌曲、点击播放）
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
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderSoft),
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
            style: const TextStyle(color: _inkPrimary, fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            pl.description.isEmpty
                ? '${pl.tracks.length} 首曲目'
                : '${pl.tracks.length} 首 · ${pl.description}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '添加歌曲到歌单',
                onPressed: () => _openAddSongsToPlaylistDialog(pl),
                icon: const Icon(Icons.playlist_add_rounded, color: _accentGreen, size: 21),
              ),
              IconButton(
                tooltip: '删除歌单',
                onPressed: () => _confirmDeletePlaylist(pl),
                icon: const Icon(Icons.delete_outline_rounded, color: _inkSecondary, size: 20),
              ),
            ],
          ),
          children: [
            if (pl.tracks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '歌单暂无歌曲，点击右侧「+」可将已导入曲目加入歌单',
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
              ...pl.tracks.take(_previewLimit).map(
                (song) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.play_circle_outline_rounded, color: _accentGreen, size: 20),
                  title: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _inkPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    song.artist,
                    style: const TextStyle(color: _inkSecondary, fontSize: 11),
                  ),
                  trailing: IconButton(
                    tooltip: '从歌单移除',
                    onPressed: () {
                      pl.tracks.removeWhere((t) => t.id == song.id);
                      _refresh();
                    },
                    icon: const Icon(Icons.remove_circle_outline_rounded, size: 18, color: _inkSecondary),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onPlaySong(song);
                  },
                ),
              ),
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
      _refresh();
    }
  }

  Future<void> _openAddSongsToPlaylistDialog(CustomPlaylist pl) async {
    final available = widget.playlist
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
                    '当前曲库暂无可添加的新歌曲，请先在设置中导入曲目。',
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
  // 2. 本地曲库
  // ===========================================================================
  Widget _buildLocalLibraryTab() {
    final localSources =
        _settings.librarySources.where((s) => s.type == LibrarySourceType.localPath).toList();
    final songs = _localSongs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '本地曲库',
          subtitle: '已配置 ${localSources.length} 个本地目录 · 支持 FLAC / WAV / DSD / MP3 等非加密格式',
          trailing: TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onOpenSettings();
            },
            child: const Text('管理目录', style: TextStyle(color: _accentGreen, fontSize: 12.5)),
          ),
        ),
        const SizedBox(height: 8),
        ...localSources.map(
          (src) => Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _borderSoft),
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
                        src.name,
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
                  '${src.trackCount} 首',
                  style: const TextStyle(
                    color: _accentGreen,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (songs.isEmpty)
          _emptyCard(
            icon: Icons.library_music_outlined,
            title: '本地曲库暂无曲目',
            subtitle: '在设置中心 → 曲库源中浏览选择本地目录即可扫描入库',
          )
        else
          ..._songPreview(songs, title: '本地曲库'),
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
          subtitle: '与主界面右下角爱心按钮实时同步',
        ),
        const SizedBox(height: 10),
        if (favs.isEmpty)
          _emptyCard(
            icon: Icons.favorite_border_rounded,
            title: '收藏夹空空如也',
            subtitle: '播放音乐时点亮主界面绿色爱心即可收藏到这里',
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
  // 5. 下载管理（显示已下载的音乐）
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
    final connected = _settings.platforms.where((p) => p.isConnected).toList();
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
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openSongListPage(
                title: '${p.name} · 歌单',
                subtitle: p.accountHint,
                songs: pSongs,
                brandColor: p.brandColor,
                onRemoveAll: () {
                  widget.onRemoveSongs({for (final s in pSongs) s.id});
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
                border: Border.all(color: p.brandColor.withValues(alpha: 0.35)),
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
                        Text(
                          p.name,
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${p.accountHint} · 共 ${pSongs.length} 首 · ${p.lastSyncLabel} · 点击查看',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _inkSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '解除绑定',
                    onPressed: () {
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
  // 通用辅助 UI
  // ===========================================================================
  Widget _buildSongTile(SongInfo song, {Widget? trailing}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderSoft),
      ),
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.play_circle_fill_rounded, color: _accentGreen, size: 26),
        title: Text(
          song.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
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
        onTap: () {
          Navigator.of(context).pop();
          widget.onPlaySong(song);
        },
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
