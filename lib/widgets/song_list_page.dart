import 'package:material_ui/material_ui.dart';
import 'app_themes.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 通用大歌单曲目页（平台歌单 / 本地曲库 / 收藏等全部曲目）：
/// - ListView.builder 懒加载，数千首曲目依旧流畅
/// - 顶部实时搜索过滤
/// - 点击播放停留在当前列表页，绝不强跳回播放主界面
/// - 本地曲库模式下对尚未下载到本地磁盘的在线歌曲显示「未下载到本地」提示
class SongListPage extends StatefulWidget {
  const SongListPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.songs,
    required this.settings,
    required this.favoriteSongIds,
    required this.brandColor,
    required this.onPlaySong,
    required this.onToggleFavoriteById,
    required this.onDownloadSong,
    required this.onChanged,
    this.onRemoveAll,
    this.initialPlayingSongId,
    this.showLocalUndownloadedHint = false,
  });

  final String title;
  final String subtitle;
  final List<SongInfo> songs;
  final PlayerSettings settings;
  final Set<String> favoriteSongIds;
  final Color brandColor;
  final ValueChanged<SongInfo> onPlaySong;
  final ValueChanged<String> onToggleFavoriteById;
  final Future<void> Function(SongInfo song, BuildContext dialogContext) onDownloadSong;
  final VoidCallback onChanged;
  final VoidCallback? onRemoveAll;
  final String? initialPlayingSongId;
  final bool showLocalUndownloadedHint;

  @override
  State<SongListPage> createState() => _SongListPageState();
}

class _SongListPageState extends State<SongListPage> {
  static const Color _bg = Color(0xFFF3F7FB);
  static const Color _ink = Color(0xFF162A40);
  static const Color _inkSub = Color(0xFF5D748B);
  static const Color _border = Color(0xFFE1ECF5);
  static const Color _green = Color(0xFF00C83C);

  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String? _playingSongId;

  @override
  void initState() {
    super.initState();
    _playingSongId = widget.initialPlayingSongId;
  }

