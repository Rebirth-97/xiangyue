import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

/// 自定义内置歌词提供方钩子签名（便于单元测试注入模拟音源响应，验证多源自动切换回退）
typedef BuiltInLyricsProviderFetcher = Future<List<LyricLine>?> Function({
  required String providerCode,
  required SongInfo song,
  required String queryTitle,
  required String cleanArtist,
  required bool includeTranslation,
  required bool enableWordByWordTiming,
});

/// 真实歌词自动跨音源适配与解析引擎（纯独立歌词管线，绝不中断、重连或切换正在播放的音频流）：
/// - 本地优先：音频内嵌歌词标签 (`ID3v2 USLT/SYLT`、`FLAC Vorbis LYRICS/UNSYNCEDLYRICS`) + 本地同名 `.lrc`
/// - 内置全平台自动换源链：**歌曲原属内置音源优先 → 网易云双语词库 → QQ音乐词库 → 酷狗 KRC/LRC 词库 → 酷我词库 → LRCLIB 开源词库**
/// - 若用户勾选的词源均未查到该歌曲歌词，自动透明接管遍历其余内置音源词库补齐，彻底解决单音源缺词加载不到的问题。
class LyricsAdaptService {
  LyricsAdaptService._();

  /// 测试注入钩子（生产环境为 null，走真实内置音源网络接口）
  static BuiltInLyricsProviderFetcher? debugProviderOverride;

  /// KRC 逐字歌词异或密钥（16 字节标准常量：`@Gaw^2tGQ61-ÎÒni`）
  static const List<int> _krcXorKey = <int>[
    64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105,
  ];

  static const Set<String> _genericArtistPlaceholders = <String>{
    '酷狗音乐',
    'qq音乐',
    '网易云音乐',
    '酷我音乐',
    '汽水音乐',
    '未知歌手',
    'm3u8导入',
    '本地曲库',
    '',
  };

  static final RegExp _placeholderTextRegex = RegExp(
    r'(正在通过享乐在线歌词引擎|播放时将自动适配|暂无内嵌歌词，可在设置中开启|点击沉浸播放，自动适配)',
  );

  /// 判断歌曲当前是否已具备真实有效的时间轴歌词（排除 1~3 行加载占位文案，避免误写缓存或漏触发适配）
  static bool hasRealTimedLyrics(List<LyricLine> lyrics) {
    if (lyrics.length < 4) return false;
    int realLines = 0;
    for (final l in lyrics) {
      final t = l.text.trim();
      if (t.isEmpty) continue;
      if (_placeholderTextRegex.hasMatch(t)) return false;
      realLines++;
    }
    return realLines >= 4;
  }

