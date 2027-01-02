import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/mock_music_data.dart';
import '../models/platform_account_models.dart';
import '../models/player_settings.dart';
import '../services/platform_account_service_web.dart'
    if (dart.library.io) '../services/platform_account_service_io.dart';
import 'app_themes.dart';

/// 第三方平台账号登录·认证获取与「我喜欢 + 最近播放 + 多歌单」自由勾选批量同步面板
class PlatformAccountImportSheet extends StatefulWidget {
  const PlatformAccountImportSheet({
    super.key,
    required this.platform,
    required this.defaultQuality,
    required this.accentColor,
    required this.onAccountSessionChanged,
    required this.onBatchImported,
    this.customPlaylists = const [],
    this.onCreateCustomPlaylist,
    this.debugKugouSmsLoginOverride,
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
  final List<CustomPlaylist> customPlaylists;
  final CustomPlaylist Function(String name, String description)?
  onCreateCustomPlaylist;
  final Future<PlatformWebLoginResult> Function({
    required String mobile,
    required String code,
    bool isLite,
    String userId,
  })?
  debugKugouSmsLoginOverride;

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
    List<CustomPlaylist> customPlaylists = const [],
    CustomPlaylist Function(String name, String description)?
    onCreateCustomPlaylist,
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
        customPlaylists: customPlaylists,
        onCreateCustomPlaylist: onCreateCustomPlaylist,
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
  int _overviewReqId = 0;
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
  String _likedTargetPlaylistId = '';
  String _recentTargetPlaylistId = '';
  String _playlistsImportMode = 'platform';
  String _myPlaylistsTargetPlaylistId = '';

  CustomPlaylist? _customPlaylistById(String id) {
    if (id.isEmpty) return null;
    for (final pl in widget.customPlaylists) {
      if (pl.id == id) return pl;
    }
    return null;
  }

  String _playlistTileImportHint() {
    if (_playlistsImportMode == 'separate') return '另建独立歌单';
    if (_playlistsImportMode == 'existing') {
      final t = _customPlaylistById(_myPlaylistsTargetPlaylistId);
      return '加入「${t?.name ?? '目标歌单'}」';
    }
    return '归入${_p.name}平台分类';
  }

  Widget _joinPlaylistChip(Color accent, String kind, String targetId) {
    final target = _customPlaylistById(targetId);
    final label = target != null ? '加入「${target.name}」' : '加入已有歌单';
    return FilterChip(
      label: Text(label, style: const TextStyle(fontSize: 11.5)),
      selected: targetId.isNotEmpty,
      selectedColor: accent.withValues(alpha: 0.16),
      checkmarkColor: accent,
      onSelected: _importing
          ? null
          : (v) {
              if (v) {
                _chooseTargetPlaylistFor(kind);
              } else {
                setState(() {
                  if (kind == 'liked') {
                    _likedTargetPlaylistId = '';
                  } else if (kind == 'recent') {
                    _recentTargetPlaylistId = '';
                  } else {
                    _myPlaylistsTargetPlaylistId = '';
                    if (_playlistsImportMode == 'existing') {
                      _playlistsImportMode = 'platform';
                    }
                  }
                });
              }
            },
    );
  }

  Future<void> _chooseTargetPlaylistFor(String kind) async {
    if (widget.customPlaylists.isEmpty &&
        widget.onCreateCustomPlaylist == null) {
      setState(() => _errorText = '当前还没有可加入的歌单，请先在「我的」中新建歌单');
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '选择要加入的歌单',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: _inkPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                if (widget.onCreateCustomPlaylist != null)
                  ListTile(
                    dense: true,
                    leading: const Icon(
                      Icons.add_circle_outline_rounded,
                      color: Color(0xFF16A34A),
                    ),
                    title: const Text(
                      '新建歌单并加入',
                      style: TextStyle(
                        color: Color(0xFF15803D),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () async {
                      final ctrl = TextEditingController();
                      final name = await showDialog<String>(
                        context: sheetCtx,
                        builder: (dlgCtx) => AlertDialog(
                          title: const Text('新建歌单'),
                          content: TextField(
                            controller: ctrl,
                            autofocus: true,
                            decoration: const InputDecoration(
                              hintText: '输入歌单名称',
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(dlgCtx).pop(),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.of(dlgCtx).pop(ctrl.text.trim()),
                              child: const Text('创建'),
                            ),
                          ],
                        ),
                      );
                      if (name != null &&
                          name.trim().isNotEmpty &&
                          sheetCtx.mounted) {
                        final pl = widget.onCreateCustomPlaylist!(
                          name.trim(),
                          '由平台账号导入创建',
                        );
                        Navigator.of(sheetCtx).pop(pl.id);
                      }
                    },
                  ),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final pl in widget.customPlaylists)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.queue_music_rounded),
                            title: Text(
                              pl.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text('${pl.tracks.length} 首'),
                            onTap: () => Navigator.of(sheetCtx).pop(pl.id),
                          ),
                      ],
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => Navigator.of(sheetCtx).pop(''),
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('不加入指定歌单'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (kind == 'liked') {
        _likedTargetPlaylistId = picked;
      } else if (kind == 'recent') {
        _recentTargetPlaylistId = picked;
      } else {
        _myPlaylistsTargetPlaylistId = picked;
        _playlistsImportMode = picked.isNotEmpty
            ? 'existing'
            : (_playlistsImportMode == 'existing'
                  ? 'platform'
                  : _playlistsImportMode);
      }
    });
  }

  // 手机号验证码登录（酷狗标准版 1005 / 网易云移动端协议）与手动导入移动端凭证
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _smsCtrl = TextEditingController();
  final TextEditingController _manualCredCtrl = TextEditingController();
  final TextEditingController _manualUidCtrl = TextEditingController();
  final TextEditingController _neAnswerCtrl = TextEditingController();
  bool _sendingSms = false;
  bool _loggingInSms = false;
  int _smsCooldown = 0;
  Timer? _smsTimer;

  // 网易云官方 App 链路交互状态
  String _neUplinkNumber = '';
  Timer? _neUplinkPollTimer;
  bool _neUplinkChecking = false;
  int _neUplinkAttempts = 0;
  DateTime? _neUplinkDeadline;
  String _neUplinkContent = '';
  String _neExtraStep = '';
  String _neQuestionText = '';
  String _neStepData = '';
  List<KugouMultiAccountCandidate> _kugouCandidates = const [];
  String _kugouSelectedUserId = '';

  ThirdPartyPlatform get _p => widget.platform;
  bool get _isKugou => _p.id == 'kugou';
  bool get _isNetEase => _p.id == 'netease';
  bool get _isQqMusic => _p.id == 'qqmusic';
  bool get _isKuwo => _p.id == 'kuwo';
  bool get _isQishui => _p.id == 'qishui';
  bool get _supportsRootExtract =>
      _isKugou || _isNetEase || _isQqMusic || _isKuwo || _p.id == 'qishui';
  bool get _supportsPhoneSms => _isKugou || _isNetEase || _isQqMusic || _isKuwo;

  bool _qishuiOfficialBusy = false;
  String _qishuiOfficialMode = '';

  // 汽水扫码登录状态
  QishuiQrCodeSession? _qishuiQrSession;
  String _qishuiQrStatus = '';
  Timer? _qishuiQrPollTimer;
  bool _qishuiQrCreating = false;
  bool _qishuiQrChecking = false;

  @override
  void initState() {
    super.initState();
    if (_p.hasLoginSession) {
      _loadOverview(source: 'init');
    }
  }

  @override
  void dispose() {
    if (_isQishui && (_qishuiOfficialBusy || _sendingSms || _loggingInSms)) {
      PlatformAccountService.cancelQishuiOfficialLogin();
    }
    _smsTimer?.cancel();
    _neUplinkPollTimer?.cancel();
    _qishuiQrPollTimer?.cancel();
    _phoneCtrl.dispose();
    _smsCtrl.dispose();
    _manualCredCtrl.dispose();
    _manualUidCtrl.dispose();
    _neAnswerCtrl.dispose();
    super.dispose();
  }

  void _startSmsCooldown() {
    _smsCooldown = 60;
    _smsTimer?.cancel();
    _smsTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_smsCooldown <= 1) {
        t.cancel();
        setState(() => _smsCooldown = 0);
      } else {
        setState(() => _smsCooldown--);
      }
    });
  }

  Future<void> _sendSmsCode() async {
    if (_isNetEase) {
      await _sendNetEaseOfficialSms();
      return;
    }
    setState(() {
      _sendingSms = true;
      _errorText = null;
      _infoBanner = null;
    });
    final res = switch (_p.id) {
      'kugou' => await PlatformAccountService.sendKugouSmsCode(
        _phoneCtrl.text,
        isLite: false,
      ),
      'qqmusic' => await PlatformAccountService.sendQqSmsCode(_phoneCtrl.text),
      'kuwo' => await PlatformAccountService.sendKuwoSmsCode(_phoneCtrl.text),
      'qishui' => await PlatformAccountService.sendQishuiSmsCode(
        _phoneCtrl.text,
      ),
      _ => (ok: false, message: '当前平台暂不支持手机号验证码登录'),
    };
    if (!mounted) return;
    setState(() {
      _sendingSms = false;
      if (res.ok) {
        _infoBanner = res.message;
        _startSmsCooldown();
      } else {
        _errorText = res.message;
      }
    });
  }

  Future<void> _sendNetEaseOfficialSms() async {
    _stopNetEaseUplinkPolling(clearDeadline: true);
    setState(() {
      _sendingSms = true;
      _errorText = null;
      _infoBanner = null;
    });
    final res = await PlatformAccountService.sendNetEaseSmsCode(
      _phoneCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _sendingSms = false;
      if (res.ok) {
        _neUplinkNumber = '';
        _neUplinkContent = '';
        _neExtraStep = '';
        _neQuestionText = '';
        _infoBanner = res.message;
        _startSmsCooldown();
      } else if (res.needUplinkSms || res.smsNumber.isNotEmpty) {
        _neUplinkNumber = res.smsNumber;
        _neUplinkContent = res.smsContent;
        _neExtraStep = '';
        _infoBanner =
            '请用本手机号将「${_neUplinkContent.isEmpty ? '手机登录' : _neUplinkContent}」发送至 ${_neUplinkNumber.isEmpty ? '10690163331' : _neUplinkNumber}。发送后客户端自动检测官方回执，收到后直接登录。';
        _errorText = null;
      } else {
        _errorText = res.message;
      }
    });
    if (!res.ok && (res.needUplinkSms || res.smsNumber.isNotEmpty)) {
      _startNetEaseUplinkPolling();
    }
  }

  Future<void> _openNetEaseUplinkSms() async {
    final r = await PlatformAccountService.openNetEaseSmsUnlock(
      smsNumber: _neUplinkNumber,
      smsContent: _neUplinkContent.isEmpty ? '手机登录' : _neUplinkContent,
    );
    if (!mounted) return;
    setState(() {
      if (r.ok) {
        _infoBanner =
            '已打开短信应用，请点击发送。发送后无需再点「获取验证码」——客户端每 5 秒自动检测官方是否收到短信，确认后直接登录。';
        _errorText = null;
      } else {
        _errorText = r.message;
      }
    });
    if (r.ok) {
      _startNetEaseUplinkPolling();
    }
  }

  void _stopNetEaseUplinkPolling({bool clearDeadline = false}) {
    _neUplinkPollTimer?.cancel();
    _neUplinkPollTimer = null;
    if (clearDeadline) _neUplinkDeadline = null;
  }

  void _startNetEaseUplinkPolling() {
    if (!mounted || _neUplinkNumber.isEmpty) return;
    _neUplinkPollTimer?.cancel();
    _neUplinkDeadline = DateTime.now().add(const Duration(minutes: 3));
    _neUplinkAttempts = 0;
    _pollNetEaseUplinkOnce();
  }

  Future<void> _pollNetEaseUplinkOnce() async {
    if (!mounted || _neUplinkNumber.isEmpty) return;
    final deadline = _neUplinkDeadline;
    if (deadline != null && DateTime.now().isAfter(deadline)) {
      _stopNetEaseUplinkPolling(clearDeadline: true);
      setState(() {
        _neUplinkChecking = false;
        _infoBanner =
            '已自动检测 3 分钟仍未收到官方回执。请确认短信已成功发送（未欠费、未被拦截），然后点击下方「立即检测回执」继续。';
      });
      return;
    }
    setState(() {
      _neUplinkChecking = true;
    });
    final res = await PlatformAccountService.loginNetEaseWithSmsCode(
      mobile: _phoneCtrl.text,
      code: '',
    );
    if (!mounted) return;
    _neUplinkAttempts++;
    // 用户在检测期间取消了上行流程或关闭面板
    if (_neUplinkNumber.isEmpty || res.cancelled) {
      _neUplinkChecking = false;
      return;
    }
    final hasSecondaryStep =
        res.extraStep == 'phone_reuse' || res.extraStep == 'question';
    if (res.ok || hasSecondaryStep) {
      _stopNetEaseUplinkPolling(clearDeadline: true);
      setState(() {
        _neUplinkChecking = false;
        if (hasSecondaryStep) {
          _neUplinkNumber = '';
          _neUplinkContent = '';
        }
      });
      await _finishSmsLoginResult(res);
      return;
    }
    // 官方尚未确认收到上行短信：继续后台轮询，不弹错误提示
    if (res.needUplinkSms) {
      setState(() {
        _neUplinkChecking = false;
        _infoBanner =
            '正在自动检测官方是否收到上行短信（每 5 秒一次，已检测 $_neUplinkAttempts 次）…\n官方当前回执：${res.message}';
        _errorText = null;
      });
      _neUplinkPollTimer?.cancel();
      _neUplinkPollTimer = Timer(const Duration(seconds: 5), () {
        _pollNetEaseUplinkOnce();
      });
      return;
    }
    // 已进入 login/cellphone 阶段但返回失败：保留上行状态供手动重试，展示真实错误
    _stopNetEaseUplinkPolling(clearDeadline: true);
    setState(() {
      _neUplinkChecking = false;
      _loggingInSms = false;
      _errorText = res.message;
      _infoBanner = '上行短信回执检测未继续通过，可点击下方「立即检测回执」重试。';
    });
  }

  Future<void> _cancelNetEaseOfficialFlow() async {
    _stopNetEaseUplinkPolling(clearDeadline: true);
    setState(() {
      _loggingInSms = true;
      _neUplinkChecking = false;
      _errorText = null;
    });
    await PlatformAccountService.loginNetEaseWithSmsCode(
      mobile: _phoneCtrl.text,
      code: _smsCtrl.text,
      extraStep: 'cancel',
    );
    if (!mounted) return;
    setState(() {
      _loggingInSms = false;
      _neExtraStep = '';
      _neQuestionText = '';
      _neUplinkNumber = '';
      _neUplinkContent = '';
      _infoBanner = '已取消本次登录校验。';
    });
  }

  Future<void> _submitKugouCandidateLogin(String uid) async {
    setState(() => _kugouSelectedUserId = uid);
    await _submitSmsLogin(kugouUserId: uid);
  }

  Future<void> _submitSmsLogin({
    String kugouUserId = '',
    String extraStep = '',
    String answer = '',
  }) async {
    if (_isNetEase) {
      await _submitNetEaseOfficialSms(extraStep: extraStep, answer: answer);
      return;
    }
    setState(() {
      _loggingInSms = true;
      _errorText = null;
      _infoBanner = null;
    });
    final res = switch (_p.id) {
      'kugou' => widget.debugKugouSmsLoginOverride != null
          ? await widget.debugKugouSmsLoginOverride!(
              mobile: _phoneCtrl.text,
              code: _smsCtrl.text,
              isLite: false,
              userId: kugouUserId,
            )
          : await PlatformAccountService.loginKugouWithSmsCode(
              userId: kugouUserId,
        mobile: _phoneCtrl.text,
        code: _smsCtrl.text,
        isLite: false,
      ),
      'qqmusic' => await PlatformAccountService.loginQqWithSmsCode(
        mobile: _phoneCtrl.text,
        code: _smsCtrl.text,
      ),
      'kuwo' => await PlatformAccountService.loginKuwoWithSmsCode(
        mobile: _phoneCtrl.text,
        code: _smsCtrl.text,
      ),
      'qishui' => await PlatformAccountService.loginQishuiWithSmsCode(
        mobile: _phoneCtrl.text,
        code: _smsCtrl.text,
      ),
      _ => const PlatformWebLoginResult(ok: false, message: '当前平台暂不支持手机号验证码登录'),
    };
    if (!mounted) return;
    await _finishSmsLoginResult(res);
  }

  Future<void> _submitNetEaseOfficialSms({
    String extraStep = '',
    String answer = '',
  }) async {
    final effectiveAnswer = extraStep == 'question_verify'
        ? (answer.isNotEmpty ? answer : _neAnswerCtrl.text.trim())
        : answer;
    if (extraStep.isEmpty &&
        _neUplinkNumber.isNotEmpty &&
        _smsCtrl.text.trim().isEmpty) {
      // 上行阶段未填验证码点击登录：立即触发一次回执检测与登录，不请求下行验证码
      _startNetEaseUplinkPolling();
      return;
    }
    _stopNetEaseUplinkPolling(clearDeadline: true);
    setState(() {
      _loggingInSms = true;
      _errorText = null;
      _infoBanner = null;
      if (extraStep.isEmpty) {
        _neExtraStep = '';
        _neQuestionText = '';
        _neStepData = '';
      }
    });
    final res = await PlatformAccountService.loginNetEaseWithSmsCode(
      mobile: _phoneCtrl.text,
      code: _smsCtrl.text,
      extraStep: extraStep,
      answer: effectiveAnswer,
    );
    if (!mounted) return;
    if (!res.ok && (res.needUplinkSms || res.smsNumber.isNotEmpty)) {
      final num = res.smsNumber.isNotEmpty ? res.smsNumber : _neUplinkNumber;
      final content = res.smsContent.isNotEmpty
          ? res.smsContent
          : _neUplinkContent;
      setState(() {
        _loggingInSms = false;
        _neUplinkNumber = num;
        _neUplinkContent = content;
        _infoBanner =
            '官方要求上行短信验证：请发送「${content.isEmpty ? '手机登录' : content}」至 $num，发送后本页自动检测并直接登录。';
        _errorText = null;
      });
      _startNetEaseUplinkPolling();
      return;
    }
    await _finishSmsLoginResult(res);
  }

  String _neStepSummaryForReuse() {
    if (_neStepData.isNotEmpty) {
      try {
        final decoded = jsonDecode(_neStepData);
        if (decoded is Map) {
          final parts = <String>[];
          void scan(Map m, String prefix) {
            m.forEach((k, v) {
              final key = k.toString();
              if (v is Map) {
                scan(v, prefix);
              } else if (v != null) {
                final s = v.toString();
                if ([
                      'nickname',
                      'phone',
                      'cellphone',
                      'mobile',
                      'desc',
                      'tip',
                      'message',
                      'msg',
                      'userId',
                      'name',
                    ].contains(key) &&
                    s.isNotEmpty &&
                    s.length <= 60) {
                  parts.add('$key: $s');
                }
              }
            });
          }

          scan(decoded, '');
          if (parts.isNotEmpty) {
            return parts.take(5).join('，');
          }
        }
      } catch (_) {}
    }
    return '号码归属确认在官方网易云 App 内完成后会自动回到登录链，若该号码确为您当前本人持有，可点击确认继续。';
  }

  Future<void> _finishSmsLoginResult(PlatformWebLoginResult res) async {
    if (!res.ok) {
      setState(() {
        _loggingInSms = false;
        _kugouSelectedUserId = '';
        if (res.extraStep == 'kugou_multi_account') {
          _kugouCandidates = KugouMultiAccountCandidate.decodeListJson(
            res.stepData,
          );
          _neExtraStep = '';
          _infoBanner = res.message;
          _errorText = null;
        } else if (res.extraStep == 'phone_reuse' || res.extraStep == 'question') {
          _neExtraStep = res.extraStep;
          _neQuestionText = res.questionText;
          _neStepData = res.stepData;
          if (res.extraStep == 'question') {
            _neAnswerCtrl.clear();
          }
          _infoBanner = res.message;
          _errorText = null;
        } else {
          _neExtraStep = '';
          _errorText = res.message;
        }
      });
      return;
    }
    _p.authCookie = res.cookie;
    _p.authUserId = res.userId;
    _p.authToken = res.token;
    if (res.nickname.isNotEmpty) _p.authNickname = res.nickname;
    _kugouCandidates = const [];
    _kugouSelectedUserId = '';
    setState(() {
      _loggingInSms = false;
      _qishuiQrSession = null;
      _qishuiQrStatus = '';
      _neExtraStep = '';
      _neQuestionText = '';
      _neUplinkNumber = '';
      _neUplinkContent = '';
      _errorText = null;
      _infoBanner = res.message;
      _loadingOverview = true;
    });
    widget.onAccountSessionChanged();
    await _loadOverview(source: 'login', alreadyMarkedLoading: true);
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
    setState(() {
      _extractingRoot = false;
      _infoBanner = res.message;
      _errorText = null;
      _loadingOverview = true;
    });
    widget.onAccountSessionChanged();
    await _loadOverview(source: 'root_extract', alreadyMarkedLoading: true);
  }

  Future<void> _startQishuiOfficialLogin(String mode) async {
    if (_qishuiOfficialBusy) return;
    if (mode != 'douyin') return;
    setState(() {
      _qishuiOfficialBusy = true;
      _qishuiOfficialMode = 'douyin';
      _errorText = null;
      _overview = null;
      _infoBanner = '正在打开抖音官方授权页，请完成登录并点击「同意授权」…';
    });
    final res = await PlatformAccountService.loginQishuiOfficial(
      mode: 'douyin',
      timeoutSeconds: 240,
    );
    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _qishuiOfficialBusy = false;
        _qishuiOfficialMode = '';
        if (!res.message.contains('已取消')) _errorText = res.message;
        if (res.message.contains('已取消')) _infoBanner = '已取消本次抖音官方授权登录，未判定登录成功。';
      });
      return;
    }
    _p.authCookie = res.cookie;
    _p.authUserId = res.userId;
    _p.authToken = res.token;
    if (res.nickname.isNotEmpty) _p.authNickname = res.nickname;
    setState(() {
      _qishuiOfficialBusy = false;
      _qishuiOfficialMode = '';
      _infoBanner = res.message;
      _errorText = null;
      _loadingOverview = true;
    });
    widget.onAccountSessionChanged();
    await _loadOverview(source: 'douyin_oauth', alreadyMarkedLoading: true);
  }

  Future<void> _cancelQishuiOfficialLogin() async {
    await PlatformAccountService.cancelQishuiOfficialLogin();
    if (!mounted) return;
    setState(() {
      _qishuiOfficialBusy = false;
      _qishuiOfficialMode = '';
      _sendingSms = false;
      _loggingInSms = false;
      _infoBanner = '已取消本次汽水登录验证。';
      _errorText = null;
    });
  }

  // ==================== 汽水扫码登录（抖音 SSO 二维码） ====================

  Future<void> _startQishuiQrLogin() async {
    if (_qishuiQrCreating) return;
    setState(() {
      _qishuiQrCreating = true;
      _qishuiQrStatus = '正在生成登录二维码…';
      _errorText = null;
    });
    final session = await PlatformAccountService.createQishuiQrCode();
    if (!mounted) return;
    setState(() {
      _qishuiQrCreating = false;
      _qishuiQrSession = session.ok ? session : null;
      _qishuiQrStatus = session.ok
          ? '等待扫码：请打开汽水音乐 App（或抖音 App）「扫一扫」（支持相册识别）扫描上方二维码，并在手机上确认登录'
          : (session.message.isNotEmpty ? session.message : '二维码生成失败，请稍后重试');
    });
    _qishuiQrPollTimer?.cancel();
    if (session.ok) _startQishuiQrPolling();
  }

  void _startQishuiQrPolling() {
    _qishuiQrPollTimer?.cancel();
    _qishuiQrPollTimer = Timer.periodic(const Duration(milliseconds: 2500), (t) async {
      if (!mounted) {
        t.cancel();
        return;
      }
      final token = _qishuiQrSession?.token ?? '';
      if (token.isEmpty || _qishuiQrChecking) return;
      _qishuiQrChecking = true;
      try {
        final res = await PlatformAccountService.checkQishuiQrCode(token);
        if (!mounted) return;
        if (res.isSuccess) {
          t.cancel();
          _qishuiQrPollTimer = null;
          await _finishSmsLoginResult(PlatformWebLoginResult(
            ok: true,
            cookie: res.cookie,
            userId: res.userId,
            token: res.token,
            nickname: res.nickname,
            message: res.message,
          ));
          return;
        }
        setState(() => _qishuiQrStatus = res.message);
        if (res.isExpired) {
          // 过期自动重建二维码
          t.cancel();
          await _startQishuiQrLogin();
        } else if (res.shouldStopPolling) {
          // 服务端返回版本过低/二次验证/权限拦截等致命错误时停止轮询，保留完整错误码提示
          t.cancel();
          _qishuiQrPollTimer = null;
        }
      } finally {
        _qishuiQrChecking = false;
      }
    });
  }

  void _cancelQishuiQrLogin() {
    _qishuiQrPollTimer?.cancel();
    _qishuiQrPollTimer = null;
    setState(() {
      _qishuiQrSession = null;
      _qishuiQrStatus = '';
    });
  }

  Future<void> _saveQishuiQrToGallery() async {
    final b64 = _qishuiQrSession?.qrImageBase64 ?? '';
    if (b64.isEmpty) return;
    try {
      final bytes = base64Decode(b64);
      final r = await PlatformAccountService.saveQrImageToGallery(
        bytes,
        fileName: 'xiangyue_qishui_qr_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      setState(() {
        _qishuiQrStatus = r.ok
            ? '已保存到相册：可在汽水音乐 App 或抖音 App「扫一扫 → 相册」中选择该图片完成扫码登录'
            : r.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _qishuiQrStatus = '保存二维码失败：$e');
    }
  }

  Widget _buildQishuiQrLoginCard(Color accent) {
    final busy = _qishuiOfficialBusy || _sendingSms || _loggingInSms;
    final session = _qishuiQrSession;
    final hasQr = session != null && session.qrImageBase64.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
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
                  Icons.qr_code_scanner_rounded,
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
                      '汽水音乐扫码登录',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '汽水音乐 App / 抖音 App 扫一扫确认（PC 4.0.0 协议）',
                      style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (!hasQr) ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF161823),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: busy || _qishuiQrCreating
                    ? null
                    : _startQishuiQrLogin,
                icon: _qishuiQrCreating
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.qr_code_2_rounded, size: 18),
                label: Text(
                  _qishuiQrCreating ? '正在生成二维码…' : '生成二维码（汽水 / 抖音扫码登录）',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ] else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _borderSoft),
                ),
                child: Builder(builder: (ctx) {
                  Uint8List? bytes;
                  try {
                    bytes = base64Decode(session.qrImageBase64);
                  } catch (_) {}
                  if (bytes == null || bytes.isEmpty) {
                    return const SizedBox(
                      width: 190,
                      height: 190,
                      child: Icon(
                        Icons.qr_code_2_rounded,
                        size: 120,
                        color: _inkSecondary,
                      ),
                    );
                  }
                  return Image.memory(
                    bytes,
                    width: 190,
                    height: 190,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox(
                      width: 190,
                      height: 190,
                      child: Icon(
                        Icons.qr_code_2_rounded,
                        size: 120,
                        color: _inkSecondary,
                      ),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _qishuiQrStatus,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _inkSecondary, fontSize: 12.5, height: 1.4),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy || _qishuiQrCreating
                        ? null
                        : _startQishuiQrLogin,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('刷新', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy || _qishuiQrCreating
                        ? null
                        : _saveQishuiQrToGallery,
                    icon: const Icon(Icons.save_alt_rounded, size: 16),
                    label: const Text('存相册', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _cancelQishuiQrLogin,
                    icon: const Icon(Icons.close_rounded, size: 16),
                    label: const Text('取消', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQishuiOfficialLoginCard(Color accent) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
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
                  Icons.verified_user_rounded,
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      '汽水音乐抖音授权登录',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '内嵌官方 OAuth 授权',
                      style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF161823),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: (_qishuiOfficialBusy || _sendingSms || _loggingInSms)
                  ? null
                  : () => _startQishuiOfficialLogin('douyin'),
              icon: const Icon(Icons.music_note_rounded, size: 18),
              label: Text(
                _qishuiOfficialBusy && _qishuiOfficialMode == 'douyin'
                    ? '抖音授权流程进行中…'
                    : '抖音授权登录（官方内嵌授权页）',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          if (_qishuiOfficialBusy && _qishuiOfficialMode == 'douyin') ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _cancelQishuiOfficialLogin,
                child: const Text('取消本次授权', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQishuiPhoneLoginCard(Color accent) {
    final busy = _sendingSms || _loggingInSms || _qishuiOfficialBusy;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.phone_android_rounded, color: accent, size: 19),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '汽水音乐手机号验证码登录',
                  style: TextStyle(
                    color: _inkPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            maxLength: 11,
            enabled: !busy,
            decoration: InputDecoration(
              labelText: '手机号（必填）',
              hintText: '请输入 11 位绑定手机号',
              counterText: '',
              isDense: true,
              filled: true,
              fillColor: const Color(0xFFF6F9FC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _smsCtrl,
                  keyboardType: TextInputType.number,
                  enabled: !busy,
                  decoration: InputDecoration(
                    labelText: '短信验证码（必填）',
                    hintText: '请输入收到的验证码',
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF6F9FC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: (busy || _smsCooldown > 0) ? null : _sendSmsCode,
                child: Text(
                  _smsCooldown > 0
                      ? '${_smsCooldown}s'
                      : (_sendingSms ? '发送中' : '获取验证码'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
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
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: busy ? null : () => _submitSmsLogin(),
              icon: const Icon(Icons.verified_rounded, size: 18),
              label: Text(
                _loggingInSms ? '正在官方接口校验验证码…' : '手机号登录',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _submitManualMobileCredential() async {
    final res = PlatformAccountService.buildManualMobileSession(
      platformId: _p.id,
      rawCredential: _manualCredCtrl.text,
      userId: _manualUidCtrl.text,
      appId: _isKugou ? '1005' : '',
    );
    if (!res.ok) {
      setState(() => _errorText = res.message);
      return;
    }
    _p.authCookie = res.cookie;
    _p.authUserId = res.userId;
    _p.authToken = res.token;
    if (res.nickname.isNotEmpty) _p.authNickname = res.nickname;
    setState(() {
      _errorText = null;
      _infoBanner = res.message;
      _loadingOverview = true;
    });
    widget.onAccountSessionChanged();
    await _loadOverview(source: 'manual_credential', alreadyMarkedLoading: true);
  }

  void _switchToReLogin() {
    ++_overviewReqId;
    setState(() {
      _loadingOverview = false;
      _overview = null;
      _errorText = null;
      _infoBanner = null;
    });
  }

  Future<void> _loadOverview({
    String source = 'unknown',
    bool alreadyMarkedLoading = false,
  }) async {
    if (!alreadyMarkedLoading && _loadingOverview) {
      debugPrint(
        '[PlatformAccountImportSheet] skip duplicate _loadOverview($source) platform=${_p.id}',
      );
      return;
    }
    final reqId = ++_overviewReqId;
    debugPrint(
      '[PlatformAccountImportSheet] _loadOverview($source) start reqId=$reqId platform=${_p.id} hasOv=${_overview != null}',
    );
    if (!alreadyMarkedLoading) {
      setState(() {
        _loadingOverview = true;
        _errorText = null;
      });
    }
    final ov = await PlatformAccountService.fetchAccountOverview(
      platformId: _p.id,
      cookie: _p.authCookie,
      userId: _p.authUserId,
      token: _p.authToken,
      defaultQuality: widget.defaultQuality,
    );
    if (!mounted || reqId != _overviewReqId) return;
    if (ov == null) {
      if (_isQishui) {
        // 会话无效或官方已退出登录：清掉旧 authCookie，绝不保留“已认证”假状态
        _p.authCookie = '';
        _p.authToken = '';
        _p.authUserId = '';
        widget.onAccountSessionChanged();
      }
      setState(() {
        _loadingOverview = false;
        _overview = null;
        _errorText = _isQishui
            ? '未能核验有效登录态：官方汽水当前未登录或会话已失效（旧 Cookie 与本地缓存不会算作登录成功）。请重新登录，或在官方登录后点 Root 一键获取。'
            : '未能读取到账号信息，认证凭证可能已过期，请重新登录或获取移动端 App 认证信息';
      });
      return;
    }

    final prevNick = _p.authNickname;
    final prevUid = _p.authUserId;
    if (ov.profile.nickname.isNotEmpty) _p.authNickname = ov.profile.nickname;
    if (ov.profile.userId.isNotEmpty) _p.authUserId = ov.profile.userId;
    final profileChanged =
        _p.authNickname != prevNick || _p.authUserId != prevUid;

    setState(() {
      _loadingOverview = false;
      _overview = ov;
      _infoBanner = null;
      _importLiked = ov.likedPlaylist != null;
      _importRecent = ov.recentTracks.isNotEmpty;
      _selectedPlaylistIds
        ..clear()
        ..addAll(
          ov.playlists.where((e) => e.isCreated).take(3).map((e) => e.id),
        );
    });
    if (profileChanged) {
      widget.onAccountSessionChanged();
    }
  }

  Future<void> _logout() async {
    ++_overviewReqId;
    await PlatformAccountService.logout(_p);
    widget.onAccountSessionChanged();
    if (!mounted) return;
    setState(() {
      _loadingOverview = false;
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
      likedAsPlaylist: _likedAsPlaylist,
      likedTargetPlaylistId: _likedTargetPlaylistId,
      importRecent: _importRecent && ov.recentTracks.isNotEmpty,
      recentToHistory: _recentToHistory,
      recentAsPlaylist: _recentAsPlaylist,
      recentTargetPlaylistId: _recentTargetPlaylistId,
      playlistsImportMode: _playlistsImportMode,
      myPlaylistsTargetPlaylistId: _myPlaylistsTargetPlaylistId,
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
      data: buildLightSheetTheme(seedColor: accent),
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
                                : '选择任一方式登录同步歌单',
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
                child: (_loadingOverview && ov == null)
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

  /// 全平台统一：移动端 App 认证获取与手机号登录面板（无扫码、无网页登录、酷狗仅标准版 1005）
  Widget _buildMobileAuthPanel(Color accent) {
    final hint = switch (_p.id) {
      'kugou' => '支持直接粘贴 Reqable/小黄鸟抓包 URL、request.json、.hcy 或 Cookie（自动识别 userid/token/dfid/mid/clientver）',
      'netease' => '粘贴抓包 URL/JSON、完整 Cookie 或直接粘贴移动端 MUSIC_U 值',
      'qqmusic' =>
        '粘贴抓包 URL/JSON 或移动端 Cookie（需含 uin 与 qm_keyst / qqmusic_key / p_skey）',
      'kuwo' => '粘贴抓包 URL/JSON 或移动端 Cookie（含 userid 与 kw_token / websid）',
      'qishui' => '粘贴抓包 URL/JSON 或移动端 Cookie（含 sessionid / sid_tt / uid_tt）',
      _ => '粘贴移动端 App 的抓包 URL、request.json、Cookie 或 Token',
    };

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

        // 0. 汽水纯 App 内登录：手机号验证码登录（首选）+ 扫码登录 + 抖音官方内嵌 OAuth 授权
        if (_isQishui) ...[
          _buildQishuiPhoneLoginCard(accent),
          const SizedBox(height: 12),
          _buildQishuiQrLoginCard(accent),
          const SizedBox(height: 12),
          _buildQishuiOfficialLoginCard(accent),
          const SizedBox(height: 12),
        ],

        // 1. Root 一键获取本机 App 认证（支持酷狗标准版 / 网易云 / QQ 音乐 / 酷我音乐 / 汽水）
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
                      child: Text(
                        _isKugou
                            ? 'Root 一键获取酷狗认证'
                            : 'Root 一键获取 ${_p.name} 认证',
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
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
                          ? '正在读取 ${_p.name} 认证...'
                          : 'Root 一键获取认证并拉取歌单',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 2. 手机号验证码登录（酷狗标准版 / 网易云 / QQ 音乐 / 酷我音乐）
        if (_supportsPhoneSms) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _borderSoft),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.phone_android_rounded, color: accent, size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_p.name}手机号验证码登录',
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: '手机号',
                    hintText: '请输入 11 位绑定手机号',
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF6F9FC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _smsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: '短信验证码',
                          hintText: '请输入验证码',
                          isDense: true,
                          filled: true,
                          fillColor: const Color(0xFFF6F9FC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        side: BorderSide(color: accent.withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 13,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: (_sendingSms || _smsCooldown > 0)
                          ? null
                          : _sendSmsCode,
                      child: Text(
                        _smsCooldown > 0
                            ? '${_smsCooldown}s'
                            : (_sendingSms ? '发送中' : '获取验证码'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_isNetEase && _neUplinkNumber.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7E8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFF5C96B)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '官方要求上行短信验证（URS 411）',
                          style: TextStyle(
                            color: Color(0xFF8A5300),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          '收件人：$_neUplinkNumber\n发送内容：${_neUplinkContent.isEmpty ? '手机登录' : _neUplinkContent}',
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 12.5,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          '发送短信后客户端将自动检测回执并完成登录。',
                          style: TextStyle(
                            color: _inkSecondary,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _openNetEaseUplinkSms,
                            icon: const Icon(Icons.sms_outlined, size: 16),
                            label: const Text(
                              '一键打开短信并发送上行内容',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            if (_neUplinkChecking)
                              const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF8A5300),
                                  ),
                                ),
                              ),
                            Expanded(
                              child: Text(
                                _neUplinkChecking
                                    ? '正在检测官方回执…'
                                    : '自动检测已启动，发送短信后无需再点任何按钮',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF8A5300),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _startNetEaseUplinkPolling,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text(
                                '立即检测回执',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (_isNetEase && _neExtraStep == 'phone_reuse') ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '二次放号归属确认（官方流程）',
                          style: TextStyle(
                            color: _inkPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _neStepSummaryForReuse(),
                          style: const TextStyle(
                            color: _inkSecondary,
                            fontSize: 11.5,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                onPressed: _loggingInSms
                                    ? null
                                    : () => _submitNetEaseOfficialSms(
                                        extraStep: 'phone_reuse_confirm',
                                      ),
                                child: const Text(
                                  '确认是新持有人并继续',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _loggingInSms
                                  ? null
                                  : _cancelNetEaseOfficialFlow,
                              child: const Text(
                                '取消',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (_isKugou && _kugouCandidates.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const ValueKey('kugou_multi_account_picker'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '该手机号绑定了 ${_kugouCandidates.length} 个酷狗账号，请选择登录',
                                style: const TextStyle(
                                  color: _inkPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: _loggingInSms
                                  ? null
                                  : () => setState(() {
                                      _kugouCandidates = const [];
                                      _kugouSelectedUserId = '';
                                    }),
                              child: const Text(
                                '取消',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          '点击目标账号将使用当前验证码直接完成登录，无需重新获取短信。',
                          style: TextStyle(
                            color: _inkSecondary,
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final c in _kugouCandidates)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Material(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(11),
                              child: InkWell(
                                key: ValueKey(
                                  'kugou_multi_account_${c.userId}',
                                ),
                                borderRadius: BorderRadius.circular(11),
                                onTap: _loggingInSms
                                    ? null
                                    : () => _submitKugouCandidateLogin(
                                        c.userId,
                                      ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(
                                      color: _kugouSelectedUserId == c.userId
                                          ? accent
                                          : const Color(0xFFDCE7F5),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      ClipOval(
                                        child: c.avatarUrl.isNotEmpty
                                            ? Image.network(
                                                c.avatarUrl,
                                                width: 34,
                                                height: 34,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, _, _) =>
                                                    Container(
                                                      width: 34,
                                                      height: 34,
                                                      color: accent.withValues(
                                                        alpha: 0.14,
                                                      ),
                                                      child: Icon(
                                                        Icons.person_rounded,
                                                        size: 18,
                                                        color: accent,
                                                      ),
                                                    ),
                                              )
                                            : Container(
                                                width: 34,
                                                height: 34,
                                                color: accent.withValues(
                                                  alpha: 0.14,
                                                ),
                                                child: Icon(
                                                  Icons.person_rounded,
                                                  size: 18,
                                                  color: accent,
                                                ),
                                              ),
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    c.displayName,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: _inkPrimary,
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                if (c.appLabel.isNotEmpty) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 5,
                                                          vertical: 1,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: accent.withValues(
                                                        alpha: 0.12,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            5,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      c.appLabel,
                                                      style: TextStyle(
                                                        color: accent,
                                                        fontSize: 9.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              'UID: ${c.userId}${c.username.isNotEmpty ? ' · ${c.username}' : ''}',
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
                                      if (_loggingInSms &&
                                          _kugouSelectedUserId == c.userId)
                                        SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: accent,
                                          ),
                                        )
                                      else
                                        Text(
                                          '登录',
                                          style: TextStyle(
                                            color: accent,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_isNetEase && _neExtraStep == 'question') ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '密保问题二次验证（官方流程）',
                          style: TextStyle(
                            color: _inkPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          _neQuestionText.isEmpty
                              ? '请回答账号设置的密保问题'
                              : _neQuestionText,
                          style: const TextStyle(
                            color: _inkPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _neAnswerCtrl,
                          decoration: InputDecoration(
                            labelText: '密保答案',
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                onPressed: _loggingInSms
                                    ? null
                                    : () => _submitNetEaseOfficialSms(
                                        extraStep: 'question_verify',
                                        answer: _neAnswerCtrl.text,
                                      ),
                                child: const Text(
                                  '提交答案并继续登录',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _loggingInSms
                                  ? null
                                  : _cancelNetEaseOfficialFlow,
                              child: const Text(
                                '取消',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _isKugou
                          ? const Color(0xFF162A40)
                          : accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _loggingInSms
                        ? null
                        : () {
                            if (_kugouCandidates.isNotEmpty ||
                                _kugouSelectedUserId.isNotEmpty) {
                              setState(() {
                                _kugouCandidates = const [];
                                _kugouSelectedUserId = '';
                              });
                            }
                            _submitSmsLogin();
                          },
                    child: Text(
                      _loggingInSms ? '登录中...' : '手机号登录并拉取歌单',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 3. 手动粘贴移动端 App 认证信息（全平台通用）
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _borderSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.vpn_key_rounded, color: accent, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '手动导入 ${_p.name} 凭证',
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_p.id == 'kugou' ||
                  _p.id == 'qqmusic' ||
                  _p.id == 'kuwo') ...[
                TextField(
                  controller: _manualUidCtrl,
                  decoration: InputDecoration(
                    labelText: _p.id == 'qqmusic'
                        ? 'QQ 号 / UIN（可选，凭证内含时可留空）'
                        : '账号 UID（可选，抓包 URL/JSON 内含时可留空）',
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF6F9FC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: _manualCredCtrl,
                minLines: 3,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: '移动端 App 认证凭证',
                  hintText: hint,
                  hintStyle: const TextStyle(fontSize: 11.5),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF6F9FC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent.withValues(alpha: 0.6)),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _submitManualMobileCredential,
                  icon: const Icon(Icons.verified_rounded, size: 17),
                  label: const Text(
                    '验证移动端凭证并拉取账号数据',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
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
                onPressed: (_importing || _loadingOverview)
                    ? null
                    : () => _loadOverview(source: 'manual_refresh'),
                child: _loadingOverview
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: accent,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '刷新中',
                            style: TextStyle(color: accent, fontSize: 12),
                          ),
                        ],
                      )
                    : Text(
                        '刷新',
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
              ),
              TextButton(
                onPressed: _importing ? null : _switchToReLogin,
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
                    _joinPlaylistChip(accent, 'liked', _likedTargetPlaylistId),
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
                    _joinPlaylistChip(
                      accent,
                      'recent',
                      _recentTargetPlaylistId,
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
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 12, 10),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      '导入方式：',
                      style: TextStyle(color: _inkSecondary, fontSize: 11.5),
                    ),
                    FilterChip(
                      label: const Text(
                        '归入平台分类',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _playlistsImportMode == 'platform',
                      selectedColor: accent.withValues(alpha: 0.16),
                      checkmarkColor: accent,
                      onSelected: _importing
                          ? null
                          : (v) => setState(() {
                              if (v) {
                                _playlistsImportMode = 'platform';
                                _myPlaylistsTargetPlaylistId = '';
                              }
                            }),
                    ),
                    FilterChip(
                      label: const Text(
                        '另建独立歌单',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _playlistsImportMode == 'separate',
                      selectedColor: accent.withValues(alpha: 0.16),
                      checkmarkColor: accent,
                      onSelected: _importing
                          ? null
                          : (v) => setState(() {
                              if (v) {
                                _playlistsImportMode = 'separate';
                                _myPlaylistsTargetPlaylistId = '';
                              }
                            }),
                    ),
                    _joinPlaylistChip(
                      accent,
                      'my',
                      _myPlaylistsTargetPlaylistId,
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
                      '${pl.isCreated ? '自建歌单' : '收藏歌单'} · ${pl.trackCount} 首 · ${_playlistTileImportHint()}',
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
              '已选 $selectedCount 项',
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
