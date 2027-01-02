import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/gitee_service_models.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/app_log_service.dart';
import '../services/gitee_feedback_update_service_web.dart'
    if (dart.library.io) '../services/gitee_feedback_update_service_io.dart';
import 'app_themes.dart';

/// 设置页「功能开发与反馈需求」标签页（支持设备参数 + 运行时日志一键推送至 Gitee Issues）
class GiteeFeedbackTab extends StatefulWidget {
  const GiteeFeedbackTab({
    super.key,
    required this.settings,
    required this.currentSong,
    required this.onSettingsChanged,
  });

  final PlayerSettings settings;
  final SongInfo? currentSong;
  final VoidCallback onSettingsChanged;

  @override
  State<GiteeFeedbackTab> createState() => _GiteeFeedbackTabState();
}

class _GiteeFeedbackTabState extends State<GiteeFeedbackTab> {
  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  FeedbackCategory _category = FeedbackCategory.featureRequest;
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _contactCtrl = TextEditingController();
  late final TextEditingController _ownerCtrl;
  late final TextEditingController _repoCtrl;
  late final TextEditingController _feedbackDirCtrl;
  late final TextEditingController _tokenCtrl;

  bool _includeDeviceInfo = true;
  bool _includeRuntimeLogs = true;
  bool _showRepoConfig = false;
  bool _obscureToken = true;
  bool _isSubmitting = false;
  bool _isTestingRepo = false;
  String? _bannerText;
  bool _bannerOk = true;
  String? _lastIssueUrl;
  DeviceDiagnosticInfo? _cachedDiagnostics;

  GiteeConfig get _gitee => widget.settings.gitee;

  @override
  void initState() {
    super.initState();
    _ownerCtrl = TextEditingController(text: _gitee.owner);
    _repoCtrl = TextEditingController(text: _gitee.repo);
    _feedbackDirCtrl = TextEditingController(text: _gitee.normalizedFeedbackDir);
    _tokenCtrl = TextEditingController(text: _gitee.accessToken);
    _showRepoConfig = !_gitee.hasAccessToken;
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshDiagnostics());
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _contactCtrl.dispose();
    _ownerCtrl.dispose();
    _repoCtrl.dispose();
    _feedbackDirCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  String _buildAppStateSummary() {
    final s = widget.settings;
    final enabledSources = s.librarySources.where((e) => e.enabled).length;
    final enabledJs = s.customSources.where((e) => e.enabled).length;
    final song = widget.currentSong;
    final songDesc = song == null ? '无' : '${song.title} (${song.quality.badgeLabel})';
    return '曲库源 $enabledSources/${s.librarySources.length} · 自定义音源 $enabledJs/${s.customSources.length} · 自建歌单 ${s.customPlaylists.length} · 当前曲目 $songDesc';
  }

  Future<DeviceDiagnosticInfo> _refreshDiagnostics() async {
    final mq = mounted ? MediaQuery.maybeOf(context) : null;
    final screenDesc = mq == null
        ? '未知'
        : '${mq.size.width.toStringAsFixed(0)}×${mq.size.height.toStringAsFixed(0)} dp (DPR ${mq.devicePixelRatio.toStringAsFixed(2)})';
    final info = await GiteeFeedbackUpdateService.collectDeviceDiagnostics(
      screenMetrics: screenDesc,
      appStateSummary: _buildAppStateSummary(),
    );
    if (mounted) {
      setState(() => _cachedDiagnostics = info);
    }
    return info;
  }

  void _syncRepoConfigFromInputs() {
    _gitee.owner = _ownerCtrl.text.trim();
    _gitee.repo = _repoCtrl.text.trim();
    _gitee.feedbackDir = _feedbackDirCtrl.text.trim().isEmpty
        ? GiteeConfig.defaultFeedbackDir
        : _feedbackDirCtrl.text.trim();
    _gitee.accessToken = _tokenCtrl.text.trim();
    widget.onSettingsChanged();
  }

  Future<void> _testGiteeRepo() async {
    _syncRepoConfigFromInputs();
    setState(() {
      _isTestingRepo = true;
      _bannerText = null;
    });
    final res = await GiteeFeedbackUpdateService.testConnection(_gitee);
    if (!mounted) return;
    setState(() {
      _isTestingRepo = false;
      _bannerOk = res.ok;
      _bannerText = res.message;
    });
  }

