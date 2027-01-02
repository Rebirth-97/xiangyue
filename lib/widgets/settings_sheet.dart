import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'app_themes.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/audio_format_spec.dart';
import '../models/mock_music_data.dart';
import '../models/platform_account_models.dart';
import '../models/player_settings.dart';
import '../services/app_storage_service.dart';
import '../services/audio_cache_service_web.dart'
    if (dart.library.io) '../services/audio_cache_service_io.dart';
import '../services/preload_stream_proxy_web.dart'
    if (dart.library.io) '../services/preload_stream_proxy_io.dart';
import '../services/silence_trim_service.dart';
import '../services/media_notification_service.dart';
import '../services/usb_dac_service.dart';
import '../services/config_backup_service_web.dart'
    if (dart.library.io) '../services/config_backup_service_io.dart';
import '../services/custom_audio_source_service_web.dart'
    if (dart.library.io) '../services/custom_audio_source_service_io.dart';
import '../services/download_service_web.dart'
    if (dart.library.io) '../services/download_service_io.dart';
import '../services/library_scanner_web.dart'
    if (dart.library.io) '../services/library_scanner_io.dart';
import '../services/platform_account_service_web.dart'
    if (dart.library.io) '../services/platform_account_service_io.dart';
import '../services/platform_playlist_importer_web.dart'
    if (dart.library.io) '../services/platform_playlist_importer_io.dart';
import '../services/visual_customization_service_web.dart'
    if (dart.library.io) '../services/visual_customization_service_io.dart';
import 'audio_fx_panel.dart';
import 'color_picker_dialog.dart';
import 'download_confirm_dialog.dart';
import 'gitee_feedback_update_panel.dart';
import 'lan_scanner_web.dart' if (dart.library.io) 'lan_scanner_io.dart';
import 'local_directory_picker.dart';
import 'platform_account_import_sheet.dart';
import 'song_list_page.dart';

/// 《享乐》专业级全功能设置中心 BottomSheet。
/// 涵盖五大专业模块：
/// 1. 曲库源（公网 IP/域名服务器、局域网 NAS、本地路径）
/// 2. 第三方音乐平台导入（网易云、QQ音乐、酷狗、汽水、酷我）
/// 3. 歌词在线自动适配（多词库优先级、双语/逐字、时间轴偏移微调）
/// 4. 默认播放音质 & 专业音频引擎（全系列非加密无损/标准格式支持矩阵）
/// 5. 下载管理（实时下载队列、音质策略、目录与元数据内嵌）
class SettingsSheet extends StatefulWidget {
  const SettingsSheet({
    super.key,
    required this.settings,
    this.currentSong,
    required this.onSettingsChanged,
    this.onAccountSessionChanged,
    required this.onPlatformSongsImported,
    this.onAccountBatchImported,
    this.onSourceSongsScanned,
    this.onPlayOnlineSong,
    this.onCaptureAppState,
    this.onRestoreAppState,
    this.onSwitchActiveLibrary,
    this.getPlatformSongs,
    this.favoriteSongIds,
    this.onToggleFavoriteById,
    this.onDownloadSong,
    this.initialTab = 0,
    this.initialSourceSubTab = 0,
    this.initialAudioLyricsSubTab = 0,
    this.onAudioFxDiscreteChanged,
    this.onAudioFxBypassChanged,
    this.onOpenFullScreenLyrics,
    this.onReplayPlayerGuide,
  });

  final PlayerSettings settings;
  final SongInfo? currentSong;
  final VoidCallback onSettingsChanged;
  final VoidCallback? onAccountSessionChanged;
  final int Function(List<SongInfo> songs, ThirdPartyPlatform platform)
  onPlatformSongsImported;
  final void Function(
    ThirdPartyPlatform platform,
    AccountBatchImportResult result,
    AccountImportSelection selection,
  )?
  onAccountBatchImported;
  final void Function(
    LibrarySource source,
    List<SongInfo> songs,
    String message,
  )?
  onSourceSongsScanned;
  final ValueChanged<SongInfo>? onPlayOnlineSong;
  final PersistedAppState Function()? onCaptureAppState;
  final Future<void> Function(PersistedAppState restored)? onRestoreAppState;
  final ValueChanged<String>? onSwitchActiveLibrary;
  final List<SongInfo> Function(String platformId)? getPlatformSongs;
  final Set<String>? favoriteSongIds;
  final ValueChanged<String>? onToggleFavoriteById;
  final Future<void> Function(SongInfo song, BuildContext dialogContext)?
  onDownloadSong;
  final int initialTab;
  final int initialSourceSubTab;
  final int initialAudioLyricsSubTab;
  final VoidCallback? onAudioFxDiscreteChanged;
  final ValueChanged<bool>? onAudioFxBypassChanged;
  final VoidCallback? onOpenFullScreenLyrics;
  final VoidCallback? onReplayPlayerGuide;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  static const Color _bgSurface = Color(0xFFF3F7FB);
  static const Color _cardBg = Colors.white;
  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  static const List<({String label, IconData icon})> _tabs = [
    (label: '曲库音源', icon: Icons.library_music_rounded),
    (label: '主题外观', icon: Icons.palette_outlined),
    (label: '音质歌词', icon: Icons.graphic_eq_rounded),
    (label: '下载缓存', icon: Icons.download_for_offline_rounded),
    (label: '备份恢复', icon: Icons.settings_backup_restore_rounded),
    (label: '反馈更新', icon: Icons.system_update_alt_rounded),
  ];

  int _selectedTab = 0;
  int _sourceSubTab = 0; // 0: 曲库源, 1: 自定义音源, 2: 平台导入
  int _audioLyricsSubTab = 0; // 0: 音质引擎, 1: 音效均衡, 2: 歌词适配
  int _serviceSubTab = 0; // 0: 反馈需求, 1: 版本更新
  Color get _themeAccent => _settings.themePreset.accentColor;
  String? _scanBannerText;
  bool _scanBannerSuccess = true;
  String? _jsBannerText;
  bool _jsBannerSuccess = true;
  bool _isTestingJsSource = false;
  Map<String, RepoSourceProbeResult> _repoProbeCache = const {};
  String? _downloadBannerText;
  bool _isDownloadingCurrent = false;
  List<CachedAudioEntry> _cachedAudioEntries = const [];
  int _cachedAudioTotalBytes = 0;
  String _cachedAudioDir = '';
  bool _loadingAudioCache = false;
  bool _audioCacheLoadedOnce = false;
  late final TextEditingController _customShortcutLabelCtrl;