  static String _decodeHtmlEntities(String input) {
    if (!input.contains('&')) return input;
    return input
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll('&#34;', '"')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
          final code = int.tryParse(m.group(1) ?? '');
          return (code != null && code > 0 && code <= 0x10FFFF)
              ? String.fromCharCode(code)
              : m.group(0)!;
        });
  }

  /// 解析标准 LRC 文本为按时间排序的 LyricLine 列表（支持双语翻译合并 + HTML 实体还原 + 逐字标签清理）
  static List<LyricLine> parseLrc(String lrcText, {String? translationLrc}) {
    final map = <int, String>{};
    final lineRegex = RegExp(r'\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]');
    final inlineWordTagRegex = RegExp(r'<\d+,\d+(?:,\d+)?>|\(\d+,\d+\)');

    int? findNearestPrimaryKey(int targetMs) {
      if (map.containsKey(targetMs)) return targetMs;
      int? bestKey;
      int bestDiff = 650; // 容忍部分平台翻译轴与原词轴存在 <=600ms 细微偏差
      for (final k in map.keys) {
        final d = (k - targetMs).abs();
        if (d < bestDiff) {
          bestDiff = d;
          bestKey = k;
        }
      }
      return bestKey;
    }

    void ingest(String raw, {required bool isTranslation}) {
      final cleanedRaw = _decodeHtmlEntities(raw);
      for (final rawLine in cleanedRaw.split(RegExp(r'\r?\n'))) {
        final matches = lineRegex.allMatches(rawLine).toList();
        if (matches.isEmpty) continue;
        var text = rawLine
            .replaceAll(lineRegex, '')
            .replaceAll(inlineWordTagRegex, '')
            .trim();
        if (text.isEmpty || text == '//' || text == '///') continue;
        for (final m in matches) {
          final min = int.tryParse(m.group(1) ?? '0') ?? 0;
          final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
          final fracStr = m.group(3) ?? '0';
          final fracMs = fracStr.length == 3
              ? (int.tryParse(fracStr) ?? 0)
              : fracStr.length == 2
                  ? (int.tryParse(fracStr) ?? 0) * 10
                  : (int.tryParse(fracStr) ?? 0) * 100;
          final totalMs = (min * 60 + sec) * 1000 + fracMs;
          if (!isTranslation) {
            final existing = map[totalMs];
            if (existing != null &&
                existing != text &&
                !existing.contains('\n')) {
              final split = LyricLine.splitDisplayLines('$existing\n$text');
              map[totalMs] = split.secondary != null
                  ? '${split.primary}\n${split.secondary}'
                  : text;
            } else {
              map[totalMs] = text;
            }
          } else {
            final matchKey = findNearestPrimaryKey(totalMs);
            if (matchKey != null) {
              final primary = map[matchKey]!;
              if (!primary.contains('\n') && primary != text) {
                final split = LyricLine.splitDisplayLines('$primary\n$text');
                map[matchKey] = split.secondary != null
                    ? '${split.primary}\n${split.secondary}'
                    : '$primary\n$text';
              }
            }
          }
        }
      }
    }

    ingest(lrcText, isTranslation: false);
    if (translationLrc != null && translationLrc.trim().isNotEmpty) {
      ingest(translationLrc, isTranslation: true);
    }

    final sortedKeys = map.keys.toList()..sort();
    return sortedKeys
        .map(
          (ms) => LyricLine(
            timestamp: Duration(milliseconds: ms),
            text: map[ms]!,
          ),
        )
        .toList(growable: false);
  }

  /// 解密酷狗加密 KRC 二进制字节（`krc1` 4 字节魔数 + 16 字节循环异或 + zlib 解压 -> UTF-8 KRC 文本）
  static String? decodeKrcBytes(List<int> bytes) {
    if (bytes.length <= 4) return null;
    if (bytes[0] != 0x6B ||
        bytes[1] != 0x72 ||
        bytes[2] != 0x63 ||
        bytes[3] != 0x31) {
      // 若并非 krc1 头，尝试直接当作普通 UTF-8 LRC 文本解码
      final plain = utf8.decode(bytes, allowMalformed: true).trim();
      return plain.isEmpty ? null : plain;
    }
    try {
      final payloadLen = bytes.length - 4;
      final xored = Uint8List(payloadLen);
      for (int i = 0; i < payloadLen; i++) {
        xored[i] = (bytes[i + 4] ^ _krcXorKey[i & 15]) & 0xFF;
      }
      final inflated = zlib.decode(xored);
      return utf8.decode(inflated, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// 解析酷狗 KRC 逐字歌词文本（含 `[startMs,durMs]<off,dur,0>字` 及 `[language:base64]` 双语对照块）
  static List<LyricLine> parseKrcText(
    String krcText, {
    bool includeTranslation = true,
  }) {
    if (krcText.trim().isEmpty) return const [];

    List<String>? transByLine;
    if (includeTranslation) {
      final langMatch = RegExp(r'\[language:([A-Za-z0-9+/=]+)\]').firstMatch(krcText);
      if (langMatch != null) {
        try {
          final jsonStr = utf8.decode(
            base64Decode(langMatch.group(1)!),
            allowMalformed: true,
          );
          final decoded = jsonDecode(jsonStr);
          final contents = (decoded as Map?)?['content'] as List?;
          if (contents != null) {
            for (final block in contents) {
              if (block is! Map) continue;
              // type == 1 表示翻译歌词（0 多为音译罗马音）
              final type = (block['type'] as num?)?.toInt();
              final lyricContent = block['lyricContent'] as List?;
              if (lyricContent == null || lyricContent.isEmpty) continue;
              if (type == 1 || transByLine == null) {
                transByLine = lyricContent.map((row) {
                  if (row is List) {
                    return row.map((e) => e?.toString() ?? '').join('').trim();
                  }
                  return row?.toString().trim() ?? '';
                }).toList(growable: false);
                if (type == 1) break;
              }
            }
          }
        } catch (_) {}
      }
    }

    final krcLineRegex = RegExp(r'^\[(\d+),(\d+)\](.*)$');
    final wordTagRegex = RegExp(r'<\d+,\d+(?:,\d+)?>');
    final out = <LyricLine>[];
    int lyricRowIdx = 0;

    for (final rawLine in _decodeHtmlEntities(krcText).split(RegExp(r'\r?\n'))) {
      final trimmed = rawLine.trim();
      final m = krcLineRegex.firstMatch(trimmed);
      if (m == null) continue;
      final startMs = int.tryParse(m.group(1) ?? '') ?? 0;
      final body = (m.group(3) ?? '').replaceAll(wordTagRegex, '').trim();
      final trans = (transByLine != null && lyricRowIdx < transByLine.length)
          ? transByLine[lyricRowIdx].trim()
          : '';
      lyricRowIdx++;
      if (body.isEmpty) continue;

      String combined = body;
      if (includeTranslation &&
          trans.isNotEmpty &&
          trans != '//' &&
          trans != body) {
        final split = LyricLine.splitDisplayLines('$body\n$trans');
        combined = split.secondary != null
            ? '${split.primary}\n${split.secondary}'
            : '$body\n$trans';
      }
      out.add(
        LyricLine(
          timestamp: Duration(milliseconds: startMs),
          text: combined,
        ),
      );
    }

    if (out.length >= 4) {
      out.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      return out;
    }
    return parseLrc(krcText);
  }

  /// 解析网易云 YRC / QQ QRC 逐字行 `[startMs,durMs]字(off,dur)` 为整行时间轴歌词
  static List<LyricLine> parseVerbatimLineFormat(
    String rawText, {
    String? translationLrc,
  }) {
    final verbatimLineRe = RegExp(r'^\[(\d+),(\d+)\](.*)$');
    final inlineTimingRe = RegExp(
      r'\(\d+,\d+(?:,\d+)?\)|<\d+,\d+(?:,\d+)?>',
    );
    final sb = StringBuffer();
    int matched = 0;
    for (final line in _decodeHtmlEntities(rawText).split(RegExp(r'\r?\n'))) {
      final m = verbatimLineRe.firstMatch(line.trim());
      if (m == null) continue;
      final ms = int.tryParse(m.group(1) ?? '') ?? 0;
      final text = (m.group(3) ?? '').replaceAll(inlineTimingRe, '').trim();
      if (text.isEmpty) continue;
      final min = (ms ~/ 60000).toString().padLeft(2, '0');
      final sec = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
      final milli = (ms % 1000).toString().padLeft(3, '0');
      sb.writeln('[$min:$sec.$milli]$text');
      matched++;
    }
    if (matched >= 4) {
      return parseLrc(sb.toString(), translationLrc: translationLrc);
    }
    return parseLrc(rawText, translationLrc: translationLrc);
  }

  /// 为指定歌曲自动适配真实滚动歌词（只更新歌词，绝不触碰或打断正在播放的音频流）：
  /// 1. 本地同名 `.lrc` / 音频内嵌 `ID3v2 USLT` & `FLAC Vorbis LYRICS` 标签（零网络开销）
  /// 2. 按「原曲所属内置音源 → 用户已启用内置词源 → 其余全部内置兜底音源」顺序自动切换重试，直到获取到有效歌词
  static Future<List<LyricLine>?> fetchLyricsForSong({
    required SongInfo song,
    required LyricsAdaptConfig config,
  }) async {
    final localPath = _resolveLocalFilePath(song);

    // 1. 本地同名 .lrc 与音频内嵌歌词标签（无网络请求，毫秒级返回）
    if (config.preferEmbeddedFirst && localPath != null) {
      final allowLrcFile =
          config.enabledSources.isEmpty ||
          config.enabledSources.any((s) => s.contains('.lrc') || s.contains('本地'));
      final allowEmbedded =
          config.enabledSources.isEmpty ||
          config.enabledSources.any((s) => s.contains('内嵌') || s.contains('ID3') || s.contains('FLAC'));

      if (allowLrcFile) {
        final sidecar = await _tryReadLocalSidecarLrc(localPath);
        if (sidecar != null && hasRealTimedLyrics(sidecar)) return sidecar;
      }
      if (allowEmbedded) {
        final embedded = await extractEmbeddedLyricsFromFile(localPath);
        if (embedded != null && hasRealTimedLyrics(embedded)) return embedded;
      }
    }

    if (!config.autoAdaptEnabled) return null;

    final cleaned = _prepareSearchQueries(song);
    if (cleaned.primaryTitle.isEmpty) return null;

    final providerOrder = buildProviderFallbackChain(
      song: song,
      config: config,
    );

    // 第一轮：使用清理后的标准「歌名 + 首歌手」按内置音源优先级逐一自动换源尝试
    for (final provider in providerOrder) {
      final fetched = await _fetchFromSingleProvider(
        providerCode: provider,
        song: song,
        queryTitle: cleaned.primaryTitle,
        cleanArtist: cleaned.cleanArtist,
        includeTranslation: config.enableBilingualTranslation,
        enableWordByWordTiming: config.enableWordByWordTiming,
      );
      if (fetched != null && hasRealTimedLyrics(fetched)) {
        return fetched;
      }
    }

    // 第二轮兜底：若歌曲标题形如「歌手 - 歌名」或带特殊副标题导致第一轮全部落空，尝试备选标题或仅歌名跨源补救
    if (cleaned.altTitle != null &&
        cleaned.altTitle!.isNotEmpty &&
        cleaned.altTitle != cleaned.primaryTitle) {
      for (final provider in providerOrder) {
        final fetched = await _fetchFromSingleProvider(
          providerCode: provider,
          song: song,
          queryTitle: cleaned.altTitle!,
          cleanArtist: cleaned.altArtist ?? cleaned.cleanArtist,
          includeTranslation: config.enableBilingualTranslation,
          enableWordByWordTiming: config.enableWordByWordTiming,
        );
        if (fetched != null && hasRealTimedLyrics(fetched)) {
          return fetched;
        }
      }
    }

    return null;
  }

  /// 构建内置歌词音源自动换源优先级链：
  /// 1) 若歌曲本身带有 `wy` / `tx` / `kg` / `kw` 平台来源，优先尝试其原生同源词库（可直接命中原生 ID/hash）；
  /// 2) 依次尝试用户在「设置 → 歌词适配」中勾选的词源；
  /// 3) 若上述词源获取不到，**自动无感切换到其余所有内置音源词库**（`wy` → `tx` → `kg` → `kw` → `lrclib`）兜底获取。
  static List<String> buildProviderFallbackChain({
    required SongInfo song,
    required LyricsAdaptConfig config,
  }) {
    const allBuiltInProviders = <String>['wy', 'tx', 'kg', 'kw', 'lrclib'];
    final chain = <String>[];
    void addUnique(String code) {
      if (allBuiltInProviders.contains(code) && !chain.contains(code)) {
        chain.add(code);
      }
    }

    final enabledCodes = <String>[];
    for (final label in config.enabledSources) {
      if (label.contains('网易云')) {
        enabledCodes.add('wy');
      } else if (label.contains('QQ')) {
        enabledCodes.add('tx');
      } else if (label.contains('酷狗') || label.contains('KRC')) {
        enabledCodes.add('kg');
      } else if (label.contains('酷我')) {
        enabledCodes.add('kw');
      } else if (label.contains('LRCLIB')) {
        enabledCodes.add('lrclib');
      }
    }

    // 原曲平台如果拥有直接曲目 ID（非 noHash 换源占位），最优先直连该平台原生词库
    final origSource = (song.onlineSource ?? '').toLowerCase().trim();
    final noHash = song.onlineMeta?['noHash'] == true;
    if (!noHash && origSource.isNotEmpty) {
      addUnique(origSource);
    }

    // 用户启用列表顺序优先
    for (final code in enabledCodes) {
      addUnique(code);
    }

    // 自动换源核心保障：即便原音源或部分勾选源无此歌词，也自动遍历其余全部内置歌词源补齐
    for (final fallback in allBuiltInProviders) {
      addUnique(fallback);
    }

    return chain;
  }

  static String? _resolveLocalFilePath(SongInfo song) {
    final metaLocal = song.onlineMeta?['localPath']?.toString().trim() ?? '';
    if (metaLocal.isNotEmpty &&
        !metaLocal.startsWith('http') &&
        !metaLocal.startsWith('smb://') &&
        !metaLocal.startsWith('content://')) {
      return metaLocal;
    }
    final uri = song.fileUri?.trim() ?? '';
    if (uri.isEmpty ||
        uri.startsWith('http') ||
        uri.startsWith('smb://') ||
        uri.startsWith('content://')) {
      return null;
    }
    return uri;
  }

  static Future<List<LyricLine>?> _tryReadLocalSidecarLrc(String audioPath) async {
    final dot = audioPath.lastIndexOf('.');
    if (dot <= 0) return null;
    final base = audioPath.substring(0, dot);
    for (final ext in const ['.lrc', '.LRC']) {
      try {
        final f = File('$base$ext');
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          final text = _decodeTextBytesSmart(bytes);
          final parsed = parseLrc(text);
          if (parsed.length >= 4) return parsed;
        }
      } catch (_) {}
    }
    return null;
  }

  /// 纯 Dart 提取本地 FLAC (`VORBIS_COMMENT`) / MP3 (`ID3v2 USLT`) 内嵌歌词标签（只读头部元数据块，不读完整音频体）
  static Future<List<LyricLine>?> extractEmbeddedLyricsFromFile(String filePath) async {
    RandomAccessFile? raf;
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final totalLen = await file.length();
      if (totalLen < 32) return null;
      raf = await file.open(mode: FileMode.read);
      final head = await raf.read(totalLen < 262144 ? totalLen : 262144); // 仅读前 256KB 元数据区
      final rawText = extractEmbeddedLyricsFromBytes(head);
      if (rawText == null || rawText.trim().isEmpty) return null;
      final parsed = parseLrc(rawText);
      return parsed.length >= 4 ? parsed : null;
    } catch (_) {
      return null;
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  static String? extractEmbeddedLyricsFromBytes(Uint8List bytes) {
    if (bytes.length < 16) return null;
    int offset = 0;

    // 1. 检查 ID3v2 标签 (MP3 或带 ID3 头的 FLAC)
    if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33 && bytes.length >= 10) {
      final ver = bytes[3]; // 3 = ID3v2.3, 4 = ID3v2.4
      final tagSize =
          ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      final tagEnd = (10 + tagSize).clamp(10, bytes.length);
      int pos = 10;
      while (pos + 10 <= tagEnd) {
        if (bytes[pos] == 0) break;
        final frameId = latin1.decode(bytes.sublist(pos, pos + 4), allowInvalid: true);
        final frameSize = ver == 4
            ? (((bytes[pos + 4] & 0x7F) << 21) |
                ((bytes[pos + 5] & 0x7F) << 14) |
                ((bytes[pos + 6] & 0x7F) << 7) |
                (bytes[pos + 7] & 0x7F))
            : ((bytes[pos + 4] << 24) |
                (bytes[pos + 5] << 16) |
                (bytes[pos + 6] << 8) |
                bytes[pos + 7]);
        if (frameSize <= 0 || pos + 10 + frameSize > tagEnd) break;
        if (frameId == 'USLT') {
          final frame = bytes.sublist(pos + 10, pos + 10 + frameSize);
          final decoded = _decodeId3UsltFrame(frame);
          if (decoded != null && decoded.contains('[')) return decoded;
        }
        pos += 10 + frameSize;
      }
      offset = 10 + tagSize;
    }

    // 2. 检查 FLAC METADATA_BLOCK_VORBIS_COMMENT (type == 4)
    if (offset + 8 <= bytes.length &&
        bytes[offset] == 0x66 &&
        bytes[offset + 1] == 0x4C &&
        bytes[offset + 2] == 0x61 &&
        bytes[offset + 3] == 0x43) {
      int pos = offset + 4;
      bool isLast = false;
      while (!isLast && pos + 4 <= bytes.length) {
        final header = bytes[pos];
        isLast = (header & 0x80) != 0;
        final blockType = header & 0x7F;
        final blockLen = (bytes[pos + 1] << 16) | (bytes[pos + 2] << 8) | bytes[pos + 3];
        pos += 4;
        if (blockLen < 0 || pos + blockLen > bytes.length) break;
        if (blockType == 4) {
          final block = bytes.sublist(pos, pos + blockLen);
          final vorbisLyrics = _decodeVorbisCommentLyrics(block);
          if (vorbisLyrics != null && vorbisLyrics.trim().isNotEmpty) {
            return vorbisLyrics;
          }
        }
        pos += blockLen;
      }
    }
    return null;
  }

  static String? _decodeId3UsltFrame(Uint8List frame) {
    if (frame.length < 5) return null;
    final encoding = frame[0]; // 0=ISO-8859-1, 1=UTF-16 BOM, 2=UTF-16BE, 3=UTF-8
    int cursor = 4; // 跳过 1B encoding + 3B language ('eng'/'chi'/'XXX')
    if (encoding == 1 || encoding == 2) {
      while (cursor + 1 < frame.length) {
        final isZero = frame[cursor] == 0 && frame[cursor + 1] == 0;
        cursor += 2;
        if (isZero) break;
      }
      if (cursor >= frame.length) return null;
      return _decodeUtf16Bytes(frame.sublist(cursor), bigEndianDefault: encoding == 2);
    } else {
      while (cursor < frame.length && frame[cursor] != 0) {
        cursor++;
      }
      cursor++; // 跳过描述符结尾 '\0'
      if (cursor >= frame.length) return null;
      final body = frame.sublist(cursor);
      return encoding == 3
          ? utf8.decode(body, allowMalformed: true)
          : _decodeTextBytesSmart(body);
    }
  }

  static String? _decodeVorbisCommentLyrics(Uint8List block) {
    if (block.length < 8) return null;
    final bd = ByteData.sublistView(block);
    int pos = 0;
    final vendorLen = bd.getUint32(pos, Endian.little);
    pos += 4 + vendorLen;
    if (pos + 4 > block.length) return null;
    final count = bd.getUint32(pos, Endian.little);
    pos += 4;
    for (int i = 0; i < count && pos + 4 <= block.length; i++) {
      final len = bd.getUint32(pos, Endian.little);
      pos += 4;
      if (len <= 0 || pos + len > block.length) break;
      final entry = utf8.decode(block.sublist(pos, pos + len), allowMalformed: true);
      pos += len;
      final eq = entry.indexOf('=');
      if (eq <= 0) continue;
      final key = entry.substring(0, eq).trim().toUpperCase();
      if (key == 'LYRICS' || key == 'UNSYNCEDLYRICS') {
        final val = entry.substring(eq + 1).trim();
        if (val.isNotEmpty) return val;
      }
    }
    return null;
  }

  static String _decodeUtf16Bytes(Uint8List bytes, {bool bigEndianDefault = false}) {
    if (bytes.length < 2) return '';
    int start = 0;
    bool bigEndian = bigEndianDefault;
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
      bigEndian = false;
      start = 2;
    } else if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
      bigEndian = true;
      start = 2;
    }
    final units = <int>[];
    for (int i = start; i + 1 < bytes.length; i += 2) {
      final u = bigEndian
          ? ((bytes[i] << 8) | bytes[i + 1])
          : (bytes[i] | (bytes[i + 1] << 8));
      if (u != 0) units.add(u);
    }
    return String.fromCharCodes(units);
  }

  static String _decodeTextBytesSmart(Uint8List bytes) {
    if (bytes.length >= 2 &&
        ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
            (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
      return _decodeUtf16Bytes(bytes);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static ({
    String primaryTitle,
    String cleanArtist,
    String? altTitle,
    String? altArtist,
  })
  _prepareSearchQueries(SongInfo song) {
    String rawTitle = song.title.trim();
    // 剥离可能的音频文件后缀（如本地无标签曲目 "晴天.flac"）
    rawTitle = rawTitle.replaceFirst(
      RegExp(r'\.(flac|mp3|wav|m4a|aac|ogg|opus|ape|dsf|dff|alac)$', caseSensitive: false),
      '',
    );
    final strippedTitle = rawTitle
        .replaceAll(RegExp(r'\s*[\(（\[【].*?[\)）\]】]'), '')
        .trim();
    final primaryTitle = strippedTitle.isEmpty ? rawTitle : strippedTitle;

    String rawArtist = song.artist.trim();
    final normArtist = rawArtist.toLowerCase().replaceAll(' ', '');
    if (_genericArtistPlaceholders.contains(normArtist) ||
        rawArtist.toLowerCase() == '<unknown>') {
      rawArtist = '';
    }
    final cleanArtist = rawArtist.isEmpty
        ? ''
        : rawArtist
            .split(RegExp(r'[/、,&+]|feat\.?|ft\.?', caseSensitive: false))
            .first
            .replaceAll(RegExp(r'\s*[\(（\[【].*?[\)）\]】]'), '')
            .trim();

    // 若标题本身带有 "歌手 - 歌名"（常见于本地/云盘文件名），提取备选查询对
    String? altTitle;
    String? altArtist;
    final dashIdx = primaryTitle.indexOf(' - ');
    if (dashIdx > 0 && dashIdx < primaryTitle.length - 3) {
      final left = primaryTitle.substring(0, dashIdx).trim();
      final right = primaryTitle.substring(dashIdx + 3).trim();
      if (right.isNotEmpty) {
        altTitle = right;
        altArtist = cleanArtist.isNotEmpty ? cleanArtist : left;
      }
    }

    return (
      primaryTitle: primaryTitle,
      cleanArtist: cleanArtist,
      altTitle: altTitle,
      altArtist: altArtist,
    );
  }

  /// 歌词跨音源候选曲目匹配打分（确保换源拉取到的歌词属于同一首歌，防止同名串词）
  static int scoreLyricsCandidate({
    required String expectedTitle,
    required String expectedArtist,
    required String candidateTitle,
    required String candidateArtist,
    int expectedDurationSec = 0,
    int candidateDurationSec = 0,
  }) {
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_·•()（）\[\]【】《》/、,&+!！?？.,，。~`"\x27:：]+'), '');
    String stripBracket(String s) =>
        s.replaceAll(RegExp(r'\s*[\(（\[【].*?[\)）\]】]'), '').trim();

    final expFull = norm(expectedTitle);
    final candFull = norm(candidateTitle);
    if (expFull.isEmpty || candFull.isEmpty) return 0;

    final expBase = norm(stripBracket(expectedTitle));
    final candBase = norm(stripBracket(candidateTitle));

    int score = 0;
    if (candFull == expFull) {
      score += 10;
    } else if (expBase.isNotEmpty && candBase == expBase) {
      score += 9;
    } else if (expBase.length >= 2 &&
        candBase.isNotEmpty &&
        (candBase.startsWith(expBase) || expBase.startsWith(candBase))) {
      score += 6;
    } else {
      return 0;
    }

    // 排除纯伴奏/纯音乐条目抢占正常人声歌词
    final expIsInst = RegExp(r'(伴奏|instrumental|karaoke|纯音乐)', caseSensitive: false)
        .hasMatch(expectedTitle);
    final candIsInst = RegExp(r'(伴奏|instrumental|karaoke|纯音乐)', caseSensitive: false)
        .hasMatch(candidateTitle);
    if (!expIsInst && candIsInst) return 0;

    final expArtistNorm = norm(expectedArtist);
    if (expArtistNorm.isNotEmpty) {
      final candArtistNorm = norm(candidateArtist);
      if (candArtistNorm == expArtistNorm) {
        score += 6;
      } else if (candArtistNorm.contains(expArtistNorm) ||
          expArtistNorm.contains(candArtistNorm)) {
        score += 5;
      } else {
        // 歌手不匹配时，仅当预期时长与候选时长高度吻合（误差 <= 4 秒）才给予保底及格分（兼容翻唱/艺名别名）
        if (expectedDurationSec > 30 &&
            candidateDurationSec > 30 &&
            (expectedDurationSec - candidateDurationSec).abs() <= 4) {
          score += 2;
        } else {
          return 0;
        }
      }
    } else {
      score += 3;
    }

    if (expectedDurationSec > 30 && candidateDurationSec > 30) {
      final diff = (expectedDurationSec - candidateDurationSec).abs();
      if (diff <= 3) {
        score += 3;
      } else if (diff <= 8) {
        score += 1;
      } else if (diff > 25) {
        score -= 4;
      }
    }
    return score;
  }

  static Future<List<LyricLine>?> _fetchFromSingleProvider({
    required String providerCode,
    required SongInfo song,
    required String queryTitle,
    required String cleanArtist,
    required bool includeTranslation,
    required bool enableWordByWordTiming,
  }) async {
    final override = debugProviderOverride;
    if (override != null) {
      return override(
        providerCode: providerCode,
        song: song,
        queryTitle: queryTitle,
        cleanArtist: cleanArtist,
        includeTranslation: includeTranslation,
        enableWordByWordTiming: enableWordByWordTiming,
      );
    }

    final noHash = song.onlineMeta?['noHash'] == true;
    final origSource = (song.onlineSource ?? '').toLowerCase().trim();
    final durSec = song.duration.inSeconds;

    switch (providerCode) {
      case 'wy':
        final wyId = (!noHash && origSource == 'wy')
            ? (song.onlineMeta?['id'] ?? song.onlineMeta?['songmid'])?.toString().trim()
            : null;
        return _fetchFromNetEase(
          title: queryTitle,
          artist: cleanArtist,
          wySongId: wyId,
          expectedDurationSec: durSec,
          includeTranslation: includeTranslation,
          enableWordByWordTiming: enableWordByWordTiming,
        );
      case 'tx':
        final qqMid = (!noHash && origSource == 'tx')
            ? (song.onlineMeta?['songmid'] ?? song.onlineMeta?['mid'] ?? song.onlineMeta?['id'])
                ?.toString()
                .trim()
            : null;
        return _fetchFromQqMusic(
          title: queryTitle,
          artist: cleanArtist,
          qqSongMid: qqMid,
          expectedDurationSec: durSec,
          includeTranslation: includeTranslation,
        );
      case 'kg':
        final kgHash = (!noHash && origSource == 'kg')
            ? (song.onlineMeta?['hash'] ?? song.onlineMeta?['songmid'] ?? song.onlineMeta?['id'])
                ?.toString()
                .trim()
            : null;
        return _fetchFromKugou(
          title: queryTitle,
          artist: cleanArtist,
          kugouHash: kgHash,
          expectedDurationSec: durSec,
          includeTranslation: includeTranslation,
          preferKrc: enableWordByWordTiming || includeTranslation,
        );
      case 'kw':
        final kwRid = (!noHash && origSource == 'kw')
            ? (song.onlineMeta?['songmid'] ?? song.onlineMeta?['id'])
                ?.toString()
                .replaceFirst('MUSIC_', '')
                .trim()
            : null;
        return _fetchFromKuwo(
          title: queryTitle,
          artist: cleanArtist,
          kuwoRid: kwRid,
          expectedDurationSec: durSec,
        );
      case 'lrclib':
        return _fetchFromLrcLib(
          title: queryTitle,
          artist: cleanArtist,
          expectedDurationSec: durSec,
        );
      default:
        return null;
    }
  }

  // ===========================================================================
  // 内置歌词源 1：网易云在线歌词库（支持标准 LRC + YRC 逐字 + tlyric 双语翻译）
  // ===========================================================================
  static Future<List<LyricLine>?> _fetchFromNetEase({
    required String title,
    required String artist,
    String? wySongId,
    int expectedDurationSec = 0,
    required bool includeTranslation,
    bool enableWordByWordTiming = true,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final candidateIds = <String>[];
      if (wySongId != null && RegExp(r'^\d+$').hasMatch(wySongId)) {
        candidateIds.add(wySongId);
      }

      if (candidateIds.isEmpty) {
        final kw = artist.isNotEmpty ? '$title $artist' : title;
        final searchReq = await client.postUrl(
          Uri.parse('https://music.163.com/api/search/get/web'),
        );
        searchReq.headers.set('Content-Type', 'application/x-www-form-urlencoded');
        searchReq.headers.set('Referer', 'https://music.163.com/');
        searchReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
        searchReq.add(utf8.encode('s=${Uri.encodeComponent(kw)}&type=1&limit=6'));
        final sResp = await searchReq.close().timeout(const Duration(seconds: 6));
        final sBytes = await sResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final sJson = jsonDecode(utf8.decode(sBytes, allowMalformed: true));
        final songs = ((sJson as Map?)?['result'] as Map?)?['songs'] as List?;
        if (songs != null && songs.isNotEmpty) {
          final scored = <({String id, int score})>[];
          for (final item in songs) {
            if (item is! Map) continue;
            final id = item['id']?.toString() ?? '';
            final cTitle = item['name']?.toString() ?? '';
            final cArtists = (item['artists'] as List? ?? const [])
                .whereType<Map>()
                .map((a) => a['name']?.toString() ?? '')
                .where((s) => s.isNotEmpty)
                .join(' / ');
            final cDurSec = (((item['duration'] as num?)?.toInt() ?? 0) / 1000).round();
            if (id.isEmpty) continue;
            final sc = scoreLyricsCandidate(
              expectedTitle: title,
              expectedArtist: artist,
              candidateTitle: cTitle,
              candidateArtist: cArtists,
              expectedDurationSec: expectedDurationSec,
              candidateDurationSec: cDurSec,
            );
            if (sc >= 8) {
              scored.add((id: id, score: sc));
            }
          }
          scored.sort((a, b) => b.score.compareTo(a.score));
          for (final s in scored.take(2)) {
            if (!candidateIds.contains(s.id)) candidateIds.add(s.id);
          }
        }
      }

      for (final songId in candidateIds) {
        final lrcReq = await client.getUrl(
          Uri.parse(
            'https://music.163.com/api/song/lyric?os=pc&id=$songId&lv=-1&tv=-1&yv=-1',
          ),
        );
        lrcReq.headers.set('Referer', 'https://music.163.com/');
        final lResp = await lrcReq.close().timeout(const Duration(seconds: 6));
        final lBytes = await lResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final lJson = jsonDecode(utf8.decode(lBytes, allowMalformed: true));
        if (lJson is! Map) continue;
        if (lJson['nolyric'] == true || lJson['uncollected'] == true) continue;

        final lrc = (lJson['lrc'] as Map?)?['lyric']?.toString() ?? '';
        final yrc = (lJson['yrc'] as Map?)?['lyric']?.toString() ?? '';
        final tlyric = includeTranslation
            ? ((lJson['tlyric'] as Map?)?['lyric']?.toString())
            : null;
        final ytlyric = includeTranslation
            ? ((lJson['ytlrc'] as Map?)?['lyric']?.toString())
            : null;

        if (enableWordByWordTiming && yrc.trim().isNotEmpty) {
          final parsedYrc = parseVerbatimLineFormat(
            yrc,
            translationLrc: (ytlyric != null && ytlyric.trim().isNotEmpty) ? ytlyric : tlyric,
          );
          if (hasRealTimedLyrics(parsedYrc)) return parsedYrc;
        }
        if (lrc.trim().isNotEmpty) {
          final parsed = parseLrc(lrc, translationLrc: tlyric);
          if (hasRealTimedLyrics(parsed)) return parsed;
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // ===========================================================================
  // 内置歌词源 2：QQ音乐官方词库（华语/港台/欧美/OST 曲库极全，支持 Base64 原词 + trans 双语翻译）
  // ===========================================================================
  static Future<List<LyricLine>?> _fetchFromQqMusic({
    required String title,
    required String artist,
    String? qqSongMid,
    int expectedDurationSec = 0,
    required bool includeTranslation,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final candidateMids = <String>[];
      if (qqSongMid != null &&
          qqSongMid.isNotEmpty &&
          !RegExp(r'^\d+$').hasMatch(qqSongMid)) {
        candidateMids.add(qqSongMid);
      }

      if (candidateMids.isEmpty) {
        final kw = artist.isNotEmpty ? '$title $artist' : title;
        final sReq = await client.postUrl(
          Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
        );
        sReq.headers.set('Content-Type', 'application/json');
        sReq.headers.set('Referer', 'https://y.qq.com/');
        sReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
        sReq.add(
          utf8.encode(
            jsonEncode({
              'comm': {'ct': '19', 'cv': '1859', 'uin': '0'},
              'req': {
                'method': 'DoSearchForQQMusicDesktop',
                'module': 'music.search.SearchCgiService',
                'param': {
                  'grp': 1,
                  'num_per_page': 6,
                  'page_num': 1,
                  'query': kw,
                  'search_type': 0,
                },
              },
            }),
          ),
        );
        final sResp = await sReq.close().timeout(const Duration(seconds: 6));
        final sBytes = await sResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final sJson = jsonDecode(utf8.decode(sBytes, allowMalformed: true));
        final list =
            (((sJson as Map?)?['req'] as Map?)?['data'] as Map?)?['body']?['song']?['list']
                as List?;
        if (list != null && list.isNotEmpty) {
          final scored = <({String mid, int score})>[];
          for (final item in list) {
            if (item is! Map) continue;
            final mid = item['mid']?.toString() ?? '';
            final cTitle = item['name']?.toString() ?? item['title']?.toString() ?? '';
            final cSingers = (item['singer'] as List? ?? const [])
                .whereType<Map>()
                .map((s) => s['name']?.toString() ?? '')
                .where((s) => s.isNotEmpty)
                .join(' / ');
            final cDurSec = (item['interval'] as num?)?.toInt() ?? 0;
            if (mid.isEmpty) continue;
            final sc = scoreLyricsCandidate(
              expectedTitle: title,
              expectedArtist: artist,
              candidateTitle: cTitle,
              candidateArtist: cSingers,
              expectedDurationSec: expectedDurationSec,
              candidateDurationSec: cDurSec,
            );
            if (sc >= 8) {
              scored.add((mid: mid, score: sc));
            }
          }
          scored.sort((a, b) => b.score.compareTo(a.score));
          for (final s in scored.take(2)) {
            if (!candidateMids.contains(s.mid)) candidateMids.add(s.mid);
          }
        }
      }

      for (final mid in candidateMids) {
        final lReq = await client.getUrl(
          Uri.parse(
            'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg'
            '?songmid=${Uri.encodeComponent(mid)}&g_tk=5381&loginUin=0&hostUin=0'
            '&format=json&inCharset=utf8&outCharset=utf-8&notice=0&platform=yqq.json&needNewCode=0',
          ),
        );
        lReq.headers.set('Referer', 'https://y.qq.com/');
        lReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
        final lResp = await lReq.close().timeout(const Duration(seconds: 6));
        final lBytes = await lResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        var rawBody = utf8.decode(lBytes, allowMalformed: true).trim();
        // 兼容极少数网关返回 MusicJsonCallback(...) 包装
        final jsonpMatch = RegExp(r'^[A-Za-z0-9_]+\(([\s\S]+)\)\s*;?$').firstMatch(rawBody);
        if (jsonpMatch != null) {
          rawBody = jsonpMatch.group(1)!;
        }
        final lJson = jsonDecode(rawBody);
        if (lJson is! Map) continue;
        final lyricB64 = lJson['lyric']?.toString().trim() ?? '';
        if (lyricB64.isEmpty) continue;
        final lrcText = _tryDecodeBase64OrPlain(lyricB64);
        if (lrcText.trim().isEmpty) continue;

        String? transText;
        if (includeTranslation) {
          final transB64 = lJson['trans']?.toString().trim() ?? '';
          if (transB64.isNotEmpty) {
            final decodedTrans = _tryDecodeBase64OrPlain(transB64);
            if (decodedTrans.trim().isNotEmpty && !decodedTrans.contains('此歌曲为没有填词')) {
              transText = decodedTrans;
            }
          }
        }
        final parsed = parseLrc(lrcText, translationLrc: transText);
        if (hasRealTimedLyrics(parsed)) return parsed;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String _tryDecodeBase64OrPlain(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('[')) return trimmed;
    try {
      final normalized = trimmed.replaceAll(RegExp(r'\s+'), '');
      return utf8.decode(base64Decode(normalized), allowMalformed: true);
    } catch (_) {
      return trimmed;
    }
  }

  // ===========================================================================
  // 内置歌词源 3：酷狗 KRC / LRC 词库（抖音/汽水热歌与独立翻唱覆盖率最高，支持 KRC 解密双语与 LRC 双保险）
  // ===========================================================================
  static Future<List<LyricLine>?> _fetchFromKugou({
    required String title,
    required String artist,
    String? kugouHash,
    int expectedDurationSec = 0,
    required bool includeTranslation,
    bool preferKrc = true,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      String hash = (kugouHash != null && RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(kugouHash))
          ? kugouHash
          : '';
      int durationMs = expectedDurationSec > 0 ? expectedDurationSec * 1000 : 0;
      final kw = artist.isNotEmpty ? '$title $artist' : title;

      if (hash.isEmpty) {
        final sReq = await client.getUrl(
          Uri.parse(
            'http://mobilecdn.kugou.com/api/v3/search/song?format=json'
            '&keyword=${Uri.encodeComponent(kw)}&page=1&pagesize=6&showtype=1',
          ),
        );
        sReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
        final sResp = await sReq.close().timeout(const Duration(seconds: 6));
        final sBytes = await sResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final sJson = jsonDecode(utf8.decode(sBytes, allowMalformed: true));
        final info = ((sJson as Map?)?['data'] as Map?)?['info'] as List?;
        if (info != null && info.isNotEmpty) {
          int bestScore = 0;
          for (final item in info) {
            if (item is! Map) continue;
            final h = item['hash']?.toString().trim() ?? '';
            final cTitle = (item['songname'] ?? item['filename'] ?? '').toString().trim();
            final cArtist = (item['singername'] ?? '').toString().trim();
            final cDurSec = (item['duration'] as num?)?.toInt() ?? 0;
            if (h.isEmpty) continue;
            final sc = scoreLyricsCandidate(
              expectedTitle: title,
              expectedArtist: artist,
              candidateTitle: cTitle,
              candidateArtist: cArtist,
              expectedDurationSec: expectedDurationSec,
              candidateDurationSec: cDurSec,
            );
            if (sc >= 8 && sc > bestScore) {
              bestScore = sc;
              hash = h;
              if (cDurSec > 0) durationMs = cDurSec * 1000;
            }
          }
        }
      }

      if (durationMs <= 0) durationMs = 210000;
      final lsUri = Uri.parse(
        'https://lyrics.kugou.com/search?ver=1&man=yes&client=pc'
        '&keyword=${Uri.encodeComponent(kw)}&duration=$durationMs'
        '${hash.isNotEmpty ? '&hash=$hash' : ''}',
      );
      final lsReq = await client.getUrl(lsUri);
      lsReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      final lsResp = await lsReq.close().timeout(const Duration(seconds: 6));
      final lsBytes = await lsResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      final lsJson = jsonDecode(utf8.decode(lsBytes, allowMalformed: true));
      final candidates = (lsJson as Map?)?['candidates'] as List?;
      if (candidates == null || candidates.isEmpty) return null;

      for (final rawCand in candidates.take(2)) {
        if (rawCand is! Map) continue;
        final cid = rawCand['id']?.toString() ?? '';
        final accesskey = rawCand['accesskey']?.toString() ?? '';
        if (cid.isEmpty || accesskey.isEmpty) continue;

        final formats = preferKrc ? const ['krc', 'lrc'] : const ['lrc', 'krc'];
        for (final fmt in formats) {
          final dlReq = await client.getUrl(
            Uri.parse(
              'https://lyrics.kugou.com/download?ver=1&client=pc'
              '&id=${Uri.encodeComponent(cid)}&accesskey=${Uri.encodeComponent(accesskey)}'
              '&fmt=$fmt&charset=utf8',
            ),
          );
          dlReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
          final dlResp = await dlReq.close().timeout(const Duration(seconds: 6));
          final dlBytes = await dlResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
          final dlJson = jsonDecode(utf8.decode(dlBytes, allowMalformed: true));
          final contentB64 = (dlJson as Map?)?['content']?.toString().trim() ?? '';
          if (contentB64.isEmpty) continue;

          final rawBytes = base64Decode(contentB64.replaceAll(RegExp(r'\s+'), ''));
          if (fmt == 'krc') {
            final krcText = decodeKrcBytes(rawBytes);
            if (krcText != null && krcText.isNotEmpty) {
              final parsedKrc = parseKrcText(
                krcText,
                includeTranslation: includeTranslation,
              );
              if (hasRealTimedLyrics(parsedKrc)) return parsedKrc;
            }
          } else {
            final lrcText = utf8.decode(rawBytes, allowMalformed: true);
            final parsedLrc = parseLrc(lrcText);
            if (hasRealTimedLyrics(parsedLrc)) return parsedLrc;
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // ===========================================================================
  // 内置歌词源 4：酷我音乐内置词库（经典老歌与无损曲库补充兜底）
  // ===========================================================================
  static Future<List<LyricLine>?> _fetchFromKuwo({
    required String title,
    required String artist,
    String? kuwoRid,
    int expectedDurationSec = 0,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final candidateRids = <String>[];
      if (kuwoRid != null && RegExp(r'^\d+$').hasMatch(kuwoRid)) {
        candidateRids.add(kuwoRid);
      }

      if (candidateRids.isEmpty) {
        final kw = artist.isNotEmpty ? '$title $artist' : title;
        final sReq = await client.getUrl(
          Uri.parse(
            'https://search.kuwo.cn/r.s?all=${Uri.encodeComponent(kw)}'
            '&ft=music&rformat=json&encoding=utf8&rn=6&pn=0',
          ),
        );
        sReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
        final sResp = await sReq.close().timeout(const Duration(seconds: 6));
        final sBytes = await sResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final sText = utf8.decode(sBytes, allowMalformed: true).replaceAll("'", '"');
        final sJson = jsonDecode(sText);
        final abslist = (sJson as Map?)?['abslist'] as List?;
        if (abslist != null && abslist.isNotEmpty) {
          final scored = <({String rid, int score})>[];
          for (final item in abslist) {
            if (item is! Map) continue;
            final rid = (item['MUSICRID']?.toString() ?? '').replaceFirst('MUSIC_', '').trim();
            final cTitle = item['SONGNAME']?.toString() ?? '';
            final cArtist = item['ARTIST']?.toString() ?? '';
            final cDurSec = int.tryParse(item['DURATION']?.toString() ?? '') ?? 0;
            if (rid.isEmpty) continue;
            final sc = scoreLyricsCandidate(
              expectedTitle: title,
              expectedArtist: artist,
              candidateTitle: cTitle,
              candidateArtist: cArtist,
              expectedDurationSec: expectedDurationSec,
              candidateDurationSec: cDurSec,
            );
            if (sc >= 8) {
              scored.add((rid: rid, score: sc));
            }
          }
          scored.sort((a, b) => b.score.compareTo(a.score));
          for (final s in scored.take(2)) {
            if (!candidateRids.contains(s.rid)) candidateRids.add(s.rid);
          }
        }
      }

      for (final rid in candidateRids) {
        final lReq = await client.getUrl(
          Uri.parse('http://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=$rid'),
        );
        lReq.headers.set('Referer', 'http://m.kuwo.cn/');
        lReq.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/116.0.0.0 Mobile Safari/537.36',
        );
        final lResp = await lReq.close().timeout(const Duration(seconds: 6));
        final lBytes = await lResp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
        final lJson = jsonDecode(utf8.decode(lBytes, allowMalformed: true).trim());
        final lrclist = ((lJson as Map?)?['data'] as Map?)?['lrclist'] as List?;
        if (lrclist == null || lrclist.isEmpty) continue;

        final out = <LyricLine>[];
        for (final row in lrclist) {
          if (row is! Map) continue;
          final secVal = double.tryParse(row['time']?.toString() ?? '');
          final lineText = _decodeHtmlEntities(row['lineLyric']?.toString() ?? '').trim();
          if (secVal == null || secVal < 0 || lineText.isEmpty) continue;
          out.add(
            LyricLine(
              timestamp: Duration(milliseconds: (secVal * 1000).round()),
              text: lineText,
            ),
          );
        }
        out.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        if (hasRealTimedLyrics(out)) return out;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // ===========================================================================
  // 内置歌词源 5：LRCLIB 国际开源词库（欧美/日韩独立发行兜底）
  // ===========================================================================
  static Future<List<LyricLine>?> _fetchFromLrcLib({
    required String title,
    required String artist,
    int expectedDurationSec = 0,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {
        'track_name': title,
        if (artist.isNotEmpty) 'artist_name': artist,
      });
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'XiangYueMusic/1.1');
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final bytes = await resp.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      final list = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (list is! List || list.isEmpty) return null;

      final candidates = <({List<LyricLine> lines, int score})>[];
      for (final item in list) {
        if (item is! Map) continue;
        final synced = item['syncedLyrics']?.toString() ?? '';
        if (synced.trim().isEmpty) continue;
        final cTitle = item['trackName']?.toString() ?? item['name']?.toString() ?? title;
        final cArtist = item['artistName']?.toString() ?? artist;
        final cDur = (item['duration'] as num?)?.round() ?? 0;
        final sc = scoreLyricsCandidate(
          expectedTitle: title,
          expectedArtist: artist,
          candidateTitle: cTitle,
          candidateArtist: cArtist,
          expectedDurationSec: expectedDurationSec,
          candidateDurationSec: cDur,
        );
        if (sc < 6) continue;
        final parsed = parseLrc(synced);
        if (hasRealTimedLyrics(parsed)) {
          candidates.add((lines: parsed, score: sc));
        }
      }
      if (candidates.isEmpty) return null;
      candidates.sort((a, b) => b.score.compareTo(a.score));
      return candidates.first.lines;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
