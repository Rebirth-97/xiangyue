import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'custom_audio_source_service_io.dart';

/// 第三方平台真实歌单导入结果
class PlatformImportResult {
  const PlatformImportResult({
    required this.success,
    required this.songs,
    required this.message,
  });

  final bool success;
  final List<SongInfo> songs;
  final String message;
}

/// 第三方主流音乐平台真实歌单导入器（全面适配 2026 最新协议）：
/// - 酷狗音乐：酷狗码（3步官方协议 + 批量曲目元数据补全）、酷狗分享链接（specialid/chain/hash）、关键词搜歌
/// - QQ音乐：分享短链跳转、歌单 disstid（fcg + musicu 双通道）、QQ号公开歌单、Cookie 私密歌单、关键词搜歌
/// - 网易云音乐：163cn.tv 短链跳转、歌单 ID/链接（含 trackIds 全量补全）、账号 UID 歌单、Cookie 私密歌单、单曲链接
/// - 汽水音乐：抖音/汽水分享短链跳转 + 官方分享 loader JSON（entity.track 歌名/歌手/时长）免登录解析
/// - 酷我音乐：歌单链接/ID (nplserver)、单曲链接、关键词搜歌
/// - 通用：本地 .m3u8 / .m3u / .json 歌单文件直接导入
class PlatformPlaylistImporter {
  PlatformPlaylistImporter._();

  /// 当前导入任务的实时进度回调 (已获取曲目数, 歌单真实总数)
  static void Function(int loaded, int total)? _progress;
  static int _progressTotal = 0;

  /// 最近一次导入的差值明细统计（申报总数 / 接口返回 / 去重 / 无hash保留）
  static int _lastDeclaredTotal = 0;
  static int _lastApiReturned = 0;
  static int _lastDuplicateCount = 0;
  static int _lastNoHashRetained = 0;
  static String? lastImportSummary;

  static void _resetStats() {
    _lastDeclaredTotal = 0;
    _lastApiReturned = 0;
    _lastDuplicateCount = 0;
    _lastNoHashRetained = 0;
    lastImportSummary = null;
  }

  static void _recordDeclaredTotal(int total) {
    if (total > _lastDeclaredTotal) _lastDeclaredTotal = total;
  }

  /// 生成清晰的导入差值统计说明（当导入数与申报总数有差异或含无 hash 保留曲目时展示）
  static String formatImportDiffSummary({
    required int importedCount,
    required int declaredTotal,
    required int apiReturned,
    required int duplicateCount,
    required int noHashRetained,
  }) {
    final parts = <String>[];
    if (declaredTotal > 0 && declaredTotal != importedCount) {
      parts.add('歌单申报 $declaredTotal 首');
    }
    if (apiReturned > 0 &&
        (apiReturned != importedCount || declaredTotal > importedCount)) {
      parts.add('接口返回 $apiReturned 首');
    }
    if (duplicateCount > 0) {
      parts.add('去重 $duplicateCount 首');
    }
    if (noHashRetained > 0) {
      parts.add('无hash保留 $noHashRetained 首(播放时自动换源)');
    }
    if (declaredTotal > 0 && apiReturned > 0 && declaredTotal > apiReturned) {
      parts.add('服务端未下发 ${declaredTotal - apiReturned} 首');
    }
    return parts.join(' · ');
  }

  /// 从酷狗条目中提取可用音频 hash（兼容 hash / FileHash / sqhash / hash_flac / hash_320 / hash_128 / relate_goods）
  static String extractKugouHash(Map<String, dynamic> m) {
    const keys = [
      'hash',
      'FileHash',
      'sqhash',
      'hash_flac',
      'hash_320',
      '320hash',
      'hash_128',
      '128hash',
      'm4ahash',
    ];
    for (final k in keys) {
      final v = m[k]?.toString().trim() ?? '';
      if (v.isNotEmpty && v != '0') return v.toLowerCase();
    }
    final relate = m['relate_goods'];
    if (relate is List) {
      for (final r in relate) {
        if (r is Map) {
          final h = (r['hash'] ?? r['FileHash'] ?? '').toString().trim();
          if (h.isNotEmpty && h != '0') return h.toLowerCase();
        }
      }
    }
    return '';
  }

  static ({String title, String artist}) _extractKugouTitleArtist(
    Map<String, dynamic> orig, [
    Map<String, dynamic>? meta,
  ]) {
    final rawFilename =
        (meta?['name'] ?? orig['filename'] ?? orig['name'] ?? '').toString();
    final cleanFile = rawFilename
        .replaceAll(RegExp(r'\.(mp3|flac|m4a|wav)$', caseSensitive: false), '')
        .trim();
    String artist =
        (meta?['singername'] ?? orig['singername'] ?? orig['artist'] ?? '')
            .toString()
            .trim();
    String title =
        (meta?['songname'] ?? orig['songname'] ?? orig['title'] ?? '')
            .toString()
            .trim();
    if (title.isEmpty && cleanFile.contains(' - ')) {
      final idx = cleanFile.indexOf(' - ');
      artist = cleanFile.substring(0, idx).trim();
      title = cleanFile.substring(idx + 3).trim();
    }
    if (title.isEmpty) title = cleanFile;
    return (title: title, artist: artist);
  }

  static String _fallbackTrackKey(String title, String artist) {
    final norm = '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';
    return computeMd5Hex(norm).substring(0, 16);
  }

  static void _report(int loaded, [int? total]) {
    if (total != null && total > 0) _progressTotal = total;
    _progress?.call(loaded, _progressTotal);
  }

  static Future<PlatformImportResult> importFromPlatform({
    required ThirdPartyPlatform platform,
    required String rawInput,
    required AudioQuality defaultQuality,
    String? cookieOrToken,
    void Function(int loaded, int total)? onProgress,
  }) async {
    _progress = onProgress;
    _progressTotal = 0;
    _resetStats();
    try {
      final res = await _importFromPlatformInner(
        platform: platform,
        rawInput: rawInput,
        defaultQuality: defaultQuality,
        cookieOrToken: cookieOrToken,
      );
      // 导入结果按 id 去重，并打上来源平台标记，便于「我的 → 平台歌单」分平台查看
      final seen = <String>{};
      final tagged = <SongInfo>[];
      int extraDup = 0;
      for (final s in res.songs) {
        if (!seen.add(s.id)) {
          extraDup++;
          continue;
        }
        tagged.add(
          s.copyWith(
            onlineMeta: {...?s.onlineMeta, 'importPlatform': platform.id},
          ),
        );
      }
      final diffSummary = formatImportDiffSummary(
        importedCount: tagged.length,
        declaredTotal: _lastDeclaredTotal,
        apiReturned: _lastApiReturned,
        duplicateCount: _lastDuplicateCount + extraDup,
        noHashRetained: _lastNoHashRetained,
      );
      lastImportSummary = diffSummary.isNotEmpty ? diffSummary : null;
      final finalMsg =
          (res.success &&
              diffSummary.isNotEmpty &&
              !res.message.contains('接口返回'))
          ? '${res.message}（$diffSummary）'
          : res.message;
      return PlatformImportResult(
        success: res.success,
        songs: tagged,
        message: finalMsg,
      );
    } finally {
      _progress = null;
    }
  }

  static Future<PlatformImportResult> _importFromPlatformInner({
    required ThirdPartyPlatform platform,
    required String rawInput,
    required AudioQuality defaultQuality,
    String? cookieOrToken,
  }) async {
    final input = rawInput.trim();
    final cookie = cookieOrToken?.trim() ?? '';
    if (input.isEmpty) {
      return const PlatformImportResult(
        success: false,
        songs: [],
        message: '请输入酷狗码、歌单链接、账号 UID、本地 .m3u8 路径或搜索关键词',
      );
    }

    // 0. 本地 .m3u8 / .m3u / .json 歌单文件
    if (input.toLowerCase().endsWith('.m3u8') ||
        input.toLowerCase().endsWith('.m3u') ||
        input.toLowerCase().endsWith('.json')) {
      return _importLocalPlaylistFile(input, defaultQuality);
    }

    switch (platform.id) {
      case 'kugou':
        return _importKugou(input, defaultQuality);
      case 'qqmusic':
        return _importQqMusic(input, defaultQuality, cookie: cookie);
      case 'netease':
        return _importNetEase(input, defaultQuality, cookie: cookie);
      case 'qishui':
        return _importQishui(input, defaultQuality);
      case 'kuwo':
        return _importKuwo(input, defaultQuality);
      default:
        final searched = await CustomAudioSourceService.searchOnlineSongs(
          keyword: input,
          platformCode: 'tx',
          defaultQuality: defaultQuality,
        );
        return PlatformImportResult(
          success: searched.isNotEmpty,
          songs: searched,
          message: searched.isNotEmpty
              ? '已导入 ${searched.length} 首曲目'
              : '未找到匹配曲目',
        );
    }
  }

