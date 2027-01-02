import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/custom_audio_source_service_web.dart'
    if (dart.library.io) '../services/custom_audio_source_service_io.dart';
import 'app_themes.dart';

/// 双击右下角（或镜像左下角）微笑设置区域弹出的「自定义音源搜索」独立抽屉界面。
///
/// 核心行为规范：
/// 1. 使用自定义音乐源检索多平台曲目并由当前启用的 JS 自定义音源解析直链播放；
/// 2. 在搜索结果中点击播放时，仅直接试听播放，**默认绝不加入正在播放列表 (`_playlist`)**，且停留在搜索页不跳出；
/// 3. 支持将搜索到的任意曲目加入：
///    - 现有收藏夹（「我喜欢的音乐」）
///    - 现有曲库歌单（本地曲库 / 远程 NAS·公网曲库 / 已导入第三方平台歌单）
///    - 自定义歌单（及当场新建自定义歌单）
///    加入后自动刷新对应曲库/歌单/收藏夹的歌曲数量；若加入的是对应曲库歌单，则在该曲库的播放界面播放列表中显示（本地曲库自动带「未下载到本地」提示，远程曲库无此提示）。
class CustomSourceSearchSheet extends StatefulWidget {
  const CustomSourceSearchSheet({
    super.key,
    required this.settings,
    required this.libraryCatalog,
    required this.favoriteSongIds,
    required this.onPlayEphemeralSong,
    required this.onAddSongToTarget,
    required this.onDownloadSong,
    required this.onOpenSettings,
    this.initialPlayingSongId,
    this.initialQuery,
    this.onOpenSongRecognition,
    this.searchOverride,
  });

  final PlayerSettings settings;
  final Map<String, List<SongInfo>> libraryCatalog;
  final Set<String> favoriteSongIds;

  /// 仅临时试听播放，不加入正在播放列表
  final ValueChanged<SongInfo> onPlayEphemeralSong;

  /// targetKey 取值：
  /// - `'fav'`：加入「我喜欢的音乐」收藏夹
  /// - `'src:<sourceId>'`：加入指定本地 / NAS / 公网曲库歌单
  /// - `'plat:<platformId>'`：加入指定第三方平台歌单
  /// - `'pl:<playlistId>'`：加入指定自定义歌单
  final String Function(SongInfo song, String targetKey) onAddSongToTarget;

  final Future<void> Function(SongInfo song, BuildContext dialogContext) onDownloadSong;
  final VoidCallback onOpenSettings;
  final String? initialPlayingSongId;
  final String? initialQuery;
  final VoidCallback? onOpenSongRecognition;
  final Future<List<SongInfo>> Function({
    required String keyword,
    required String platformCode,
    required AudioQuality defaultQuality,
  })? searchOverride;

  @override
  State<CustomSourceSearchSheet> createState() => _CustomSourceSearchSheetState();
}

class _CustomSourceSearchSheetState extends State<CustomSourceSearchSheet> {
  static const Color _bgSurface = Color(0xFFF3F7FB);
  static const Color _cardBg = Colors.white;
  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  final TextEditingController _keywordCtrl = TextEditingController();
  String _platformCode = 'tx';
  bool _searching = false;
  int _searchSeq = 0;
  String? _statusBanner;
  bool _statusOk = true;
  List<SongInfo> _results = const [];
  String? _playingSongId;

