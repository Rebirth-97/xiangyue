import 'mock_music_data.dart';

/// 第三方平台登录后提取到的账号基础资料
class PlatformAccountProfile {
  const PlatformAccountProfile({
    required this.platformId,
    required this.userId,
    required this.nickname,
    this.avatarUrl = '',
    this.cookie = '',
    this.token = '',
  });

  final String platformId;
  final String userId;
  final String nickname;
  final String avatarUrl;
  final String cookie;
  final String token;

  String get displayLabel => nickname.trim().isNotEmpty
      ? nickname.trim()
      : (userId.trim().isNotEmpty ? 'UID $userId' : '已登录账号');
}

/// 远端账号下的单个歌单元数据（支持「我喜欢」、自建歌单与收藏歌单）
class PlatformRemotePlaylist {
  const PlatformRemotePlaylist({
    required this.id,
    required this.name,
    required this.trackCount,
    this.isLikedPlaylist = false,
    this.isCreated = true,
    this.globalCollectionId = '',
    this.coverUrl = '',
  });

  final String id;
  final String name;
  final int trackCount;
  final bool isLikedPlaylist;
  final bool isCreated;
  final String globalCollectionId;
  final String coverUrl;
}

/// 登录后拉取到的账号全量目录总览（供勾选「我喜欢 + 最近播放 + 多歌单」）
class PlatformAccountOverview {
  const PlatformAccountOverview({
    required this.profile,
    this.likedPlaylist,
    this.recentTracks = const [],
    this.playlists = const [],
    this.statusNote = '',
  });

  final PlatformAccountProfile profile;
  final PlatformRemotePlaylist? likedPlaylist;
  final List<SongInfo> recentTracks;
  final List<PlatformRemotePlaylist> playlists;
  final String statusNote;

  int get recentTrackCount => recentTracks.length;
  int get likedTrackCount => likedPlaylist?.trackCount ?? 0;
}

/// 用户在勾选面板中选中的导入组合配置
class AccountImportSelection {
  const AccountImportSelection({
    this.importLiked = true,
    this.likedToFavorites = true,
    this.likedAsPlaylist = false,
    this.likedTargetPlaylistId = '',
    this.importRecent = true,
    this.recentToHistory = true,
    this.recentAsPlaylist = false,
    this.recentTargetPlaylistId = '',
    this.playlistsImportMode = 'platform',
    this.myPlaylistsTargetPlaylistId = '',
    this.selectedPlaylists = const [],
  });

  final bool importLiked;
  final bool likedToFavorites;
  final bool likedAsPlaylist;

  /// 加入指定已有自建歌单的 id（非空表示用户选择加入某个已有歌单）
  final String likedTargetPlaylistId;
  final bool importRecent;
  final bool recentToHistory;
  final bool recentAsPlaylist;
  final String recentTargetPlaylistId;

  /// 我的歌单落库方式：'platform' 归入平台分类（默认，不额外建独立歌单）/ 'separate' 另建独立歌单 / 'existing' 加入已有歌单
  final String playlistsImportMode;
  final String myPlaylistsTargetPlaylistId;
  final List<PlatformRemotePlaylist> selectedPlaylists;

  bool get hasAnySelection =>
      importLiked || importRecent || selectedPlaylists.isNotEmpty;
}

/// 账号批量导入完成后的结构化结果
class AccountBatchImportResult {
  const AccountBatchImportResult({
    required this.success,
    required this.message,
    this.likedSongs = const [],
    this.recentSongs = const [],
    this.playlistSongsMap = const {},
  });

  final bool success;
  final String message;
  final List<SongInfo> likedSongs;
  final List<SongInfo> recentSongs;

  /// key 为歌单名，value 为该歌单完整曲目列表（每个勾选的歌单独立建单，不混杂）
  final Map<String, List<SongInfo>> playlistSongsMap;

  List<SongInfo> get allUniqueSongs {
    final seen = <String>{};
    final out = <SongInfo>[];
    void addAll(List<SongInfo> list) {
      for (final s in list) {
        if (seen.add(s.id)) out.add(s);
      }
    }

    addAll(likedSongs);
    addAll(recentSongs);
    for (final list in playlistSongsMap.values) {
      addAll(list);
    }
    return out;
  }
}

/// 原生 WebView 登录返回结果
class PlatformWebLoginResult {
  const PlatformWebLoginResult({
    required this.ok,
    this.cancelled = false,
    this.cookie = '',
    this.userId = '',
    this.token = '',
    this.nickname = '',
    this.message = '',
    this.extraStep = '',
    this.stepData = '',
    this.questionText = '',
    this.smsNumber = '',
    this.smsContent = '',
    this.needUplinkSms = false,
  });

  final bool ok;
  final bool cancelled;
  final String cookie;
  final String userId;
  final String token;
  final String nickname;
  final String message;

  /// 官方登录链路需要用户介入的步骤：'' / 'phone_reuse' / 'question' / 'risk_verify' / 'uplink_sms'
  final String extraStep;
  final String stepData;
  final String questionText;
  final String smsNumber;
  final String smsContent;
  final bool needUplinkSms;
}

/// 网易云官方链路短信发送结果（含 URS 411 上行短信参数）
class NetEaseSmsSendResult {
  const NetEaseSmsSendResult({
    required this.ok,
    required this.message,
    this.needUplinkSms = false,
    this.smsNumber = '',
    this.smsContent = '',
  });

  final bool ok;
  final String message;
  final bool needUplinkSms;
  final String smsNumber;
  final String smsContent;
}

/// 酷狗客户端原生扫码二维码会话
class KugouQrCodeSession {
  const KugouQrCodeSession({
    required this.ok,
    this.qrKey = '',
    this.qrImageBase64 = '',
    this.qrUrl = '',
    this.dfid = '-',
    this.mid = '',
    this.message = '',
  });

  final bool ok;
  final String qrKey;
  final String qrImageBase64;
  final String qrUrl;
  final String dfid;
  final String mid;
  final String message;
}

/// 酷狗扫码状态轮询结果（status: 0=过期, 1=待扫码, 2=已扫码待确认, 4=登录成功）
class KugouQrCheckResult {
  const KugouQrCheckResult({
    required this.status,
    this.userId = '',
    this.token = '',
    this.nickname = '',
    this.message = '',
  });

  final int status;
  final String userId;
  final String token;
  final String nickname;
  final String message;

  bool get isSuccess => status == 4 && token.isNotEmpty && userId.isNotEmpty;
  bool get isExpired => status == 0;
  bool get isScannedWaitingConfirm => status == 2;
}