  Future<FeedbackSubmissionPayload> _buildPayload() async {
    final diag = _includeDeviceInfo ? await _refreshDiagnostics() : null;
    final logs = _includeRuntimeLogs ? AppLogService.instance.exportRecentLogs(maxLines: 120) : '';
    return FeedbackSubmissionPayload(
      category: _category,
      title: _titleCtrl.text.trim(),
      description: _descCtrl.text.trim(),
      contact: _contactCtrl.text.trim(),
      includeDeviceInfo: _includeDeviceInfo,
      includeRuntimeLogs: _includeRuntimeLogs,
      deviceInfo: diag,
      runtimeLogs: logs,
    );
  }

  Future<void> _previewDiagnosticBundle() async {
    final payload = await _buildPayload();
    if (!mounted) return;
    final preview = '${payload.buildIssueTitle()}\n\n${payload.buildIssueBody()}';
    await showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('诊断参数与运行时日志预览', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: SingleChildScrollView(
            child: SelectableText(
              preview,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.45),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: preview));
              if (dctx.mounted) Navigator.of(dctx).pop();
              if (mounted) {
                setState(() {
                  _bannerOk = true;
                  _bannerText = '已复制完整诊断 Markdown 到剪贴板';
                });
              }
            },
            child: const Text('复制全文'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _submitToGitee() async {
    _syncRepoConfigFromInputs();
    if (_titleCtrl.text.trim().isEmpty) {
      setState(() {
        _bannerOk = false;
        _bannerText = '请先填写需求或反馈标题';
      });
      return;
    }
    setState(() {
      _isSubmitting = true;
      _bannerText = null;
      _lastIssueUrl = null;
    });
    final payload = await _buildPayload();
    final res = await GiteeFeedbackUpdateService.submitFeedback(
      config: _gitee,
      payload: payload,
    );
    if (!mounted) return;
    setState(() {
      _isSubmitting = false;
      _bannerOk = res.ok;
      _bannerText = res.message;
      _lastIssueUrl = res.issueUrl;
      if (res.ok) {
        _titleCtrl.clear();
        _descCtrl.clear();
      }
    });
  }

  Future<void> _copyAndOpenGiteeIssuePage() async {
    _syncRepoConfigFromInputs();
    final payload = await _buildPayload();
    final full = '${payload.buildIssueTitle()}\n\n${payload.buildIssueBody()}';
    await Clipboard.setData(ClipboardData(text: full));
    final opened = await GiteeFeedbackUpdateService.openExternalUrl(_gitee.newIssueWebUrl);
    if (!mounted) return;
    setState(() {
      _bannerOk = true;
      _bannerText = opened
          ? '已复制诊断与反馈内容并打开 Gitee 新建 Issue 页面'
          : '已复制完整诊断反馈到剪贴板，请前往 ${_gitee.newIssueWebUrl} 粘贴提交';
    });
  }

  @override
  Widget build(BuildContext context) {
    final diag = _cachedDiagnostics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(
          title: '功能开发与反馈需求',
          subtitle: '提交新功能建议或问题反馈，自动附带设备必要参数与 App 运行日志，写入 Gitee 仓库文件夹',
        ),
        const SizedBox(height: 12),

        _card(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '反馈类型',
                style: TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: FeedbackCategory.values.map((cat) {
                  final selected = _category == cat;
                  return ChoiceChip(
                    label: Text(cat.label),
                    selected: selected,
                    selectedColor: _accentGreen.withValues(alpha: 0.18),
                    labelStyle: TextStyle(
                      color: selected ? _accentGreen : _inkPrimary,
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                    side: BorderSide(color: selected ? _accentGreen : _borderSoft),
                    onSelected: (_) => setState(() => _category = cat),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleCtrl,
                style: const TextStyle(color: _inkPrimary, fontSize: 13),
                decoration: _inputDeco('标题 *', hint: '例如：希望增加桌面歌词悬浮窗 / 播放 FLAC 时偶发卡顿'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                maxLines: 4,
                minLines: 3,
                style: const TextStyle(color: _inkPrimary, fontSize: 13),
                decoration: _inputDeco(
                  '详细描述（选填）',
                  hint: '请描述期望的功能场景或问题复现步骤...',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _contactCtrl,
                style: const TextStyle(color: _inkPrimary, fontSize: 13),
                decoration: _inputDeco('联系方式（选填）', hint: '邮箱 / 微信 / Gitee ID，便于回复跟进'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        _card(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                activeThumbColor: _accentGreen,
                title: const Text(
                  '附带当前设备必要参数',
                  style: TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  diag == null
                      ? '自动采集机型、系统版本、ABI、屏幕参数、内存与曲库概要（不含密码）'
                      : '${diag.brand} ${diag.model} · ${diag.osVersion} · v${diag.appVersion}',
                  style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                value: _includeDeviceInfo,
                onChanged: (v) => setState(() => _includeDeviceInfo = v),
              ),
              const Divider(height: 1, color: _borderSoft),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                activeThumbColor: _accentGreen,
                title: const Text(
                  '附带 App 运行时日志',
                  style: TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '已采集 ${AppLogService.instance.count} 条应用内运行日志 + Android 进程 Logcat（已自动脱敏令牌）',
                  style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                value: _includeRuntimeLogs,
                onChanged: (v) => setState(() => _includeRuntimeLogs = v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: _previewDiagnosticBundle,
                      icon: const Icon(Icons.visibility_outlined, size: 16, color: _accentGreen),
                      label: const Text(
                        '预览将上报的参数与日志',
                        style: TextStyle(fontSize: 12, color: _accentGreen, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () {
                        AppLogService.instance.clear();
                        setState(() {
                          _bannerOk = true;
                          _bannerText = '已清空本地运行日志缓存';
                        });
                      },
                      icon: const Icon(Icons.delete_outline_rounded, size: 15, color: _inkSecondary),
                      label: const Text('清空日志', style: TextStyle(fontSize: 12, color: _inkSecondary)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        _card(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _showRepoConfig = !_showRepoConfig),
                child: Row(
                  children: [
                    const Icon(Icons.hub_rounded, size: 18, color: _accentGreen),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Gitee 推送目标配置',
                            style: TextStyle(
                              color: _inkPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${_gitee.repoFullPath}/${_gitee.normalizedFeedbackDir} · ${_gitee.hasAccessToken ? '已内置/配置令牌' : '未配置令牌'}',
                            style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _showRepoConfig ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: _inkSecondary,
                    ),
                  ],
                ),
              ),
              if (_showRepoConfig) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ownerCtrl,
                        onChanged: (_) => _syncRepoConfigFromInputs(),
                        style: const TextStyle(color: _inkPrimary, fontSize: 13),
                        decoration: _inputDeco('Gitee 用户名 (Owner)', hint: '例如 dream-feather-97'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _repoCtrl,
                        onChanged: (_) => _syncRepoConfigFromInputs(),
                        style: const TextStyle(color: _inkPrimary, fontSize: 13),
                        decoration: _inputDeco('仓库名 (Repo)', hint: '例如 xiangyue'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _feedbackDirCtrl,
                  onChanged: (_) => _syncRepoConfigFromInputs(),
                  style: const TextStyle(color: _inkPrimary, fontSize: 13),
                  decoration: _inputDeco(
                    '仓库反馈文件夹路径',
                    hint: '默认 feedback（将在仓库内自动创建文件夹并写入 .md）',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tokenCtrl,
                  obscureText: _obscureToken,
                  onChanged: (_) => _syncRepoConfigFromInputs(),
                  style: const TextStyle(color: _inkPrimary, fontSize: 13),
                  decoration: _inputDeco(
                    'Gitee 私人令牌 (Access Token)',
                    hint: '已内置默认令牌，如需更换请粘贴新的 Access Token',
                  ).copyWith(
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureToken ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 18,
                        color: _inkSecondary,
                      ),
                      onPressed: () => setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: _isTestingRepo ? null : _testGiteeRepo,
                    icon: _isTestingRepo
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: _accentGreen),
                          )
                        : const Icon(Icons.wifi_tethering_rounded, size: 16, color: _accentGreen),
                    label: const Text('测试 Gitee 连通性', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _accentGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _isSubmitting ? null : _submitToGitee,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.cloud_upload_rounded, size: 18),
                label: Text(
                  _isSubmitting ? '正在推送至 Gitee...' : '一键推送到 Gitee',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _inkPrimary,
                side: const BorderSide(color: _borderSoft),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: _isSubmitting ? null : _copyAndOpenGiteeIssuePage,
              icon: const Icon(Icons.open_in_new_rounded, size: 16, color: _accentGreen),
              label: const Text('复制并打开', style: TextStyle(fontSize: 12.5)),
            ),
          ],
        ),

        if (_bannerText != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _bannerOk
                  ? _accentGreen.withValues(alpha: 0.10)
                  : const Color(0xFFFEE2E2),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _bannerText!,
                  style: TextStyle(
                    color: _bannerOk ? const Color(0xFF0A7A2E) : const Color(0xFFB91C1C),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_lastIssueUrl != null && _lastIssueUrl!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => GiteeFeedbackUpdateService.openExternalUrl(_lastIssueUrl!),
                    icon: const Icon(Icons.link_rounded, size: 16, color: _accentGreen),
                    label: Text(
                      '在 Gitee 查看已创建的反馈文件',
                      style: const TextStyle(fontSize: 11.5, color: _accentGreen),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 设置页「Gitee 更新推送」标签页
class GiteeUpdateTab extends StatefulWidget {
  const GiteeUpdateTab({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  final PlayerSettings settings;
  final VoidCallback onSettingsChanged;

  @override
  State<GiteeUpdateTab> createState() => _GiteeUpdateTabState();
}

class _GiteeUpdateTabState extends State<GiteeUpdateTab> {
  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  late final TextEditingController _ownerCtrl;
  late final TextEditingController _repoCtrl;

  bool _isChecking = false;
  bool _isDownloading = false;
  double _downloadProgress = 0;
  String? _statusText;
  bool _statusOk = true;
  GiteeReleaseInfo? _latestRelease;

  GiteeConfig get _gitee => widget.settings.gitee;

  @override
  void initState() {
    super.initState();
    _ownerCtrl = TextEditingController(text: _gitee.owner);
    _repoCtrl = TextEditingController(text: _gitee.repo);
  }

  @override
  void dispose() {
    _ownerCtrl.dispose();
    _repoCtrl.dispose();
    super.dispose();
  }

  void _syncRepo() {
    _gitee.owner = _ownerCtrl.text.trim();
    _gitee.repo = _repoCtrl.text.trim();
    widget.onSettingsChanged();
  }

  Future<void> _checkUpdates() async {
    _syncRepo();
    setState(() {
      _isChecking = true;
      _statusText = '正在连接 Gitee Releases 检查最新版本...';
      _statusOk = true;
    });
    final res = await GiteeFeedbackUpdateService.checkLatestRelease(config: _gitee);
    if (!mounted) return;
    _gitee.lastCheckedAt = DateTime.now().toIso8601String();
    if (res.release != null) {
      _gitee.lastKnownLatestVersion = res.release!.tagName;
    }
    widget.onSettingsChanged();
    setState(() {
      _isChecking = false;
      _statusOk = res.ok;
      _statusText = res.message;
      if (res.release != null) {
        _latestRelease = res.release;
      }
    });
  }

  Future<void> _downloadAndInstall(GiteeReleaseInfo release) async {
    final url = release.apkDownloadUrl;
    if (url == null || url.isEmpty || !release.directDownload) {
      await GiteeFeedbackUpdateService.openExternalUrl(
        (url != null && url.isNotEmpty) ? url : release.htmlUrl,
      );
      return;
    }
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.02;
      _statusOk = true;
      _statusText = '正在准备下载 ${release.apkFileName ?? '安装包'}...';
    });
    final res = await GiteeFeedbackUpdateService.downloadAndInstallApk(
      downloadUrl: url,
      fileName: release.apkFileName ?? 'xiangyue-${release.version}.apk',
      onProgress: (p, msg) {
        if (!mounted) return;
        setState(() {
          _downloadProgress = p;
          _statusText = msg;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _isDownloading = false;
      _statusOk = res.ok;
      _statusText = res.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final release = _latestRelease;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(
          title: 'Gitee 版本更新推送',
          subtitle: '优先读取仓库根目录 version.json，自动兼容 Gitee Releases，支持端内下载安装',
        ),
        const SizedBox(height: 12),

        _card(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _accentGreen.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.system_update_rounded, color: _accentGreen, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '${AppVersionMeta.appName} v${AppVersionMeta.currentVersion}',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Build ${AppVersionMeta.currentBuildNumber} · ${AppVersionMeta.packageName}',
                      style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                    ),
                    if (_gitee.lastCheckedAt.isNotEmpty)
                      Text(
                        '上次检查：${_gitee.lastCheckedAt.replaceFirst('T', ' ').split('.').first}',
                        style: const TextStyle(color: _inkSecondary, fontSize: 11),
                      ),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _accentGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _isChecking || _isDownloading ? null : _checkUpdates,
                child: _isChecking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('检查更新', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        _card(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                activeThumbColor: _accentGreen,
                title: const Text(
                  '启动时自动检查 Gitee 更新',
                  style: TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  '打开《享乐》后静默查询 Gitee Releases 最新发行版',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                value: _gitee.autoCheckUpdateOnLaunch,
                onChanged: (v) {
                  setState(() => _gitee.autoCheckUpdateOnLaunch = v);
                  widget.onSettingsChanged();
                },
              ),
              const Divider(height: 1, color: _borderSoft),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                activeThumbColor: _accentGreen,
                title: const Text(
                  '发现新版本主动推送弹窗',
                  style: TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  '检测到更高版本号时在主界面弹窗展示更新日志与一键升级按钮',
                  style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                ),
                value: _gitee.enableUpdatePushDialog,
                onChanged: (v) {
                  setState(() => _gitee.enableUpdatePushDialog = v);
                  widget.onSettingsChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        _card(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Gitee 更新源仓库',
                style: TextStyle(color: _inkPrimary, fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                '公开仓库免令牌即可拉取 Releases；若为私有仓库，在「反馈需求」中填写私人令牌后会自动复用。',
                style: TextStyle(color: _inkSecondary, fontSize: 11.5, height: 1.4),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ownerCtrl,
                      onChanged: (_) => _syncRepo(),
                      style: const TextStyle(color: _inkPrimary, fontSize: 13),
                      decoration: _inputDeco('Gitee Owner', hint: 'dream-feather-97'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _repoCtrl,
                      onChanged: (_) => _syncRepo(),
                      style: const TextStyle(color: _inkPrimary, fontSize: 13),
                      decoration: _inputDeco('Gitee Repo', hint: 'xiangyue'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        if (_statusText != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _statusOk
                  ? _accentGreen.withValues(alpha: 0.10)
                  : const Color(0xFFFEE2E2),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _statusText!,
                  style: TextStyle(
                    color: _statusOk ? const Color(0xFF0A7A2E) : const Color(0xFFB91C1C),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_isDownloading) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _downloadProgress,
                    color: _accentGreen,
                    backgroundColor: _accentGreen.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ],
              ],
            ),
          ),
        ],

        if (release != null) ...[
          const SizedBox(height: 10),
          _card(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: release.hasNewerVersion
                            ? _accentGreen.withValues(alpha: 0.16)
                            : const Color(0xFFEAF3FB),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        release.hasNewerVersion ? '发现新版本 ${release.tagName}' : '远端最新 ${release.tagName}',
                        style: TextStyle(
                          color: release.hasNewerVersion ? _accentGreen : _inkSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (release.apkSizeLabel.isNotEmpty)
                      Text(
                        release.apkSizeLabel,
                        style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  release.name,
                  style: const TextStyle(color: _inkPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  release.body,
                  style: const TextStyle(color: _inkSecondary, fontSize: 12.5, height: 1.45),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: _accentGreen,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _isDownloading ? null : () => _downloadAndInstall(release),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: Text(
                          release.apkDownloadUrl != null ? '下载并安装 APK' : '前往 Gitee 下载',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _inkPrimary,
                        side: const BorderSide(color: _borderSoft),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: () => GiteeFeedbackUpdateService.openExternalUrl(release.htmlUrl),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16, color: _accentGreen),
                      label: const Text('Release 页', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 启动时发现 Gitee 新版本后的主动更新推送弹窗
class GiteeUpdatePushDialog extends StatefulWidget {
  const GiteeUpdatePushDialog({
    super.key,
    required this.release,
    required this.onIgnoreVersion,
  });

  final GiteeReleaseInfo release;
  final VoidCallback onIgnoreVersion;

  static Future<void> show(
    BuildContext context, {
    required GiteeReleaseInfo release,
    required VoidCallback onIgnoreVersion,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: !release.forceUpdate,
      builder: (_) => GiteeUpdatePushDialog(
        release: release,
        onIgnoreVersion: onIgnoreVersion,
      ),
    );
  }

  @override
  State<GiteeUpdatePushDialog> createState() => _GiteeUpdatePushDialogState();
}

class _GiteeUpdatePushDialogState extends State<GiteeUpdatePushDialog> {
  static const Color _accentGreen = Color(0xFF00C83C);
  bool _downloading = false;
  double _progress = 0;
  String? _status;

  Future<void> _startUpdate() async {
    final url = widget.release.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      await GiteeFeedbackUpdateService.openExternalUrl(widget.release.htmlUrl);
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _downloading = true;
      _progress = 0.02;
      _status = '正在下载更新包...';
    });
    final res = await GiteeFeedbackUpdateService.downloadAndInstallApk(
      downloadUrl: url,
      fileName: widget.release.apkFileName ?? 'xiangyue-${widget.release.version}.apk',
      onProgress: (p, msg) {
        if (!mounted) return;
        setState(() {
          _progress = p;
          _status = msg;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _status = res.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.release;
    return Theme(
      data: kLightDialogTheme,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Row(
          children: [
            const Icon(Icons.system_update_rounded, color: _accentGreen),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '发现新版本 ${r.tagName}',
                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前版本：v${AppVersionMeta.currentVersion} → 最新版本：${r.tagName}${r.apkSizeLabel.isNotEmpty ? '（${r.apkSizeLabel}）' : ''}',
                style: const TextStyle(color: Color(0xFF5D748B), fontSize: 12),
              ),
              const SizedBox(height: 10),
              Text(
                r.body,
                style: const TextStyle(color: Color(0xFF162A40), fontSize: 13, height: 1.5),
              ),
              if (_status != null) ...[
                const SizedBox(height: 12),
                Text(
                  _status!,
                  style: const TextStyle(color: Color(0xFF0A7A2E), fontSize: 12, fontWeight: FontWeight.w600),
                ),
                if (_downloading) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: _progress, color: _accentGreen),
                ],
              ],
            ],
          ),
        ),
        actions: [
          if (!r.forceUpdate)
            TextButton(
              onPressed: _downloading
                  ? null
                  : () {
                      widget.onIgnoreVersion();
                      Navigator.of(context).pop();
                    },
              child: const Text('忽略此版本', style: TextStyle(color: Color(0xFF5D748B))),
            ),
          if (!r.forceUpdate)
            TextButton(
              onPressed: _downloading ? null : () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _accentGreen, foregroundColor: Colors.white),
            onPressed: _downloading ? null : _startUpdate,
            child: Text(_downloading ? '下载中...' : '立即更新'),
          ),
        ],
      ),
    );
  }
}

/// 设置页「反馈更新」模块底部的作者信息、GitHub 开源仓库与 Apache-2.0 开源声明卡片
class OpenSourceAboutCard extends StatefulWidget {
  const OpenSourceAboutCard({
    super.key,
    this.accentColor = const Color(0xFF00C83C),
  });

  final Color accentColor;

  @override
  State<OpenSourceAboutCard> createState() => _OpenSourceAboutCardState();
}

class _OpenSourceAboutCardState extends State<OpenSourceAboutCard> {
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  bool _copied = false;
  bool _copiedQq = false;
  String? _contactHint;

  Future<void> _copyGithubUrl() async {
    await Clipboard.setData(const ClipboardData(text: AppVersionMeta.githubUrl));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _copyContactQq() async {
    await Clipboard.setData(const ClipboardData(text: AppVersionMeta.contactQq));
    if (!mounted) return;
    setState(() {
      _copiedQq = true;
      _contactHint = '已复制官方QQ群号：${AppVersionMeta.contactQq}';
    });
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          _copiedQq = false;
        });
      }
    });
  }

  Future<void> _openOfficialQqGroup() async {
    final opened = await GiteeFeedbackUpdateService.openExternalUrl(
      AppVersionMeta.qqGroupUrl,
    );
    if (!opened) {
      await Clipboard.setData(
        const ClipboardData(text: AppVersionMeta.qqGroupUrl),
      );
    }
    if (!mounted) return;
    setState(() {
      _contactHint = opened
          ? '正在跳转浏览器拉起 QQ 加入【${AppVersionMeta.qqGroupName}】…'
          : '已复制加群链接，请在浏览器中打开：${AppVersionMeta.qqGroupUrl}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor;
    return _card(
      padding: const EdgeInsets.all(14),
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
                child: Icon(Icons.code_rounded, color: accent, size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '关于《享乐》与开源声明',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${AppVersionMeta.appName} v${AppVersionMeta.currentVersion} (Build ${AppVersionMeta.currentBuildNumber})',
                      style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  AppVersionMeta.licenseName,
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: const Color(0xFFF6F9FC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _borderSoft),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.person_outline_rounded, size: 15, color: _inkSecondary),
                    SizedBox(width: 6),
                    Text(
                      '作者：${AppVersionMeta.authorName}',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(Icons.link_rounded, size: 15, color: _inkSecondary),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SelectableText(
                        'GitHub：${AppVersionMeta.githubUrl}',
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Divider(height: 1, color: _borderSoft),
                ),
                Row(
                  children: [
                    const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 15,
                      color: Color(0xFF12B7F5),
                    ),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: SelectableText(
                        '官方QQ群号：${AppVersionMeta.contactQq}',
                        key: ValueKey('contact_qq_text'),
                        style: TextStyle(
                          color: _inkPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      key: const ValueKey('copy_contact_qq_btn'),
                      style: TextButton.styleFrom(
                        foregroundColor: accent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _copyContactQq,
                      icon: Icon(
                        _copiedQq ? Icons.check_rounded : Icons.copy_rounded,
                        size: 14,
                      ),
                      label: Text(
                        _copiedQq ? '已复制' : '复制群号',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                InkWell(
                  key: const ValueKey('join_qq_group_tile'),
                  borderRadius: BorderRadius.circular(11),
                  onTap: _openOfficialQqGroup,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF12B7F5).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: const Color(0xFF12B7F5).withValues(alpha: 0.28),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: const Color(0xFF12B7F5).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: const Icon(
                            Icons.groups_rounded,
                            size: 17,
                            color: Color(0xFF0284C7),
                          ),
                        ),
                        const SizedBox(width: 9),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '【${AppVersionMeta.qqGroupName}】',
                                style: TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                '点击跳转浏览器拉起 QQ 加群交流',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _inkSecondary,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0284C7),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '一键加群',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(width: 3),
                              Icon(
                                Icons.open_in_new_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_contactHint != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _contactHint!,
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => GiteeFeedbackUpdateService.openExternalUrl(AppVersionMeta.githubUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text(
                    '访问 GitHub 仓库',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _inkPrimary,
                  side: const BorderSide(color: _borderSoft),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _copyGithubUrl,
                icon: Icon(
                  _copied ? Icons.check_rounded : Icons.copy_rounded,
                  size: 16,
                  color: accent,
                ),
                label: Text(
                  _copied ? '已复制' : '复制地址',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '开源注明：本项目基于 Apache License 2.0 协议开源，欢迎技术学习与二次开发。基于本项目修改、整合或公开发布衍生作品时，请完整保留原始版权声明、LICENSE 与 NOTICE 文件，并在项目说明或软件「关于」页面中显著注明原作者（Rebirth-97）及原始 GitHub 仓库地址。\n'
            '免责声明：《享乐》仅为纯客户端音频播放与个人曲库管理工具，不存储、不提供、不分发任何受版权保护的音频文件或第三方音源脚本，请支持正版音乐。',
            style: TextStyle(
              color: _inkSecondary,
              fontSize: 11.5,
              height: 1.48,
            ),
          ),
        ],
      ),
    );
  }
}

Widget _header({required String title, required String subtitle}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          color: Color(0xFF162A40),
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        subtitle,
        style: const TextStyle(color: Color(0xFF5D748B), fontSize: 11.5),
      ),
    ],
  );
}

Widget _card({required Widget child, EdgeInsetsGeometry? padding}) {
  return Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE1ECF5)),
    ),
    child: Material(
      color: Colors.transparent,
      child: child,
    ),
  );
}

InputDecoration _inputDeco(String label, {String? hint}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    isDense: true,
    labelStyle: const TextStyle(color: Color(0xFF5D748B), fontSize: 12.5),
    hintStyle: const TextStyle(color: Color(0xFF9EB1C4), fontSize: 12),
    filled: true,
    fillColor: const Color(0xFFF6F9FC),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE1ECF5)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE1ECF5)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF00C83C), width: 1.4),
    ),
  );
}