  // ===========================================================================
  // 1. 酷狗音乐（酷狗码 + 分享链接 + 搜歌）
  // ===========================================================================
  static Future<PlatformImportResult> _importKugou(
    String input,
    AudioQuality defaultQuality,
  ) async {
    final urlInText = _extractFirstUrl(input);

    // 1A. 酷狗分享链接（t1.kugou.com / m.kugou.com / www.kugou.com）
    if (urlInText != null) {
      final finalUrl = await _resolveRedirectUrl(urlInText);
      // 单曲 hash 链接
      final hashMatch = RegExp(r'hash=([a-fA-F0-9]{32})').firstMatch(finalUrl);
      if (hashMatch != null) {
        final songs = await _enrichKugouHashes([
          {'hash': hashMatch.group(1)!},
        ], defaultQuality);
        if (songs.isNotEmpty) {
          return PlatformImportResult(
            success: true,
            songs: songs,
            message: '已从酷狗单曲链接导入 ${songs.length} 首曲目',
          );
        }
      }

      // 歌单 specialid 链接
      final specialMatch = RegExp(r'(?:specialid=|special/single/)(\d+)')
          .firstMatch(finalUrl);
      if (specialMatch != null) {
        final songs = await _fetchKugouSpecial(
          specialMatch.group(1)!,
          defaultQuality,
        );
        if (songs.isNotEmpty) {
          return PlatformImportResult(
            success: true,
            songs: songs,
            message: '已从酷狗歌单链接导入 ${songs.length} 首曲目',
          );
        }
      }

      // 酷狗分享 chain 链接
      final chainMatch = RegExp(r'chain=([a-zA-Z0-9]+)').firstMatch(finalUrl);
      if (chainMatch != null) {
        final songs = await _fetchKugouChain(
          chainMatch.group(1)!,
          defaultQuality,
        );
        if (songs.isNotEmpty) {
          return PlatformImportResult(
            success: true,
            songs: songs,
            message: '已从酷狗分享歌单导入 ${songs.length} 首曲目',
          );
        }
      }

      // 尝试从目标页 HTML 提取 specialid 或酷狗码
      try {
        final html = await _httpGetUtf8(finalUrl);
        final htmlSp = RegExp(r'"specialid"\s*:\s*(\d+)').firstMatch(html);
        if (htmlSp != null) {
          final songs = await _fetchKugouSpecial(
            htmlSp.group(1)!,
            defaultQuality,
          );
          if (songs.isNotEmpty) {
            return PlatformImportResult(
              success: true,
              songs: songs,
              message: '已从酷狗歌单导入 ${songs.length} 首曲目',
            );
          }
        }
      } catch (_) {}
    }

    // 1B. 酷狗码（纯数字或包含“酷狗码 123456”的分享文本）
    final codeMatch = RegExp(r'(?:酷狗码\D*)?(\d{5,12})').firstMatch(input);
    if (codeMatch != null && urlInText == null) {
      final code = codeMatch.group(1)!;
      final res = await _importKugouByCode(code, defaultQuality);
      if (res != null) return res;
    }

    // 1C. 关键词搜歌兜底
    final searched = await CustomAudioSourceService.searchOnlineSongs(
      keyword: input,
      platformCode: 'kg',
      defaultQuality: defaultQuality,
    );
    return PlatformImportResult(
      success: searched.isNotEmpty,
      songs: searched,
      message: searched.isNotEmpty
          ? '已从酷狗音乐导入 ${searched.length} 首曲目'
          : '未找到匹配的酷狗曲目，请检查酷狗码是否有效或输入分享链接/歌名',
    );
  }

  /// 官方 3 步酷狗码解析协议（与最新 2025/2026 酷狗客户端一致）
  static Future<PlatformImportResult?> _importKugouByCode(
    String code,
    AudioQuality defaultQuality,
  ) async {
    try {
      final cmdRespText = await _httpPostJson('http://t.kugou.com/command/', {
        'appid': 1001,
        'clientver': 9020,
        'mid': '21511157a05844bd085308bc76ef3343',
        'clienttime': 640612895,
        'key': '36164c4015e704673c588ee202b9ecb8',
        'data': code,
      });
      final cmdJson = jsonDecode(cmdRespText) as Map<String, dynamic>;
      final status = (cmdJson['status'] as num?)?.toInt() ?? 0;
      final errCode = (cmdJson['err_code'] as num?)?.toInt() ?? 0;
      if (status != 1 || cmdJson['data'] is! Map) {
        if (errCode == 33010 || errCode == 33001) {
          return PlatformImportResult(
            success: false,
            songs: const [],
            message: '酷狗码「$code」不存在或已过期，请在酷狗 APP 中重新生成酷狗码后再导入',
          );
        }
        return PlatformImportResult(
          success: false,
          songs: const [],
          message: '酷狗码解析失败 (err=$errCode)，请确认酷狗码为公开歌单并重新生成',
        );
      }

      final data = cmdJson['data'] as Map<String, dynamic>;
      final info = data['info'];
      final List<Map<String, dynamic>> rawEntries = [];
      final seenKeys = <String>{};

      void appendUniqueEntries(
        Iterable<dynamic> items, {
        bool countApi = false,
      }) {
        for (final it in items) {
          if (it is! Map) continue;
          final m = Map<String, dynamic>.from(it);
          if (countApi) _lastApiReturned++;
          final h = extractKugouHash(m);
          final parsed = _extractKugouTitleArtist(m);
          final dedupeKey = h.isNotEmpty
              ? 'h:$h'
              : (parsed.title.isNotEmpty
                    ? 'n:${_fallbackTrackKey(parsed.title, parsed.artist)}'
                    : '');
          if (dedupeKey.isEmpty) continue;
          if (!seenKeys.add(dedupeKey)) {
            if (countApi) _lastDuplicateCount++;
            continue;
          }
          rawEntries.add(m);
        }
      }

      if (info is Map) {
        final total = (info['count'] as num?)?.toInt() ?? 0;
        _recordDeclaredTotal(total);
        final gid =
            (info['global_collection_id'] ?? data['global_collection_id'] ?? '')
                .toString()
                .trim();
        _report(0, total);

        // 优先走酷狗官方全量分页接口 pubsongs (v2/get_other_list_file)，彻底突破 kucodeAndShare 的 500 首上限
        if (gid.isNotEmpty) {
          final pubEntries = await _fetchKugouGlobalCollectionEntries(
            gid,
            specialId: (info['id'] ?? '0').toString(),
            expectedTotal: total,
          );
          appendUniqueEntries(pubEntries);
        }

        // 若未返回 global_collection_id 或 pubsongs 未拉齐，回退 kucodeAndShare 分页补全
        if (rawEntries.isEmpty || (total > 0 && rawEntries.length < total)) {
          const pageSize = 300;
          final listType = (info['type'] as num?)?.toInt() ?? 3;
          final trackApiStats = rawEntries.isEmpty;
          for (int page = 1; page <= 200; page++) {
            final listRespText = await _httpPostJson(
              'http://www2.kugou.kugou.com/apps/kucodeAndShare/app/',
              {
                'appid': 1001,
                'clientver': 10112,
                'mid': '70a02aad1ce4648e7dca77f2afa7b182',
                'clienttime': 722219501,
                'key': '381d7062030e8a5a94cfbe50bfe65433',
                'data': {
                  'id': info['id'],
                  'type': listType,
                  'userid': info['userid'],
                  'collect_type': info['collect_type'] ?? 0,
                  if (gid.isNotEmpty) 'global_collection_id': gid,
                  'page': page,
                  'pagesize': pageSize,
                },
              },
            );
            final listJson = jsonDecode(listRespText) as Map<String, dynamic>;
            final items = listJson['data'];
            if (items is! List || items.isEmpty) break;
            final before = rawEntries.length;
            appendUniqueEntries(items, countApi: trackApiStats);
            final added = rawEntries.length - before;
            _report(rawEntries.length, total > 0 ? total : null);
            if (added == 0) break;
            if (total > 0 && rawEntries.length >= total) break;
          }
        }

        // 兜底：若仍未达到歌单总数且存在 specialid / id，再尝试 mobilecdn special/song 分页补齐
        if (total > 0 && rawEntries.length < total && info['id'] != null) {
          final spEntries = await _fetchKugouSpecialEntries(
            info['id'].toString(),
            expectedTotal: total,
            recordStats: rawEntries.isEmpty,
          );
          appendUniqueEntries(spEntries);
        }
      } else if (data['list'] is List) {
        final rawList = data['list'] as List;
        _recordDeclaredTotal(rawList.length);
        appendUniqueEntries(rawList, countApi: true);
      }

      if (rawEntries.isEmpty) {
        return PlatformImportResult(
          success: false,
          songs: const [],
          message: '酷狗码「$code」对应的歌单为空或为私密歌单',
        );
      }

      final songs = await _enrichKugouHashes(rawEntries, defaultQuality);
      return PlatformImportResult(
        success: songs.isNotEmpty,
        songs: songs,
        message: songs.isNotEmpty
            ? '已通过酷狗码「$code」导入 ${songs.length} 首真实曲目'
            : '酷狗码「$code」已解析，但曲目列表为空',
      );
    } catch (e) {
      return PlatformImportResult(
        success: false,
        songs: const [],
        message: '酷狗码解析网络异常：$e',
      );
    }
  }

