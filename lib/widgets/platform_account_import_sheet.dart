import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../models/mock_music_data.dart';
import '../models/platform_account_models.dart';
import '../models/player_settings.dart';
import '../services/platform_account_service_web.dart'
    if (dart.library.io) '../services/platform_account_service_io.dart';

/// 第三方平台账号登录·认证获取与「我喜欢 + 最近播放 + 多歌单」自由勾选批量同步面板
class PlatformAccountImportSheet extends StatefulWidget {
  const PlatformAccountImportSheet({
    super.key,
    required this.platform,
    required this.defaultQuality,
    required this.accentColor,
    required this.onAccountSessionChanged,
    required this.onBatchImported,
  });

  final ThirdPartyPlatform platform;
  final AudioQuality defaultQuality;
  final Color accentColor;
  final VoidCallback onAccountSessionChanged;
  final void Function(
    ThirdPartyPlatform platform,
    AccountBatchImportResult result,
    AccountImportSelection selection,
  )
  onBatchImported;

  static Future<void> show(
    BuildContext context, {
    required ThirdPartyPlatform platform,
    required AudioQuality defaultQuality,
    required Color accentColor,
    required VoidCallback onAccountSessionChanged,
    required void Function(
      ThirdPartyPlatform platform,
      AccountBatchImportResult result,
      AccountImportSelection selection,
    )
    onBatchImported,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PlatformAccountImportSheet(
        platform: platform,
        defaultQuality: defaultQuality,
        accentColor: accentColor,
        onAccountSessionChanged: onAccountSessionChanged,
        onBatchImported: onBatchImported,
      ),
    );
  }

  @override
  State<PlatformAccountImportSheet> createState() =>
      _PlatformAccountImportSheetState();
}