  @override
  void initState() {
    super.initState();
    _playingSongId = widget.initialPlayingSongId;
    final activeJs = widget.settings.customSources
        .where((s) => s.enabled && !s.isInvalid)
        .firstOrNull;
    if (activeJs != null && activeJs.supportedPlatforms.isNotEmpty) {
      for (final code in ['tx', 'wy', 'kg', 'kw']) {
        if (activeJs.supportedPlatforms.contains(code)) {
          _platformCode = code;
          break;
        }
      }
    }
    final q = widget.initialQuery?.trim() ?? '';
    if (q.isNotEmpty) {
      _keywordCtrl.text = q;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _doSearch();
      });
    }
  }

  @override
  void dispose() {
    _searchSeq++;
    _keywordCtrl.dispose();
    super.dispose();
  }

  Future<void> _doSearch() async {
    final kw = _keywordCtrl.text.trim();
    if (kw.isEmpty) return;
    final seq = ++_searchSeq;
    final platform = _platformCode;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _statusBanner = null;
    });
    try {
      final list = widget.searchOverride != null
          ? await widget.searchOverride!(
              keyword: kw,
              platformCode: platform,
              defaultQuality: widget.settings.audio.defaultQuality,
            )
          : await CustomAudioSourceService.searchOnlineSongs(
              keyword: kw,
              platformCode: platform,
              defaultQuality: widget.settings.audio.defaultQuality,
            );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searching = false;
        _results = list;
        if (list.isEmpty) {
          _statusBanner = '未找到与「$kw」相关的歌曲，可尝试切换搜索通道';
          _statusOk = false;
        }
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searching = false;
        _statusBanner = '搜索失败：$e';
        _statusOk = false;
      });
    }
  }

  Future<String?> _promptCreateCustomPlaylist() async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => Theme(
        data: kLightDialogTheme,
        child: AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            '新建自定义歌单',
            style: TextStyle(color: _inkPrimary, fontSize: 16, fontWeight: FontWeight.w700),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: const TextStyle(color: _inkPrimary, fontSize: 13.5),
            decoration: const InputDecoration(hintText: '输入新歌单名称'),
            onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消', style: TextStyle(color: _inkSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _accentGreen),
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: const Text('创建并加入', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _openAddTargetPicker(SongInfo song) async {
    final settings = widget.settings;
    final activeKey = settings.activeLibraryKey;

    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.72),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '将「${song.title}」加入歌单 / 收藏夹',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _inkPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  '加入对应曲库歌单后将自动刷新曲库数量，并在该曲库的播放列表中显示',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      // 1. 收藏夹
                      ListTile(
                        dense: true,
                        leading: Icon(
                          widget.favoriteSongIds.contains(song.id)
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: const Color(0xFFFF4D6D),
                        ),
                        title: Text(
                          '我喜欢的音乐（收藏夹）${settings.isLibraryKeySelected('fav') ? ' [已在播放列表显示]' : ''}',
                          style: TextStyle(
                            color: settings.isLibraryKeySelected('fav')
                                ? const Color(0xFFFF4D6D)
                                : _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '当前共 ${widget.favoriteSongIds.length} 首收藏 · 可在播放列表勾选「收藏夹」直接显示',
                          style: const TextStyle(color: _inkSecondary, fontSize: 11),
                        ),
                        onTap: () => Navigator.of(ctx).pop('fav'),
                      ),
                      const Divider(height: 12, color: _borderSoft),

                      // 2. 现有曲库歌单（本地 / NAS·公网远程 / 已导入第三方平台）
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '现有曲库歌单（加入后同步至对应曲库播放列表）',
                          style: TextStyle(
                            color: _inkSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      ...settings.librarySources.map((src) {
                        final key = 'src:${src.id}';
                        final isCurrent = activeKey == key;
                        final count = widget.libraryCatalog[key]?.length ?? src.trackCount;
                        final isLocal = src.type == LibrarySourceType.localPath;
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            isLocal ? Icons.folder_special_rounded : Icons.dns_rounded,
                            color: isCurrent ? _accentGreen : _inkSecondary,
                          ),
                          title: Text(
                            '${src.name}${isCurrent ? ' [当前曲库]' : ''}',
                            style: TextStyle(
                              color: isCurrent ? _accentGreen : _inkPrimary,
                              fontSize: 13.5,
                              fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            isLocal
                                ? '$count 首 · 本地曲库（加入后列表标记「未下载到本地」）'
                                : '$count 首 · ${src.type.label}',
                            style: const TextStyle(color: _inkSecondary, fontSize: 11),
                          ),
                          onTap: () => Navigator.of(ctx).pop(key),
                        );
                      }),
                      ...settings.platforms
                          .where(
                            (p) =>
                                p.isConnected ||
                                (widget.libraryCatalog['plat:${p.id}']?.isNotEmpty ?? false),
                          )
                          .map((p) {
                            final key = 'plat:${p.id}';
                            final isCurrent = activeKey == key;
                            final count =
                                widget.libraryCatalog[key]?.length ?? p.importedCount;
                            return ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                radius: 13,
                                backgroundColor: p.brandColor.withValues(alpha: 0.14),
                                child: Text(
                                  p.name.substring(0, 1),
                                  style: TextStyle(
                                    color: p.brandColor,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              title: Text(
                                '${p.name}歌单${isCurrent ? ' [当前曲库]' : ''}',
                                style: TextStyle(
                                  color: isCurrent ? p.brandColor : _inkPrimary,
                                  fontSize: 13.5,
                                  fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '$count 首 · 第三方平台歌单',
                                style: const TextStyle(color: _inkSecondary, fontSize: 11),
                              ),
                              onTap: () => Navigator.of(ctx).pop(key),
                            );
                          }),

                      const Divider(height: 12, color: _borderSoft),
                      // 3. 自定义歌单
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '自定义歌单',
                          style: TextStyle(
                            color: _inkSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.add_box_rounded, color: _accentGreen),
                        title: const Text(
                          '新建自定义歌单并加入',
                          style: TextStyle(
                            color: _accentGreen,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onTap: () => Navigator.of(ctx).pop('__new_pl__'),
                      ),
                      ...settings.customPlaylists.map((pl) {
                        final key = 'pl:${pl.id}';
                        final isCurrent = activeKey == key;
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.queue_music_rounded,
                            color: isCurrent ? _accentGreen : _inkSecondary,
                          ),
                          title: Text(
                            '${pl.name}${isCurrent ? ' [当前曲库]' : ''}',
                            style: TextStyle(
                              color: isCurrent ? _accentGreen : _inkPrimary,
                              fontSize: 13.5,
                              fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${pl.tracks.length} 首曲目',
                            style: const TextStyle(color: _inkSecondary, fontSize: 11),
                          ),
                          onTap: () => Navigator.of(ctx).pop(key),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (chosen == null || !mounted) return;
    String targetKey = chosen;
    if (chosen == '__new_pl__') {
      final newName = await _promptCreateCustomPlaylist();
      if (newName == null || newName.isEmpty || !mounted) return;
      final created = CustomPlaylist(
        id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
        name: newName,
      );
      settings.customPlaylists.insert(0, created);
      targetKey = 'pl:${created.id}';
    }

    final feedback = widget.onAddSongToTarget(song, targetKey);
    HapticFeedback.lightImpact();
    setState(() {
      _statusBanner = feedback;
      _statusOk = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.86).clamp(420.0, 820.0);
    final activeJs = widget.settings.customSources
        .where((s) => s.enabled && !s.isInvalid)
        .firstOrNull;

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
              // 顶栏
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 6),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: _accentGreen.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.travel_explore_rounded, color: _accentGreen, size: 22),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '享乐 · 自定义音源搜索',
                            style: TextStyle(
                              color: _inkPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            activeJs != null
                                ? '当前解析源：${activeJs.name} · 试听默认不加入播放列表'
                                : '尚未启用自定义 JS 音源 · 点击右侧前往导入音源',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: activeJs != null ? _inkSecondary : const Color(0xFFD97706),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onOpenSongRecognition != null)
                      InkWell(
                        key: const ValueKey('search_open_song_recognition_btn'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onOpenSongRecognition!();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _accentGreen.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: _accentGreen.withValues(alpha: 0.45)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.graphic_eq_rounded, size: 14, color: _accentGreen),
                              SizedBox(width: 4),
                              Text(
                                '听歌识曲',
                                style: TextStyle(
                                  color: _accentGreen,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (activeJs == null)
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onOpenSettings();
                        },
                        child: const Text(
                          '导入音源',
                          style: TextStyle(color: _accentGreen, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    IconButton(
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                      ),
                      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      tooltip: '关闭搜索',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: _inkSecondary),
                    ),
                  ],
                ),
              ),

              // 平台选择 + 搜索栏
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      children: const [
                        ('tx', 'QQ音乐'),
                        ('wy', '网易云'),
                        ('kg', '酷狗音乐'),
                        ('kw', '酷我音乐'),
                      ].map((pair) {
                        final active = _platformCode == pair.$1;
                        return ChoiceChip(
                          key: ValueKey('search_platform_chip_${pair.$1}'),
                          label: Text(pair.$2),
                          selected: active,
                          backgroundColor: const Color(0xFFF0F5FA),
                          selectedColor: _accentGreen.withValues(alpha: 0.16),
                          checkmarkColor: _accentGreen,
                          side: BorderSide(
                            color: active ? _accentGreen : const Color(0xFFD5E3F0),
                          ),
                          labelStyle: TextStyle(
                            color: active ? _accentGreen : _inkPrimary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) {
                            setState(() => _platformCode = pair.$1);
                            if (_keywordCtrl.text.trim().isNotEmpty) {
                              _doSearch();
                            }
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('custom_search_input'),
                            controller: _keywordCtrl,
                            autofocus: true,
                            textInputAction: TextInputAction.search,
                            style: const TextStyle(color: _inkPrimary, fontSize: 13.5),
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) => _doSearch(),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '输入歌名、歌手检索多音质音源...',
                              hintStyle: const TextStyle(color: Color(0xFF9EB1C4), fontSize: 13),
                              prefixIcon:
                                  const Icon(Icons.search_rounded, color: _inkSecondary, size: 20),
                              suffixIcon: _keywordCtrl.text.isNotEmpty
                                  ? IconButton(
                                      key: const ValueKey('custom_search_clear_btn'),
                                      tooltip: '清空搜索内容',
                                      icon: const Icon(
                                        Icons.cancel_rounded,
                                        color: Color(0xFF9EB1C4),
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        _keywordCtrl.clear();
                                        setState(() {});
                                      },
                                    )
                                  : null,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: _borderSoft),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: _borderSoft),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: _accentGreen, width: 1.4),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: _accentGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onPressed: _searching ? null : _doSearch,
                          child: _searching
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  '搜索',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                ),
                        ),
                      ],
                    ),
                    if (_statusBanner != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: _statusOk
                              ? _accentGreen.withValues(alpha: 0.12)
                              : const Color(0xFFEF4444).withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _statusBanner!,
                          style: TextStyle(
                            color: _statusOk ? _inkPrimary : const Color(0xFFB91C1C),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),

              // 搜索结果列表
              Expanded(
                child: _results.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _searching
                                    ? Icons.hourglass_top_rounded
                                    : Icons.manage_search_rounded,
                                size: 42,
                                color: const Color(0xFFA6B9CC),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _searching ? '正在检索全网曲目...' : '单击微笑按钮即可随时唤出搜索，双击进入设置',
                                style: const TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                '点击歌曲仅独立试听（不加入当前播放列表）；点击右侧「+」可将歌曲放入收藏夹、现有曲库歌单或自定义歌单。',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: _inkSecondary, fontSize: 12, height: 1.4),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: EdgeInsets.fromLTRB(
                          MediaQuery.sizeOf(context).width < 360 ? 10 : 16,
                          4,
                          MediaQuery.sizeOf(context).width < 360 ? 10 : 16,
                          20,
                        ),
                        physics: const BouncingScrollPhysics(),
                        itemExtent: 68,
                        itemCount: _results.length,
                        itemBuilder: (context, i) {
                          final song = _results[i];
                          final playing = _playingSongId == song.id;
                          final fav = widget.favoriteSongIds.contains(song.id);
                          final bool isNarrow = MediaQuery.sizeOf(context).width < 360;
                          final double actionBtnWidth = isNarrow ? 30.0 : 34.0;
                          final actionBtnStyle = IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: Size(actionBtnWidth, 34),
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          );
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: _cardBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: playing
                                    ? _accentGreen.withValues(alpha: 0.6)
                                    : _borderSoft,
                              ),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _playingSongId = song.id;
                                  _statusBanner = '正在独立试听「${song.title}」（未加入正在播放列表）';
                                  _statusOk = true;
                                });
                                widget.onPlayEphemeralSong(song);
                              },
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: isNarrow ? 8 : 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      playing
                                          ? Icons.equalizer_rounded
                                          : Icons.play_circle_fill_rounded,
                                      color: _accentGreen,
                                      size: isNarrow ? 22 : 26,
                                    ),
                                    SizedBox(width: isNarrow ? 8 : 10),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            song.title,
                                            key: ValueKey('custom_search_title_${song.id}'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: playing ? _accentGreen : _inkPrimary,
                                              fontSize: 13.5,
                                              fontWeight:
                                                  playing ? FontWeight.w700 : FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${song.artist} · ${song.formatCode ?? song.quality.badgeLabel} · ${MockMusicData.formatTrackDuration(song)}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style:
                                                const TextStyle(color: _inkSecondary, fontSize: 11),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      key: ValueKey('custom_search_fav_${song.id}'),
                                      style: actionBtnStyle,
                                      constraints: BoxConstraints(
                                        minWidth: actionBtnWidth,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      tooltip: '加入收藏夹',
                                      onPressed: () {
                                        final msg = widget.onAddSongToTarget(song, 'fav');
                                        setState(() {
                                          _statusBanner = msg;
                                          _statusOk = true;
                                        });
                                      },
                                      icon: Icon(
                                        fav
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        color: fav ? const Color(0xFFFF4D6D) : _inkSecondary,
                                        size: 19,
                                      ),
                                    ),
                                    IconButton(
                                      style: actionBtnStyle,
                                      constraints: BoxConstraints(
                                        minWidth: actionBtnWidth,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      tooltip: '放入歌单 / 收藏夹 / 曲库',
                                      onPressed: () => _openAddTargetPicker(song),
                                      icon: const Icon(
                                        Icons.playlist_add_rounded,
                                        color: _accentGreen,
                                        size: 21,
                                      ),
                                    ),
                                    IconButton(
                                      style: actionBtnStyle,
                                      constraints: BoxConstraints(
                                        minWidth: actionBtnWidth,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      tooltip: '下载此曲目',
                                      onPressed: () => widget.onDownloadSong(song, context),
                                      icon: const Icon(
                                        Icons.download_rounded,
                                        color: _inkSecondary,
                                        size: 18.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