  /// 将酷狗原始条目列表构建为 SongInfo（支持全量保留无 hash 变灰曲目，播放时自动跨源匹配）
  static List<SongInfo> buildKugouSongsFromEntries(
    List<Map<String, dynamic>> rawEntries,
    AudioQuality defaultQuality, {
    Map<String, Map<String, dynamic>> enriched = const {},
  }) {
    final result = <SongInfo>[];
    final seenIds = <String>{};
    for (final orig in rawEntries) {
      final h = extractKugouHash(orig);
      final meta = h.isNotEmpty ? enriched[h] : null;
      final infoMap = (meta?['info'] is Map) ? (meta!['info'] as Map) : null;
      final parsed = _extractKugouTitleArtist(orig, meta);
      final title = parsed.title.isNotEmpty
          ? parsed.title
          : (h.isNotEmpty ? '酷狗曲目' : '');
      if (title.isEmpty) continue;
      final artist = parsed.artist.isNotEmpty ? parsed.artist : '酷狗音乐';

      final durMs =
          (infoMap?['duration'] as num?)?.toInt() ??
          (orig['timelen'] as num?)?.toInt() ??
          ((orig['duration'] as num?)?.toInt() ?? 0) * 1000;
      final albumId = (meta?['album_id'] ?? orig['album_id'] ?? '0').toString();

      final bool hasHash = h.isNotEmpty;
      final songId = hasHash
          ? 'kg_$h'
          : 'kg_nohash_${_fallbackTrackKey(title, artist)}';
      if (!seenIds.add(songId)) continue;
      if (!hasHash) _lastNoHashRetained++;

      result.add(
        SongInfo(
          id: songId,
          title: title,
          artist: artist,
          quality: defaultQuality,
          duration: Duration(milliseconds: durMs.clamp(0, 36000000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$title - $artist'),
            const LyricLine(
              timestamp: Duration(seconds: 5),
              text: '播放时将自动适配在线滚动歌词',
            ),
          ],
          formatCode: hasHash ? '酷狗歌单' : '酷狗歌单(换源)',
          onlineSource: 'kg',
          onlineMeta: {
            if (hasHash) 'hash': h,
            if (hasHash) 'songmid': h,
            if (hasHash) 'id': h,
            if (!hasHash) 'noHash': true,
            'albumId': albumId,
            'name': title,
            'title': title,
            'singer': artist,
            'artist': artist,
            'meta': {if (hasHash) 'hash': h, 'albumId': albumId},
          },
        ),
      );
    }
    return result;
  }

  static Future<List<SongInfo>> _enrichKugouHashes(
    List<Map<String, dynamic>> rawEntries,
    AudioQuality defaultQuality,
  ) async {
    final byHash = <String, Map<String, dynamic>>{};
    for (final e in rawEntries) {
      final h = extractKugouHash(e);
      if (h.isNotEmpty) byHash[h] = e;
    }
    final hashes = byHash.keys.toList();
    _report(0, rawEntries.length);

    // 仅对有 hash 但缺少歌名或时长的曲目调用特权元数据接口（pubsongs 返回已含完整 name + timelen，数千首可秒级完成）
    final needEnrich = <String>[];
    for (final h in hashes) {
      final orig = byHash[h]!;
      final parsed = _extractKugouTitleArtist(orig);
      final hasDur =
          ((orig['timelen'] as num?)?.toInt() ?? 0) > 0 ||
          ((orig['duration'] as num?)?.toInt() ?? 0) > 0;
      if (parsed.title.isEmpty || !hasDur) {
        needEnrich.add(h);
      }
    }

    const batchSize = 100;
    final enriched = <String, Map<String, dynamic>>{};
    final chunks = <List<String>>[];
    for (int i = 0; i < needEnrich.length; i += batchSize) {
      chunks.add(
        needEnrich.sublist(i, (i + batchSize).clamp(0, needEnrich.length)),
      );
    }
    int done = rawEntries.length - needEnrich.length;
    if (done > 0) _report(done, rawEntries.length);
    Future<void> runChunk(List<String> chunk) async {
      try {
        final respText = await _httpPostJson(
          'https://gateway.kugou.com/v2/get_res_privilege/lite',
          {
            'relate': 1,
            'userid': '2626431536',
            'vip': 1,
            'token': '',
            'appid': 1001,
            'behavior': 'play',
            'area_code': '1',
            'clientver': '8990',
            'need_hash_offset': 1,
            'resource': chunk
                .map((h) => {'id': 0, 'type': 'audio', 'hash': h})
                .toList(),
          },
          headers: const {
            'KG-THash': '13a3164',
            'KG-RC': '1',
            'KG-Fake': '0',
            'KG-RF': '00869891',
            'User-Agent':
                'Android712-AndroidPhone-11451-376-0-FeeCacheUpdate-wifi',
            'x-router': 'media.store.kugou.com',
          },
        );
        final decoded = jsonDecode(respText);
        final list = (decoded as Map?)?['data'] as List? ?? const [];
        for (final item in list) {
          if (item is! Map) continue;
          final h = (item['hash'] ?? '').toString().toLowerCase();
          if (h.isNotEmpty) enriched[h] = Map<String, dynamic>.from(item);
        }
      } catch (_) {
        // 即使特权接口偶发超时，仍可用 rawEntries 中的 filename + hash 完整构建曲目
      }
      done += chunk.length;
      _report(done, rawEntries.length);
    }

    for (int i = 0; i < chunks.length; i += 6) {
      await Future.wait(chunks.skip(i).take(6).map(runChunk));
    }

    await Future<void>.delayed(Duration.zero);
    return buildKugouSongsFromEntries(
      rawEntries,
      defaultQuality,
      enriched: enriched,
    );
  }

  /// 酷狗官方全量分页接口（pubsongs v2/get_other_list_file，支持数千首大歌单完整分页，突破 500 首上限）
  static Future<List<Map<String, dynamic>>> _fetchKugouGlobalCollectionEntries(
    String globalCollectionId, {
    String specialId = '0',
    int expectedTotal = 0,
  }) async {
    final entries = <Map<String, dynamic>>[];
    final seenHash = <String>{};
    int total = expectedTotal;
    const pageSize = 300;
    const host = 'pubsongs.kugou.com';

    for (int page = 1; page <= 200; page++) {
      try {
        final params = <String, String>{
          'appid': '1005',
          'area_code': '1',
          'clientver': '11589',
          'global_collection_id': globalCollectionId,
          'module': 'CloudMusic',
          'need_sort': '1',
          'page': '$page',
          'pagesize': '$pageSize',
          'specialid': specialId.isEmpty ? '0' : specialId,
          'type': '0',
          'userid': '0',
        };
        final sig = signKugouParams(params);
        final qs = params.entries
            .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
            .join('&');
        final txt = await _httpGetUtf8(
          'http://$host/v2/get_other_list_file?$qs&signature=$sig',
        );
        final decoded = jsonDecode(txt);
        final dataMap = (decoded as Map?)?['data'] as Map?;
        final list = (dataMap?['info'] as List?) ?? const [];
        final count = (dataMap?['count'] as num?)?.toInt() ?? 0;
        if (count > total) total = count;
        _recordDeclaredTotal(total);
        if (list.isEmpty) break;

        int added = 0;
        for (final it in list) {
          if (it is! Map) continue;
          final m = Map<String, dynamic>.from(it);
          _lastApiReturned++;
          final h = extractKugouHash(m);
          final parsed = _extractKugouTitleArtist(m);
          final dedupeKey = h.isNotEmpty
              ? 'h:$h'
              : (parsed.title.isNotEmpty
                    ? 'n:${_fallbackTrackKey(parsed.title, parsed.artist)}'
                    : '');
          if (dedupeKey.isEmpty) continue;
          if (!seenHash.add(dedupeKey)) {
            _lastDuplicateCount++;
            continue;
          }
          entries.add(m);
          added++;
        }
        _report(entries.length, total > 0 ? total : null);
        if (added == 0) break;
        if (total > 0 && entries.length >= total) break;
      } catch (_) {
        break;
      }
    }
    return entries;
  }

  static Future<List<Map<String, dynamic>>> _fetchKugouSpecialEntries(
    String specialId, {
    int expectedTotal = 0,
    bool recordStats = true,
  }) async {
    final entries = <Map<String, dynamic>>[];
    final seenHash = <String>{};
    int total = expectedTotal;
    for (int page = 1; page <= 200; page++) {
      try {
        final txt = await _httpGetUtf8(
          'http://mobilecdn.kugou.com/api/v3/special/song?format=json&specialid=$specialId&plat=0&pagesize=300&page=$page',
        );
        final decoded = jsonDecode(txt);
        final dataMap = (decoded as Map?)?['data'] as Map?;
        final list = (dataMap?['info'] as List?) ?? const [];
        final remoteTotal = (dataMap?['total'] as num?)?.toInt() ?? 0;
        if (remoteTotal > total) total = remoteTotal;
        if (recordStats) _recordDeclaredTotal(total);
        if (list.isEmpty) break;
        int added = 0;
        for (final it in list) {
          if (it is! Map) continue;
          final m = Map<String, dynamic>.from(it);
          if (recordStats) _lastApiReturned++;
          final h = extractKugouHash(m);
          final parsed = _extractKugouTitleArtist(m);
          final dedupeKey = h.isNotEmpty
              ? 'h:$h'
              : (parsed.title.isNotEmpty
                    ? 'n:${_fallbackTrackKey(parsed.title, parsed.artist)}'
                    : '');
          if (dedupeKey.isEmpty) continue;
          if (!seenHash.add(dedupeKey)) {
            if (recordStats) _lastDuplicateCount++;
            continue;
          }
          entries.add(m);
          added++;
        }
        _report(entries.length, total > 0 ? total : null);
        if (added == 0) break;
        if (total > 0 && entries.length >= total) break;
      } catch (_) {
        break;
      }
    }
    return entries;
  }

  static Future<List<SongInfo>> _fetchKugouSpecial(
    String specialId,
    AudioQuality q,
  ) async {
    // 先查 special/info 获取 global_collection_id，优先走 pubsongs 无上限全量分页
    try {
      final infoTxt = await _httpGetUtf8(
        'http://mobilecdn.kugou.com/api/v3/special/info?specialid=$specialId',
      );
      final infoMap = (jsonDecode(infoTxt) as Map?)?['data'] as Map?;
      final gid = (infoMap?['global_collection_id'] ?? '').toString().trim();
      final total = (infoMap?['songcount'] as num?)?.toInt() ?? 0;
      if (gid.isNotEmpty) {
        final pubEntries = await _fetchKugouGlobalCollectionEntries(
          gid,
          specialId: specialId,
          expectedTotal: total,
        );
        if (pubEntries.isNotEmpty) {
          return await _enrichKugouHashes(pubEntries, q);
        }
      }
    } catch (_) {}

    final entries = await _fetchKugouSpecialEntries(specialId);
    if (entries.isEmpty) return const [];
    return _enrichKugouHashes(entries, q);
  }

  static Future<List<SongInfo>> _fetchKugouChain(
    String chain,
    AudioQuality q,
  ) async {
    final entries = <Map<String, dynamic>>[];
    final seenHash = <String>{};
    int total = 0;
    for (int page = 1; page <= 200; page++) {
      try {
        final txt = await _httpGetUtf8(
          'http://m.kugou.com/schain/transfer?pagesize=300&chain=$chain&su=1&page=$page&n=0.79',
        );
        final decoded = jsonDecode(txt) as Map?;
        if (page == 1) {
          final infoMap = decoded?['info'] as Map?;
          final gid = (infoMap?['global_collection_id'] ?? '')
              .toString()
              .trim();
          total = (infoMap?['count'] as num?)?.toInt() ?? 0;
          if (gid.isNotEmpty) {
            final pubEntries = await _fetchKugouGlobalCollectionEntries(
              gid,
              expectedTotal: total,
            );
            if (pubEntries.isNotEmpty) {
              return await _enrichKugouHashes(pubEntries, q);
            }
          }
        }
        final list = (decoded?['list'] as List?) ?? const [];
        if (list.isEmpty) break;
        int added = 0;
        for (final it in list) {
          if (it is! Map) continue;
          final m = Map<String, dynamic>.from(it);
          final h = (m['hash'] ?? m['FileHash'] ?? '').toString().toLowerCase();
          if (h.isNotEmpty && !seenHash.add(h)) continue;
          entries.add(m);
          added++;
        }
        _report(entries.length, total > 0 ? total : null);
        if (added == 0) break;
        if (total > 0 && entries.length >= total) break;
      } catch (_) {
        break;
      }
    }
    if (entries.isEmpty) return const [];
    return _enrichKugouHashes(entries, q);
  }

  // ===========================================================================
  // 2. QQ音乐（短链跳转 + 歌单 disstid + QQ号公开歌单 + Cookie + 搜歌）
  // ===========================================================================
  static Future<PlatformImportResult> _importQqMusic(
    String input,
    AudioQuality defaultQuality, {
    String cookie = '',
  }) async {
    final urlInText = _extractFirstUrl(input);
    String target = input;
    if (urlInText != null) {
      target = await _resolveRedirectUrl(urlInText);
    }

    // 2A. 提取歌单 ID（支持 y.qq.com/n/ryqq/playlist/xxx、?id=xxx、?disstid=xxx、或纯 8~13 位数字）
    final pidMatch = RegExp(
      r'(?:playlist/|disstid=|[?&]id=|^)(\d{7,14})(?:\D|$)',
    ).firstMatch(target);
    if (pidMatch != null) {
      final pid = pidMatch.group(1)!;
      final songs = await _fetchQqPlaylist(pid, defaultQuality, cookie: cookie);
      if (songs.isNotEmpty) {
        return PlatformImportResult(
          success: true,
          songs: songs,
          message: '已从 QQ音乐歌单 ($pid) 导入 ${songs.length} 首真实曲目',
        );
      }
      // 若为 5~11 位纯数字且不是歌单 ID，尝试按 QQ 号查询公开歌单
      if (urlInText == null && pid.length <= 11) {
        final qqSongs = await _fetchQqUserFirstPlaylist(
          pid,
          defaultQuality,
          cookie: cookie,
        );
        if (qqSongs.isNotEmpty) {
          return PlatformImportResult(
            success: true,
            songs: qqSongs,
            message: '已从 QQ号 ($pid) 公开歌单导入 ${qqSongs.length} 首曲目',
          );
        }
      }
    }

    // 2B. 关键词搜歌兜底
    final searched = await CustomAudioSourceService.searchOnlineSongs(
      keyword: input,
      platformCode: 'tx',
      defaultQuality: defaultQuality,
    );
    return PlatformImportResult(
      success: searched.isNotEmpty,
      songs: searched,
      message: searched.isNotEmpty
          ? '已从 QQ音乐 导入 ${searched.length} 首曲目'
          : '未能解析该 QQ音乐歌单或关键词，请确认歌单已设为公开（或填写 Cookie）',
    );
  }

  static Future<List<SongInfo>> _fetchQqPlaylist(
    String disstid,
    AudioQuality defaultQuality, {
    String cookie = '',
  }) async {
    final out = <SongInfo>[];
    final seenMid = <String>{};
    const pageSize = 300;
    int totalNum = 0;
    try {
      for (int begin = 0; begin < 30000; begin += pageSize) {
        final txt = await _httpGetUtf8(
          'https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&new_format=1&disstid=$disstid&song_begin=$begin&song_num=$pageSize&format=json',
          headers: {
            'Referer': 'https://y.qq.com/',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        );
        final decoded = jsonDecode(txt) as Map<String, dynamic>;
        final cdlist = decoded['cdlist'] as List? ?? const [];
        if (cdlist.isEmpty || cdlist.first is! Map) break;
        final cd = cdlist.first as Map;
        final remoteTotal =
            (cd['total_song_num'] as num?)?.toInt() ??
            (cd['songnum'] as num?)?.toInt() ??
            0;
        if (remoteTotal > totalNum) totalNum = remoteTotal;
        _recordDeclaredTotal(totalNum);
        final songlist = cd['songlist'] as List? ?? const [];
        if (songlist.isEmpty) break;
        int added = 0;
        for (final item in songlist) {
          if (item is! Map) continue;
          _lastApiReturned++;
          final mid = (item['mid'] ?? item['songmid'] ?? '').toString().trim();
          final title =
              (item['title'] ?? item['name'] ?? item['songname'] ?? '')
                  .toString()
                  .trim();
          if (title.isEmpty) continue;
          final singers = (item['singer'] as List? ?? const [])
              .whereType<Map>()
              .map((s) => (s['name'] ?? '').toString())
              .where((s) => s.isNotEmpty)
              .join(' / ');
          final hasMid = mid.isNotEmpty;
          final dedupeKey = hasMid
              ? 'm:$mid'
              : 'n:${_fallbackTrackKey(title, singers)}';
          if (!seenMid.add(dedupeKey)) {
            _lastDuplicateCount++;
            continue;
          }
          if (!hasMid) _lastNoHashRetained++;
          final intervalSec = (item['interval'] as num?)?.toInt() ?? 0;
          out.add(
            SongInfo(
              id: hasMid
                  ? 'tx_$mid'
                  : 'tx_nohash_${_fallbackTrackKey(title, singers)}',
              title: title,
              artist: singers.isEmpty ? 'QQ音乐' : singers,
              quality: defaultQuality,
              duration: Duration(seconds: intervalSec.clamp(0, 36000)),
              initialPosition: Duration.zero,
              lyrics: [
                LyricLine(
                  timestamp: Duration.zero,
                  text: '$title - ${singers.isEmpty ? 'QQ音乐' : singers}',
                ),
                const LyricLine(
                  timestamp: Duration(seconds: 5),
                  text: '播放时将自动适配在线滚动歌词',
                ),
              ],
              formatCode: hasMid ? 'QQ歌单' : 'QQ歌单(换源)',
              onlineSource: 'tx',
              onlineMeta: {
                if (hasMid) 'songmid': mid,
                if (hasMid) 'id': mid,
                if (!hasMid) 'noHash': true,
                'name': title,
                'title': title,
                'singer': singers,
                'artist': singers,
                'meta': {if (hasMid) 'songmid': mid},
              },
            ),
          );
          added++;
        }
        _report(out.length, totalNum > 0 ? totalNum : null);
        if (added == 0) break;
        if (totalNum > 0 && out.length >= totalNum) break;
      }
      return out;
    } catch (_) {
      return out;
    }
  }

  static Future<List<SongInfo>> _fetchQqUserFirstPlaylist(
    String uin,
    AudioQuality defaultQuality, {
    String cookie = '',
  }) async {
    try {
      final txt = await _httpGetUtf8(
        'https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg?cid=205360838&userid=$uin&reqfrom=1&format=json',
        headers: {
          'Referer': 'https://y.qq.com/',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        },
      );
      final decoded = jsonDecode(txt) as Map<String, dynamic>;
      final data = decoded['data'] as Map?;
      final mymusic = data?['mymusic'] as List? ?? const [];
      for (final m in mymusic) {
        if (m is Map && m['id'] != null) {
          final songs = await _fetchQqPlaylist(
            m['id'].toString(),
            defaultQuality,
            cookie: cookie,
          );
          if (songs.isNotEmpty) return songs;
        }
      }
      final mydiss = ((data?['mydiss'] as Map?)?['list'] as List?) ?? const [];
      for (final d in mydiss) {
        if (d is Map && d['dissid'] != null) {
          final songs = await _fetchQqPlaylist(
            d['dissid'].toString(),
            defaultQuality,
            cookie: cookie,
          );
          if (songs.isNotEmpty) return songs;
        }
      }
    } catch (_) {}
    return const [];
  }

  // ===========================================================================
  // 3. 网易云音乐（163cn.tv 短链跳转 + 歌单 + 账号 UID + 单曲 + Cookie）
  // ===========================================================================
  static Future<PlatformImportResult> _importNetEase(
    String input,
    AudioQuality defaultQuality, {
    String cookie = '',
  }) async {
    final urlInText = _extractFirstUrl(input);
    String target = input;
    if (urlInText != null) {
      target = await _resolveRedirectUrl(urlInText);
    }

    // 单曲链接
    final songMatch = RegExp(r'song\?id=(\d+)').firstMatch(target);
    if (songMatch != null) {
      final songs = await _fetchNetEaseSongsByIds(
        [songMatch.group(1)!],
        defaultQuality,
        cookie: cookie,
      );
      if (songs.isNotEmpty) {
        return PlatformImportResult(
          success: true,
          songs: songs,
          message: '已从网易云单曲链接导入 ${songs.length} 首曲目',
        );
      }
    }

    // 账号 UID 链接
    final uidLinkMatch = RegExp(r'user/home\?id=(\d+)').firstMatch(target);
    if (uidLinkMatch != null) {
      final uid = uidLinkMatch.group(1)!;
      final songs = await _fetchNetEaseUserPlaylist(
        uid,
        defaultQuality,
        cookie: cookie,
      );
      if (songs.isNotEmpty) {
        return PlatformImportResult(
          success: true,
          songs: songs,
          message: '已从网易云账号 ($uid) 导入 ${songs.length} 首曲目',
        );
      }
    }

    // 歌单链接或纯数字 ID（先按歌单查，查不到再按用户 UID 查）
    final idMatch = RegExp(
      r'(?:playlist\?id=|playlist/|[?&]id=|^)(\d{5,14})(?:\D|$)',
    ).firstMatch(target);
    if (idMatch != null) {
      final id = idMatch.group(1)!;
      final songs = await _fetchNetEasePlaylist(
        id,
        defaultQuality,
        cookie: cookie,
      );
      if (songs.isNotEmpty) {
        return PlatformImportResult(
          success: true,
          songs: songs,
          message: '已从网易云歌单 ($id) 导入 ${songs.length} 首真实曲目',
        );
      }
      final uidSongs = await _fetchNetEaseUserPlaylist(
        id,
        defaultQuality,
        cookie: cookie,
      );
      if (uidSongs.isNotEmpty) {
        return PlatformImportResult(
          success: true,
          songs: uidSongs,
          message: '已从网易云账号 ($id) 公开歌单导入 ${uidSongs.length} 首曲目',
        );
      }
    }

    final searched = await CustomAudioSourceService.searchOnlineSongs(
      keyword: input,
      platformCode: 'wy',
      defaultQuality: defaultQuality,
    );
    return PlatformImportResult(
      success: searched.isNotEmpty,
      songs: searched,
      message: searched.isNotEmpty
          ? '已从网易云匹配导入 ${searched.length} 首曲目'
          : '未能解析该网易云歌单/UID，请确认链接为公开歌单（或提供 Cookie）',
    );
  }

  static Future<List<SongInfo>> _fetchNetEaseUserPlaylist(
    String uid,
    AudioQuality defaultQuality, {
    String cookie = '',
  }) async {
    try {
      final txt = await _httpGetUtf8(
        'https://music.163.com/api/user/playlist/?offset=0&limit=10&uid=$uid',
        headers: {
          'Referer': 'https://music.163.com/',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        },
      );
      final decoded = jsonDecode(txt) as Map<String, dynamic>;
      final playlists = decoded['playlist'] as List? ?? const [];
      for (final pl in playlists) {
        if (pl is Map && pl['id'] != null) {
          final songs = await _fetchNetEasePlaylist(
            pl['id'].toString(),
            defaultQuality,
            cookie: cookie,
          );
          if (songs.isNotEmpty) return songs;
        }
      }
    } catch (_) {}
    return const [];
  }

  static Future<List<SongInfo>> _fetchNetEasePlaylist(
    String playlistId,
    AudioQuality defaultQuality, {
    String cookie = '',
  }) async {
    try {
      final txt = await _httpGetUtf8(
        'https://music.163.com/api/v6/playlist/detail?id=$playlistId&n=100000',
        headers: {
          'Referer': 'https://music.163.com/',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        },
      );
      final decoded = jsonDecode(txt);
      final pl = (decoded as Map?)?['playlist'] as Map?;
      if (pl == null) return const [];
      final tracks = pl['tracks'] as List? ?? const [];
      final out = _mapNetEaseTracks(tracks, defaultQuality);

      // 按 trackIds 全量补全所有缺失曲目（彻底移除旧版 120 首上限，支持数千首大歌单）
      final trackIds = pl['trackIds'] as List? ?? const [];
      final trackCount = (pl['trackCount'] as num?)?.toInt() ?? 0;
      final total = trackIds.isNotEmpty
          ? trackIds.length
          : (trackCount > 0 ? trackCount : out.length);
      _recordDeclaredTotal(total);
      _lastApiReturned += tracks.length;
      _report(out.length, total);
      if (trackIds.length > out.length) {
        final existingIds = out.map((s) => s.id).toSet();
        final missingIds = <String>[];
        for (final tid in trackIds) {
          if (tid is Map && tid['id'] != null) {
            final idStr = tid['id'].toString();
            if (!existingIds.contains('wy_$idStr')) {
              missingIds.add(idStr);
            }
          }
        }
        if (missingIds.isNotEmpty) {
          final more = await _fetchNetEaseSongsByIds(
            missingIds,
            defaultQuality,
            cookie: cookie,
            baseLoaded: out.length,
            totalExpected: total,
          );
          out.addAll(more);
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<SongInfo>> _fetchNetEaseSongsByIds(
    List<String> ids,
    AudioQuality defaultQuality, {
    String cookie = '',
    int baseLoaded = 0,
    int totalExpected = 0,
  }) async {
    const batchSize = 200;
    final batches = <List<String>>[];
    for (int i = 0; i < ids.length; i += batchSize) {
      batches.add(ids.sublist(i, (i + batchSize).clamp(0, ids.length)));
    }
    final batchResults = List<List<SongInfo>>.filled(batches.length, const []);
    int loaded = baseLoaded;
    final total = totalExpected > 0 ? totalExpected : (baseLoaded + ids.length);

    Future<void> runBatch(int idx) async {
      final batch = batches[idx];
      final cParam = jsonEncode(
        batch.map((id) => {'id': int.tryParse(id) ?? id}).toList(),
      );
      try {
        final txt = await _httpPostForm(
          'https://music.163.com/api/v3/song/detail',
          {'c': cParam},
          headers: {
            'Referer': 'https://music.163.com/',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        );
        final decoded = jsonDecode(txt) as Map<String, dynamic>;
        final songs = decoded['songs'] as List? ?? const [];
        final mapped = _mapNetEaseTracks(songs, defaultQuality);
        batchResults[idx] = mapped;
        loaded += mapped.length;
        _report(loaded, total);
      } catch (_) {}
    }

    for (int i = 0; i < batches.length; i += 4) {
      final end = (i + 4).clamp(0, batches.length);
      await Future.wait([for (int j = i; j < end; j++) runBatch(j)]);
    }
    return [for (final part in batchResults) ...part];
  }

  static List<SongInfo> _mapNetEaseTracks(
    List<dynamic> tracks,
    AudioQuality defaultQuality,
  ) {
    final out = <SongInfo>[];
    for (final t in tracks) {
      if (t is! Map) continue;
      final id = t['id']?.toString() ?? '';
      final title = t['name']?.toString() ?? '';
      if (id.isEmpty || title.isEmpty) continue;
      final artists = (t['ar'] as List? ?? const [])
          .whereType<Map>()
          .map((a) => a['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .join(' / ');
      final dtMs = (t['dt'] as num?)?.toInt() ?? 0;
      out.add(
        SongInfo(
          id: 'wy_$id',
          title: title,
          artist: artists.isEmpty ? '网易云音乐' : artists,
          quality: defaultQuality,
          duration: Duration(milliseconds: dtMs.clamp(0, 36000000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(
              timestamp: Duration.zero,
              text: '$title - ${artists.isEmpty ? '网易云音乐' : artists}',
            ),
            const LyricLine(
              timestamp: Duration(seconds: 5),
              text: '播放时将自动适配网易云/开源在线歌词',
            ),
          ],
          formatCode: '网易歌单',
          onlineSource: 'wy',
          onlineMeta: {
            'songmid': id,
            'id': id,
            'name': title,
            'title': title,
            'singer': artists,
            'artist': artists,
            'meta': {'songId': id},
          },
        ),
      );
    }
    return out;
  }

  // ===========================================================================
  // 4. 汽水音乐（分享短链 → playlist_id → 官方分享页 __loader 精确 JSON 免登录解析）
  // ===========================================================================
  static const String _kQishuiShareWebUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';

  /// 纯解析汽水官方分享页 loader JSON（`playlistInfo` + `medias`），便于单元测试。
  /// 仅导入 `entity.track` 标准歌曲；`type=video` 二创视频单独计数返回，不拿视频描述去搜错歌。
  static ({
    String title,
    int declaredMediaCount,
    int skippedVideoCount,
    List<SongInfo> songs,
  })
  parseQishuiShareMedias(
    Object? decoded, {
    required AudioQuality defaultQuality,
  }) {
    final map = decoded is Map ? decoded : const <String, dynamic>{};
    final data = map['data'] is Map ? map['data'] as Map : map;
    final pi = data['playlistInfo'] is Map
        ? data['playlistInfo'] as Map
        : const <String, dynamic>{};
    final title = (pi['public_title'] ?? pi['title'] ?? '汽水歌单')
        .toString()
        .trim();
    final declared = (pi['count_tracks'] as num?)?.toInt() ?? 0;
    final raw = data['medias'] is List ? data['medias'] as List : const [];

    final out = <SongInfo>[];
    final seen = <String>{};
    int skippedVideo = 0;
    for (final item in raw) {
      if (item is! Map) continue;
      final entity = item['entity'] is Map
          ? item['entity'] as Map
          : const <String, dynamic>{};
      final track = entity['track'] is Map ? entity['track'] as Map : null;
      if (track == null) {
        if (item['type'] == 'video' || entity['video'] is Map) skippedVideo++;
        continue;
      }
      final name = (track['name'] ?? track['title'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final tid = (track['id'] ?? item['id'] ?? '').toString().trim();
      final artistsRaw = track['artists'];
      String artist = '';
      if (artistsRaw is List) {
        artist = artistsRaw
            .whereType<Map>()
            .map((a) => (a['name'] ?? '').toString().trim())
            .where((s) => s.isNotEmpty)
            .join(' / ');
      }
      if (artist.isEmpty) artist = '汽水音乐';
      final dedupe = tid.isNotEmpty ? tid : _fallbackTrackKey(name, artist);
      if (!seen.add(dedupe)) continue;
      final durMs = (track['duration'] as num?)?.toInt() ?? 0;

      String cover = '';
      final coverMap = track['url_cover'];
      if (coverMap is Map) {
        final urls = coverMap['urls'];
        final uri = (coverMap['uri'] ?? '').toString();
        if (urls is List && urls.isNotEmpty && uri.isNotEmpty) {
          cover = '${urls.first}$uri';
        } else if ((coverMap['url'] ?? '').toString().startsWith('http')) {
          cover = coverMap['url'].toString();
        }
      }

      out.add(
        SongInfo(
          id: tid.isNotEmpty
              ? 'qs_$tid'
              : 'qs_${_fallbackTrackKey(name, artist)}',
          title: name,
          artist: artist,
          quality: defaultQuality,
          duration: Duration(milliseconds: durMs.clamp(0, 36000000)),
          initialPosition: Duration.zero,
          lyrics: [
            LyricLine(timestamp: Duration.zero, text: '$name - $artist'),
          ],
          formatCode: '汽水歌单(换源)',
          onlineSource: 'tx',
          coverUri: cover.isEmpty ? null : cover,
          onlineMeta: {
            'noHash': true,
            'importPlatform': 'qishui',
            'name': name,
            'title': name,
            'singer': artist,
            'artist': artist,
          },
        ),
      );
    }
    return (
      title: title.isEmpty ? '汽水歌单' : title,
      declaredMediaCount: declared,
      skippedVideoCount: skippedVideo,
      songs: out,
    );
  }

  /// 从 URL 字符串提取 playlist_id（兼容 playlist_id / playlistId 查询参数）
  static String? _extractQishuiPlaylistIdFromUrl(String url) {
    try {
      final u = Uri.parse(url);
      final pid =
          (u.queryParameters['playlist_id'] ??
                  u.queryParameters['playlistId'] ??
                  '')
              .trim();
      if (pid.isNotEmpty && RegExp(r'^\d{6,25}$').hasMatch(pid)) return pid;
    } catch (_) {}
    final m = RegExp(r'''(?:playlist_id|playlistId)[="'\s:/]+(\d{6,25})''')
        .firstMatch(url);
    return m?.group(1);
  }

  static Future<PlatformImportResult> _importQishui(
    String input,
    AudioQuality defaultQuality,
  ) async {
    final urlInText = _extractFirstUrl(input);
    String? pid;
    if (urlInText != null) {
      final cleanUrl = urlInText.replaceAll(RegExp(r'[.,;，。！!]+$'), '');
      pid = _extractQishuiPlaylistIdFromUrl(cleanUrl);
      if (pid == null) {
        try {
          final finalUrl = await _resolveRedirectUrl(cleanUrl);
          pid = _extractQishuiPlaylistIdFromUrl(finalUrl);
          if (pid == null) {
            final html = await _httpGetUtf8(
              finalUrl,
              headers: const {HttpHeaders.userAgentHeader: _kQishuiShareWebUa},
            );
            pid = _extractQishuiPlaylistIdFromUrl(html);
          }
        } catch (_) {}
      }
    } else {
      final bare = RegExp(r'^\d{10,25}$').firstMatch(input)?.group(0);
      if (bare != null) pid = bare;
    }

    if (pid != null) {
      try {
        Map<String, dynamic>? loaderMap;
        final loaderUrl =
            'https://music.douyin.com/qishui/share/playlist?playlist_id=$pid&__loader=playlist_page';
        final loaderTxt = await _httpGetUtf8(
          loaderUrl,
          headers: const {
            HttpHeaders.userAgentHeader: _kQishuiShareWebUa,
            'Accept': 'application/json, text/plain, */*',
          },
        );
        try {
          final dec = jsonDecode(loaderTxt);
          if (dec is Map) loaderMap = dec.cast<String, dynamic>();
        } catch (_) {}

        // 若 loader 接口返回非预期内容，回退解析分享页 HTML 内的 _ROUTER_DATA
        if (loaderMap == null || loaderMap['medias'] is! List) {
          final html = await _httpGetUtf8(
            'https://music.douyin.com/qishui/share/playlist?playlist_id=$pid',
            headers: const {HttpHeaders.userAgentHeader: _kQishuiShareWebUa},
          );
          final sMatches = RegExp(
            r'<script[^>]*>([\s\S]*?_ROUTER_DATA\s*=[\s\S]*?)</script>',
          ).allMatches(html).toList();
          final sm = sMatches.isEmpty ? null : sMatches.first;
          if (sm != null) {
            final body = sm.group(1) ?? '';
            final s = body.indexOf('{');
            final e = body.lastIndexOf('}');
            if (s >= 0 && e > s) {
              final dec = jsonDecode(body.substring(s, e + 1));
              if (dec is Map && dec['loaderData'] is Map) {
                final ld = (dec['loaderData'] as Map)['playlist_page'];
                if (ld is Map) loaderMap = ld.cast<String, dynamic>();
              }
            }
          }
        }

        if (loaderMap != null && loaderMap['medias'] is List) {
          final parsed = parseQishuiShareMedias(
            loaderMap,
            defaultQuality: defaultQuality,
          );
          final songs = parsed.songs;
          if (songs.isNotEmpty) {
            _report(songs.length, songs.length);
            final skipped = parsed.skippedVideoCount;
            final mediaNote = skipped > 0
                ? '（另有 $skipped 条二创视频非标准单曲，未混入错歌已跳过）'
                : '';
            return PlatformImportResult(
              success: true,
              songs: songs,
              message:
                  '已免登录解析汽水歌单「${parsed.title}」共 ${songs.length} 首标准歌曲$mediaNote，播放时自动同名换源',
            );
          }
          return const PlatformImportResult(
            success: false,
            songs: [],
            message: '汽水分享页未下发标准歌曲（可能歌单仅包含二创视频、设为私密不可见或链接已失效）',
          );
        }
        return const PlatformImportResult(
          success: false,
          songs: [],
          message: '未能解析汽水分享页数据：请确认歌单链接有效且未设为私密（无需登录 Cookie）',
        );
      } catch (e) {
        return PlatformImportResult(
          success: false,
          songs: const [],
          message: '汽水分享链接网络解析失败：${e.toString().split('\n').first}',
        );
      }
    }

    // 输入非链接/歌单 ID 时，才按关键词搜歌（绝不把链接字符串当歌名去搜）
    final searched = await CustomAudioSourceService.searchOnlineSongs(
      keyword: input,
      platformCode: 'tx',
      defaultQuality: defaultQuality,
    );
    return PlatformImportResult(
      success: searched.isNotEmpty,
      songs: searched,
      message: searched.isNotEmpty ? '已按歌名关键词从汽水渠道匹配导入 ${searched.length} 首曲目' : '未能识别汽水歌单链接：请粘贴完整分享文本（含 https://qishui.douyin.com/s/... 或 playlist_id=...）',
    );
  }

  // ===========================================================================
  // 5. 酷我音乐（歌单链接/ID + 搜歌）
  // ===========================================================================
  static Future<PlatformImportResult> _importKuwo(
    String input,
    AudioQuality defaultQuality,
  ) async {
    final urlInText = _extractFirstUrl(input);
    String target = input;
    if (urlInText != null) {
      target = await _resolveRedirectUrl(urlInText);
    }

    final pidMatch = RegExp(
      r'(?:playlist_detail/|pid=|[?&]id=|^)(\d{6,13})(?:\D|$)',
    ).firstMatch(target);
    if (pidMatch != null) {
      final pid = pidMatch.group(1)!;
      try {
        final songs = <SongInfo>[];
        final seenRid = <String>{};
        int total = 0;
        const pageSize = 300;
        for (int pn = 0; pn < 200; pn++) {
          final txt = await _httpGetUtf8(
            'http://nplserver.kuwo.cn/pl.svc?op=getlistinfo&pid=$pid&pn=$pn&rn=$pageSize&encode=utf8&keyset=pl2012&vipver=1',
          );
          final decoded = jsonDecode(txt) as Map<String, dynamic>;
          final remoteTotal =
              int.tryParse((decoded['total'] ?? '0').toString()) ?? 0;
          if (remoteTotal > total) total = remoteTotal;
          _recordDeclaredTotal(total);
          final list = decoded['musiclist'] as List? ?? const [];
          if (list.isEmpty) break;
          int added = 0;
          for (final item in list) {
            if (item is! Map) continue;
            _lastApiReturned++;
            final rid = (item['id'] ?? item['MUSICRID'] ?? '')
                .toString()
                .replaceFirst('MUSIC_', '')
                .trim();
            final title = (item['name'] ?? item['FSONGNAME'] ?? '')
                .toString()
                .trim();
            final artist = (item['artist'] ?? item['FARTIST'] ?? '酷我音乐')
                .toString()
                .trim();
            final durSec =
                int.tryParse((item['duration'] ?? '0').toString()) ?? 0;
            if (title.isEmpty) continue;
            final hasRid = rid.isNotEmpty;
            final dedupeKey = hasRid
                ? 'r:$rid'
                : 'n:${_fallbackTrackKey(title, artist)}';
            if (!seenRid.add(dedupeKey)) {
              _lastDuplicateCount++;
              continue;
            }
            if (!hasRid) _lastNoHashRetained++;
            songs.add(
              SongInfo(
                id: hasRid
                    ? 'kw_$rid'
                    : 'kw_nohash_${_fallbackTrackKey(title, artist)}',
                title: title,
                artist: artist.isEmpty ? '酷我音乐' : artist,
                quality: defaultQuality,
                duration: Duration(seconds: durSec.clamp(0, 36000)),
                initialPosition: Duration.zero,
                lyrics: [
                  LyricLine(
                    timestamp: Duration.zero,
                    text: '$title - ${artist.isEmpty ? '酷我音乐' : artist}',
                  ),
                  const LyricLine(
                    timestamp: Duration(seconds: 5),
                    text: '播放时将自动适配在线滚动歌词',
                  ),
                ],
                formatCode: hasRid ? '酷我歌单' : '酷我歌单(换源)',
                onlineSource: 'kw',
                onlineMeta: {
                  if (hasRid) 'songmid': rid,
                  if (hasRid) 'id': rid,
                  if (!hasRid) 'noHash': true,
                  'name': title,
                  'title': title,
                  'singer': artist,
                  'artist': artist,
                  'meta': {if (hasRid) 'songId': rid},
                },
              ),
            );
            added++;
          }
          _report(songs.length, total > 0 ? total : null);
          if (added == 0) break;
          if (total > 0 && songs.length >= total) break;
        }
        if (songs.isNotEmpty) {
          return PlatformImportResult(
            success: true,
            songs: songs,
            message: '已从酷我歌单 ($pid) 导入 ${songs.length} 首真实曲目',
          );
        }
      } catch (_) {}
    }

    final searched = await CustomAudioSourceService.searchOnlineSongs(
      keyword: input,
      platformCode: 'kw',
      defaultQuality: defaultQuality,
    );
    return PlatformImportResult(
      success: searched.isNotEmpty,
      songs: searched,
      message: searched.isNotEmpty
          ? '已从酷我音乐导入 ${searched.length} 首曲目'
          : '未能解析该酷我歌单或关键词，请检查链接或直接输入歌名',
    );
  }

  // ===========================================================================
  // 本地 M3U8 / JSON 歌单文件 & 通用网络工具
  // ===========================================================================
  static Future<PlatformImportResult> _importLocalPlaylistFile(
    String path,
    AudioQuality defaultQuality,
  ) async {
    try {
      final f = File(path);
      if (!await f.exists()) {
        return PlatformImportResult(
          success: false,
          songs: const [],
          message: '文件不存在：$path',
        );
      }
      final content = await f.readAsString();
      final songs = <SongInfo>[];
      if (path.toLowerCase().endsWith('.json')) {
        final raw = jsonDecode(content);
        if (raw is List) {
          for (final item in raw) {
            if (item is Map<String, dynamic>) {
              songs.add(SongInfo.fromJson(item));
            }
          }
        }
      } else {
        String pendingTitle = '';
        for (final line in content.split(RegExp(r'\r?\n'))) {
          final l = line.trim();
          if (l.isEmpty) continue;
          if (l.startsWith('#EXTINF:')) {
            final comma = l.indexOf(',');
            if (comma >= 0) pendingTitle = l.substring(comma + 1).trim();
          } else if (!l.startsWith('#')) {
            final title = pendingTitle.isNotEmpty
                ? pendingTitle
                : l.split('/').last;
            songs.add(
              SongInfo(
                id: 'm3u_${l.hashCode.toUnsigned(32)}',
                title: title,
                artist: 'M3U8 导入',
                quality: defaultQuality,
                duration: Duration.zero,
                initialPosition: Duration.zero,
                lyrics: [LyricLine(timestamp: Duration.zero, text: title)],
                fileUri: l,
              ),
            );
            pendingTitle = '';
          }
        }
      }
      return PlatformImportResult(
        success: songs.isNotEmpty,
        songs: songs,
        message: songs.isNotEmpty
            ? '已从本地歌单文件导入 ${songs.length} 首曲目'
            : '歌单文件中未解析到有效曲目',
      );
    } catch (e) {
      return PlatformImportResult(
        success: false,
        songs: const [],
        message: '读取歌单文件失败：$e',
      );
    }
  }

  static String? _extractFirstUrl(String text) {
    final m = RegExp(r'https?://[^\s\u4e00-\u9fa5"<>()（）【】]+').firstMatch(text);
    return m?.group(0);
  }

  static Future<String> _resolveRedirectUrl(String url) async {
    String current = url;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      for (int hop = 0; hop < 4; hop++) {
        final uri = Uri.parse(current);
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
        );
        final resp = await req.close().timeout(const Duration(seconds: 6));
        final loc = resp.headers.value(HttpHeaders.locationHeader);
        await resp.drain<void>();
        if (resp.statusCode >= 300 &&
            resp.statusCode < 400 &&
            loc != null &&
            loc.isNotEmpty) {
          current = uri.resolve(loc).toString();
        } else {
          break;
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
    return current;
  }

  static Future<String> _httpGetUtf8(
    String url, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _httpPostJson(
    String url,
    Map<String, dynamic> payload, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      req.add(utf8.encode(jsonEncode(payload)));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _httpPostForm(
    String url,
    Map<String, String> fields, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/x-www-form-urlencoded',
      );
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
      );
      headers?.forEach((k, v) => req.headers.set(k, v));
      final body = fields.entries
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
          )
          .join('&');
      req.add(utf8.encode(body));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  /// 酷狗接口参数签名（支持标准版 1005 盐、概念版 3116 盐与 Web 1014 盐，以及 POST body 联合签名）
  static String signKugouParams(
    Map<String, String> params, {
    String body = '',
    bool isWeb = false,
    bool isLite = false,
  }) {
    final salt = isWeb
        ? 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt'
        : (isLite
              ? 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA'
              : 'OIlwieks28dk2k092lksi2UIkp');
    final keys = params.keys.toList()..sort();
    final joined = keys.map((k) => '$k=${params[k]}').join();
    return computeMd5Hex('$salt$joined$body$salt');
  }

  /// 纯 Dart RFC-1321 MD5（零额外依赖）
  static String computeMd5Hex(String input) {
    final msg = utf8.encode(input);
    final bitLen = msg.length * 8;
    final padLen = ((56 - (msg.length + 1) % 64) + 64) % 64;
    final buf = Uint8List(msg.length + 1 + padLen + 8);
    buf.setRange(0, msg.length, msg);
    buf[msg.length] = 0x80;
    final bd = ByteData.sublistView(buf);
    bd.setUint32(buf.length - 8, bitLen & 0xFFFFFFFF, Endian.little);
    bd.setUint32(buf.length - 4, (bitLen >> 32) & 0xFFFFFFFF, Endian.little);

    const s = <int>[
      7,
      12,
      17,
      22,
      7,
      12,
      17,
      22,
      7,
      12,
      17,
      22,
      7,
      12,
      17,
      22,
      5,
      9,
      14,
      20,
      5,
      9,
      14,
      20,
      5,
      9,
      14,
      20,
      5,
      9,
      14,
      20,
      4,
      11,
      16,
      23,
      4,
      11,
      16,
      23,
      4,
      11,
      16,
      23,
      4,
      11,
      16,
      23,
      6,
      10,
      15,
      21,
      6,
      10,
      15,
      21,
      6,
      10,
      15,
      21,
      6,
      10,
      15,
      21,
    ];
    const k = <int>[
      0xd76aa478,
      0xe8c7b756,
      0x242070db,
      0xc1bdceee,
      0xf57c0faf,
      0x4787c62a,
      0xa8304613,
      0xfd469501,
      0x698098d8,
      0x8b44f7af,
      0xffff5bb1,
      0x895cd7be,
      0x6b901122,
      0xfd987193,
      0xa679438e,
      0x49b40821,
      0xf61e2562,
      0xc040b340,
      0x265e5a51,
      0xe9b6c7aa,
      0xd62f105d,
      0x02441453,
      0xd8a1e681,
      0xe7d3fbc8,
      0x21e1cde6,
      0xc33707d6,
      0xf4d50d87,
      0x455a14ed,
      0xa9e3e905,
      0xfcefa3f8,
      0x676f02d9,
      0x8d2a4c8a,
      0xfffa3942,
      0x8771f681,
      0x6d9d6122,
      0xfde5380c,
      0xa4beea44,
      0x4bdecfa9,
      0xf6bb4b60,
      0xbebfbc70,
      0x289b7ec6,
      0xeaa127fa,
      0xd4ef3085,
      0x04881d05,
      0xd9d4d039,
      0xe6db99e5,
      0x1fa27cf8,
      0xc4ac5665,
      0xf4292244,
      0x432aff97,
      0xab9423a7,
      0xfc93a039,
      0x655b59c3,
      0x8f0ccc92,
      0xffeff47d,
      0x85845dd1,
      0x6fa87e4f,
      0xfe2ce6e0,
      0xa3014314,
      0x4e0811a1,
      0xf7537e82,
      0xbd3af235,
      0x2ad7d2bb,
      0xeb86d391,
    ];

    int a0 = 0x67452301;
    int b0 = 0xefcdab89;
    int c0 = 0x98badcfe;
    int d0 = 0x10325476;

    int rotl(int x, int n) => ((x << n) | (x >>> (32 - n))) & 0xFFFFFFFF;

    final m = Uint32List(16);
    for (int offset = 0; offset < buf.length; offset += 64) {
      for (int i = 0; i < 16; i++) {
        m[i] = bd.getUint32(offset + i * 4, Endian.little);
      }
      int a = a0, b = b0, c = c0, d = d0;
      for (int i = 0; i < 64; i++) {
        int f, g;
        if (i < 16) {
          f = (b & c) | ((~b & 0xFFFFFFFF) & d);
          g = i;
        } else if (i < 32) {
          f = (d & b) | ((~d & 0xFFFFFFFF) & c);
          g = (5 * i + 1) % 16;
        } else if (i < 48) {
          f = b ^ c ^ d;
          g = (3 * i + 5) % 16;
        } else {
          f = c ^ (b | (~d & 0xFFFFFFFF));
          g = (7 * i) % 16;
        }
        final sum = (a + f + k[i] + m[g]) & 0xFFFFFFFF;
        a = d;
        d = c;
        c = b;
        b = (b + rotl(sum, s[i])) & 0xFFFFFFFF;
      }
      a0 = (a0 + a) & 0xFFFFFFFF;
      b0 = (b0 + b) & 0xFFFFFFFF;
      c0 = (c0 + c) & 0xFFFFFFFF;
      d0 = (d0 + d) & 0xFFFFFFFF;
    }

    final out = Uint8List(16);
    final obd = ByteData.sublistView(out);
    obd.setUint32(0, a0, Endian.little);
    obd.setUint32(4, b0, Endian.little);
    obd.setUint32(8, c0, Endian.little);
    obd.setUint32(12, d0, Endian.little);
    return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