  PlayerSettings get _settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab.clamp(0, _tabs.length - 1);
    _sourceSubTab = widget.initialSourceSubTab.clamp(0, 2);
    _audioLyricsSubTab = widget.initialAudioLyricsSubTab.clamp(0, 2);
    final initialLabel = _settings.customAppIconLabel.trim();
    _customShortcutLabelCtrl = TextEditingController(
      text: initialLabel.isEmpty ? '享乐' : initialLabel,
    );
    unawaited(_refreshRepoProbeCache());
    unawaited(UsbDacService.instance.refreshStatus());
  }

  Future<void> _refreshRepoProbeCache() async {
    final cached = await CustomAudioSourceService.loadCachedRepoProbeResults();
    if (!mounted) return;
    setState(() => _repoProbeCache = cached);
  }

  @override
  void dispose() {
    _customShortcutLabelCtrl.dispose();
    super.dispose();
  }

  void _notifyChanged() {
    widget.onSettingsChanged();
    if (mounted) setState(() {});
  }

  /// 仅刷新设置页中的第三方账号卡片状态并持久化，不联动音频引擎与歌词适配。
  void _notifyAccountSessionChanged() {
    if (widget.onAccountSessionChanged != null) {
      widget.onAccountSessionChanged!();
    } else {
      widget.onSettingsChanged();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final sheetHeight = screenSize.height <= 480.0
        ? (screenSize.height * 0.92).clamp(260.0, 460.0)
        : (screenSize.height * 0.88).clamp(420.0, 820.0);

    final accent = _themeAccent;
    final hasCustomSheetBg =
        !kIsWeb && _settings.customSettingsBgImagePath.trim().isNotEmpty;
    return MediaQuery.withClampedTextScaling(
      minScaleFactor: 0.85,
      maxScaleFactor: 1.10,
      child: Theme(
        data: buildLightSheetTheme(seedColor: accent),
        child: Container(
          height: sheetHeight,
          clipBehavior: Clip.antiAlias,
          decoration: const BoxDecoration(
            color: _bgSurface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasCustomSheetBg)
                Positioned.fill(
                  child: Opacity(
                    opacity: _settings.customSettingsBgOpacity.clamp(0.06, 0.55),
                    child: Image.file(
                      File(_settings.customSettingsBgImagePath.trim()),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              SafeArea(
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
                // 顶栏标题与关闭按钮（固定骨架，防换行自适应）
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(
                          Icons.tune_rounded,
                          color: accent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '享乐 · 专业设置中心',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '曲库音源 · 主题外观 · 音质歌词 · 备份更新',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _inkSecondary,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭设置',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: _inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),

                // 6 大核心模块 2 行 × 3 列等宽网格（高内聚、宽边距、零挤压换行）
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      _buildSettingsTabRow(0, 3, gap: 8.0),
                      const SizedBox(height: 8.0),
                      _buildSettingsTabRow(3, 6, gap: 8.0),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // 二级子标签固定区（移出 SingleChildScrollView，避免与滚动手势竞争）
                if (_selectedTab == 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: _buildSubSegmentBar(
                      items: const [
                        (label: '曲库源', icon: Icons.cloud_queue_rounded),
                        (label: '自定义音源', icon: Icons.code_rounded),
                        (label: '平台导入', icon: Icons.playlist_add_rounded),
                      ],
                      selectedIndex: _sourceSubTab,
                      onChanged: (idx) => setState(() => _sourceSubTab = idx),
                    ),
                  )
                else if (_selectedTab == 2)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: _buildSubSegmentBar(
                      items: const [
                        (label: '音质引擎', icon: Icons.high_quality_rounded),
                        (label: '音效均衡', icon: Icons.equalizer_rounded),
                        (label: '歌词适配', icon: Icons.subtitles_rounded),
                      ],
                      selectedIndex: _audioLyricsSubTab,
                      onChanged: (idx) =>
                          setState(() => _audioLyricsSubTab = idx),
                    ),
                  )
                else if (_selectedTab == 5)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: _buildSubSegmentBar(
                      items: const [
                        (label: '反馈需求', icon: Icons.feedback_outlined),
                        (label: '版本更新', icon: Icons.system_update_rounded),
                      ],
                      selectedIndex: _serviceSubTab,
                      onChanged: (idx) => setState(() => _serviceSubTab = idx),
                    ),
                  ),

                // 当前模块正文（独立滚动隔离，边界贴顶贴底零回滚物理吸附）
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      overscroll: false,
                    ),
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        4,
                        16,
                        16 + MediaQuery.viewInsetsOf(context).bottom,
                      ),
                      physics: const ClampingScrollPhysics(),
                      child: switch (_selectedTab) {
                        0 => _buildMusicSourcesHubTab(),
                        1 => _buildThemeAppearanceTab(),
                        2 => _buildAudioLyricsHubTab(),
                        3 => _buildDownloadManagerTab(),
                        4 => _buildBackupRestoreTab(),
                        _ => _buildFeedbackAndUpdateHubTab(),
                      },
                    ),
                  ),
                ),
              ],
            ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===================== 应用配置备份与恢复 =====================
  String? _backupBannerText;
  bool _backupBannerSuccess = true;
  bool _isBackupBusy = false;

  void _setBusy(bool v) {
    if (!mounted) return;
    setState(() => _isBackupBusy = v);
  }

  void _setBackupBanner(String text, bool ok) {
    if (!mounted) return;
    setState(() {
      _backupBannerText = text;
      _backupBannerSuccess = ok;
    });
  }

  Future<void> _runBackupExport() async {
    final capture = widget.onCaptureAppState;
    if (capture == null || _isBackupBusy) return;
    _setBusy(true);
    final res = await ConfigBackupService.exportBackupFile(capture());
    if (!mounted) return;
    _setBusy(false);
    if (!res.cancelled) _setBackupBanner(res.message, res.ok);
  }

  Future<void> _applyRestore(PersistedAppState restored) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('确认恢复配置？'),
        content: Text(
          '将用备份覆盖当前全部配置：\n'
          '${restored.settings.librarySources.length} 个曲库源 · ${restored.settings.customSources.length} 个自定义音源\n'
          '${restored.settings.customPlaylists.length} 个自建歌单 · ${restored.playlist.length} 首曲目 · ${restored.favoriteSongIds.length} 首收藏',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await widget.onRestoreAppState?.call(restored);
  }

  Future<void> _runBackupImportFile() async {
    if (_isBackupBusy) return;
    _setBusy(true);
    final res = await ConfigBackupService.importBackupFile();
    if (!mounted) return;
    _setBusy(false);
    if (res.ok && res.state != null) {
      await _applyRestore(res.state!);
    } else if (!res.cancelled || res.message.contains('粘贴')) {
      _setBackupBanner(res.message, false);
    }
  }

  Future<void> _copyBackupToClipboard() async {
    final capture = widget.onCaptureAppState;
    if (capture == null) return;
    final text = await ConfigBackupService.exportToJsonText(capture());
    await Clipboard.setData(ClipboardData(text: text));
    _setBackupBanner(
      '配置码已复制到剪贴板（${(text.length / 1024).toStringAsFixed(1)} KB）',
      true,
    );
  }

  Future<void> _restoreFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _setBackupBanner('剪贴板为空，请先复制配置备份内容', false);
      return;
    }
    try {
      final state = await ConfigBackupService.importFromJsonText(text);
      await _applyRestore(state);
    } on FormatException catch (e) {
      _setBackupBanner(e.message, false);
    }
  }

  Widget _buildConfigBackupRestoreCard() {
    final accent = _themeAccent;
    Widget action(
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool primary = false,
    }) {
      return Expanded(
        child: primary
            ? FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: _isBackupBusy ? null : onTap,
                icon: Icon(icon, size: 16),
                label: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _inkPrimary,
                  side: const BorderSide(color: _borderSoft),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: _isBackupBusy ? null : onTap,
                icon: Icon(icon, size: 16, color: accent),
                label: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.settings_backup_restore_rounded,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Text(
                '应用配置备份与恢复',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (_isBackupBusy)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '当前：${_settings.librarySources.length} 个曲库源 · ${_settings.customSources.length} 个音源 · ${_settings.customPlaylists.length} 个自建歌单\n'
            '包含曲库源与 NAS 账号、JS 音源脚本、音源仓库、导入歌单与曲目、收藏、主题/歌词/音质/下载/布局偏好。重装 App 后可导入备份一键恢复。',
            style: const TextStyle(
              color: _inkSecondary,
              fontSize: 11.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              action(
                Icons.save_alt_rounded,
                '备份配置文件',
                _runBackupExport,
                primary: true,
              ),
              const SizedBox(width: 8),
              action(
                Icons.restore_page_outlined,
                '恢复配置',
                _runBackupImportFile,
                primary: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              action(Icons.copy_rounded, '复制配置码', _copyBackupToClipboard),
              const SizedBox(width: 8),
              action(
                Icons.content_paste_rounded,
                '粘贴配置码恢复',
                _restoreFromClipboard,
              ),
            ],
          ),
          if (_backupBannerText != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _backupBannerSuccess
                    ? accent.withValues(alpha: 0.10)
                    : const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _backupBannerText!,
                style: TextStyle(
                  color: _backupBannerSuccess
                      ? accent
                      : const Color(0xFFB91C1C),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 模块 3：音质与歌词中心（合并原「音质引擎」与「歌词适配」，通过固定二级胶囊切换）
  Widget _buildAudioLyricsHubTab() {
    return switch (_audioLyricsSubTab) {
      0 => _buildAudioEngineTab(),
      1 => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(title: '专业音效与均衡器', subtitle: '支持从主界面音质按钮侧滑快速呼出'),
          const SizedBox(height: 10),
          AudioFxPanel(
            fx: _settings.audio.fx,
            accentColor: _themeAccent,
            onChanged: _notifyChanged,
            onDiscreteChanged: () {
              if (widget.onAudioFxDiscreteChanged != null) {
                widget.onAudioFxDiscreteChanged!();
              } else {
                _notifyChanged();
              }
            },
            onTemporaryBypassChanged: widget.onAudioFxBypassChanged,
          ),
        ],
      ),
      _ => _buildLyricsAdaptTab(),
    };
  }

  /// 模块 5：配置备份与恢复中心（由顶栏独立归位至核心六大模块）
  Widget _buildBackupRestoreTab() {
    final accent = _themeAccent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(title: '配置备份与恢复', subtitle: '导出或导入全部配置与歌单'),
        const SizedBox(height: 10),
        _buildConfigBackupRestoreCard(),
        if (widget.onReplayPlayerGuide != null) ...[
          const SizedBox(height: 18),
          _sectionHeader(title: '交互式新手引导', subtitle: '随时重温播放主界面的手势与核心功能'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _borderSoft),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.explore_rounded,
                    color: accent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '重放播放界面引导',
                        style: TextStyle(
                          color: _inkPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        '演示环形进度条、侧滑调音台、沉浸抽屉与镜像翻转',
                        style: TextStyle(
                          color: _inkSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('settings_replay_player_guide_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onReplayPlayerGuide?.call();
                  },
                  child: const Text(
                    '重新体验',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSettingsTabRow(int start, int end, {required double gap}) {
    final accent = _themeAccent;
    final children = <Widget>[];
    for (int i = start; i < end; i++) {
      final tab = _tabs[i];
      final active = i == _selectedTab;
      if (i > start) children.add(SizedBox(width: gap));
      children.add(
        Expanded(
          key: ValueKey('settings_tab_$i'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_selectedTab == i) return;
              HapticFeedback.selectionClick();
              setState(() => _selectedTab = i);
            },
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: active ? accent : _cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: active ? accent : _borderSoft),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.24),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : const [],
              ),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      tab.icon,
                      size: 15.5,
                      color: active ? Colors.white : _inkSecondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      tab.label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: active ? Colors.white : _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Row(children: children);
  }

  /// 二级分段胶囊切换器（固定在滚动区上方，40dp 独立热区 + 6dp 物理间隔，防止边缘误触与串扰）
  Widget _buildSubSegmentBar({
    required List<({String label, IconData icon})> items,
    required int selectedIndex,
    required ValueChanged<int> onChanged,
  }) {
    final accent = _themeAccent;
    final rowChildren = <Widget>[];
    for (int idx = 0; idx < items.length; idx++) {
      final item = items[idx];
      final active = idx == selectedIndex;
      if (idx > 0) {
        rowChildren.add(const SizedBox(width: 6));
      }
      rowChildren.add(
        Expanded(
          key: ValueKey('sub_seg_${items.length}_${idx}_${item.label}'),
          child: Container(
            height: 40,
            decoration: active
                ? BoxDecoration(
                    color: _cardBg,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  )
                : null,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(11),
                splashColor: accent.withValues(alpha: 0.12),
                highlightColor: accent.withValues(alpha: 0.06),
                onTap: () {
                  if (idx == selectedIndex) return;
                  HapticFeedback.selectionClick();
                  onChanged(idx);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.icon,
                            size: 15,
                            color: active ? accent : _inkSecondary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            item.label,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: active ? _inkPrimary : _inkSecondary,
                              fontSize: 12.5,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF1F8),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(children: rowChildren),
    );
  }

  /// 模块 1：曲库音源中心（聚合曲库源 / 自定义音源 / 平台导入，全部功能完整保留）
  Widget _buildMusicSourcesHubTab() {
    return switch (_sourceSubTab) {
      0 => _buildLibrarySourcesTab(),
      1 => _buildCustomAudioSourcesTab(),
      _ => _buildPlatformImportTab(),
    };
  }

  /// 模块 2：主题与外观（全新独立视觉模块：主题色板 + 实时预览 + IP 角色 + 背景/气泡/镜像开关）
  Widget _buildThemeAppearanceTab() {
    final accent = _themeAccent;
    final preset = _settings.themePreset;
    final role = _settings.characterRole;
    final roleAsset = role == IpCharacterRole.girl
        ? 'assets/images/girl_character.png'
        : 'assets/images/boy_character.png';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(title: '主题与视觉外观', subtitle: '主题配色、全局字体、自定义背景与陪伴角色'),
        const SizedBox(height: 10),
        // 顶部实时视觉状态预览卡
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [accent.withValues(alpha: 0.14), Colors.white],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withValues(alpha: 0.30)),
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: accent.withValues(alpha: 0.40),
                    width: 1.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset(
                  roleAsset,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      Icon(Icons.face_rounded, color: accent, size: 28),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '当前主题：${preset.label}',
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _inkPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${role.label} · ${_settings.useCoverAsBackground ? "封面流光背景" : "情绪插画背景"} · ${_settings.enableBubbleAnimation ? "气泡动效已开启" : "静谧无气泡"}',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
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
        ),
        const SizedBox(height: 12),

        // 主题强调色色板选择卡
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.color_lens_outlined, color: accent, size: 19),
                  const SizedBox(width: 8),
                  const Text(
                    '界面主题强调色',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AppThemePreset.values.map((item) {
                  final selected = item == preset;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _settings.themePreset = item;
                      _notifyChanged();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? item.accentColor.withValues(alpha: 0.12)
                            : const Color(0xFFF6FAFD),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? item.accentColor : _borderSoft,
                          width: selected ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: item.accentColor,
                              shape: BoxShape.circle,
                            ),
                            child: selected
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 10,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            item.label,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: selected ? item.accentColor : _inkPrimary,
                              fontSize: 12,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '全局统一主题配色',
                subtitle: '开启后固定使用所选主题色；关闭则随歌曲情绪自动换色',
                value: _settings.globalFixedThemeEnabled,
                onChanged: (v) {
                  _settings.globalFixedThemeEnabled = v;
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 全局自定义字体（支持读取本机任意文件夹 .ttf / .otf / .ttc 字体即时生效）
        _buildCustomGlobalFontCard(accent),
        const SizedBox(height: 12),

        // 自定义界面背景壁纸 & 组件背景纹理（主播放界面 / 底部异型操控岛 / 设置面板）
        _buildCustomVisualSkinsCard(accent),
        const SizedBox(height: 12),

        // 自定义本 App 桌面图标（内置多款桌面图标热切换 + 相册自定义桌面图标）
        _buildCustomAppIconCard(accent),
        const SizedBox(height: 12),

        // 听歌陪伴 IP 角色切换（全设置中心唯一归位入口）
        _buildIpCharacterSwitchCard(),
        const SizedBox(height: 12),

        // 播放页背景、动效与异型岛布局偏好
        _cardWrapper(
          child: Column(
            children: [
              _switchRow(
                title: '使用歌曲封面作为播放界面背景',
                subtitle: '无自定义背景图时自动以歌曲封面渲染柔光背景',
                value: _settings.useCoverAsBackground,
                onChanged: (v) {
                  _settings.useCoverAsBackground = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '启用路径气泡粒子动效',
                subtitle: '播放时升腾流体气泡粒子',
                value: _settings.enableBubbleAnimation,
                onChanged: (v) {
                  _settings.enableBubbleAnimation = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '底部异型岛左右手镜像布局',
                subtitle: '主播放按钮与陪伴角色左右镜像互换',
                value: _settings.isBottomLayoutMirrored,
                onChanged: (v) {
                  _settings.isBottomLayoutMirrored = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '展开律动空间时弹窗询问切换播放',
                subtitle: '关闭后不再弹窗：律动空间歌曲自动续播，其他歌曲需手动点播并同步播放列表',
                value: _settings.sideDrawerPlayPromptEnabled,
                onChanged: (v) {
                  _settings.sideDrawerPlayPromptEnabled = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _buildIdleAutoReleaseControls(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildIdleAutoReleaseControls() {
    final enabled = _settings.idleAutoReleaseEnabled;
    final minutes = _settings.idleAutoReleaseMinutes.clamp(5, 240);
    final action = _settings.idleAutoAction;
    final accent = _themeAccent;
    const durationOptions = <int>[10, 15, 30, 60, 120];
    final subtitle = enabled
        ? (action == IdleAutoAction.exitApp
              ? '已开启：停止播放 $minutes 分钟后自动释放后台并退出 App'
              : '已开启：停止播放 $minutes 分钟后自动移除通知并释放后台服务（省电不丢进度）')
        : '关闭时暂停后媒体通知与后台服务保持常驻；开启后可按设定时长自动释放';
    return Column(
      key: const ValueKey('settings_idle_auto_release_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '长时间未播放自动退出 / 释放后台',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: _inkSecondary,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                key: const ValueKey('settings_idle_auto_release_switch'),
                value: enabled,
                activeThumbColor: accent,
                activeTrackColor: accent.withValues(alpha: 0.35),
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  _settings.idleAutoReleaseEnabled = v;
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        if (enabled) ...[
          const SizedBox(height: 8),
          const Text(
            '触发动作',
            style: TextStyle(
              color: _inkSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final opt in IdleAutoAction.values)
                GestureDetector(
                  key: ValueKey('settings_idle_action_${opt.name}'),
                  onTap: () {
                    if (_settings.idleAutoAction == opt) return;
                    HapticFeedback.selectionClick();
                    _settings.idleAutoAction = opt;
                    _notifyChanged();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: action == opt
                          ? accent.withValues(alpha: 0.14)
                          : _bgSurface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: action == opt ? accent : _borderSoft,
                      ),
                    ),
                    child: Text(
                      opt.label,
                      style: TextStyle(
                        color: action == opt ? accent : _inkSecondary,
                        fontSize: 12,
                        fontWeight: action == opt
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '空闲等待时长',
            style: TextStyle(
              color: _inkSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in durationOptions)
                GestureDetector(
                  key: ValueKey('settings_idle_minutes_$m'),
                  onTap: () {
                    if (_settings.idleAutoReleaseMinutes == m) return;
                    HapticFeedback.selectionClick();
                    _settings.idleAutoReleaseMinutes = m;
                    _notifyChanged();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: minutes == m ? accent : _bgSurface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: minutes == m ? accent : _borderSoft,
                      ),
                    ),
                    child: Text(
                      m >= 60 ? '${m ~/ 60}小时' : '$m分钟',
                      style: TextStyle(
                        color: minutes == m ? Colors.white : _inkSecondary,
                        fontSize: 12,
                        fontWeight: minutes == m
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }

  /// 模块 6：反馈与版本更新中心（合并原「反馈需求」与「更新推送」，并展示作者、GitHub 仓库与开源声明）
  Widget _buildFeedbackAndUpdateHubTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_serviceSubTab == 0)
          GiteeFeedbackTab(
            settings: _settings,
            currentSong: widget.currentSong,
            onSettingsChanged: _notifyChanged,
          )
        else
          GiteeUpdateTab(
            settings: _settings,
            onSettingsChanged: _notifyChanged,
          ),
        const SizedBox(height: 12),
        OpenSourceAboutCard(accentColor: _themeAccent),
      ],
    );
  }

  // ===========================================================================
  // 模块 1：自定义歌曲曲库源（公网 IP/域名 + 局域网 NAS + 本地路径）
  // ===========================================================================
  Widget _buildLibrarySourcesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '自定义曲库库源',
          subtitle: '本地目录 · 局域网 NAS · 公网服务器',
          trailing: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _accentGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => _openSourceEditorDialog(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text(
              '添加源',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_scanBannerText != null) ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _scanBannerSuccess
                  ? _accentGreen.withValues(alpha: 0.12)
                  : const Color(0xFFEF4444).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _scanBannerSuccess
                    ? _accentGreen.withValues(alpha: 0.4)
                    : const Color(0xFFEF4444).withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _scanBannerSuccess
                      ? Icons.check_circle_outline_rounded
                      : Icons.error_outline_rounded,
                  size: 18,
                  color: _scanBannerSuccess
                      ? _accentGreen
                      : const Color(0xFFEF4444),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _scanBannerText!,
                    style: TextStyle(
                      color: _scanBannerSuccess
                          ? _inkPrimary
                          : const Color(0xFFB91C1C),
                      fontSize: 12,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        ..._settings.librarySources.map(_buildLibrarySourceCard),
      ],
    );
  }

  Widget _buildIpCharacterSwitchCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.face_retouching_natural_rounded,
                color: _accentGreen,
                size: 20,
              ),
              SizedBox(width: 8),
              Text(
                '听歌陪伴 IP 角色切换',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: IpCharacterRole.values.map((role) {
              final selected = _settings.characterRole == role;
              final asset = role == IpCharacterRole.girl
                  ? 'assets/images/girl_character.png'
                  : 'assets/images/boy_character.png';
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: role == IpCharacterRole.boy ? 6 : 0,
                    left: role == IpCharacterRole.girl ? 6 : 0,
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _settings.characterRole = role;
                      _notifyChanged();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? _accentGreen.withValues(alpha: 0.10)
                            : const Color(0xFFF6FAFD),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected ? _accentGreen : _borderSoft,
                          width: selected ? 1.6 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 42,
                            height: 52,
                            child: Image.asset(asset, fit: BoxFit.contain),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        role.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: selected
                                              ? _accentGreen
                                              : _inkPrimary,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (selected) ...[
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.check_circle_rounded,
                                        color: _accentGreen,
                                        size: 15,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  role.subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _inkSecondary,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  String? _visualFeedbackBanner;

  Future<void> _pickAndApplyCustomFont() async {
    final picked = await _showVisualFilePickerDialog(
      title: '选择本地字体文件 (.ttf / .otf / .ttc)',
      kind: 'font',
      initialDir: '/storage/emulated/0/Download',
      extensions: VisualCustomizationService.supportedFontExtensions,
    );
    if (picked == null || !mounted) return;
    final res = await VisualCustomizationService.applyGlobalFontFromFile(
      picked.path,
    );
    if (!mounted) return;
    if (res.ok) {
      _settings.customFontFilePath = picked.path;
      _settings.customFontDisplayName = picked.name;
      setState(() => _visualFeedbackBanner = '已启用字体「${picked.name}」');
      _notifyChanged();
    } else {
      setState(() => _visualFeedbackBanner = res.message);
    }
  }

  Future<void> _resetCustomFont() async {
    await VisualCustomizationService.applyGlobalFontFromFile('');
    _settings.customFontFilePath = '';
    _settings.customFontDisplayName = '';
    setState(() => _visualFeedbackBanner = '已恢复系统默认字体');
    _notifyChanged();
  }

  Future<({String name, String path})?> _showVisualFilePickerDialog({
    required String title,
    required String kind,
    required String initialDir,
    required List<String> extensions,
  }) async {
    String currentDir = initialDir;
    List<LocalVisualFileEntry> files = const [];
    bool loading = true;
    bool initialized = false;
    String? err;

    Future<void> scanDir(String dir, StateSetter setDialogState) async {
      setDialogState(() {
        currentDir = dir;
        loading = true;
        err = null;
      });
      final list = await VisualCustomizationService.listFilesInDirectory(
        dir,
        fontsOnly: kind == 'font',
      );
      if (!mounted) return;
      setDialogState(() {
        files = list;
        loading = false;
      });
    }

    return showDialog<({String name, String path})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (!initialized) {
            initialized = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              scanDir(currentDir, setDialogState);
            });
          }
          return Theme(
            data: kLightDialogTheme,
            child: AlertDialog(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: Text(
                title,
                style: const TextStyle(
                  color: _inkPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: _themeAccent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: () async {
                          final picked = await VisualCustomizationService
                              .pickVisualAssetWithSystemPicker(kind: kind);
                          if (!ctx.mounted) return;
                          if (picked.cancelled) return;
                          if (picked.ok &&
                              picked.savedPath != null &&
                              picked.savedPath!.isNotEmpty) {
                            Navigator.of(ctx).pop((
                              name: picked.fileName ??
                                  picked.savedPath!.split('/').last,
                              path: picked.savedPath!,
                            ));
                          } else {
                            setDialogState(
                              () => err = picked.error ?? '未能读取所选文件',
                            );
                          }
                        },
                        icon: Icon(
                          kind == 'font'
                              ? Icons.font_download_rounded
                              : Icons.photo_library_rounded,
                          size: 18,
                        ),
                        label: Text(
                          kind == 'font' ? '从系统文件夹选择字体' : '从系统相册 / 文件夹选择图片',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              currentDir,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _inkSecondary,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: _themeAccent,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () async {
                              final pickedPath =
                                  await LocalDirectoryPickerDialog.show(
                                    ctx,
                                    initialPath: currentDir,
                                    title: '浏览本地文件夹（点文件可直接选中）',
                                    customFileExtensions: extensions,
                                  );
                              if (pickedPath == null ||
                                  pickedPath.isEmpty ||
                                  !ctx.mounted) {
                                return;
                              }
                              final isFile = kind == 'font'
                                  ? VisualCustomizationService.isFontFileName(
                                      pickedPath,
                                    )
                                  : VisualCustomizationService.isImageFileName(
                                      pickedPath,
                                    );
                              if (isFile) {
                                Navigator.of(ctx).pop((
                                  name: pickedPath.split('/').last,
                                  path: pickedPath,
                                ));
                              } else {
                                await scanDir(pickedPath, setDialogState);
                              }
                            },
                            icon: const Icon(
                              Icons.drive_folder_upload_rounded,
                              size: 16,
                            ),
                            label: const Text(
                              '浏览文件夹',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        constraints: const BoxConstraints(
                          minHeight: 72,
                          maxHeight: 190,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F9FC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _borderSoft),
                        ),
                        child: loading
                            ? Center(
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: _themeAccent,
                                  ),
                                ),
                              )
                            : files.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(
                                        '当前目录未找到${kind == 'font' ? '字体 (.ttf/.otf/.ttc)' : '图片'}，可点「浏览文件夹」切换目录',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: _inkSecondary,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    shrinkWrap: true,
                                    itemCount: files.length,
                                    separatorBuilder: (_, _) => const Divider(
                                      height: 1,
                                      color: _borderSoft,
                                    ),
                                    itemBuilder: (_, idx) {
                                      final f = files[idx];
                                      final sizeLabel =
                                          f.sizeBytes >= 1024 * 1024
                                              ? '${(f.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
                                              : '${(f.sizeBytes / 1024).toStringAsFixed(0)} KB';
                                      return ListTile(
                                        dense: true,
                                        visualDensity: VisualDensity.compact,
                                        leading: Icon(
                                          kind == 'font'
                                              ? Icons.font_download_rounded
                                              : Icons.image_rounded,
                                          color: _themeAccent,
                                          size: 20,
                                        ),
                                        title: Text(
                                          f.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: _inkPrimary,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        subtitle: Text(
                                          sizeLabel,
                                          style: const TextStyle(
                                            color: _inkSecondary,
                                            fontSize: 10.5,
                                          ),
                                        ),
                                        onTap: () => Navigator.of(ctx).pop((
                                          name: f.name,
                                          path: f.path,
                                        )),
                                      );
                                    },
                                  ),
                      ),
                      if (err != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          err!,
                          style: const TextStyle(
                            color: Color(0xFFB91C1C),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text(
                    '取消',
                    style: TextStyle(color: _inkSecondary),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCustomGlobalFontCard(Color accent) {
    final hasFont = _settings.customFontFilePath.trim().isNotEmpty;
    final fontLabel = hasFont
        ? (_settings.customFontDisplayName.trim().isNotEmpty
              ? _settings.customFontDisplayName
              : _settings.customFontFilePath.split('/').last)
        : '系统默认字体';

    return _cardWrapper(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.font_download_outlined, color: accent, size: 19),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '全局自定义字体',
                  style: TextStyle(
                    color: _inkPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (hasFont)
                TextButton(
                  key: const ValueKey('reset_custom_font_btn'),
                  style: TextButton.styleFrom(
                    foregroundColor: _inkSecondary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _resetCustomFont,
                  child: const Text('恢复默认', style: TextStyle(fontSize: 12)),
                ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                key: const ValueKey('pick_custom_font_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent.withValues(alpha: 0.14),
                  foregroundColor: accent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                onPressed: _pickAndApplyCustomFont,
                icon: const Icon(Icons.folder_open_rounded, size: 15),
                label: const Text(
                  '本地字体',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF6FAFD),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _borderSoft),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前字体：$fontLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: hasFont ? accent : _inkPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  '享乐 XiangYue · 24bit/192kHz 母带无损与歌词预览 AaBb 0123',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _inkSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          if (_visualFeedbackBanner != null) ...[
            const SizedBox(height: 6),
            Text(
              _visualFeedbackBanner!,
              style: TextStyle(
                color: accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCustomVisualSkinsCard(Color accent) {
    final hasPlayerBg = _settings.customPlayerBgImagePath.trim().isNotEmpty;
    final hasCompBg = _settings.customComponentBgImagePath.trim().isNotEmpty;
    final hasSheetBg = _settings.customSettingsBgImagePath.trim().isNotEmpty;

    Widget skinRow({
      required String keyId,
      required IconData icon,
      required String title,
      required String currentPath,
      required ValueChanged<String> onSelected,
      required VoidCallback onClear,
    }) {
      final active = currentPath.trim().isNotEmpty;
      final fileName = active ? currentPath.replaceAll('\\', '/').split('/').last : '默认外观';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: active ? accent.withValues(alpha: 0.5) : _borderSoft,
                ),
              ),
              child: (!kIsWeb && active)
                  ? Image.file(
                      File(currentPath.trim()),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          Icon(icon, color: accent, size: 19),
                    )
                  : Icon(icon, color: accent, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: _inkPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? accent : _inkSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            if (active)
              IconButton(
                tooltip: '清除背景图',
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                padding: EdgeInsets.zero,
                onPressed: onClear,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 17,
                  color: _inkSecondary,
                ),
              ),
            OutlinedButton(
              key: ValueKey('pick_skin_$keyId'),
              style: OutlinedButton.styleFrom(
                foregroundColor: accent,
                side: BorderSide(color: accent.withValues(alpha: 0.45)),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                final picked = await _showVisualFilePickerDialog(
                  title: '选择$title图片',
                  kind: 'image',
                  initialDir: '/storage/emulated/0/Pictures',
                  extensions:
                      VisualCustomizationService.supportedImageExtensions,
                );
                if (picked != null && mounted) {
                  onSelected(picked.path);
                  _notifyChanged();
                }
              },
              child: Text(
                active ? '更换' : '选图',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return _cardWrapper(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.wallpaper_rounded, color: accent, size: 19),
              const SizedBox(width: 8),
              const Text(
                '自定义界面与组件背景图片',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          skinRow(
            keyId: 'player_bg',
            icon: Icons.panorama_rounded,
            title: '播放主界面背景壁纸',
            currentPath: _settings.customPlayerBgImagePath,
            onSelected: (p) => _settings.customPlayerBgImagePath = p,
            onClear: () {
              _settings.customPlayerBgImagePath = '';
              _notifyChanged();
            },
          ),
          if (hasPlayerBg) ...[
            Row(
              children: [
                const Text(
                  '壁纸柔焦模糊',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: _settings.customPlayerBgBlur.clamp(0.0, 16.0),
                    min: 0.0,
                    max: 16.0,
                    activeColor: accent,
                    onChanged: (v) {
                      _settings.customPlayerBgBlur = v;
                      _notifyChanged();
                    },
                  ),
                ),
                Text(
                  _settings.customPlayerBgBlur.toStringAsFixed(1),
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                const Text(
                  '壁纸暗化对比',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: _settings.customPlayerBgDim.clamp(0.0, 0.65),
                    min: 0.0,
                    max: 0.65,
                    activeColor: accent,
                    onChanged: (v) {
                      _settings.customPlayerBgDim = v;
                      _notifyChanged();
                    },
                  ),
                ),
                Text(
                  '${(_settings.customPlayerBgDim * 100).round()}%',
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
          const Divider(height: 10, color: _borderSoft),
          skinRow(
            keyId: 'island_bg',
            icon: Icons.widgets_rounded,
            title: '底部异型操控岛 / 角色区组件纹理',
            currentPath: _settings.customComponentBgImagePath,
            onSelected: (p) => _settings.customComponentBgImagePath = p,
            onClear: () {
              _settings.customComponentBgImagePath = '';
              _notifyChanged();
            },
          ),
          if (hasCompBg)
            Row(
              children: [
                const Text(
                  '组件纹理透明度',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: _settings.customComponentBgOpacity.clamp(0.08, 0.85),
                    min: 0.08,
                    max: 0.85,
                    activeColor: accent,
                    onChanged: (v) {
                      _settings.customComponentBgOpacity = v;
                      _notifyChanged();
                    },
                  ),
                ),
                Text(
                  '${(_settings.customComponentBgOpacity * 100).round()}%',
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          const Divider(height: 10, color: _borderSoft),
          skinRow(
            keyId: 'settings_bg',
            icon: Icons.dashboard_customize_rounded,
            title: '设置中心面板背景图片',
            currentPath: _settings.customSettingsBgImagePath,
            onSelected: (p) => _settings.customSettingsBgImagePath = p,
            onClear: () {
              _settings.customSettingsBgImagePath = '';
              _notifyChanged();
            },
          ),
          if (hasSheetBg)
            Row(
              children: [
                const Text(
                  '面板背景透明度',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: _settings.customSettingsBgOpacity.clamp(0.06, 0.55),
                    min: 0.06,
                    max: 0.55,
                    activeColor: accent,
                    onChanged: (v) {
                      _settings.customSettingsBgOpacity = v;
                      _notifyChanged();
                    },
                  ),
                ),
                Text(
                  '${(_settings.customSettingsBgOpacity * 100).round()}%',
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCustomAppIconCard(Color accent) {
    final activePresetId = _settings.appIconPresetId;
    final hasCustomIcon = _settings.customAppIconImagePath.trim().isNotEmpty;
    final customFileName = hasCustomIcon
        ? _settings.customAppIconImagePath.replaceAll('\\', '/').split('/').last
        : '未选择自定义图片';

    return _cardWrapper(
      key: const ValueKey('settings_custom_app_icon_card'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.apps_rounded, color: accent, size: 19),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '自定义本 App 桌面图标',
                  style: TextStyle(
                    color: _inkPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (activePresetId != 'default')
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () async {
                    final res = await VisualCustomizationService.setAppLauncherIcon(
                      'default',
                    );
                    if (!mounted) return;
                    if (res.ok) {
                      _settings.appIconPresetId = 'default';
                      _notifyChanged();
                    }
                    setState(() => _visualFeedbackBanner = res.message);
                  },
                  child: const Text(
                    '恢复默认',
                    style: TextStyle(fontSize: 11.5, color: _inkSecondary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '点击内置风格可直接原地替换桌面主图标；下方也可从相册选图创建桌面快捷方式。',
            style: TextStyle(color: _inkSecondary, fontSize: 11.5, height: 1.35),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: VisualCustomizationService.appIconPresets.map((preset) {
              final selected = activePresetId == preset.id;
              return InkWell(
                key: ValueKey('app_icon_preset_${preset.id}'),
                borderRadius: BorderRadius.circular(14),
                onTap: () async {
                  HapticFeedback.selectionClick();
                  final res = await VisualCustomizationService.setAppLauncherIcon(
                    preset.id,
                  );
                  if (!mounted) return;
                  if (res.ok) {
                    _settings.appIconPresetId = preset.id;
                    _notifyChanged();
                  }
                  setState(() => _visualFeedbackBanner = res.message);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 96,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  decoration: BoxDecoration(
                    color: selected
                        ? accent.withValues(alpha: 0.10)
                        : const Color(0xFFF6FAFD),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected ? accent : _borderSoft,
                      width: selected ? 1.6 : 1.0,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: preset.bgColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? accent
                                : preset.accentColor.withValues(alpha: 0.40),
                            width: selected ? 1.5 : 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.12),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Image.asset(
                          preset.previewAssetPath,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.music_note_rounded,
                            color: preset.accentColor,
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              preset.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected ? accent : _inkPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (selected) ...[
                            const SizedBox(width: 2),
                            Icon(Icons.check_circle_rounded, size: 12, color: accent),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          const Divider(height: 10, color: _borderSoft),
          Row(
            children: [
              Container(
                key: const ValueKey('app_icon_custom_thumbnail'),
                width: 44,
                height: 44,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: hasCustomIcon
                        ? accent.withValues(alpha: 0.55)
                        : _borderSoft,
                    width: hasCustomIcon ? 1.4 : 1.0,
                  ),
                ),
                child: hasCustomIcon && !kIsWeb
                    ? Image.file(
                        File(_settings.customAppIconImagePath.trim()),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.broken_image_outlined,
                          color: accent,
                          size: 20,
                        ),
                      )
                    : Icon(
                        Icons.add_photo_alternate_rounded,
                        color: accent,
                        size: 20,
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '相册图片创建桌面快捷方式',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasCustomIcon
                          ? customFileName
                          : '在桌面新增自定义图片入口（需系统开启快捷方式权限）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasCustomIcon ? accent : _inkSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasCustomIcon)
                IconButton(
                  tooltip: '清除已选快捷方式图片',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(30, 30),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () {
                    _settings.customAppIconImagePath = '';
                    _notifyChanged();
                  },
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: _inkSecondary,
                  ),
                ),
              OutlinedButton(
                key: const ValueKey('app_icon_pick_custom_image_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.45)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () async {
                  final picked = await _showVisualFilePickerDialog(
                    title: '选择桌面快捷方式图片',
                    kind: 'image',
                    initialDir: '/storage/emulated/0/Pictures',
                    extensions:
                        VisualCustomizationService.supportedImageExtensions,
                  );
                  if (picked != null && mounted) {
                    _settings.customAppIconImagePath = picked.path;
                    _notifyChanged();
                  }
                },
                child: Text(
                  hasCustomIcon ? '换图' : '选图',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    key: const ValueKey('app_icon_custom_label_input'),
                    controller: _customShortcutLabelCtrl,
                    maxLength: 12,
                    style: const TextStyle(
                      color: _inkPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      counterText: '',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      prefixIcon: const Icon(
                        Icons.edit_outlined,
                        size: 15,
                        color: _inkSecondary,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      hintText: '快捷方式名称（默认：享乐）',
                      hintStyle: const TextStyle(
                        color: _inkSecondary,
                        fontSize: 11.5,
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF6FAFD),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: _borderSoft),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: accent, width: 1.2),
                      ),
                    ),
                    onChanged: (value) {
                      final trimmed = value.trim();
                      _settings.customAppIconLabel =
                          trimmed.isEmpty ? '享乐' : trimmed;
                      widget.onSettingsChanged();
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const ValueKey('app_icon_open_permission_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _inkPrimary,
                  side: const BorderSide(color: _borderSoft),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () async {
                  final res = await VisualCustomizationService
                      .openAppPermissionSettings();
                  if (!mounted) return;
                  setState(() => _visualFeedbackBanner = res.message);
                },
                icon: Icon(
                  Icons.admin_panel_settings_outlined,
                  size: 15,
                  color: accent,
                ),
                label: const Text(
                  '权限设置',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (hasCustomIcon) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('app_icon_pin_custom_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                onPressed: () async {
                  final inputLabel = _customShortcutLabelCtrl.text.trim();
                  final finalLabel = inputLabel.isEmpty ? '享乐' : inputLabel;
                  _settings.customAppIconLabel = finalLabel;
                  widget.onSettingsChanged();
                  final res =
                      await VisualCustomizationService.pinCustomAppIconShortcut(
                        imagePath: _settings.customAppIconImagePath,
                        label: finalLabel,
                      );
                  if (!mounted) return;
                  setState(() => _visualFeedbackBanner = res.message);
                },
                icon: const Icon(Icons.add_to_home_screen_rounded, size: 16),
                label: const Text(
                  '创建桌面快捷方式',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
          if (_visualFeedbackBanner != null) ...[
            const SizedBox(height: 6),
            Text(
              _visualFeedbackBanner!,
              style: TextStyle(
                color: accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLibrarySourceCard(LibrarySource src) {
    final typeColor = switch (src.type) {
      LibrarySourceType.publicServer => const Color(0xFF2563EB),
      LibrarySourceType.lanNas => const Color(0xFF0D9488),
      LibrarySourceType.localPath => const Color(0xFF00B834),
    };

    final statusColor = switch (src.status) {
      SourceConnectionStatus.connected => _accentGreen,
      SourceConnectionStatus.checking => const Color(0xFFF59E0B),
      SourceConnectionStatus.error => const Color(0xFFEF4444),
      SourceConnectionStatus.idle => _inkSecondary,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: src.enabled
              ? _accentGreen.withValues(alpha: 0.45)
              : _borderSoft,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: typeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${src.type.label} · ${src.protocol}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: typeColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (_settings.isLibraryKeySelected('src:${src.id}'))
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _accentGreen.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    '当前使用',
                    style: TextStyle(
                      color: _accentGreen,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              Switch(
                value: _settings.isLibraryKeySelected('src:${src.id}'),
                activeThumbColor: _accentGreen,
                onChanged: (v) {
                  if (v) {
                    src.enabled = true;
                    widget.onSwitchActiveLibrary?.call('src:${src.id}');
                  } else {
                    src.enabled = false;
                  }
                  _notifyChanged();
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            src.name,
            style: const TextStyle(
              color: _inkPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            src.displayEndpoint,
            style: const TextStyle(color: _inkSecondary, fontSize: 12),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(Icons.circle, size: 8, color: statusColor),
              const SizedBox(width: 5),
              Text(
                src.status == SourceConnectionStatus.connected &&
                        src.latencyMs != null
                    ? '${src.status.label} · ${src.latencyMs}ms · ${src.trackCount} 首'
                    : '${src.status.label}${src.trackCount > 0 ? ' · ${src.trackCount} 首' : ''}',
                style: TextStyle(
                  color: statusColor,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: _accentGreen,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _openSourceEditorDialog(existing: src),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: const Text(
                  '编辑',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: _inkPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: src.status == SourceConnectionStatus.checking
                    ? null
                    : () => _testLibrarySource(src),
                icon: src.status == SourceConnectionStatus.checking
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: _accentGreen,
                        ),
                      )
                    : const Icon(Icons.radar_rounded, size: 15),
                label: Text(
                  src.status == SourceConnectionStatus.checking
                      ? '扫描中...'
                      : (src.type == LibrarySourceType.localPath
                            ? '扫描曲目'
                            : '扫描曲库'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_settings.librarySources.length > 1)
                IconButton(
                  tooltip: '删除此库源',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: () {
                    _settings.librarySources.removeWhere((e) => e.id == src.id);
                    _notifyChanged();
                  },
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: _inkSecondary,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _testLibrarySource(LibrarySource src) async {
    src.status = SourceConnectionStatus.checking;
    _scanBannerText = '正在连接并扫描「${src.name}」曲库，请稍候...';
    _scanBannerSuccess = true;
    _notifyChanged();

    final result = await LibraryScannerService.scanSource(src);
    if (!mounted) return;

    src.status = result.success
        ? SourceConnectionStatus.connected
        : SourceConnectionStatus.error;
    src.latencyMs = result.latencyMs;
    if (result.success) {
      src.enabled = true;
      src.trackCount = result.songs.length;
    }
    _scanBannerText = '${src.name}：${result.message}';
    _scanBannerSuccess = result.success;
    _notifyChanged();

    if (result.success) {
      widget.onSourceSongsScanned?.call(src, result.songs, result.message);
    }
  }

  Future<void> _openSourceEditorDialog({LibrarySource? existing}) async {
    final isEdit = existing != null;
    LibrarySourceType selectedType =
        existing?.type ?? LibrarySourceType.publicServer;
    String protocol = existing?.protocol ?? 'WebDAV';
    bool useTls = existing?.useTls ?? true;
    bool scanSubfolders = existing?.scanSubfolders ?? true;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final hostCtrl = TextEditingController(text: existing?.hostOrPath ?? '');
    final portCtrl = TextEditingController(
      text:
          existing?.port?.toString() ??
          (selectedType == LibrarySourceType.lanNas ? '445' : '443'),
    );
    final pathCtrl = TextEditingController(
      text: existing?.remotePath ?? '/music',
    );
    final userCtrl = TextEditingController(text: existing?.username ?? '');
    final passCtrl = TextEditingController(
      text: existing?.passwordOrToken ?? '',
    );

    bool isScanningLan = false;
    LanScanResult? lanScanResult;
    bool isTestingConn = false;
    ConnectionTestResult? connTestResult;

    List<String> protocolsFor(LibrarySourceType t) => switch (t) {
      LibrarySourceType.publicServer => [
        'WebDAV',
        'Navidrome / Subsonic',
        'Jellyfin',
        'Emby',
        'OpenAPI HTTP',
      ],
      LibrarySourceType.lanNas => ['SMB3', 'SMB2', 'WebDAV', 'NFS', 'DLNA'],
      LibrarySourceType.localPath => ['Local FS'],
    };

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final protocols = protocolsFor(selectedType);
            if (!protocols.contains(protocol)) {
              protocol = protocols.first;
            }

            Future<void> runLanScan() async {
              setDialogState(() {
                isScanningLan = true;
                lanScanResult = null;
              });
              final res = await LanNetworkHelper.scanLanDevices();
              if (!ctx.mounted) return;
              setDialogState(() {
                isScanningLan = false;
                lanScanResult = res;
              });
            }

            Future<void> runConnectionTest() async {
              final defaultPort = selectedType == LibrarySourceType.lanNas
                  ? 445
                  : (useTls ? 443 : 80);
              final port = int.tryParse(portCtrl.text.trim()) ?? defaultPort;
              setDialogState(() {
                isTestingConn = true;
                connTestResult = null;
              });
              final res = await LanNetworkHelper.testConnection(
                host: hostCtrl.text.trim(),
                port: port,
              );
              if (!ctx.mounted) return;
              setDialogState(() {
                isTestingConn = false;
                connTestResult = res;
              });
            }

            return Theme(
              data: kLightDialogTheme,
              child: AlertDialog(
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                title: Text(
                  isEdit ? '编辑曲库源配置' : '添加自定义曲库源',
                  style: const TextStyle(
                    color: _inkPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                content: SizedBox(
                  width: 360,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: LibrarySourceType.values.map((t) {
                            final active = t == selectedType;
                            return ChoiceChip(
                              label: Text(t.label),
                              selected: active,
                              backgroundColor: const Color(0xFFF0F5FA),
                              selectedColor: _accentGreen.withValues(
                                alpha: 0.15,
                              ),
                              checkmarkColor: _accentGreen,
                              side: BorderSide(
                                color: active
                                    ? _accentGreen
                                    : const Color(0xFFD5E3F0),
                              ),
                              labelStyle: TextStyle(
                                color: active ? _accentGreen : _inkPrimary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                              onSelected: (_) {
                                setDialogState(() {
                                  selectedType = t;
                                  protocol = protocolsFor(t).first;
                                  connTestResult = null;
                                  lanScanResult = null;
                                  if (t == LibrarySourceType.publicServer) {
                                    if (portCtrl.text.trim().isEmpty ||
                                        portCtrl.text == '445') {
                                      portCtrl.text = '443';
                                    }
                                    if (pathCtrl.text.trim().isEmpty) {
                                      pathCtrl.text = '/webdav/music';
                                    }
                                  } else if (t == LibrarySourceType.lanNas) {
                                    if (portCtrl.text.trim().isEmpty ||
                                        portCtrl.text == '443') {
                                      portCtrl.text = '445';
                                    }
                                    if (pathCtrl.text.trim().isEmpty) {
                                      pathCtrl.text = '/Music/HiRes';
                                    }
                                  } else {
                                    if (hostCtrl.text.trim().isEmpty) {
                                      hostCtrl.text =
                                          '/storage/emulated/0/Music';
                                    }
                                    pathCtrl.text = '/storage/emulated/0/Music';
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 12),
                        _dialogTextField(
                          controller: nameCtrl,
                          label: '库源名称',
                          hint: selectedType == LibrarySourceType.publicServer
                              ? '例如：我的阿里云音乐服'
                              : selectedType == LibrarySourceType.lanNas
                              ? '例如：客厅极空间 / 群晖 NAS'
                              : '例如：TF 卡无损曲库',
                        ),
                        if (selectedType != LibrarySourceType.localPath) ...[
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            initialValue: protocol,
                            decoration: _fieldDecoration('连接协议规范'),
                            dropdownColor: Colors.white,
                            style: const TextStyle(
                              color: _inkPrimary,
                              fontSize: 13,
                            ),
                            items: protocols
                                .map(
                                  (p) => DropdownMenuItem(
                                    value: p,
                                    child: Text(p),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setDialogState(() => protocol = v);
                            },
                          ),
                        ],
                        const SizedBox(height: 10),
                        if (selectedType == LibrarySourceType.localPath) ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: _dialogTextField(
                                  controller: hostCtrl,
                                  label: '本地歌曲目录路径',
                                  hint: '/storage/emulated/0/Music',
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: _accentGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () async {
                                  final picked =
                                      await LocalDirectoryPickerDialog.show(
                                        ctx,
                                        initialPath:
                                            hostCtrl.text.trim().isEmpty
                                            ? '/storage/emulated/0/Music'
                                            : hostCtrl.text.trim(),
                                        title: '选择本地歌曲目录',
                                      );
                                  if (picked != null) {
                                    setDialogState(() {
                                      hostCtrl.text = picked;
                                    });
                                  }
                                },
                                icon: const Icon(
                                  Icons.folder_open_rounded,
                                  size: 16,
                                ),
                                label: const Text(
                                  '浏览',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                        ] else if (selectedType ==
                            LibrarySourceType.lanNas) ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: _dialogTextField(
                                  controller: hostCtrl,
                                  label: '局域网 NAS IP / 主机名',
                                  hint: '例如：192.168.5.10',
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: _accentGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: isScanningLan ? null : runLanScan,
                                icon: isScanningLan
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.radar_rounded, size: 16),
                                label: Text(
                                  isScanningLan ? '扫描中' : '扫描',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                          if (lanScanResult != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF4F9FD),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _borderSoft),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '局域网网段：${lanScanResult!.subnetLabel}',
                                    style: const TextStyle(
                                      color: _inkPrimary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (lanScanResult!.notice != null) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      lanScanResult!.notice!,
                                      style: const TextStyle(
                                        color: _inkSecondary,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                  if (lanScanResult!.devices.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    ...lanScanResult!.devices.map((dev) {
                                      final isPicked =
                                          hostCtrl.text.trim() == dev.ip;
                                      return InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          setDialogState(() {
                                            hostCtrl.text = dev.ip;
                                            portCtrl.text = dev.port.toString();
                                            if (protocols.contains(
                                              dev.protocol,
                                            )) {
                                              protocol = dev.protocol;
                                            }
                                            connTestResult = null;
                                          });
                                        },
                                        child: Container(
                                          margin: const EdgeInsets.only(top: 4),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isPicked
                                                ? _accentGreen.withValues(
                                                    alpha: 0.14,
                                                  )
                                                : Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            border: Border.all(
                                              color: isPicked
                                                  ? _accentGreen
                                                  : _borderSoft,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                isPicked
                                                    ? Icons.check_circle_rounded
                                                    : Icons.dns_outlined,
                                                size: 15,
                                                color: isPicked
                                                    ? _accentGreen
                                                    : _inkSecondary,
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  '${dev.ip} · ${dev.protocol}:${dev.port}',
                                                  style: TextStyle(
                                                    color: isPicked
                                                        ? _accentGreen
                                                        : _inkPrimary,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                '${dev.latencyMs}ms',
                                                style: const TextStyle(
                                                  color: _accentGreen,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ] else ...[
                          _dialogTextField(
                            controller: hostCtrl,
                            label: '公网 IP 或域名',
                            hint: '例如：music.mydomain.com 或 47.100.x.x',
                          ),
                        ],
                        if (selectedType != LibrarySourceType.localPath) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: _dialogTextField(
                                  controller: portCtrl,
                                  label: '端口',
                                  hint: '443',
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 3,
                                child: _dialogTextField(
                                  controller: pathCtrl,
                                  label:
                                      selectedType == LibrarySourceType.lanNas
                                      ? '共享目录'
                                      : '远程路径',
                                  hint: '/music',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _dialogTextField(
                            controller: userCtrl,
                            label: '账号 / 用户名（可选）',
                            hint: 'admin',
                          ),
                          const SizedBox(height: 10),
                          _dialogTextField(
                            controller: passCtrl,
                            label: '密码 / Access Token',
                            hint: '••••••••',
                            obscureText: true,
                          ),
                          if (selectedType == LibrarySourceType.publicServer)
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              activeThumbColor: _accentGreen,
                              title: const Text(
                                '启用 HTTPS / TLS 安全传输',
                                style: TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 13,
                                ),
                              ),
                              value: useTls,
                              onChanged: (v) =>
                                  setDialogState(() => useTls = v),
                            ),
                          const SizedBox(height: 8),
                          // 局域网与远程服务配置编辑页内嵌「测试连接」按钮与实时结果
                          Row(
                            children: [
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _accentGreen,
                                  side: const BorderSide(color: _accentGreen),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: isTestingConn
                                    ? null
                                    : runConnectionTest,
                                icon: isTestingConn
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: _accentGreen,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.network_check_rounded,
                                        size: 16,
                                      ),
                                label: Text(
                                  isTestingConn ? '测试中...' : '测试连接',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (connTestResult != null)
                                Expanded(
                                  child: Text(
                                    connTestResult!.message,
                                    style: TextStyle(
                                      color: connTestResult!.success
                                          ? _accentGreen
                                          : const Color(0xFFEF4444),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ] else ...[
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            activeThumbColor: _accentGreen,
                            title: const Text(
                              '递归扫描子文件夹内无损曲目',
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 13,
                              ),
                            ),
                            value: scanSubfolders,
                            onChanged: (v) =>
                                setDialogState(() => scanSubfolders = v),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text(
                      '取消',
                      style: TextStyle(color: _inkSecondary),
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _accentGreen,
                    ),
                    onPressed: () {
                      final host = hostCtrl.text.trim();
                      if (host.isEmpty) return;
                      final title = nameCtrl.text.trim().isEmpty
                          ? '${selectedType.label} ($host)'
                          : nameCtrl.text.trim();
                      final updated = LibrarySource(
                        id:
                            existing?.id ??
                            'src_${DateTime.now().millisecondsSinceEpoch}',
                        name: title,
                        type: selectedType,
                        protocol: protocol,
                        hostOrPath: host,
                        port: selectedType == LibrarySourceType.localPath
                            ? null
                            : int.tryParse(portCtrl.text.trim()),
                        remotePath: pathCtrl.text.trim().isEmpty
                            ? '/'
                            : pathCtrl.text.trim(),
                        username: userCtrl.text.trim(),
                        passwordOrToken: passCtrl.text.trim(),
                        useTls: useTls,
                        scanSubfolders: scanSubfolders,
                        enabled: true,
                        status: connTestResult != null
                            ? (connTestResult!.success
                                  ? SourceConnectionStatus.connected
                                  : SourceConnectionStatus.error)
                            : (existing?.status ?? SourceConnectionStatus.idle),
                        latencyMs:
                            connTestResult?.latencyMs ?? existing?.latencyMs,
                        trackCount: existing?.trackCount ?? 0,
                      );
                      if (isEdit) {
                        final idx = _settings.librarySources.indexWhere(
                          (e) => e.id == existing.id,
                        );
                        if (idx != -1) {
                          _settings.librarySources[idx] = updated;
                        }
                      } else {
                        _settings.librarySources.insert(0, updated);
                      }
                      Navigator.of(ctx).pop();
                      _notifyChanged();
                      if (updated.enabled) {
                        unawaited(_testLibrarySource(updated));
                      }
                    },
                    child: Text(
                      isEdit ? '保存修改' : '保存并添加',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ===========================================================================
  // 模块 2：自定义 JS 音源引擎（兼容洛雪 LX & MusicFree .js 音源）
  // ===========================================================================
  Widget _buildCustomAudioSourcesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '自定义 JS 音源',
          subtitle: '兼容洛雪 LX 与 MusicFree 音源',
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _accentGreen,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _openRepoBrowserDialog,
              icon: const Icon(Icons.cloud_download_rounded, size: 17),
              label: const Text(
                '浏览在线音源库',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _inkPrimary,
                side: const BorderSide(color: _borderSoft),
                backgroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _openImportJsUrlDialog,
              icon: const Icon(
                Icons.link_rounded,
                size: 17,
                color: _accentGreen,
              ),
              label: const Text(
                '链接导入',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _inkPrimary,
                side: const BorderSide(color: _borderSoft),
                backgroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _openImportLocalJsDialog,
              icon: const Icon(
                Icons.folder_open_rounded,
                size: 17,
                color: _accentGreen,
              ),
              label: const Text(
                '本地 .js',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        if (_jsBannerText != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _jsBannerSuccess
                  ? _accentGreen.withValues(alpha: 0.12)
                  : const Color(0xFFEF4444).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _jsBannerSuccess
                    ? _accentGreen.withValues(alpha: 0.4)
                    : const Color(0xFFEF4444).withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              _jsBannerText!,
              style: TextStyle(
                color: _jsBannerSuccess ? _inkPrimary : const Color(0xFFB91C1C),
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Builder(
          builder: (_) {
            final recommendedOnline = CustomAudioSourceService
                .getRecommendedOnlineRepoSources(
              _settings,
              probesOverride: _repoProbeCache,
            );
            if (recommendedOnline.isEmpty) return const SizedBox.shrink();
            final top = recommendedOnline.first;
            final latTxt = top.avgLatencyMs != null ? ' · ${top.avgLatencyMs}ms' : '';
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                key: const ValueKey('online_repo_recommended_banner'),
                borderRadius: BorderRadius.circular(14),
                onTap: () => _openRepoBrowserDialog(
                  initialRepoId: top.repoId.isNotEmpty ? top.repoId : null,
                ),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _themeAccent.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _themeAccent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: _themeAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '发现 ${recommendedOnline.length} 个在线优质多平台音源（点击按需下载）',
                              style: const TextStyle(
                                color: _inkPrimary,
                                fontSize: 12.2,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '推荐：${top.name}（${top.okPlatformCount}平台可用$latTxt · ${top.summaryLine}）',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _inkSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: _themeAccent,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        if (_settings.customSources.isEmpty)
          _cardWrapper(
            padding: const EdgeInsets.all(16),
            child: const Column(
              children: [
                Icon(Icons.extension_outlined, size: 32, color: _inkSecondary),
                SizedBox(height: 6),
                Text(
                  '暂未导入自定义 JS 音源',
                  style: TextStyle(
                    color: _inkPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '点击「浏览在线音源库」一键检测并启用有效音源',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
              ],
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                Text(
                  '已安装有效音源（${_settings.customSources.where((s) => !s.isInvalid).length} 个，支持置顶与多开竞速）',
                  style: const TextStyle(color: _inkSecondary, fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('check_custom_sources_update_btn'),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF2563EB),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _isTestingJsSource
                          ? null
                          : () async {
                              setState(() {
                                _isTestingJsSource = true;
                                _jsBannerText = '正在检查全部远程自定义音源更新...';
                                _jsBannerSuccess = true;
                              });
                              final summary = await CustomAudioSourceService
                                  .checkAndUpdateAllSources(_settings.customSources);
                              if (!mounted) return;
                              setState(() {
                                _isTestingJsSource = false;
                                if (summary.checkedCount == 0) {
                                  _jsBannerText = '当前没有可远程检查更新的音源（本地导入源无需远程更新）';
                                  _jsBannerSuccess = true;
                                } else if (summary.updatedCount > 0) {
                                  _jsBannerText =
                                      '检查完成：已热更新 ${summary.updatedCount} 个音源${summary.failedCount > 0 ? '，${summary.failedCount} 个拉取失败' : ''}';
                                  _jsBannerSuccess = true;
                                } else {
                                  _jsBannerText =
                                      '检查完成：全部 ${summary.checkedCount} 个远程音源均为最新版本${summary.failedCount > 0 ? '（${summary.failedCount} 个拉取失败）' : ''}';
                                  _jsBannerSuccess = summary.failedCount == 0;
                                }
                              });
                              if (summary.updatedCount > 0) {
                                _notifyChanged();
                              }
                            },
                      icon: const Icon(Icons.system_update_alt_rounded, size: 14),
                      label: const Text('检查更新', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                    TextButton.icon(
                      key: const ValueKey('full_platform_checkup_all_btn'),
                      style: TextButton.styleFrom(
                        foregroundColor: _themeAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _isTestingJsSource
                          ? null
                          : () async {
                              final active = _settings.customSources.where((s) => !s.isInvalid).toList();
                              if (active.isEmpty) return;
                              setState(() {
                                _isTestingJsSource = true;
                                _jsBannerText = '正在对全部 ${active.length} 个音源执行全平台一键体检...';
                                _jsBannerSuccess = true;
                              });
                              int validCnt = 0;
                              int invalidCnt = 0;
                              for (final s in active) {
                                final r = await CustomAudioSourceService.testCustomSourceAllPlatforms(s);
                                if (r.anySuccess) {
                                  validCnt++;
                                } else {
                                  invalidCnt++;
                                  s.isInvalid = true;
                                  s.enabled = false;
                                  if (s.sourceUrl.isNotEmpty &&
                                      !_settings.invalidSourceUrls.contains(s.sourceUrl)) {
                                    _settings.invalidSourceUrls.add(s.sourceUrl);
                                  }
                                }
                              }
                              if (!mounted) return;
                              setState(() {
                                _isTestingJsSource = false;
                                _jsBannerText = '全平台体检完成：有效 $validCnt 个，已标记并隐藏失效 $invalidCnt 个';
                                _jsBannerSuccess = validCnt > 0;
                              });
                              _notifyChanged();
                            },
                      icon: const Icon(Icons.monitor_heart_outlined, size: 15),
                      label: const Text('全平台体检', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          ..._settings.customSources
              .where((s) => !s.isInvalid)
              .map(_buildCustomJsSourceCard),
        ],
        if (_settings.customSources.any((s) => s.isInvalid) ||
            _settings.invalidSourceUrls.isNotEmpty) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const ValueKey('open_invalid_sources_manager_btn'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFB45309),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _showInvalidCustomSourcesDialog,
              icon: const Icon(Icons.restore_from_trash_rounded, size: 15),
              label: Text(
                '查看/恢复已隐藏失效源 (${_settings.customSources.where((s) => s.isInvalid).length + _settings.invalidSourceUrls.length})',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _platformShortDisplayName(String code) => switch (code.toLowerCase()) {
    'tx' => 'QQ',
    'wy' => '网易',
    'kg' => '酷狗',
    'kw' => '酷我',
    'mg' => '咪咕',
    _ => code.toUpperCase(),
  };

  Future<void> _showInvalidCustomSourcesDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final invalidInstalled = _settings.customSources
              .where((s) => s.isInvalid)
              .toList();
          final hiddenUrls = List<String>.from(_settings.invalidSourceUrls);
          return Theme(
            data: kLightDialogTheme,
            child: AlertDialog(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
              title: const Text(
                '已隐藏的失效音源',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              content: SizedBox(
                width: 350,
                height: (MediaQuery.sizeOf(ctx).height * 0.52).clamp(240.0, 440.0),
                child: (invalidInstalled.isEmpty && hiddenUrls.isEmpty)
                    ? const Center(
                        child: Text(
                          '当前没有被隐藏的失效音源',
                          style: TextStyle(color: _inkSecondary, fontSize: 12.5),
                        ),
                      )
                    : ListView(
                        children: [
                          if (invalidInstalled.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.only(bottom: 6),
                              child: Text(
                                '已安装的失效音源',
                                style: TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            for (final src in invalidInstalled)
                              Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFFBEB),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: const Color(0xFFFDE68A),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            src.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: _inkPrimary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            src.lastTestStatus,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: _inkSecondary,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    TextButton(
                                      key: ValueKey('restore_invalid_source_${src.id}'),
                                      onPressed: () {
                                        CustomAudioSourceService
                                            .restoreSingleInvalidSource(
                                          _settings,
                                          src.id,
                                        );
                                        setDialogState(() {});
                                        _jsBannerText = '已恢复「${src.name}」，可重新测试或体检';
                                        _jsBannerSuccess = true;
                                        _notifyChanged();
                                      },
                                      child: const Text(
                                        '恢复',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          if (hiddenUrls.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.only(top: 6, bottom: 6),
                              child: Text(
                                '音源库已自动隐藏的失效链接',
                                style: TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            for (final url in hiddenUrls)
                              Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF6FAFD),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: _borderSoft),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        url,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _inkSecondary,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        _settings.invalidSourceUrls.remove(url);
                                        setDialogState(() {});
                                        _notifyChanged();
                                      },
                                      child: const Text(
                                        '移除隐藏',
                                        style: TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ],
                      ),
              ),
              actions: [
                if (invalidInstalled.isNotEmpty || hiddenUrls.isNotEmpty)
                  TextButton(
                    key: const ValueKey('restore_all_invalid_sources_btn'),
                    onPressed: () {
                      final res = CustomAudioSourceService
                          .restoreAllInvalidSources(_settings);
                      Navigator.of(ctx).pop();
                      _jsBannerText =
                          '已一键恢复 ${res.restoredSources} 个失效音源并清空 ${res.clearedUrls} 条隐藏记录';
                      _jsBannerSuccess = true;
                      _notifyChanged();
                    },
                    child: Text(
                      '一键全部恢复',
                      style: TextStyle(
                        color: _themeAccent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text(
                    '关闭',
                    style: TextStyle(color: _inkSecondary),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCustomJsSourceCard(CustomAudioSource src) {
    final activeList = _settings.customSources
        .where((s) => !s.isInvalid)
        .toList();
    final sameGroup = activeList
        .where((s) => s.isPinned == src.isPinned)
        .toList();
    final posInGroup = sameGroup.indexWhere((s) => s.id == src.id);
    final canMoveUp = posInGroup > 0;
    final canMoveDown = posInGroup >= 0 && posInGroup < sameGroup.length - 1;

    return Container(
      key: ValueKey('custom_source_card_${src.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: src.isPinned
              ? const Color(0xFFF59E0B).withValues(alpha: 0.65)
              : (src.enabled
                    ? _accentGreen.withValues(alpha: 0.5)
                    : _borderSoft),
          width: src.isPinned ? 1.4 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color:
                      (src.scriptType == 'lx'
                              ? const Color(0xFF00B834)
                              : const Color(0xFF2563EB))
                          .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  src.scriptType == 'lx' ? '洛雪 LX 音源' : 'MusicFree 插件',
                  style: TextStyle(
                    color: src.scriptType == 'lx'
                        ? _accentGreen
                        : const Color(0xFF2563EB),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (src.isPinned) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    '已置顶',
                    style: TextStyle(
                      color: Color(0xFFD97706),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 6),
              Text(
                'v${src.version}',
                style: const TextStyle(color: _inkSecondary, fontSize: 11),
              ),
              const Spacer(),
              Switch(
                value: src.enabled,
                activeThumbColor: _themeAccent,
                onChanged: (v) {
                  src.enabled = v;
                  _notifyChanged();
                },
              ),
            ],
          ),
          Text(
            src.name,
            style: const TextStyle(
              color: _inkPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '支持平台：${src.supportedPlatforms.join(' / ').toUpperCase()} · ${src.lastTestStatus}',
            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (src.platformHealthBadges.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: src.platformHealthBadges.entries.map((entry) {
                final ok = entry.value != '×';
                return Container(
                  key: ValueKey('health_badge_${src.id}_${entry.key}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: ok
                        ? _accentGreen.withValues(alpha: 0.10)
                        : const Color(0xFFEF4444).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: ok
                          ? _accentGreen.withValues(alpha: 0.35)
                          : const Color(0xFFEF4444).withValues(alpha: 0.25),
                    ),
                  ),
                  child: Text(
                    '${_platformShortDisplayName(entry.key)}:${entry.value}',
                    style: TextStyle(
                      color: ok ? _accentGreen : const Color(0xFFDC2626),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: ValueKey('checkup_custom_source_${src.id}'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _accentGreen,
                  side: const BorderSide(color: _accentGreen),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _isTestingJsSource
                    ? null
                    : () async {
                        setState(() {
                          _isTestingJsSource = true;
                          _jsBannerText = '正在对「${src.name}」执行全平台体检...';
                          _jsBannerSuccess = true;
                        });
                        final res = await CustomAudioSourceService
                            .testCustomSourceAllPlatforms(src);
                        if (!mounted) return;
                        if (!res.anySuccess) {
                          src.isInvalid = true;
                          src.enabled = false;
                          if (src.sourceUrl.isNotEmpty &&
                              !_settings.invalidSourceUrls.contains(src.sourceUrl)) {
                            _settings.invalidSourceUrls.add(src.sourceUrl);
                          }
                        }
                        setState(() {
                          _isTestingJsSource = false;
                          _jsBannerText = res.anySuccess
                              ? '${src.name}：${res.summaryLine}'
                              : '${src.name} 全部平台暂不可用，已自动隐藏（可在下方恢复）';
                          _jsBannerSuccess = res.anySuccess;
                        });
                        _notifyChanged();
                      },
                icon: const Icon(Icons.monitor_heart_outlined, size: 14),
                label: const Text(
                  '全平台体检',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
              ),
              OutlinedButton.icon(
                key: ValueKey('pin_custom_source_${src.id}'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: src.isPinned
                      ? const Color(0xFFD97706)
                      : _inkSecondary,
                  side: BorderSide(
                    color: src.isPinned
                        ? const Color(0xFFF59E0B)
                        : _borderSoft,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  final pinned = CustomAudioSourceService.togglePinAndReorder(
                    _settings.customSources,
                    src.id,
                  );
                  _jsBannerText = pinned
                      ? '已置顶「${src.name}」，竞速时将优先调度'
                      : '已取消「${src.name}」置顶';
                  _jsBannerSuccess = true;
                  _notifyChanged();
                },
                icon: Icon(
                  src.isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 14,
                ),
                label: Text(
                  src.isPinned ? '取消置顶' : '置顶',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (src.sourceUrl.startsWith('http://') ||
                  src.sourceUrl.startsWith('https://'))
                OutlinedButton.icon(
                  key: ValueKey('update_custom_source_${src.id}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF2563EB),
                    side: BorderSide(
                      color: const Color(0xFF2563EB).withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _isTestingJsSource
                      ? null
                      : () async {
                          setState(() {
                            _isTestingJsSource = true;
                            _jsBannerText = '正在检查「${src.name}」远程更新...';
                            _jsBannerSuccess = true;
                          });
                          final res = await CustomAudioSourceService
                              .checkAndUpdateSource(src);
                          if (!mounted) return;
                          if (res.updated && res.updatedSource != null) {
                            final idx = _settings.customSources
                                .indexWhere((e) => e.id == src.id);
                            if (idx >= 0) {
                              _settings.customSources[idx] = res.updatedSource!;
                            }
                            _notifyChanged();
                          }
                          setState(() {
                            _isTestingJsSource = false;
                            _jsBannerText = res.message;
                            _jsBannerSuccess =
                                !res.message.startsWith('检查更新失败');
                          });
                        },
                  icon: const Icon(Icons.system_update_alt_rounded, size: 14),
                  label: const Text(
                    '更新',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
              if (canMoveUp)
                IconButton(
                  key: ValueKey('move_up_custom_source_${src.id}'),
                  tooltip: '上移排序',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () {
                    CustomAudioSourceService.moveSourceOrder(
                      _settings.customSources,
                      src.id,
                      moveUp: true,
                    );
                    _notifyChanged();
                  },
                  icon: const Icon(
                    Icons.arrow_upward_rounded,
                    size: 16,
                    color: _inkSecondary,
                  ),
                ),
              if (canMoveDown)
                IconButton(
                  key: ValueKey('move_down_custom_source_${src.id}'),
                  tooltip: '下移排序',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () {
                    CustomAudioSourceService.moveSourceOrder(
                      _settings.customSources,
                      src.id,
                      moveUp: false,
                    );
                    _notifyChanged();
                  },
                  icon: const Icon(
                    Icons.arrow_downward_rounded,
                    size: 16,
                    color: _inkSecondary,
                  ),
                ),
              IconButton(
                tooltip: '删除音源',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () {
                  _settings.customSources.removeWhere((e) => e.id == src.id);
                  _notifyChanged();
                },
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: _inkSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openRepoBrowserDialog({String? initialRepoId}) async {
    int repoIdx = 0;
    if (initialRepoId != null && initialRepoId.isNotEmpty) {
      final foundIdx = _settings.sourceRepos.indexWhere((r) => r.id == initialRepoId);
      if (foundIdx >= 0) repoIdx = foundIdx;
    }
    bool loading = true;
    String? errorMsg;
    List<RepoAudioSourceItem> items = const [];
    String? importingUrl;
    Map<String, RepoSourceProbeResult> dialogProbes =
        Map<String, RepoSourceProbeResult>.from(_repoProbeCache);

    Future<void> loadRepo(
      int idx,
      void Function(VoidCallback) setDialogState, {
      bool forceRefresh = false,
    }) async {
      if (_settings.sourceRepos.isEmpty) return;
      final safeIdx = idx.clamp(0, _settings.sourceRepos.length - 1);
      final repo = _settings.sourceRepos[safeIdx];
      setDialogState(() {
        repoIdx = safeIdx;
        loading = true;
        errorMsg = null;
        if (forceRefresh) items = const [];
      });
      try {
        final results = await Future.wait<dynamic>([
          CustomAudioSourceService.fetchRepository(
            repo,
            forceRefresh: forceRefresh,
          ),
          CustomAudioSourceService.loadCachedRepoProbeResults(),
        ]);
        final list = results[0] as List<RepoAudioSourceItem>;
        final probes = results[1] as Map<String, RepoSourceProbeResult>;
        final sorted = CustomAudioSourceService.sortRepoItemsWithProbes(
          list,
          probes,
        );
        if (mounted) {
          _repoProbeCache = probes;
        }
        setDialogState(() {
          loading = false;
          dialogProbes = probes;
          items = sorted;
          if (sorted.isEmpty) errorMsg = '当前连接未解析到 .js 音源，可点击「修改连接」更换音源库地址';
        });
      } catch (e) {
        setDialogState(() {
          loading = false;
          errorMsg = '拉取音源库超时或失败：$e（可点击刷新重试或修改连接）';
        });
      }
    }

    Future<void> openRepoUrlEditor(
      BuildContext parentCtx,
      void Function(VoidCallback) setParentState, {
      AudioSourceRepoConfig? existing,
    }) async {
      final isEdit = existing != null;
      final nameCtrl = TextEditingController(text: existing?.name ?? '');
      final urlCtrl = TextEditingController(text: existing?.url ?? '');
      await showDialog<void>(
        context: parentCtx,
        builder: (c) => Theme(
          data: kLightDialogTheme,
          child: AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            title: Text(
              isEdit ? '修改当前音源库连接' : '新增自定义音源库连接',
              style: const TextStyle(
                color: _inkPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _dialogTextField(
                    controller: nameCtrl,
                    label: '音源库名称',
                    hint: '例如：我的私有洛雪源库',
                  ),
                  const SizedBox(height: 10),
                  _dialogTextField(
                    controller: urlCtrl,
                    label: '音源库连接 URL（支持目录页 / JSON / .js 直链）',
                    hint: 'https://...',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(c).pop(),
                child: const Text('取消', style: TextStyle(color: _inkSecondary)),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _accentGreen),
                onPressed: () {
                  final u = urlCtrl.text.trim();
                  if (u.isEmpty) return;
                  final n = nameCtrl.text.trim().isEmpty
                      ? '自定义音源库'
                      : nameCtrl.text.trim();
                  if (isEdit) {
                    existing.name = n;
                    existing.url = u;
                  } else {
                    _settings.sourceRepos.add(
                      AudioSourceRepoConfig(
                        id: 'repo_${DateTime.now().millisecondsSinceEpoch}',
                        name: n,
                        url: u,
                      ),
                    );
                    repoIdx = _settings.sourceRepos.length - 1;
                  }
                  Navigator.of(c).pop();
                  _notifyChanged();
                  unawaited(
                    loadRepo(repoIdx, setParentState, forceRefresh: true),
                  );
                },
                child: Text(
                  isEdit ? '保存并刷新' : '添加并加载',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }

    bool triggeredInitial = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            if (!triggeredInitial) {
              triggeredInitial = true;
              unawaited(loadRepo(repoIdx, setDialogState));
            }
            final activeRepo = _settings.sourceRepos.isNotEmpty
                ? _settings.sourceRepos[repoIdx.clamp(
                    0,
                    _settings.sourceRepos.length - 1,
                  )]
                : null;
            return Theme(
              data: kLightDialogTheme,
              child: AlertDialog(
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                title: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '在线优质 JS 音源库',
                        style: TextStyle(
                          color: _inkPrimary,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: _accentGreen,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        minimumSize: Size.zero,
                      ),
                      onPressed: () => openRepoUrlEditor(ctx, setDialogState),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text(
                        '新增源库',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 360,
                  height: (MediaQuery.sizeOf(ctx).height * 0.68).clamp(380.0, 560.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 38,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: _settings.sourceRepos.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 6),
                          itemBuilder: (_, i) {
                            final r = _settings.sourceRepos[i];
                            final active = repoIdx == i;
                            return ChoiceChip(
                              label: Text(r.name),
                              selected: active,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: const Color(0xFFF0F5FA),
                              selectedColor: _accentGreen.withValues(alpha: 0.15),
                              checkmarkColor: _accentGreen,
                              side: BorderSide(
                                color: active
                                    ? _accentGreen
                                    : const Color(0xFFD5E3F0),
                              ),
                              labelStyle: TextStyle(
                                color: active ? _accentGreen : _inkPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                              onSelected: (_) => loadRepo(i, setDialogState),
                            );
                          },
                        ),
                      ),
                      if (activeRepo != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF4F9FD),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _borderSoft),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  activeRepo.isDefault
                                      ? '${activeRepo.name}（内置源库）'
                                      : activeRepo.url,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _inkSecondary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  foregroundColor: _themeAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  minimumSize: Size.zero,
                                ),
                                onPressed: (loading || importingUrl != null || items.isEmpty)
                                    ? null
                                    : () async {
                                        setDialogState(() {
                                          importingUrl = '__batch__';
                                          errorMsg = null;
                                        });
                                        int validCount = 0;
                                        int qualityCount = 0;
                                        int hiddenCount = 0;
                                        for (final cand in List<RepoAudioSourceItem>.from(items)) {
                                          if (_settings.invalidSourceUrls.contains(cand.downloadUrl)) {
                                            continue;
                                          }
                                          final r = await CustomAudioSourceService
                                              .probeOnlineRepoItemReadOnly(
                                            cand,
                                            repoId: activeRepo.id,
                                            repoName: activeRepo.name,
                                          );
                                          dialogProbes[r.downloadUrl] = r;
                                          if (r.valid) {
                                            validCount++;
                                            if (r.isHighQuality) qualityCount++;
                                          } else {
                                            hiddenCount++;
                                            if (!_settings.invalidSourceUrls.contains(cand.downloadUrl)) {
                                              _settings.invalidSourceUrls.add(cand.downloadUrl);
                                            }
                                          }
                                        }
                                        if (!ctx.mounted) return;
                                        final refreshedProbes =
                                            Map<String, RepoSourceProbeResult>.from(dialogProbes);
                                        if (mounted) {
                                          _repoProbeCache = refreshedProbes;
                                        }
                                        setDialogState(() {
                                          importingUrl = null;
                                          dialogProbes = refreshedProbes;
                                          items = CustomAudioSourceService.sortRepoItemsWithProbes(
                                            items
                                                .where((e) => !_settings.invalidSourceUrls.contains(e.downloadUrl))
                                                .toList(),
                                            refreshedProbes,
                                          );
                                        });
                                        _jsBannerText =
                                            '只读探测完成：可用 $validCount 个（优质推荐 $qualityCount 个），隐藏失效 $hiddenCount 个；可按需下载启用';
                                        _jsBannerSuccess = validCount > 0;
                                        _notifyChanged();
                                      },
                                icon: const Icon(Icons.verified_rounded, size: 14),
                                label: const Text('一键探测', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                              ),
                              if (!activeRepo.isDefault)
                                IconButton(
                                  tooltip: '修改当前音源库连接',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  onPressed: () => openRepoUrlEditor(
                                    ctx,
                                    setDialogState,
                                    existing: activeRepo,
                                  ),
                                  icon: Icon(
                                    Icons.edit_outlined,
                                    size: 16,
                                    color: _themeAccent,
                                  ),
                                ),
                              IconButton(
                                tooltip: '重新拉取',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                onPressed: loading
                                    ? null
                                    : () => loadRepo(
                                        repoIdx,
                                        setDialogState,
                                        forceRefresh: true,
                                      ),
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                  color: _inkPrimary,
                                ),
                              ),
                              IconButton(
                                tooltip: '删除此源库连接',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                onPressed: () {
                                  final removed = _settings.sourceRepos.removeAt(repoIdx);
                                  if (removed.isDefault &&
                                      !_settings.deletedBuiltInRepoIds.contains(removed.id)) {
                                    _settings.deletedBuiltInRepoIds.add(removed.id);
                                  }
                                  repoIdx = 0;
                                  _notifyChanged();
                                  if (_settings.sourceRepos.isNotEmpty) {
                                    unawaited(loadRepo(0, setDialogState));
                                  } else {
                                    setDialogState(() {
                                      items = const [];
                                      loading = false;
                                    });
                                  }
                                },
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 16,
                                  color: _inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Expanded(
                        child: loading
                            ? Center(
                                child: CircularProgressIndicator(
                                  color: _themeAccent,
                                ),
                              )
                            : errorMsg != null
                            ? Center(
                                child: Text(
                                  errorMsg!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFB91C1C),
                                    fontSize: 12,
                                  ),
                                ),
                              )
                            : Builder(
                                builder: (_) {
                                  final visibleItems = items
                                      .where((e) => !_settings.invalidSourceUrls.contains(e.downloadUrl))
                                      .toList();
                                  if (visibleItems.isEmpty) {
                                    return const Center(
                                      child: Text(
                                        '当前无可用音源条目，可点击右上角「新增源库」或刷新重试',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: _inkSecondary, fontSize: 12),
                                      ),
                                    );
                                  }
                                  return Material(
                                    color: Colors.transparent,
                                    child: ListView.separated(
                                      physics: const BouncingScrollPhysics(),
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      itemCount: visibleItems.length,
                                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                                      itemBuilder: (_, i) {
                                        final item = visibleItems[i];
                                        final busy = importingUrl == item.downloadUrl;
                                        final installed = _settings.customSources
                                            .where((s) => s.sourceUrl == item.downloadUrl && !s.isInvalid)
                                            .firstOrNull;
                                        final probe = dialogProbes[item.downloadUrl];
                                        final isOn = installed?.enabled ?? false;
                                        final latLabel = installed?.avgLatencyMs != null
                                            ? ' · 有效 ${installed!.avgLatencyMs}ms'
                                            : (probe?.valid == true && probe?.avgLatencyMs != null
                                                ? ' · 实测 ${probe!.avgLatencyMs}ms'
                                                : '');
                                        Future<void> toggleSource(bool v) async {
                                          if (importingUrl != null) return;
                                          if (installed != null) {
                                            setDialogState(() {
                                              installed.enabled = v;
                                            });
                                            _notifyChanged();
                                            return;
                                          }
                                          if (!v) return;
                                          setDialogState(
                                            () => importingUrl = item.downloadUrl,
                                          );
                                          final r = await CustomAudioSourceService
                                              .validateAndImportRepoItem(
                                            item,
                                            isBuiltInRepo: activeRepo?.isDefault ?? true,
                                          );
                                          if (!ctx.mounted) return;
                                          if (r.valid && r.imported != null) {
                                            _settings.customSources.insert(0, r.imported!);
                                            setDialogState(() => importingUrl = null);
                                            _jsBannerText = '已启用「${r.imported!.name}」(${r.message})';
                                            _jsBannerSuccess = true;
                                            _notifyChanged();
                                          } else {
                                            if (!_settings.invalidSourceUrls.contains(item.downloadUrl)) {
                                              _settings.invalidSourceUrls.add(item.downloadUrl);
                                            }
                                            setDialogState(() {
                                              importingUrl = null;
                                              items = items
                                                  .where((e) => e.downloadUrl != item.downloadUrl)
                                                  .toList();
                                            });
                                            _jsBannerText = '「${item.name}」已失效，已自动隐藏';
                                            _jsBannerSuccess = false;
                                            _notifyChanged();
                                          }
                                        }
                                        return InkWell(
                                          borderRadius: BorderRadius.circular(12),
                                          onTap: busy || importingUrl != null
                                              ? null
                                              : () => toggleSource(!isOn),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isOn
                                                  ? _accentGreen.withValues(alpha: 0.08)
                                                  : const Color(0xFFF8FBFE),
                                              borderRadius: BorderRadius.circular(12),
                                              border: Border.all(
                                                color: isOn
                                                    ? _accentGreen.withValues(alpha: 0.45)
                                                    : _borderSoft,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              item.name,
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: const TextStyle(
                                                                color: _inkPrimary,
                                                                fontSize: 13,
                                                                fontWeight: FontWeight.w600,
                                                              ),
                                                            ),
                                                          ),
                                                          if (probe != null && probe.valid) ...[
                                                            const SizedBox(width: 6),
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(
                                                                horizontal: 6,
                                                                vertical: 1.5,
                                                              ),
                                                              decoration: BoxDecoration(
                                                                color: probe.isHighQuality
                                                                    ? _accentGreen.withValues(alpha: 0.14)
                                                                    : _themeAccent.withValues(alpha: 0.12),
                                                                borderRadius: BorderRadius.circular(999),
                                                              ),
                                                              child: Text(
                                                                probe.isHighQuality
                                                                    ? '推荐 ${probe.okPlatformCount}平台'
                                                                    : '可用 ${probe.okPlatformCount}平台',
                                                                style: TextStyle(
                                                                  color: probe.isHighQuality
                                                                      ? _accentGreen
                                                                      : _themeAccent,
                                                                  fontSize: 9.5,
                                                                  fontWeight: FontWeight.w700,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        (probe != null &&
                                                                probe.valid &&
                                                                probe.summaryLine.isNotEmpty)
                                                            ? probe.summaryLine
                                                            : '${item.repoTag}$latLabel',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          color: (probe != null && probe.valid)
                                                              ? _inkPrimary.withValues(alpha: 0.72)
                                                              : _inkSecondary,
                                                          fontSize: 11,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                if (busy)
                                                  SizedBox(
                                                    width: 22,
                                                    height: 22,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: _themeAccent,
                                                    ),
                                                  )
                                                else
                                                  Switch(
                                                    value: isOn,
                                                    activeThumbColor: _themeAccent,
                                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                    onChanged: importingUrl != null
                                                        ? null
                                                        : (v) => toggleSource(v),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  if (_settings.invalidSourceUrls.isNotEmpty)
                    TextButton.icon(
                      key: const ValueKey('repo_restore_invalid_urls_btn'),
                      onPressed: () {
                        final res = CustomAudioSourceService
                            .restoreAllInvalidSources(_settings);
                        _jsBannerText =
                            '已恢复 ${res.restoredSources} 个失效音源并清空 ${res.clearedUrls} 条隐藏链接';
                        _jsBannerSuccess = true;
                        _notifyChanged();
                        unawaited(
                          loadRepo(repoIdx, setDialogState, forceRefresh: false),
                        );
                      },
                      icon: const Icon(Icons.restore_rounded, size: 15),
                      label: Text(
                        '恢复隐藏(${_settings.invalidSourceUrls.length})',
                        style: TextStyle(
                          color: _themeAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text(
                      '关闭',
                      style: TextStyle(color: _inkSecondary),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openImportJsUrlDialog() async {
    final urlCtrl = TextEditingController();
    bool importing = false;
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Theme(
          data: kLightDialogTheme,
          child: AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text(
              '通过直链导入 .js 音源',
              style: TextStyle(
                color: _inkPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _dialogTextField(
                    controller: urlCtrl,
                    label: '.js 音源下载直链',
                    hint: 'https://.../source.js',
                  ),
                  if (err != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      err!,
                      style: const TextStyle(
                        color: Color(0xFFB91C1C),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消', style: TextStyle(color: _inkSecondary)),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _accentGreen),
                onPressed: importing
                    ? null
                    : () async {
                        final u = urlCtrl.text.trim();
                        if (u.isEmpty) return;
                        setDialogState(() {
                          importing = true;
                          err = null;
                        });
                        try {
                          final src =
                              await CustomAudioSourceService.importFromUrl(u);
                          for (final s in _settings.customSources) {
                            s.enabled = false;
                          }
                          _settings.customSources.insert(0, src);
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          _jsBannerText = '已导入并启用「${src.name}」';
                          _jsBannerSuccess = true;
                          _notifyChanged();
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            importing = false;
                            err = '导入失败：$e';
                          });
                        }
                      },
                child: Text(
                  importing ? '导入中...' : '立即导入',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openImportLocalJsDialog() async {
    String currentDir = '/storage/emulated/0/Download';
    final pathCtrl = TextEditingController(text: '$currentDir/');
    List<({String name, String path, int sizeBytes})> jsFiles = const [];
    bool loadingDir = true;
    bool importing = false;
    bool initialized = false;
    String? err;

    Future<void> scanFolder(
      String folderPath,
      StateSetter setDialogState,
    ) async {
      setDialogState(() {
        currentDir = folderPath;
        loadingDir = true;
        err = null;
      });
      final found = await CustomAudioSourceService.listLocalJsFilesInDirectory(
        folderPath,
      );
      if (!mounted) return;
      setDialogState(() {
        jsFiles = found;
        loadingDir = false;
      });
    }

    void finishImport(BuildContext dialogCtx, CustomAudioSource src) {
      for (final s in _settings.customSources) {
        s.enabled = false;
      }
      _settings.customSources.insert(0, src);
      if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
      _jsBannerText = '已从本地导入并启用「${src.name}」';
      _jsBannerSuccess = true;
      _notifyChanged();
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (!initialized) {
            initialized = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              scanFolder(currentDir, setDialogState);
            });
          }
          return Theme(
            data: kLightDialogTheme,
            child: AlertDialog(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Text(
                '导入本地 .js 音源文件',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. 系统文件/文件夹选择器（支持 Android 11+ 全目录无权限障碍直选 .js）
                      FilledButton.icon(
                        key: const ValueKey('pick_local_js_system_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: _accentGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: importing
                            ? null
                            : () async {
                                setDialogState(() {
                                  importing = true;
                                  err = null;
                                });
                                try {
                                  final picked =
                                      await CustomAudioSourceService
                                          .pickLocalJsFileWithSystemPicker();
                                  if (!ctx.mounted) return;
                                  if (picked.cancelled) {
                                    setDialogState(() => importing = false);
                                    return;
                                  }
                                  if (!picked.ok ||
                                      picked.content == null ||
                                      picked.content!.trim().isEmpty) {
                                    setDialogState(() {
                                      importing = false;
                                      err = picked.error ?? '未读取到有效 .js 音源内容';
                                    });
                                    return;
                                  }
                                  final src = await CustomAudioSourceService
                                      .importFromScriptText(
                                        rawScript: picked.content!,
                                        sourceUrl:
                                            picked.uri ??
                                            picked.fileName ??
                                            'local.js',
                                        fallbackName:
                                            picked.fileName ??
                                            'custom_source.js',
                                      );
                                  if (!ctx.mounted) return;
                                  finishImport(ctx, src);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setDialogState(() {
                                      importing = false;
                                      err = '导入失败：$e';
                                    });
                                  }
                                }
                              },
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: Text(
                          importing ? '正在读取并解析音源...' : '打开系统文件夹选择 .js 音源',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // 2. 应用内文件夹实时浏览与 .js 文件一键点选
                      Row(
                        children: [
                          const Text(
                            '当前文件夹内 .js 音源',
                            style: TextStyle(
                              color: _inkPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            key: const ValueKey('browse_local_js_folder_btn'),
                            style: TextButton.styleFrom(
                              foregroundColor: _accentGreen,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: importing
                                ? null
                                : () async {
                                    final pickedPath =
                                        await LocalDirectoryPickerDialog.show(
                                          ctx,
                                          initialPath: currentDir,
                                          title: '浏览文件夹（直接点击 .js 自动导入）',
                                          pickJsFileMode: true,
                                        );
                                    if (pickedPath != null &&
                                        pickedPath.isNotEmpty &&
                                        ctx.mounted) {
                                      if (pickedPath.toLowerCase().endsWith(
                                        '.js',
                                      )) {
                                        setDialogState(() {
                                          importing = true;
                                          err = null;
                                        });
                                        try {
                                          final src =
                                              await CustomAudioSourceService
                                                  .importFromLocalFile(
                                                    pickedPath,
                                                  );
                                          if (!ctx.mounted) return;
                                          finishImport(ctx, src);
                                        } catch (e) {
                                          if (ctx.mounted) {
                                            setDialogState(() {
                                              importing = false;
                                              err = '导入失败：$e';
                                            });
                                          }
                                        }
                                      } else {
                                        pathCtrl.text = '$pickedPath/';
                                        await scanFolder(
                                          pickedPath,
                                          setDialogState,
                                        );
                                      }
                                    }
                                  },
                            icon: const Icon(
                              Icons.drive_folder_upload_rounded,
                              size: 16,
                            ),
                            label: const Text(
                              '切换文件夹',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        currentDir,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _inkSecondary,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        constraints: const BoxConstraints(
                          minHeight: 74,
                          maxHeight: 168,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F9FC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _borderSoft),
                        ),
                        child: loadingDir
                            ? const Center(
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: _accentGreen,
                                  ),
                                ),
                              )
                            : jsFiles.isEmpty
                                ? const Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(12),
                                      child: Text(
                                        '当前文件夹未扫描到 .js 文件，可点右上角「切换文件夹」或点上方绿色按钮调用系统文件管理器选择',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: _inkSecondary,
                                          fontSize: 11.5,
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    shrinkWrap: true,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    itemCount: jsFiles.length,
                                    separatorBuilder: (_, _) => const Divider(
                                      height: 1,
                                      color: _borderSoft,
                                    ),
                                    itemBuilder: (_, idx) {
                                      final f = jsFiles[idx];
                                      final kb = (f.sizeBytes / 1024)
                                          .toStringAsFixed(1);
                                      return ListTile(
                                        dense: true,
                                        visualDensity: VisualDensity.compact,
                                        leading: const Icon(
                                          Icons.javascript_rounded,
                                          color: _accentGreen,
                                          size: 22,
                                        ),
                                        title: Text(
                                          f.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: _inkPrimary,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        subtitle: Text(
                                          '$kb KB · 点击直接导入',
                                          style: const TextStyle(
                                            color: _inkSecondary,
                                            fontSize: 10.5,
                                          ),
                                        ),
                                        trailing: const Icon(
                                          Icons.add_circle_outline_rounded,
                                          color: _accentGreen,
                                          size: 18,
                                        ),
                                        onTap: importing
                                            ? null
                                            : () async {
                                                setDialogState(() {
                                                  importing = true;
                                                  err = null;
                                                });
                                                try {
                                                  final src =
                                                      await CustomAudioSourceService
                                                          .importFromLocalFile(
                                                            f.path,
                                                          );
                                                  if (!ctx.mounted) return;
                                                  finishImport(ctx, src);
                                                } catch (e) {
                                                  if (ctx.mounted) {
                                                    setDialogState(() {
                                                      importing = false;
                                                      err = '导入失败：$e';
                                                    });
                                                  }
                                                }
                                              },
                                      );
                                    },
                                  ),
                      ),
                      const SizedBox(height: 12),

                      // 3. 手动路径输入兜底
                      _dialogTextField(
                        controller: pathCtrl,
                        label: '或手动输入 .js 文件路径',
                        hint: '/storage/emulated/0/Download/xxx.js',
                      ),
                      if (err != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          err!,
                          style: const TextStyle(
                            color: Color(0xFFB91C1C),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: importing ? null : () => Navigator.of(ctx).pop(),
                  child: const Text(
                    '取消',
                    style: TextStyle(color: _inkSecondary),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _accentGreen),
                  onPressed: importing
                      ? null
                      : () async {
                          setDialogState(() {
                            importing = true;
                            err = null;
                          });
                          try {
                            final src =
                                await CustomAudioSourceService
                                    .importFromLocalFile(pathCtrl.text.trim());
                            if (!ctx.mounted) return;
                            finishImport(ctx, src);
                          } catch (e) {
                            if (ctx.mounted) {
                              setDialogState(() {
                                importing = false;
                                err = '导入失败：$e';
                              });
                            }
                          }
                        },
                  child: const Text(
                    '按路径导入',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ===========================================================================
  // 模块 3：第三方主流音乐平台账号曲库导入（酷狗/QQ/网易云/汽水/酷我）
  // ===========================================================================
  Widget _buildPlatformImportTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '第三方音乐平台导入',
          subtitle: '账号登录同步与歌单分享链接导入',
        ),
        const SizedBox(height: 10),
        ..._settings.platforms.map(_buildPlatformCard),
      ],
    );
  }

  Widget _buildPlatformCard(ThirdPartyPlatform platform) {
    final pSongs =
        widget.getPlatformSongs?.call(platform.id) ?? const <SongInfo>[];
    final isCurrentLib = _settings.isLibraryKeySelected('plat:${platform.id}');
    final count = pSongs.isNotEmpty ? pSongs.length : platform.importedCount;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isCurrentLib
              ? platform.brandColor.withValues(alpha: 0.75)
              : (platform.isConnected
                    ? platform.brandColor.withValues(alpha: 0.38)
                    : _borderSoft),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: platform.brandColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Text(
                  platform.name.substring(0, 1),
                  style: TextStyle(
                    color: platform.brandColor,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          platform.name,
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (platform.isConnected)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _accentGreen.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '已同步 $count 首${isCurrentLib ? ' · 当前使用' : ''}',
                              style: const TextStyle(
                                color: _accentGreen,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      platform.hasLoginSession
                          ? '已登录：${platform.authNickname.isNotEmpty ? platform.authNickname : (platform.authUserId.isNotEmpty ? 'UID ${platform.authUserId}' : '在线')} · ${platform.lastSyncLabel}'
                          : (platform.isConnected
                                ? '${platform.accountHint} · ${platform.lastSyncLabel}'
                                : '未同步'),
                      style: const TextStyle(
                        color: _inkSecondary,
                        fontSize: 11.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: platform.isConnected
                      ? const Color(0xFFEDF5FC)
                      : _accentGreen,
                  foregroundColor: platform.isConnected
                      ? _inkPrimary
                      : Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => _openPlatformImportDialog(platform),
                child: Text(
                  platform.isConnected ? '链接同步' : '导入曲库',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (PlatformAccountService.supportsAccountLogin(platform.id)) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: platform.hasLoginSession
                          ? _themeAccent
                          : _inkPrimary,
                      side: BorderSide(
                        color: platform.hasLoginSession
                            ? _themeAccent.withValues(alpha: 0.55)
                            : _borderSoft,
                      ),
                      backgroundColor: platform.hasLoginSession
                          ? _themeAccent.withValues(alpha: 0.08)
                          : const Color(0xFFF6F9FC),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    onPressed: () => PlatformAccountImportSheet.show(
                      context,
                      platform: platform,
                      defaultQuality: _settings.audio.defaultQuality,
                      accentColor: _themeAccent,
                      customPlaylists: _settings.customPlaylists,
                      onCreateCustomPlaylist: (name, desc) {
                        final pl = CustomPlaylist(
                          id: 'pl_user_${DateTime.now().millisecondsSinceEpoch}_${_settings.customPlaylists.length}',
                          name: name,
                          description: desc,
                          tracks: <SongInfo>[],
                        );
                        _settings.customPlaylists.add(pl);
                        _notifyChanged();
                        return pl;
                      },
                      onAccountSessionChanged: _notifyAccountSessionChanged,
                      onBatchImported: (p, res, sel) {
                        widget.onAccountBatchImported?.call(p, res, sel);
                        _notifyChanged();
                      },
                    ),
                    icon: Icon(
                      platform.hasLoginSession
                          ? Icons.checklist_rtl_rounded
                          : Icons.vpn_key_rounded,
                      size: 15,
                      color: platform.hasLoginSession
                          ? _themeAccent
                          : platform.brandColor,
                    ),
                    label: Text(
                      platform.hasLoginSession ? '已认证 · 选择歌单同步' : '账号登录同步',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (platform.isConnected && pSongs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!isCurrentLib)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: platform.brandColor,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      widget.onSwitchActiveLibrary?.call('plat:${platform.id}');
                      _notifyChanged();
                    },
                    icon: const Icon(Icons.library_music_outlined, size: 15),
                    label: const Text(
                      '切换为当前曲库',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _accentGreen,
                    side: BorderSide(
                      color: _accentGreen.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SongListPage(
                          title: '${platform.name} · 已导入歌单',
                          subtitle: platform.accountHint,
                          songs: pSongs,
                          settings: _settings,
                          favoriteSongIds: widget.favoriteSongIds ?? <String>{},
                          brandColor: platform.brandColor,
                          initialPlayingSongId: widget.currentSong?.id,
                          onPlaySong: (song) {
                            widget.onPlayOnlineSong?.call(song);
                            if (mounted) setState(() {});
                          },
                          onToggleFavoriteById: (id) {
                            widget.onToggleFavoriteById?.call(id);
                            if (mounted) setState(() {});
                          },
                          onDownloadSong: (song, dctx) async {
                            await widget.onDownloadSong?.call(song, dctx);
                          },
                          onChanged: _notifyChanged,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.queue_music_rounded, size: 15),
                  label: Text(
                    '查看歌曲列表 (${pSongs.length})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openPlatformImportDialog(ThirdPartyPlatform platform) async {
    int methodIdx = 0;
    final inputCtrl = TextEditingController(text: platform.accountHint);
    final cookieCtrl = TextEditingController();
    bool importing = false;
    String? errorMsg;
    int progLoaded = 0;
    int progTotal = 0;
    DateTime lastProgUi = DateTime.fromMillisecondsSinceEpoch(0);

    String hintForPlatform(String pid, int mIdx) {
      if (mIdx == 2) return '输入本地 .m3u8 / .json 歌单文件路径';
      return switch (pid) {
        'kugou' => '输入酷狗码（如 549621）、酷狗歌单分享链接或歌名',
        'qqmusic' => '粘贴 QQ音乐歌单分享链接、歌单 ID、QQ号或歌名',
        'netease' => '粘贴网易云歌单/短链(163cn.tv)、歌单ID 或账号 UID',
        'qishui' => '粘贴汽水音乐歌单分享链接（免登录解析，自动跳过二创视频）',
        'kuwo' => '粘贴酷我歌单分享链接、歌单 ID 或歌名',
        _ => '粘贴歌单分享链接、ID 或歌名',
      };
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Theme(
              data: kLightDialogTheme,
              child: AlertDialog(
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                title: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: platform.brandColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '导入 ${platform.name} 曲库',
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 340,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: List.generate(
                          platform.supportedMethods.length,
                          (i) {
                            final selected = i == methodIdx;
                            return ChoiceChip(
                              label: Text(platform.supportedMethods[i]),
                              selected: selected,
                              backgroundColor: const Color(0xFFF0F5FA),
                              selectedColor: platform.brandColor.withValues(
                                alpha: 0.14,
                              ),
                              checkmarkColor: platform.brandColor,
                              side: BorderSide(
                                color: selected
                                    ? platform.brandColor
                                    : const Color(0xFFD5E3F0),
                              ),
                              labelStyle: TextStyle(
                                color: selected
                                    ? platform.brandColor
                                    : _inkPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                              onSelected: (_) =>
                                  setDialogState(() => methodIdx = i),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      _dialogTextField(
                        controller: inputCtrl,
                        label: methodIdx == 1
                            ? '目标歌单链接 / 账号 ID'
                            : platform.supportedMethods[methodIdx],
                        hint: hintForPlatform(platform.id, methodIdx),
                      ),
                      if (methodIdx == 1) ...[
                        const SizedBox(height: 10),
                        _dialogTextField(
                          controller: cookieCtrl,
                          label: '平台授权 Cookie / Token（用于私密歌单）',
                          hint: '粘贴完整 Cookie 字符串',
                        ),
                      ],
                      if (importing) ...[
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: progTotal > 0
                              ? (progLoaded / progTotal).clamp(0.0, 1.0)
                              : null,
                          color: platform.brandColor,
                          backgroundColor: const Color(0xFFE6EEF5),
                          minHeight: 4,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          progTotal > 0
                              ? '正在导入：$progLoaded / $progTotal 首'
                              : (progLoaded > 0
                                    ? '正在导入：已获取 $progLoaded 首'
                                    : '正在连接平台解析歌单...'),
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                      if (errorMsg != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          errorMsg!,
                          style: const TextStyle(
                            color: Color(0xFFB91C1C),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text(
                      '取消',
                      style: TextStyle(color: _inkSecondary),
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _accentGreen,
                    ),
                    onPressed: importing
                        ? null
                        : () async {
                            final raw = inputCtrl.text.trim();
                            setDialogState(() {
                              importing = true;
                              errorMsg = null;
                              progLoaded = 0;
                              progTotal = 0;
                            });
                            final res =
                                await PlatformPlaylistImporter.importFromPlatform(
                                  platform: platform,
                                  rawInput: raw,
                                  defaultQuality:
                                      _settings.audio.defaultQuality,
                                  cookieOrToken: methodIdx == 1
                                      ? cookieCtrl.text.trim()
                                      : null,
                                  onProgress: (loaded, total) {
                                    progLoaded = loaded;
                                    progTotal = total;
                                    // 节流刷新进度，避免大歌单导入时频繁重建弹窗
                                    final now = DateTime.now();
                                    if (ctx.mounted &&
                                        now
                                                .difference(lastProgUi)
                                                .inMilliseconds >
                                            120) {
                                      lastProgUi = now;
                                      setDialogState(() {});
                                    }
                                  },
                                );
                            if (!ctx.mounted) return;
                            if (!res.success || res.songs.isEmpty) {
                              setDialogState(() {
                                importing = false;
                                errorMsg = res.message;
                              });
                              return;
                            }
                            final label = raw.length > 18
                                ? '${raw.substring(0, 18)}...'
                                : raw;
                            platform.isConnected = true;
                            platform.accountHint = label;
                            platform.lastSyncLabel = '刚刚同步';
                            // 以播放列表中该平台的真实去重曲目数作为导入总数（不再重复累加）
                            platform.importedCount = widget
                                .onPlatformSongsImported(res.songs, platform);
                            Navigator.of(ctx).pop();
                            _notifyChanged();
                          },
                    child: Text(
                      importing ? '导入中...' : '立即导入',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ===========================================================================
  Widget _buildColorPaletteWithPicker({
    required String title,
    required List<int> presets,
    required int currentArgb,
    required ValueChanged<int> onSelected,
    required String pickerKeyId,
  }) {
    final normalizedCurrent = currentArgb | 0xFF000000;
    final isCustomSelected = !presets.any(
      (p) => (p | 0xFF000000) == normalizedCurrent,
    );
    final hexLabel = XiangYueColorPickerDialog.formatHex(normalizedCurrent);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              title,
              style: const TextStyle(
                color: _inkPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              hexLabel,
              style: const TextStyle(
                color: _inkSecondary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final argb in presets)
              GestureDetector(
                onTap: () => onSelected(argb | 0xFF000000),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Color(argb | 0xFF000000),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: normalizedCurrent == (argb | 0xFF000000)
                          ? _accentGreen
                          : const Color(0xFFCBD9E6),
                      width: normalizedCurrent == (argb | 0xFF000000)
                          ? 2.6
                          : 1.2,
                    ),
                  ),
                  child: normalizedCurrent == (argb | 0xFF000000)
                      ? Icon(
                          Icons.check_rounded,
                          size: 16,
                          color:
                              Color(argb | 0xFF000000).computeLuminance() > 0.65
                                  ? _inkPrimary
                                  : Colors.white,
                        )
                      : null,
                ),
              ),
            // 自定义颜色盘 & HEX 颜色值入口
            GestureDetector(
              key: ValueKey('custom_color_picker_$pickerKeyId'),
              onTap: () async {
                final picked = await XiangYueColorPickerDialog.show(
                  context,
                  title: '自定义$title',
                  initialColor: normalizedCurrent,
                );
                if (picked != null) {
                  onSelected(picked | 0xFF000000);
                }
              },
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: isCustomSelected
                      ? Color(normalizedCurrent)
                      : const Color(0xFFF0F5FA),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isCustomSelected
                        ? _accentGreen
                        : const Color(0xFFCBD9E6),
                    width: isCustomSelected ? 2.2 : 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 14,
                      height: 14,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(
                          colors: [
                            Color(0xFFFF4D4F),
                            Color(0xFFFFD166),
                            Color(0xFF3BF58A),
                            Color(0xFF38BDF8),
                            Color(0xFFC084FC),
                            Color(0xFFFF4D4F),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      isCustomSelected ? hexLabel : '色盘/色值',
                      style: TextStyle(
                        color: isCustomSelected
                            ? (Color(normalizedCurrent).computeLuminance() >
                                    0.65
                                ? _inkPrimary
                                : Colors.white)
                            : _inkPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // 模块 3：歌词在线自动适配功能
  // ===========================================================================
  Widget _buildLyricsAdaptTab() {
    final cfg = _settings.lyrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '桌面歌词与蓝牙歌词',
          subtitle: '支持悬浮窗歌词、完全桌面歌词（养鱼模式）、双样式与车载蓝牙 AVRCP 推送',
        ),
        const SizedBox(height: 10),
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: _accentGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.fullscreen_rounded,
                      color: _accentGreen,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '完全桌面歌词模式',
                          style: TextStyle(
                            color: _inkPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '整页只显示歌词 · 单击回播放页，双击进歌词设置',
                          style: TextStyle(
                            color: _inkSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    key: const ValueKey('open_fullscreen_lyrics_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _accentGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onOpenFullScreenLyrics?.call();
                    },
                    child: const Text(
                      '立即进入',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final item in const [
                    (id: 'fish', label: '养鱼模式'),
                    (id: 'aurora', label: '星河微光'),
                    (id: 'pure', label: '极简深邃'),
                  ])
                    ChoiceChip(
                      label: Text(item.label),
                      selected: cfg.fullScreenLyricsBgMode == item.id,
                      selectedColor: _accentGreen.withValues(alpha: 0.16),
                      labelStyle: TextStyle(
                        color: cfg.fullScreenLyricsBgMode == item.id
                            ? _accentGreen
                            : _inkPrimary,
                        fontSize: 12,
                        fontWeight: cfg.fullScreenLyricsBgMode == item.id
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                      onSelected: (_) {
                        cfg.fullScreenLyricsBgMode = item.id;
                        _notifyChanged();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _cardWrapper(
          child: Column(
            children: [
              _switchRow(
                title: '开启桌面悬浮歌词',
                subtitle: '切到桌面或其他应用时悬浮显示实时歌词（单击回播放页 / 双击进歌词设置）',
                value: cfg.desktopLyricsEnabled,
                onChanged: (v) async {
                  if (v) {
                    final granted = await MediaNotificationService.instance
                        .checkOverlayPermission();
                    if (!granted) {
                      if (mounted) {
                        ScaffoldMessenger.maybeOf(context)
                          ?..hideCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(
                              content: Text('请先授予「享乐」悬浮窗权限，授权后返回再开启桌面歌词'),
                              duration: Duration(milliseconds: 2400),
                            ),
                          );
                      }
                      await MediaNotificationService.instance
                          .requestOverlayPermission();
                      return;
                    }
                  }
                  cfg.desktopLyricsEnabled = v;
                  if (!v) cfg.desktopLyricsLocked = false;
                  _notifyChanged();
                },
              ),
              if (cfg.desktopLyricsEnabled) ...[
                const Divider(height: 1, color: _borderSoft),
                _switchRow(
                  title: '锁定桌面歌词位置',
                  subtitle: '锁定后隐藏工具栏并开启触摸穿透，避免误触；可随时在此解锁',
                  value: cfg.desktopLyricsLocked,
                  onChanged: (v) {
                    cfg.desktopLyricsLocked = v;
                    _notifyChanged();
                  },
                ),
              ],
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '开启蓝牙歌词（车载 / 蓝牙设备）',
                subtitle: '通过系统媒体通道实时向车载屏幕、蓝牙音箱与手表推送当前歌词',
                value: cfg.bluetoothLyricsEnabled,
                onChanged: (v) {
                  cfg.bluetoothLyricsEnabled = v;
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '桌面歌词样式与外观定制',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('lyrics_style_mv_dual'),
                    label: const Text('电视 MV 双行（左上高亮 / 右下下句）'),
                    selected: cfg.desktopLyricsStyle == 'mv_dual',
                    selectedColor: _accentGreen.withValues(alpha: 0.16),
                    labelStyle: TextStyle(
                      color: cfg.desktopLyricsStyle == 'mv_dual'
                          ? _accentGreen
                          : _inkPrimary,
                      fontSize: 12,
                      fontWeight: cfg.desktopLyricsStyle == 'mv_dual'
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                    onSelected: (_) {
                      cfg.desktopLyricsStyle = 'mv_dual';
                      _notifyChanged();
                    },
                  ),
                  ChoiceChip(
                    key: const ValueKey('lyrics_style_player'),
                    label: const Text('App 播放界面样式（居中多行）'),
                    selected: cfg.desktopLyricsStyle == 'player',
                    selectedColor: _accentGreen.withValues(alpha: 0.16),
                    labelStyle: TextStyle(
                      color: cfg.desktopLyricsStyle == 'player'
                          ? _accentGreen
                          : _inkPrimary,
                      fontSize: 12,
                      fontWeight: cfg.desktopLyricsStyle == 'player'
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                    onSelected: (_) {
                      cfg.desktopLyricsStyle = 'player';
                      _notifyChanged();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 实时样式预览盒
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Color(cfg.desktopLyricsBgColor).withValues(
                    alpha: cfg.desktopLyricsBgOpacity.clamp(0.0, 1.0),
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Color(
                      cfg.desktopLyricsHighlightColor,
                    ).withValues(alpha: 0.45),
                  ),
                ),
                child: cfg.desktopLyricsStyle == 'mv_dual'
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '微风穿过城市的清晨 带着清澈的光',
                            textAlign: TextAlign.left,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Color(cfg.desktopLyricsHighlightColor),
                              fontSize: (cfg.desktopLyricsFontSize * 0.85)
                                  .clamp(12.0, 20.0),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '把所有疲惫都留在云朵之上',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Color(cfg.desktopLyricsNormalColor),
                              fontSize: (cfg.desktopLyricsFontSize * 0.72)
                                  .clamp(11.0, 17.0),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          for (int i = 0; i < cfg.desktopLyricsLineCount; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 1.5),
                              child: Text(
                                const [
                                  '前奏轻轻推开晨雾',
                                  '微风穿过城市的清晨 带着清澈的光',
                                  '把所有疲惫都留在云朵之上',
                                  '旋律在耳畔慢慢流淌',
                                  '这一刻只属于享受音乐',
                                ][i],
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: i ==
                                          (cfg.desktopLyricsLineCount ~/ 2)
                                      ? Color(cfg.desktopLyricsHighlightColor)
                                      : Color(
                                          cfg.desktopLyricsNormalColor,
                                        ).withValues(alpha: 0.75),
                                  fontSize: i ==
                                          (cfg.desktopLyricsLineCount ~/ 2)
                                      ? (cfg.desktopLyricsFontSize * 0.84)
                                          .clamp(12.0, 20.0)
                                      : (cfg.desktopLyricsFontSize * 0.70)
                                          .clamp(10.5, 16.0),
                                  fontWeight: i ==
                                          (cfg.desktopLyricsLineCount ~/ 2)
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              if (cfg.desktopLyricsStyle == 'player') ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      '显示歌词行数',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (int n = 1; n <= 5; n++)
                          ChoiceChip(
                            label: Text('$n行'),
                            selected: cfg.desktopLyricsLineCount == n,
                            selectedColor: _accentGreen.withValues(alpha: 0.16),
                            labelStyle: TextStyle(
                              color: cfg.desktopLyricsLineCount == n
                                  ? _accentGreen
                                  : _inkPrimary,
                              fontSize: 11.5,
                              fontWeight: cfg.desktopLyricsLineCount == n
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              cfg.desktopLyricsLineCount = n;
                              _notifyChanged();
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text(
                    '歌词字号',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${cfg.desktopLyricsFontSize.round()} sp',
                    style: const TextStyle(
                      color: _accentGreen,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: cfg.desktopLyricsFontSize.clamp(13.0, 28.0),
                min: 13.0,
                max: 28.0,
                divisions: 15,
                activeColor: _accentGreen,
                onChanged: (v) {
                  cfg.desktopLyricsFontSize = v.roundToDouble();
                  _notifyChanged();
                },
              ),
              Row(
                children: [
                  const Text(
                    '悬浮窗宽度',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${(cfg.desktopLyricsWidthPercent * 100).round()}%',
                    style: const TextStyle(
                      color: _accentGreen,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: cfg.desktopLyricsWidthPercent.clamp(0.55, 1.0),
                min: 0.55,
                max: 1.0,
                divisions: 9,
                activeColor: _accentGreen,
                onChanged: (v) {
                  cfg.desktopLyricsWidthPercent = double.parse(
                    v.toStringAsFixed(2),
                  );
                  _notifyChanged();
                },
              ),
              Row(
                children: [
                  const Text(
                    '悬浮窗高度',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    cfg.desktopLyricsHeightDp < 64
                        ? '自适应'
                        : '${cfg.desktopLyricsHeightDp.round()} dp',
                    style: const TextStyle(
                      color: _accentGreen,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: cfg.desktopLyricsHeightDp < 64
                    ? 60.0
                    : cfg.desktopLyricsHeightDp.clamp(60.0, 260.0),
                min: 60.0,
                max: 260.0,
                divisions: 20,
                activeColor: _accentGreen,
                onChanged: (v) {
                  cfg.desktopLyricsHeightDp = v <= 64 ? 0.0 : v.roundToDouble();
                  _notifyChanged();
                },
              ),
              const SizedBox(height: 6),
              _buildColorPaletteWithPicker(
                title: '桌面歌词高亮颜色',
                presets: const [
                  0xFF3BF58A,
                  0xFF38BDF8,
                  0xFFFFD166,
                  0xFFFF6B95,
                  0xFFC084FC,
                  0xFFFFFFFF,
                  0xFFFF7A45,
                ],
                currentArgb: cfg.desktopLyricsHighlightColor,
                pickerKeyId: 'desktop_highlight',
                onSelected: (argb) {
                  cfg.desktopLyricsHighlightColor = argb;
                  _notifyChanged();
                },
              ),
              const SizedBox(height: 12),
              _buildColorPaletteWithPicker(
                title: '桌面歌词非高亮颜色',
                presets: const [
                  0xFFE8F4FF,
                  0xFFB0C4DE,
                  0xFFA7F3D0,
                  0xFFFDE68A,
                  0xFFFBCFE8,
                  0xFF94A3B8,
                ],
                currentArgb: cfg.desktopLyricsNormalColor,
                pickerKeyId: 'desktop_normal',
                onSelected: (argb) {
                  cfg.desktopLyricsNormalColor = argb;
                  _notifyChanged();
                },
              ),
              const SizedBox(height: 12),
              _buildColorPaletteWithPicker(
                title: '悬浮窗背景颜色',
                presets: const [
                  0xFF102036,
                  0xFF0A0E14,
                  0xFF0D261F,
                  0xFF1E1330,
                  0xFF241914,
                  0xFFF4F8FC,
                ],
                currentArgb: cfg.desktopLyricsBgColor,
                pickerKeyId: 'desktop_bg',
                onSelected: (argb) {
                  cfg.desktopLyricsBgColor = argb;
                  _notifyChanged();
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text(
                    '悬浮窗背景不透明度',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${(cfg.desktopLyricsBgOpacity * 100).round()}%',
                    style: const TextStyle(
                      color: _accentGreen,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: cfg.desktopLyricsBgOpacity.clamp(0.0, 1.0),
                min: 0.0,
                max: 1.0,
                divisions: 20,
                activeColor: _accentGreen,
                onChanged: (v) {
                  cfg.desktopLyricsBgOpacity = double.parse(
                    v.toStringAsFixed(2),
                  );
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _cardWrapper(
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('lyrics_slide_instant_play_switch'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                activeThumbColor: _accentGreen,
                title: const Text(
                  '滑动歌词免抬手直接播放',
                  style: TextStyle(
                    color: _inkPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  '默认关闭（长按滑动抬手后播放）；开启后滑到哪句直接播放该句',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                value: cfg.slideLyricsInstantPlay,
                onChanged: (v) {
                  cfg.slideLyricsInstantPlay = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '自定义 App 播放界面歌词颜色',
                subtitle: '默认关闭（保留原封面智能自适应纯白/深墨蓝配色）；开启后独立设置播放页歌词颜色，不影响桌面歌词',
                value: cfg.playerLyricsCustomColorEnabled,
                onChanged: (v) {
                  cfg.playerLyricsCustomColorEnabled = v;
                  _notifyChanged();
                },
              ),
              if (cfg.playerLyricsCustomColorEnabled) ...[
                const Divider(height: 1, color: _borderSoft),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildColorPaletteWithPicker(
                        title: '播放界面高亮歌词颜色',
                        presets: const [
                          0xFFFFFFFF,
                          0xFF3BF58A,
                          0xFF38BDF8,
                          0xFFFFD166,
                          0xFFFF6B95,
                          0xFFC084FC,
                          0xFF14263B,
                        ],
                        currentArgb: cfg.playerLyricsHighlightColor,
                        pickerKeyId: 'player_highlight',
                        onSelected: (argb) {
                          cfg.playerLyricsHighlightColor = argb;
                          _notifyChanged();
                        },
                      ),
                      const SizedBox(height: 12),
                      _buildColorPaletteWithPicker(
                        title: '播放界面非高亮歌词颜色',
                        presets: const [
                          0xFFE8F4FF,
                          0xFFB0C4DE,
                          0xFFA7F3D0,
                          0xFFFDE68A,
                          0xFFFBCFE8,
                          0xFF5D748B,
                        ],
                        currentArgb: cfg.playerLyricsNormalColor,
                        pickerKeyId: 'player_normal',
                        onSelected: (argb) {
                          cfg.playerLyricsNormalColor = argb;
                          _notifyChanged();
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _sectionHeader(
          title: '歌词在线自动适配',
          subtitle: '按声纹/元数据精准匹配多词库时间轴，支持双语与实时偏移校准',
        ),
        const SizedBox(height: 10),
        _cardWrapper(
          child: Column(
            children: [
              _switchRow(
                title: '开启歌词在线自动适配',
                subtitle: '播放本地或远程曲库无歌词歌曲时自动在线检索匹配',
                value: cfg.autoAdaptEnabled,
                onChanged: (v) {
                  cfg.autoAdaptEnabled = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '优先读取音频内嵌歌词标签',
                subtitle: '优先解析 FLAC Vorbis / ID3v2 USLT 内嵌歌词与同目录 .lrc',
                value: cfg.preferEmbeddedFirst,
                onChanged: (v) {
                  cfg.preferEmbeddedFirst = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '自动适配双语翻译歌词',
                subtitle: '外语曲目优先匹配中文对照翻译',
                value: cfg.enableBilingualTranslation,
                onChanged: (v) {
                  cfg.enableBilingualTranslation = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '支持逐字时间轴 (.yrc / .qrc)',
                subtitle: '启用高精度毫秒级逐字同步解析',
                value: cfg.enableWordByWordTiming,
                onChanged: (v) {
                  cfg.enableWordByWordTiming = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '自动缓存已适配歌词到本地',
                subtitle: '离线播放时直接复用已匹配的高精度歌词',
                value: cfg.cacheToLocal,
                onChanged: (v) {
                  cfg.cacheToLocal = v;
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '在线歌词匹配源（可多选）',
                style: TextStyle(
                  color: _inkPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: LyricsAdaptConfig.allAvailableSources.map((source) {
                  final active = cfg.enabledSources.contains(source);
                  return FilterChip(
                    label: Text(source),
                    selected: active,
                    backgroundColor: const Color(0xFFF0F5FA),
                    selectedColor: _accentGreen.withValues(alpha: 0.15),
                    checkmarkColor: _accentGreen,
                    side: BorderSide(
                      color: active ? _accentGreen : const Color(0xFFD5E3F0),
                    ),
                    labelStyle: TextStyle(
                      color: active ? _accentGreen : _inkPrimary,
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                    onSelected: (selected) {
                      if (selected) {
                        if (!cfg.enabledSources.contains(source)) {
                          cfg.enabledSources.add(source);
                        }
                      } else if (cfg.enabledSources.length > 1) {
                        cfg.enabledSources.remove(source);
                      }
                      _notifyChanged();
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '全局歌词时间轴偏移校准',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${cfg.offsetSeconds >= 0 ? '+' : ''}${cfg.offsetSeconds.toStringAsFixed(1)}s',
                    style: const TextStyle(
                      color: _accentGreen,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      cfg.offsetSeconds = 0.0;
                      _notifyChanged();
                    },
                    child: const Text(
                      '重置',
                      style: TextStyle(fontSize: 12, color: _inkSecondary),
                    ),
                  ),
                ],
              ),
              Slider(
                value: cfg.offsetSeconds.clamp(-2.0, 2.0),
                min: -2.0,
                max: 2.0,
                divisions: 40,
                activeColor: _accentGreen,
                onChanged: (v) {
                  cfg.offsetSeconds = double.parse(v.toStringAsFixed(1));
                  _notifyChanged();
                },
              ),
              const Text(
                '负值提前显示歌词，正值延后显示歌词，调整后实时作用于主播放界面。',
                style: TextStyle(color: _inkSecondary, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // 模块 4：默认播放音质选择 + 专业音频引擎与全非加密格式支持
  // ===========================================================================
  Widget _buildAudioEngineTab() {
    final audio = _settings.audio;
    const qualityMeta = <({AudioQuality q, String title, String spec})>[
      (
        q: AudioQuality.hiRes,
        title: '母带级 Hi-Res / DSD 无损',
        spec: 'FLAC / WAV / ALAC / DSD · 最高 32bit / 384kHz 源码直出',
      ),
      (
        q: AudioQuality.sq,
        title: '超品无损 SQ (CD 级)',
        spec: 'FLAC / APE / ALAC · 16bit / 44.1kHz ~ 48kHz (~1000kbps)',
      ),
      (
        q: AudioQuality.hq,
        title: '极高音质 HQ',
        spec: 'MP3 / AAC / OGG / OPUS · 320kbps 高码率流畅播放',
      ),
      (
        q: AudioQuality.standard,
        title: '标准音质 (128kbps)',
        spec: '省流模式，适合弱网环境快速加载在线音源',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(title: '默认播放音质', subtitle: '切换后实时同步主界面音质档位与解码输出管线'),
        const SizedBox(height: 10),
        _cardWrapper(
          child: Column(
            children: List.generate(qualityMeta.length, (i) {
              final item = qualityMeta[i];
              final selected = audio.defaultQuality == item.q;
              return Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      audio.defaultQuality = item.q;
                      _notifyChanged();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            selected
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            color: selected ? _accentGreen : _inkSecondary,
                            size: 21,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  style: TextStyle(
                                    color: selected
                                        ? _accentGreen
                                        : _inkPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.spec,
                                  style: const TextStyle(
                                    color: _inkSecondary,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? _accentGreen.withValues(alpha: 0.14)
                                  : const Color(0xFFF0F5FA),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              item.q.badgeLabel,
                              style: TextStyle(
                                color: selected ? _accentGreen : _inkSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (i < qualityMeta.length - 1)
                    const Divider(height: 1, color: _borderSoft),
                ],
              );
            }),
          ),
        ),
        const SizedBox(height: 12),
        _cardWrapper(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'USB DAC 独占源码直通',
                            style: TextStyle(
                              color: _inkPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            audio.usbDacDirectMode
                                ? '自动定向路由外置解码耳放，Android 14+ 锁定 Bit-Perfect 绕过系统 SRC 重采样'
                                : '已关闭：外置 USB DAC 将沿用系统默认混音链路输出',
                            style: const TextStyle(
                              color: _inkSecondary,
                              fontSize: 11.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Switch(
                      key: const ValueKey('usb_dac_direct_mode_switch'),
                      value: audio.usbDacDirectMode,
                      activeThumbColor: _themeAccent,
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        audio.usbDacDirectMode = v;
                        _notifyChanged();
                      },
                    ),
                  ],
                ),
              ),
              _buildUsbDacStatusSection(audio),
              if (audio.usbDacDirectMode) ...[
                const Divider(height: 1, color: _borderSoft),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '直通时旁路内置音效 (Bit-Perfect)',
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              '外置 DAC 接入时跳过 16-bit 处理器与系统音效，保留原始 24/32-bit 高解析直出',
                              style: TextStyle(
                                color: _inkSecondary,
                                fontSize: 11,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        key: const ValueKey('usb_dac_bypass_dsp_switch'),
                        value: audio.usbDacBypassDsp,
                        activeThumbColor: _themeAccent,
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          audio.usbDacBypassDsp = v;
                          _notifyChanged();
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: _borderSoft),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '拔出 DAC 时自动暂停播放',
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              '小尾巴或解码耳放断开连接时立即暂停，防止手机扬声器突然外放',
                              style: TextStyle(
                                color: _inkSecondary,
                                fontSize: 11,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        key: const ValueKey('usb_dac_auto_pause_switch'),
                        value: audio.usbDacAutoPauseOnUnplug,
                        activeThumbColor: _themeAccent,
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          audio.usbDacAutoPauseOnUnplug = v;
                          _notifyChanged();
                        },
                      ),
                    ],
                  ),
                ),
              ],
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '无缝播放 (Gapless Playback)',
                subtitle: '消除现场专辑与古典乐章曲目间的静音停顿',
                value: audio.gaplessPlayback,
                onChanged: (v) {
                  audio.gaplessPlayback = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '允许与其他应用同时播放',
                            style: TextStyle(
                              color: _inkPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            audio.allowMixWithOthers
                                ? '已开启混音模式：不抢占系统音频焦点，与游戏/视频/语音同时发声且不自动暂停'
                                : '开启后播放音乐不打断其他应用声音，其他应用发声时本应用也不会自动暂停',
                            style: const TextStyle(
                              color: _inkSecondary,
                              fontSize: 11.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Switch(
                      key: const ValueKey('allow_mix_with_others_switch'),
                      value: audio.allowMixWithOthers,
                      activeThumbColor: _themeAccent,
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        audio.allowMixWithOthers = v;
                        _notifyChanged();
                      },
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _borderSoft),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '智能跳过片头片尾静音',
                                style: TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                audio.skipSilenceEnabled
                                    ? '自动裁剪超长静音前奏/尾奏，仅保留 ${audio.silenceGapSeconds.toStringAsFixed(1)} 秒自然间隔并平滑淡出切歌'
                                    : '自动检测歌曲开头与结尾无声段落，像跳过片头片尾一样直达音乐',
                                style: const TextStyle(
                                  color: _inkSecondary,
                                  fontSize: 11.5,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          key: const ValueKey('skip_silence_enabled_switch'),
                          value: audio.skipSilenceEnabled,
                          activeThumbColor: _themeAccent,
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            audio.skipSilenceEnabled = v;
                            unawaited(
                              SilenceTrimService.instance.configureNative(
                                enabled: v,
                                thresholdDb: audio.silenceThresholdDb,
                              ),
                            );
                            _notifyChanged();
                          },
                        ),
                      ],
                    ),
                    if (audio.skipSilenceEnabled) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                        decoration: BoxDecoration(
                          color: _themeAccent.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _themeAccent.withValues(alpha: 0.16),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '有声到无声保留间隔',
                                    style: TextStyle(
                                      color: _inkPrimary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${audio.silenceGapSeconds.toStringAsFixed(1)} 秒',
                                  key: const ValueKey(
                                    'silence_gap_seconds_value',
                                  ),
                                  style: TextStyle(
                                    color: _themeAccent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 14,
                                ),
                              ),
                              child: Slider(
                                key: const ValueKey(
                                  'silence_gap_seconds_slider',
                                ),
                                value: audio.silenceGapSeconds.clamp(0.5, 3.0),
                                min: 0.5,
                                max: 3.0,
                                divisions: 5,
                                activeColor: _themeAccent,
                                onChanged: (val) {
                                  final snapped =
                                      ((val * 2).round() / 2.0).clamp(0.5, 3.0);
                                  if ((snapped - audio.silenceGapSeconds)
                                          .abs() >
                                      0.01) {
                                    audio.silenceGapSeconds = snapped;
                                    _notifyChanged();
                                  }
                                },
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              '静音判定灵敏度',
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: const [
                                (db: -52, label: '柔和 (-52dB)'),
                                (db: -45, label: '标准 (-45dB)'),
                                (db: -38, label: '激进 (-38dB)'),
                              ].map((opt) {
                                final active =
                                    audio.silenceThresholdDb == opt.db;
                                return ChoiceChip(
                                  key: ValueKey(
                                    'silence_threshold_chip_${opt.db}',
                                  ),
                                  label: Text(opt.label),
                                  selected: active,
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  backgroundColor: const Color(0xFFF0F5FA),
                                  selectedColor: _accentGreen.withValues(
                                    alpha: 0.15,
                                  ),
                                  checkmarkColor: _accentGreen,
                                  side: BorderSide(
                                    color: active
                                        ? _accentGreen
                                        : const Color(0xFFD5E3F0),
                                  ),
                                  labelStyle: TextStyle(
                                    color: active ? _accentGreen : _inkPrimary,
                                    fontSize: 11,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                  onSelected: (_) {
                                    audio.silenceThresholdDb = opt.db;
                                    unawaited(
                                      SilenceTrimService.instance
                                          .configureNative(
                                            enabled: audio.skipSilenceEnabled,
                                            thresholdDb: opt.db,
                                          ),
                                    );
                                    _notifyChanged();
                                  },
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: 'ReplayGain 专业响度均衡',
                subtitle: '读取音轨增益标签，保持不同专辑间音量一致',
                value: audio.replayGainEnabled,
                onChanged: (v) {
                  audio.replayGainEnabled = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '仅 Wi-Fi 下自动播放无损 / Hi-Res',
                subtitle: '蜂窝移动网络自动回落至 320kbps HQ 节省流量',
                value: audio.wifiOnlyLossless,
                onChanged: (v) {
                  audio.wifiOnlyLossless = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '输出采样率策略',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: OutputSampleRateMode.values.map((m) {
                        final active = audio.sampleRateMode == m;
                        return ChoiceChip(
                          label: Text(m.label),
                          selected: active,
                          backgroundColor: const Color(0xFFF0F5FA),
                          selectedColor: _accentGreen.withValues(alpha: 0.15),
                          checkmarkColor: _accentGreen,
                          side: BorderSide(
                            color: active
                                ? _accentGreen
                                : const Color(0xFFD5E3F0),
                          ),
                          labelStyle: TextStyle(
                            color: active ? _accentGreen : _inkPrimary,
                            fontSize: 11.5,
                            fontWeight: active
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                          onSelected: (_) {
                            audio.sampleRateMode = m;
                            _notifyChanged();
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 支持的非加密主流专业音频格式矩阵
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.high_quality_rounded,
                    color: _accentGreen,
                    size: 18,
                  ),
                  SizedBox(width: 6),
                  Text(
                    '已支持的主流非加密专业音频格式',
                    style: TextStyle(
                      color: _inkPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '标准开源与无损解码引擎，专注非加密纯净音源，保留母带动态范围',
                style: TextStyle(color: _inkSecondary, fontSize: 11.5),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AudioFormatRegistry.allFormats.map((fmt) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: fmt.isLossless
                          ? _accentGreen.withValues(alpha: 0.10)
                          : const Color(0xFFF0F5FA),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: fmt.isLossless
                            ? _accentGreen.withValues(alpha: 0.35)
                            : _borderSoft,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${fmt.code} (${fmt.extensions.join("/")})',
                          style: TextStyle(
                            color: fmt.isLossless ? _accentGreen : _inkPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          fmt.maxSpec,
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // 模块 5：下载管理（下载策略配置 + 下载记录）
  // ===========================================================================
  Future<void> _refreshAudioCacheList() async {
    if (_loadingAudioCache) return;
    setState(() => _loadingAudioCache = true);
    try {
      final entries = await AudioCacheService.listCachedEntries();
      final summary = await AudioCacheService.getCacheSummary();
      if (!mounted) return;
      setState(() {
        _cachedAudioEntries = entries;
        _cachedAudioTotalBytes = summary.totalBytes;
        _cachedAudioDir = summary.directoryPath;
        _audioCacheLoadedOnce = true;
      });
    } finally {
      if (mounted) setState(() => _loadingAudioCache = false);
    }
  }

  String _formatCacheBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }

  Widget _buildDownloadManagerTab() {
    final dl = _settings.download;
    if (!_audioCacheLoadedOnce && !_loadingAudioCache) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_audioCacheLoadedOnce && !_loadingAudioCache) {
          unawaited(_refreshAudioCacheList());
        }
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          title: '本地歌曲缓存管理',
          subtitle: '按播放原音质与标准音频格式（FLAC / MP3 / M4A / WAV）自动缓存，下次同音质秒开',
        ),
        const SizedBox(height: 10),
        _cardWrapper(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '缓存所有音乐（永久保留）',
                          style: TextStyle(
                            color: _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          dl.playbackCacheEnabled
                              ? '开启：听过的网络/NAS 歌曲永久缓存到本地，播完不清理，下次同音质秒开'
                              : '已关闭：不永久保存听过的歌曲（已手动缓存的旧歌不受影响，切歌临时缓冲播完自动清空）',
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    key: const ValueKey('playback_cache_enabled_switch'),
                    value: dl.playbackCacheEnabled,
                    activeThumbColor: _themeAccent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      dl.playbackCacheEnabled = v;
                      if (!v) {
                        AudioCacheService.cancelBackgroundDownloads();
                      }
                      _downloadBannerText = v
                          ? '已开启永久缓存：所有听过的歌曲与预缓存将永久保留不清理'
                          : '已关闭永久缓存：切歌预加载临时文件将在播完后自动清空';
                      _notifyChanged();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: _borderSoft),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '切歌预加载缓存（无缝切歌）',
                          style: TextStyle(
                            color: _inkPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          dl.nextTrackPreloadEnabled
                              ? '当前歌播到 ${dl.preloadTriggerPercent}% 时自动预缓下一首前 ${dl.preloadCachePercent}%，切歌秒播并后台续传'
                              : '已关闭：切歌时不提前预加载下一首网络曲目',
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    key: const ValueKey('next_track_preload_enabled_switch'),
                    value: dl.nextTrackPreloadEnabled,
                    activeThumbColor: _themeAccent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      dl.nextTrackPreloadEnabled = v;
                      if (!v) {
                        unawaited(PreloadStreamProxy.clearAllTemp());
                      }
                      _downloadBannerText = v
                          ? '已开启切歌预加载（触发 ${dl.preloadTriggerPercent}% · 预缓 ${dl.preloadCachePercent}%）'
                          : '已关闭切歌预加载缓存';
                      _notifyChanged();
                    },
                  ),
                ],
              ),
              if (dl.nextTrackPreloadEnabled) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                  decoration: BoxDecoration(
                    color: _themeAccent.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _themeAccent.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '触发预加载进度阈值',
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${dl.preloadTriggerPercent}%',
                            key: const ValueKey('preload_trigger_percent_value'),
                            style: TextStyle(
                              color: _themeAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 7,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                        ),
                        child: Slider(
                          key: const ValueKey('preload_trigger_percent_slider'),
                          value: dl.preloadTriggerPercent.toDouble().clamp(
                            30.0,
                            80.0,
                          ),
                          min: 30,
                          max: 80,
                          divisions: 10,
                          activeColor: _themeAccent,
                          onChanged: (val) {
                            final next = ((val / 5).round() * 5).clamp(30, 80);
                            if (next != dl.preloadTriggerPercent) {
                              dl.preloadTriggerPercent = next;
                              _notifyChanged();
                            }
                          },
                        ),
                      ),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '下一首预缓存比例阈值',
                              style: TextStyle(
                                color: _inkPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${dl.preloadCachePercent}%',
                            key: const ValueKey('preload_cache_percent_value'),
                            style: TextStyle(
                              color: _themeAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 7,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                        ),
                        child: Slider(
                          key: const ValueKey('preload_cache_percent_slider'),
                          value: dl.preloadCachePercent.toDouble().clamp(
                            30.0,
                            100.0,
                          ),
                          min: 30,
                          max: 100,
                          divisions: 14,
                          activeColor: _themeAccent,
                          onChanged: (val) {
                            final next = ((val / 5).round() * 5).clamp(30, 100);
                            if (next != dl.preloadCachePercent) {
                              dl.preloadCachePercent = next;
                              _notifyChanged();
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              const Divider(height: 1, color: _borderSoft),
              const SizedBox(height: 10),
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: _accentGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.storage_rounded,
                      color: _accentGreen,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '已缓存 ${_cachedAudioEntries.length} 首 · ${_formatCacheBytes(_cachedAudioTotalBytes)} / 512 MB',
                          key: const ValueKey('audio_cache_summary_text'),
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _cachedAudioDir.isNotEmpty
                              ? _cachedAudioDir
                              : '仅更换音质或本地无缓存时才重新加载音源',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新缓存列表',
                    onPressed: _loadingAudioCache ? null : _refreshAudioCacheList,
                    icon: _loadingAudioCache
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _accentGreen,
                            ),
                          )
                        : const Icon(
                            Icons.refresh_rounded,
                            color: _inkSecondary,
                            size: 20,
                          ),
                  ),
                  if (_cachedAudioEntries.isNotEmpty)
                    TextButton(
                      key: const ValueKey('clear_all_audio_cache_btn'),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFEF4444),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () async {
                        await AudioCacheService.clearAll();
                        await _refreshAudioCacheList();
                        if (mounted) {
                          setState(() {
                            _downloadBannerText = '已清空全部本地歌曲播放缓存';
                          });
                        }
                      },
                      child: const Text(
                        '一键清空',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              if (_cachedAudioEntries.isEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  dl.playbackCacheEnabled
                      ? '暂无本地播放缓存；播放任意在线或 NAS 歌曲后，将按当前音质自动保存为标准音频文件。'
                      : '暂无本地播放缓存；当前已关闭听歌自动缓存，如需缓存请开启上方开关。',
                  style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
              ] else ...[
                const SizedBox(height: 10),
                const Divider(height: 1, color: _borderSoft),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _cachedAudioEntries.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: _borderSoft),
                    itemBuilder: (_, idx) {
                      final item = _cachedAudioEntries[idx];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _accentGreen.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                item.formatCode,
                                style: const TextStyle(
                                  color: _accentGreen,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (item.hasLyrics) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFF0EA5E9,
                                  ).withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'LRC',
                                  style: TextStyle(
                                    color: Color(0xFF0284C7),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: _inkPrimary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '${item.artist.isNotEmpty ? '${item.artist} · ' : ''}${item.qualityLabel} · ${item.formattedSize}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: _inkSecondary,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '删除该首缓存',
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () async {
                                await AudioCacheService.deleteFile(item.filePath);
                                await _refreshAudioCacheList();
                              },
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: _inkSecondary,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _sectionHeader(
          title: '无损下载管理',
          subtitle: '支持离线保存非加密无损音频、自动内嵌专辑封面与 .lrc 歌词',
        ),
        const SizedBox(height: 10),
        // 下载策略配置卡片（统一 horizontal: 16 严格左对齐）
        _cardWrapper(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '默认下载音质',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: AudioQuality.values.map((q) {
                        final active = dl.downloadQuality == q;
                        return ChoiceChip(
                          label: Text(q.badgeLabel),
                          selected: active,
                          backgroundColor: const Color(0xFFF0F5FA),
                          selectedColor: _accentGreen.withValues(alpha: 0.15),
                          checkmarkColor: _accentGreen,
                          side: BorderSide(
                            color: active
                                ? _accentGreen
                                : const Color(0xFFD5E3F0),
                          ),
                          labelStyle: TextStyle(
                            color: active ? _accentGreen : _inkPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) {
                            dl.downloadQuality = q;
                            _notifyChanged();
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _borderSoft),
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                title: const Text(
                  '下载保存目录',
                  style: TextStyle(
                    color: _inkPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  dl.saveDirectory,
                  style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(
                  Icons.folder_open_rounded,
                  color: _accentGreen,
                  size: 20,
                ),
                onTap: _openEditDownloadPathDialog,
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '下载前每次提醒选择目录与音质',
                subtitle: '关闭后将按上方默认目录永久生效；如需每次弹窗选择目录可在此重新开启',
                value: dl.alwaysAskDownloadPath,
                onChanged: (v) {
                  dl.alwaysAskDownloadPath = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '仅在 Wi-Fi 网络下下载',
                subtitle: '避免无损大文件消耗移动流量',
                value: dl.wifiOnlyDownload,
                onChanged: (v) {
                  dl.wifiOnlyDownload = v;
                  _notifyChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              _switchRow(
                title: '下载时自动内嵌高清封面与 .lrc 歌词',
                subtitle: '导出到任意专业播放器均可完整识别标签',
                value: dl.embedCoverAndLyrics,
                onChanged: (v) {
                  dl.embedCoverAndLyrics = v;
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 下载记录列表
        Row(
          children: [
            Text(
              '下载记录 (${dl.tasks.length})',
              style: const TextStyle(
                color: _inkPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            if (widget.currentSong != null)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _accentGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: Size.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _isDownloadingCurrent ? null : _downloadCurrentSong,
                icon: const Icon(Icons.download_rounded, size: 15),
                label: Text(
                  _isDownloadingCurrent ? '下载中...' : '下载当前曲目',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (dl.tasks.isNotEmpty)
              TextButton(
                onPressed: () {
                  dl.tasks.clear();
                  _notifyChanged();
                },
                child: const Text(
                  '清空记录',
                  style: TextStyle(color: _inkSecondary, fontSize: 12),
                ),
              ),
          ],
        ),
        if (_downloadBannerText != null) ...[
          const SizedBox(height: 6),
          Text(
            _downloadBannerText!,
            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
          ),
        ],
        const SizedBox(height: 4),
        if (dl.tasks.isEmpty)
          _cardWrapper(
            padding: const EdgeInsets.all(18),
            child: const Center(
              child: Text(
                '暂无下载记录',
                style: TextStyle(color: _inkSecondary, fontSize: 12.5),
              ),
            ),
          )
        else
          ...dl.tasks.map((task) {
            final isDone = task.status == DownloadStatus.completed;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _borderSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        isDone
                            ? Icons.check_circle_rounded
                            : Icons.downloading_rounded,
                        color: isDone ? _accentGreen : const Color(0xFF2563EB),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        isDone
                            ? task.fileSizeLabel
                            : '${(task.progress * 100).round()}%',
                        style: TextStyle(
                          color: isDone
                              ? _accentGreen
                              : const Color(0xFF2563EB),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${task.artist} · ${task.formatSpec}',
                    style: const TextStyle(color: _inkSecondary, fontSize: 11),
                  ),
                  if (!isDone) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: task.progress,
                        minHeight: 5,
                        backgroundColor: const Color(0xFFE5EFF8),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          _accentGreen,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Future<void> _downloadCurrentSong() async {
    final song = widget.currentSong;
    if (song == null || _isDownloadingCurrent) return;

    AudioQuality chosenQuality = _settings.download.downloadQuality;
    String chosenDir = _settings.download.saveDirectory;
    bool chosenDownloadLyrics = _settings.download.embedCoverAndLyrics;

    if (_settings.download.alwaysAskDownloadPath) {
      final res = await DownloadConfirmDialog.show(
        context,
        song: song,
        settings: _settings,
      );
      if (res == null || !mounted) return;
      chosenQuality = res.quality;
      chosenDir = res.directory;
      chosenDownloadLyrics = res.downloadLyrics;
      _settings.download.saveDirectory = chosenDir;
      _settings.download.downloadQuality = chosenQuality;
      _settings.download.embedCoverAndLyrics = chosenDownloadLyrics;
      if (res.makePermanent) {
        _settings.download.alwaysAskDownloadPath = false;
      }
      _notifyChanged();
    } else {
      final avail = availableDownloadQualitiesForSong(song, _settings);
      if (!avail.contains(chosenQuality)) chosenQuality = avail.first;
    }

    final task = DownloadTask(
      id: 'dl_${DateTime.now().millisecondsSinceEpoch}',
      title: song.title,
      artist: song.artist,
      formatSpec: song.isSwitchableOnlineTrack
          ? chosenQuality.badgeLabel
          : (song.formatCode ?? song.quality.badgeLabel),
      fileSizeLabel: '下载中',
      progress: 0.02,
      status: DownloadStatus.downloading,
    );
    _settings.download.tasks.insert(0, task);
    setState(() {
      _isDownloadingCurrent = true;
      _downloadBannerText = '正在下载「${song.title}」到 $chosenDir ...';
    });
    _notifyChanged();

    try {
      final savedPath = await RealDownloadService.downloadSong(
        song: song,
        settings: _settings,
        task: task,
        overrideQuality: chosenQuality,
        overrideDirectory: chosenDir,
        overrideDownloadLyrics: chosenDownloadLyrics,
        onProgress: () {
          if (mounted) setState(() {});
        },
      );
      if (!mounted) return;
      setState(() {
        _isDownloadingCurrent = false;
        _downloadBannerText = '已保存至：$savedPath';
      });
      _notifyChanged();
    } catch (e) {
      if (!mounted) return;
      task.status = DownloadStatus.paused;
      setState(() {
        _isDownloadingCurrent = false;
        _downloadBannerText = '下载失败：$e';
      });
      _notifyChanged();
    }
  }

  Future<void> _openEditDownloadPathDialog() async {
    final picked = await LocalDirectoryPickerDialog.show(
      context,
      initialPath: _settings.download.saveDirectory,
      title: '选择下载保存目录',
    );
    if (picked != null && picked.isNotEmpty) {
      _settings.download.saveDirectory = picked;
      _notifyChanged();
    }
  }

  // ===========================================================================
  // 通用 UI 辅助组件
  // ===========================================================================
  Widget _sectionHeader({
    required String title,
    required String subtitle,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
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
                style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing],
      ],
    );
  }

  Widget _cardWrapper({
    Key? key,
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      key: key,
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _borderSoft),
      ),
      child: Material(color: Colors.transparent, child: child),
    );
  }

  Widget _buildUsbDacStatusSection(AudioEngineConfig audio) {
    return ValueListenableBuilder<UsbDacStatus>(
      valueListenable: UsbDacService.instance.status,
      builder: (context, dac, _) {
        final dev = dac.activeDevice;
        final isActive = dac.isExclusiveOutputActive;
        final badgeBg = dac.bitPerfectActive
            ? _accentGreen.withValues(alpha: 0.14)
            : isActive
            ? const Color(0xFF0EA5E9).withValues(alpha: 0.14)
            : const Color(0xFFEEF4FA);
        final badgeFg = dac.bitPerfectActive
            ? _accentGreen
            : isActive
            ? const Color(0xFF0284C7)
            : _inkSecondary;

        return Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: const Color(0xFFF6FAFE),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isActive
                  ? badgeFg.withValues(alpha: 0.35)
                  : _borderSoft,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: isActive
                          ? badgeFg
                          : const Color(0xFF94A3B8),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      dev?.productName ?? '未检测到外置 USB DAC',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      dac.modeBadgeLabel,
                      style: TextStyle(
                        color: badgeFg,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                dac.statusMessage,
                style: const TextStyle(
                  color: _inkSecondary,
                  fontSize: 11,
                  height: 1.35,
                ),
              ),
              if (dev != null) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _usbDacSpecChip(dev.uacVersion),
                    if (dev.vidPidHex.isNotEmpty)
                      _usbDacSpecChip('USB ${dev.vidPidHex}'),
                    if (dac.activeSampleRate > 0)
                      _usbDacSpecChip(
                        '${UsbDacFormatPlanner.formatSampleRate(dac.activeSampleRate)} / ${dac.activeBitDepth > 0 ? dac.activeBitDepth : dev.maxBitDepth}-bit',
                      ),
                    if (dev.maxSampleRate > 0)
                      _usbDacSpecChip(
                        '最高 ${UsbDacFormatPlanner.formatSampleRate(dev.maxSampleRate)}',
                      ),
                  ],
                ),
              ],
              if (dac.devices.length > 1) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: dac.devices.map((item) {
                    final selected = item.id == dev?.id;
                    return ChoiceChip(
                      label: Text(item.productName),
                      selected: selected,
                      backgroundColor: Colors.white,
                      selectedColor: _accentGreen.withValues(alpha: 0.14),
                      checkmarkColor: _accentGreen,
                      side: BorderSide(
                        color: selected
                            ? _accentGreen
                            : const Color(0xFFD5E3F0),
                      ),
                      labelStyle: TextStyle(
                        color: selected ? _accentGreen : _inkPrimary,
                        fontSize: 11,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                      onSelected: (_) {
                        audio.preferredUsbDacId = item.id;
                        unawaited(UsbDacService.instance.selectDevice(item.id));
                        _notifyChanged();
                      },
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      unawaited(UsbDacService.instance.rescan());
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: Colors.white,
                      foregroundColor: _inkPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: const BorderSide(color: _borderSoft),
                      ),
                    ),
                    icon: const Icon(Icons.usb_rounded, size: 14),
                    label: const Text(
                      '重新扫描 DAC',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (dev != null && dev.usbDeviceId > 0 && !dev.hasUsbPermission) ...[
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        unawaited(
                          UsbDacService.instance.requestUsbPermission(
                            usbDeviceId: dev.usbDeviceId,
                          ),
                        );
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: _accentGreen.withValues(alpha: 0.12),
                        foregroundColor: _accentGreen,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.verified_user_outlined, size: 14),
                      label: const Text(
                        '授权读取 UAC 参数',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _usbDacSpecChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _borderSoft),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: _inkSecondary,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _switchRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      activeThumbColor: _accentGreen,
      title: Text(
        title,
        style: const TextStyle(
          color: _inkPrimary,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  InputDecoration _fieldDecoration(String label, {String? hint}) {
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

  Widget _dialogTextField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool obscureText = false,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      style: const TextStyle(color: _inkPrimary, fontSize: 13),
      decoration: _fieldDecoration(label, hint: hint),
    );
  }
}