class _PlatformAccountImportSheetState
    extends State<PlatformAccountImportSheet> {
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  bool _loadingOverview = false;
  bool _extractingRoot = false;
  bool _importing = false;
  String? _errorText;
  String? _infoBanner;
  String _progressStage = '';
  int _progressLoaded = 0;
  int _progressTotal = 0;
  DateTime _lastUiTick = DateTime.fromMillisecondsSinceEpoch(0);

  PlatformAccountOverview? _overview;

  // 勾选状态
  bool _importLiked = true;
  bool _likedToFavorites = true;
  bool _likedAsPlaylist = false;

  bool _importRecent = true;
  bool _recentToHistory = true;
  bool _recentAsPlaylist = false;

  final Set<String> _selectedPlaylistIds = {};

  ThirdPartyPlatform get _p => widget.platform;
  bool get _isKugou => _p.id == 'kugou';
  bool get _isNetEase => _p.id == 'netease';
  bool get _isQqMusic => _p.id == 'qqmusic';
  bool get _isKuwo => _p.id == 'kuwo';
  bool get _supportsRootExtract =>
      _isKugou || _isNetEase || _isQqMusic || _isKuwo;

  @override
  void initState() {
    super.initState();
    if (_p.hasLoginSession) {
      _loadOverview();
    }
  }

  Future<void> _extractWithRoot() async {
    setState(() {
      _extractingRoot = true;
      _errorText = null;
      _infoBanner = null;
    });
    final res = await PlatformAccountService.extractMobileAppAuthWithRoot(
      _p.id,
      preferLite: false,
    );
    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _extractingRoot = false;
        _errorText = res.message;
      });
      return;
    }
    _p.authCookie = res.cookie;
    _p.authUserId = res.userId;
    _p.authToken = res.token;
    if (res.nickname.isNotEmpty) _p.authNickname = res.nickname;
    widget.onAccountSessionChanged();
    setState(() {
      _extractingRoot = false;
      _infoBanner = res.message;
      _errorText = null;
    });
    await _loadOverview();
  }

  Future<void> _loadOverview() async {
    setState(() {
      _loadingOverview = true;
      _errorText = null;
    });
    final ov = await PlatformAccountService.fetchAccountOverview(
      platformId: _p.id,
      cookie: _p.authCookie,
      userId: _p.authUserId,
      token: _p.authToken,
      defaultQuality: widget.defaultQuality,
    );
    if (!mounted) return;
    if (ov == null) {
      setState(() {
        _loadingOverview = false;
        _overview = null;
        _errorText = _p.id == 'qishui'
            ? '未能读取汽水歌单：本机官方汽水会话在服务端已失效（1000016，官方 App 当前处于未登录状态）。请先在官方汽水音乐 App 内手动登录成功，再重新点击「Root 一键导入」。'
            : '未能读取到账号信息，认证凭证可能已过期，请重新登录或获取移动端 App 认证信息';
      });
      return;
    }

    if (ov.profile.nickname.isNotEmpty) _p.authNickname = ov.profile.nickname;
    if (ov.profile.userId.isNotEmpty) _p.authUserId = ov.profile.userId;
    widget.onAccountSessionChanged();

    setState(() {
      _loadingOverview = false;
      _overview = ov;
      _importLiked = ov.likedPlaylist != null;
      _importRecent = ov.recentTracks.isNotEmpty;
      _selectedPlaylistIds
        ..clear()
        ..addAll(
          ov.playlists.where((e) => e.isCreated).take(3).map((e) => e.id),
        );
    });
  }

  Future<void> _logout() async {
    await PlatformAccountService.logout(_p);
    widget.onAccountSessionChanged();
    if (!mounted) return;
    setState(() {
      _overview = null;
      _selectedPlaylistIds.clear();
      _errorText = null;
      _infoBanner = null;
    });
  }

  Future<void> _runBatchImport() async {
    final ov = _overview;
    if (ov == null) return;
    final selectedPls = ov.playlists
        .where((pl) => _selectedPlaylistIds.contains(pl.id))
        .toList();
    final selection = AccountImportSelection(
      importLiked: _importLiked && ov.likedPlaylist != null,
      likedToFavorites: _likedToFavorites,
      likedAsPlaylist: _likedAsPlaylist || !_likedToFavorites,
      importRecent: _importRecent && ov.recentTracks.isNotEmpty,
      recentToHistory: _recentToHistory,
      recentAsPlaylist: _recentAsPlaylist || !_recentToHistory,
      selectedPlaylists: selectedPls,
    );

    if (!selection.hasAnySelection) {
      setState(() => _errorText = '请至少勾选一项要导入的数据');
      return;
    }

    setState(() {
      _importing = true;
      _errorText = null;
      _progressStage = '正在准备批量同步...';
      _progressLoaded = 0;
      _progressTotal = 0;
    });

    final res = await PlatformAccountService.importSelectedData(
      platform: _p,
      overview: ov,
      selection: selection,
      defaultQuality: widget.defaultQuality,
      onProgress: (stage, loaded, total) {
        _progressStage = stage;
        _progressLoaded = loaded;
        _progressTotal = total;
        final now = DateTime.now();
        if (mounted && now.difference(_lastUiTick).inMilliseconds > 110) {
          _lastUiTick = now;
          setState(() {});
        }
      },
    );

    if (!mounted) return;
    if (!res.success) {
      setState(() {
        _importing = false;
        _errorText = res.message;
      });
      return;
    }

    widget.onBatchImported(_p, res, selection);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    final sheetH = screenH <= 500
        ? (screenH * 0.92).clamp(280.0, 480.0)
        : (screenH * 0.84).clamp(440.0, 760.0);
    final accent = widget.accentColor;
    final ov = _overview;

    return Theme(
      data: ThemeData.light(useMaterial3: true),
      child: Container(
        height: sheetH,
        decoration: const BoxDecoration(
          color: Color(0xFFF6FAFD),
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD9E6),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _p.brandColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _p.name.substring(0, 1),
                        style: TextStyle(
                          color: _p.brandColor,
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
                            '${_p.name} · 账号登录·认证获取',
                            style: const TextStyle(
                              color: _inkPrimary,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            ov != null
                                ? '已认证：${ov.profile.displayLabel}'
                                : '通过 Root 一键读取本机官方 App 认证信息并同步歌单',
                            style: const TextStyle(
                              color: _inkSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _importing
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: _inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _borderSoft),
              Expanded(
                child: _loadingOverview
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: accent),
                            const SizedBox(height: 12),
                            const Text(
                              '正在拉取账号歌单、我喜欢与最近播放...',
                              style: TextStyle(
                                color: _inkSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      )
                    : ov == null
                    ? _buildMobileAuthPanel(accent)
                    : _buildSelectionBody(ov, accent),
              ),
              if (_errorText != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _errorText!,
                      style: const TextStyle(
                        color: Color(0xFFB91C1C),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              if (_importing)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _progressTotal > 0
                            ? '$_progressStage（$_progressLoaded / $_progressTotal 首）'
                            : _progressStage,
                        style: TextStyle(
                          color: accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: _progressTotal > 0
                            ? (_progressLoaded / _progressTotal).clamp(0.0, 1.0)
                            : null,
                        color: accent,
                        backgroundColor: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ],
                  ),
                ),
              if (ov != null) _buildFooterActions(ov, accent),
            ],
          ),
        ),
      ),
    );
  }

  /// 全平台统一：Root 一键获取本机 App 认证信息面板
  Widget _buildMobileAuthPanel(Color accent) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
      children: [
        if (_infoBanner != null) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _infoBanner!,
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 1. Root 一键获取本机 App 认证（支持酷狗标准版 / 网易云 / QQ 音乐 / 酷我音乐）
        if (_supportsRootExtract) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: accent.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.admin_panel_settings_rounded,
                        color: accent,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isKugou
                                ? 'Root 一键获取本机酷狗认证（标准版）'
                                : 'Root 一键获取本机 ${_p.name} 认证',
                            style: const TextStyle(
                              color: _inkPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            switch (_p.id) {
                              'kugou' => '全局挂载命名空间直读酷狗标准版认证五元组，无视应用隔离',
                              'netease' => '直读本机网易云音乐 MUSIC_U 与移动端会话标识',
                              'qqmusic' =>
                                '直读本机 QQ 音乐 uin 与 qm_keyst / p_skey 认证信息',
                              'kuwo' => '直读本机酷我音乐 loginUid 与 loginSid 移动端会话',
                              'qishui' => '直读本机汽水音乐登录会话 Cookie 与账号信息',
                              _ => '直读本机官方 App 移动端认证信息',
                            },
                            style: const TextStyle(
                              color: _inkSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    onPressed: _extractingRoot ? null : _extractWithRoot,
                    icon: _extractingRoot
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(
                      _extractingRoot
                          ? '正在通过 Root 读取本机 ${_p.name} 认证...'
                          : 'Root 一键获取认证并拉取歌单',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '提示：已授予 Root 权限后直接点击即可；若提示未找到缓存，先打开手机 ${_p.name} App 点一下「我的」页面刷新再点本按钮。',
                  style: const TextStyle(
                    color: _inkSecondary,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildSelectionBody(PlatformAccountOverview ov, Color accent) {
    final allSelected =
        ov.playlists.isNotEmpty &&
        _selectedPlaylistIds.length == ov.playlists.length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        // 账号状态条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderSoft),
          ),
          child: Row(
            children: [
              Icon(Icons.verified_user_rounded, color: accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${ov.profile.displayLabel} · 共发现 ${ov.playlists.length} 个歌单',
                  style: const TextStyle(
                    color: _inkPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: _importing ? null : _loadOverview,
                child: Text(
                  '刷新',
                  style: TextStyle(color: accent, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: _importing ? null : _logout,
                child: const Text(
                  '换号',
                  style: TextStyle(color: _inkSecondary, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: _importing ? null : _logout,
                child: const Text(
                  '退出',
                  style: TextStyle(color: Color(0xFFB91C1C), fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        if (ov.statusNote.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            ov.statusNote,
            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
          ),
        ],
        const SizedBox(height: 12),

        // 1. 我喜欢
        _categoryCard(
          checked: _importLiked && ov.likedPlaylist != null,
          enabled: ov.likedPlaylist != null && !_importing,
          title: ov.likedPlaylist?.name ?? '我喜欢',
          subtitle: ov.likedPlaylist != null
              ? '共 ${ov.likedTrackCount} 首 · 支持全量分页拉取'
              : '未在当前账号下检测到「我喜欢」歌单',
          accent: accent,
          onChanged: (v) => setState(() => _importLiked = v),
          footer: ov.likedPlaylist == null || !_importLiked
              ? null
              : Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: const Text(
                        '并入《享乐》收藏夹',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _likedToFavorites,
                      selectedColor: accent.withValues(alpha: 0.16),
                      checkmarkColor: accent,
                      onSelected: _importing
                          ? null
                          : (v) => setState(() => _likedToFavorites = v),
                    ),
                    FilterChip(
                      label: const Text(
                        '另建独立歌单',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _likedAsPlaylist,
                      selectedColor: accent.withValues(alpha: 0.16),
                      checkmarkColor: accent,
                      onSelected: _importing
                          ? null
                          : (v) => setState(() => _likedAsPlaylist = v),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 10),

        // 2. 最近播放
        _categoryCard(
          checked: _importRecent && ov.recentTracks.isNotEmpty,
          enabled: ov.recentTracks.isNotEmpty && !_importing,
          title: '最近播放',
          subtitle: ov.recentTracks.isNotEmpty
              ? '已获取 ${ov.recentTrackCount} 首最近听歌记录'
              : '当前账号未返回最近播放记录',
          accent: accent,
          onChanged: (v) => setState(() => _importRecent = v),
          footer: ov.recentTracks.isEmpty || !_importRecent
              ? null
              : Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: const Text(
                        '并入最近播放历史',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _recentToHistory,
                      selectedColor: accent.withValues(alpha: 0.16),
                      checkmarkColor: accent,
                      onSelected: _importing
                          ? null
                          : (v) => setState(() => _recentToHistory = v),
                    ),
                    FilterChip(
                      label: const Text(
                        '另建独立歌单',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _recentAsPlaylist,
                      selectedColor: accent.withValues(alpha: 0.16),
                      checkmarkColor: accent,
                      onSelected: _importing
                          ? null
                          : (v) => setState(() => _recentAsPlaylist = v),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 12),

        // 3. 多歌单自由勾选
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderSoft),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
                child: Row(
                  children: [
                    Icon(Icons.queue_music_rounded, color: accent, size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '我的歌单（已选 ${_selectedPlaylistIds.length} / ${ov.playlists.length}）',
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (ov.playlists.isNotEmpty)
                      TextButton(
                        onPressed: _importing
                            ? null
                            : () {
                                setState(() {
                                  if (allSelected) {
                                    _selectedPlaylistIds.clear();
                                  } else {
                                    _selectedPlaylistIds
                                      ..clear()
                                      ..addAll(ov.playlists.map((e) => e.id));
                                  }
                                });
                              },
                        child: Text(
                          allSelected ? '取消全选' : '全选歌单',
                          style: TextStyle(
                            color: accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _borderSoft),
              if (ov.playlists.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    '暂无其他自建或收藏歌单',
                    style: TextStyle(color: _inkSecondary, fontSize: 12.5),
                  ),
                )
              else
                ...ov.playlists.map((pl) {
                  final checked = _selectedPlaylistIds.contains(pl.id);
                  return CheckboxListTile(
                    dense: true,
                    activeColor: accent,
                    value: checked,
                    onChanged: _importing
                        ? null
                        : (v) {
                            setState(() {
                              if (v == true) {
                                _selectedPlaylistIds.add(pl.id);
                              } else {
                                _selectedPlaylistIds.remove(pl.id);
                              }
                            });
                          },
                    title: Text(
                      pl.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      '${pl.isCreated ? '自建歌单' : '收藏歌单'} · ${pl.trackCount} 首 · 导入后独立建单',
                      style: const TextStyle(
                        color: _inkSecondary,
                        fontSize: 11.5,
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _categoryCard({
    required bool checked,
    required bool enabled,
    required String title,
    required String subtitle,
    required Color accent,
    required ValueChanged<bool> onChanged,
    Widget? footer,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: checked ? accent.withValues(alpha: 0.45) : _borderSoft,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            dense: true,
            activeColor: accent,
            value: checked,
            onChanged: enabled ? (v) => onChanged(v ?? false) : null,
            title: Text(
              title,
              style: const TextStyle(
                color: _inkPrimary,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              subtitle,
              style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: footer,
            ),
        ],
      ),
    );
  }

  Widget _buildFooterActions(PlatformAccountOverview ov, Color accent) {
    final selectedCount =
        (_importLiked && ov.likedPlaylist != null ? 1 : 0) +
        (_importRecent && ov.recentTracks.isNotEmpty ? 1 : 0) +
        _selectedPlaylistIds.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: _borderSoft)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '已勾选 $selectedCount 项（支持自定义 JS 音源播放）',
              style: const TextStyle(color: _inkSecondary, fontSize: 12),
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: _importing || selectedCount == 0
                ? null
                : _runBatchImport,
            icon: const Icon(Icons.download_done_rounded, size: 17),
            label: Text(
              _importing ? '正在同步...' : '导入所选项',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