  List<SongInfo> get _filtered {
    if (_query.isEmpty) return widget.songs;
    final q = _query.toLowerCase();
    return widget.songs
        .where((s) => s.title.toLowerCase().contains(q) || s.artist.toLowerCase().contains(q))
        .toList(growable: false);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(milliseconds: 1500)));
  }

  Future<void> _addToPlaylist(SongInfo song) async {
    final lists = widget.settings.customPlaylists;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 14),
              Text(
                '收藏「${song.title}」到',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              ListTile(
                leading: const Icon(Icons.add_box_rounded, color: _green),
                title: const Text('新建歌单 / 收藏夹', style: TextStyle(color: _ink, fontSize: 13.5)),
                onTap: () => Navigator.of(ctx).pop('__new__'),
              ),
              ListTile(
                leading: Icon(
                  widget.favoriteSongIds.contains(song.id)
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: _green,
                ),
                title: const Text('我喜欢的音乐', style: TextStyle(color: _ink, fontSize: 13.5)),
                onTap: () => Navigator.of(ctx).pop('__fav__'),
              ),
              const Divider(height: 1, color: _border),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: lists.length,
                  itemBuilder: (c, i) {
                    final pl = lists[i];
                    final has = pl.tracks.any((t) => t.id == song.id);
                    return ListTile(
                      leading: const Icon(Icons.queue_music_rounded, color: _green),
                      title: Text(pl.name, style: const TextStyle(color: _ink, fontSize: 13.5)),
                      subtitle: Text(
                        '${pl.tracks.length} 首${has ? ' · 已包含' : ''}',
                        style: const TextStyle(color: _inkSub, fontSize: 11),
                      ),
                      onTap: () => Navigator.of(ctx).pop(pl.id),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    if (chosen == '__fav__') {
      if (!widget.favoriteSongIds.contains(song.id)) widget.onToggleFavoriteById(song.id);
      setState(() {});
      _toast('已收藏到「我喜欢的音乐」');
      return;
    }

    CustomPlaylist? target;
    if (chosen == '__new__') {
      final name = await _askNewPlaylistName();
      if (name == null || name.isEmpty || !mounted) return;
      target = CustomPlaylist(
        id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        description: '',
      );
      widget.settings.customPlaylists.insert(0, target);
    } else {
      for (final pl in lists) {
        if (pl.id == chosen) target = pl;
      }
    }
    if (target == null) return;
    if (target.tracks.any((t) => t.id == song.id)) {
      _toast('「${target.name}」中已存在该歌曲');
      return;
    }
    target.tracks.add(song);
    widget.onChanged();
    setState(() {});
    _toast('已添加到「${target.name}」');
  }

  Future<String?> _askNewPlaylistName() async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '新建歌单',
          style: TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: _ink),
          decoration: const InputDecoration(hintText: '例如：酷狗精选 / 通勤收藏'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消', style: TextStyle(color: _inkSub)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _green),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('创建', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  @override
  Widget build(BuildContext context) {
    final songs = _filtered;
    return Theme(
      data: kLightDialogTheme,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          foregroundColor: _ink,
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _ink),
              ),
              Text(
                '${widget.subtitle} · 共 ${widget.songs.length} 首',
                style: const TextStyle(fontSize: 11, color: _inkSub),
              ),
            ],
          ),
          actions: [
            if (widget.onRemoveAll != null)
              IconButton(
                tooltip: '移除该平台全部曲目',
                icon: const Icon(Icons.delete_sweep_outlined, color: _inkSub),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: Colors.white,
                      title: const Text('移除全部曲目', style: TextStyle(color: _ink, fontSize: 16)),
                      content: Text(
                        '确定从曲库中移除这 ${widget.songs.length} 首曲目吗？',
                        style: const TextStyle(color: _inkSub),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: const Text('移除', style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  );
                  if (ok == true && context.mounted) {
                    widget.onRemoveAll!();
                    Navigator.of(context).pop();
                  }
                },
              ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
              child: TextField(
                controller: _searchCtrl,
                style: const TextStyle(color: _ink, fontSize: 13.5),
                onChanged: (v) => setState(() => _query = v.trim()),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索歌名 / 歌手',
                  hintStyle: const TextStyle(color: Color(0xFF9EB1C4), fontSize: 13),
                  prefixIcon: const Icon(Icons.search_rounded, color: _inkSub, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          key: const ValueKey('song_list_search_clear_btn'),
                          tooltip: '清空搜索内容',
                          icon: const Icon(
                            Icons.cancel_rounded,
                            color: Color(0xFF9EB1C4),
                            size: 18,
                          ),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _border),
                  ),
                ),
              ),
            ),
            Expanded(
              child: songs.isEmpty
                  ? const Center(
                      child: Text('暂无曲目', style: TextStyle(color: _inkSub, fontSize: 13)),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
                      itemExtent: 64,
                      itemCount: songs.length,
                      itemBuilder: (context, i) => _buildRow(songs[i], i),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(SongInfo song, int index) {
    final fav = widget.favoriteSongIds.contains(song.id);
    final isPlayingHere = _playingSongId == song.id;
    final showUndownloaded =
        widget.showLocalUndownloadedHint && song.isUndownloadedForLocalLibrary;
    final fmt = song.formatCode != null && !song.isSwitchableOnlineTrack
        ? song.formatCode!
        : song.quality.badgeLabel;
    final bool isNarrow = MediaQuery.sizeOf(context).width < 360;
    final double actionBtnWidth = isNarrow ? 30.0 : 34.0;
    final actionBtnStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: Size(actionBtnWidth, 34),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
    );
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        setState(() => _playingSongId = song.id);
        widget.onPlaySong(song);
      },
      child: Row(
        children: [
          SizedBox(
            width: isNarrow ? 30 : 38,
            child: isPlayingHere
                ? const Icon(Icons.equalizer_rounded, color: _green, size: 19)
                : Text(
                    '${index + 1}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: _inkSub, fontSize: 12),
                  ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  key: ValueKey('song_list_title_${song.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isPlayingHere ? _green : _ink,
                    fontSize: 14,
                    fontWeight: isPlayingHere ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (showUndownloaded) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                          ),
                        ),
                        child: const Text(
                          '未下载到本地',
                          style: TextStyle(
                            color: Color(0xFFD97706),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Expanded(
                      child: Text(
                        '${song.artist} · $fmt · ${MockMusicData.formatTrackDuration(song)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _inkSub, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            key: ValueKey('song_list_fav_${song.id}'),
            style: actionBtnStyle,
            constraints: BoxConstraints(minWidth: actionBtnWidth, minHeight: 34),
            padding: EdgeInsets.zero,
            tooltip: fav ? '取消收藏' : '收藏',
            onPressed: () {
              widget.onToggleFavoriteById(song.id);
              setState(() {});
            },
            icon: Icon(
              fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: fav ? const Color(0xFFFF4D6D) : _inkSub,
              size: 19,
            ),
          ),
          IconButton(
            style: actionBtnStyle,
            constraints: BoxConstraints(minWidth: actionBtnWidth, minHeight: 34),
            padding: EdgeInsets.zero,
            tooltip: '添加到歌单',
            onPressed: () => _addToPlaylist(song),
            icon: const Icon(Icons.playlist_add_rounded, color: _green, size: 21),
          ),
          IconButton(
            style: actionBtnStyle,
            constraints: BoxConstraints(minWidth: actionBtnWidth, minHeight: 34),
            padding: EdgeInsets.zero,
            tooltip: '下载',
            onPressed: () async {
              await widget.onDownloadSong(song, context);
              if (mounted) setState(() {});
            },
            icon: Icon(Icons.download_rounded, color: widget.brandColor, size: 19),
          ),
        ],
      ),
    );
  }
}
