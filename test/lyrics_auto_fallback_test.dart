import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiangyue_music/models/mock_music_data.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/lyrics_adapt_service_io.dart';

void main() {
  tearDown(() {
    LyricsAdaptService.debugProviderOverride = null;
  });

  test(
    'hasRealTimedLyrics rejects 1-3 line placeholder lyrics and accepts real timed lyrics',
    () {
      expect(
        LyricsAdaptService.hasRealTimedLyrics(const [
          LyricLine(timestamp: Duration.zero, text: '发如雪 - 周杰伦'),
          LyricLine(
            timestamp: Duration(seconds: 5),
            text: '正在通过享乐在线歌词引擎自动适配歌词...',
          ),
        ]),
        isFalse,
      );

      expect(
        LyricsAdaptService.hasRealTimedLyrics(const [
          LyricLine(timestamp: Duration.zero, text: '发如雪 - 周杰伦'),
          LyricLine(timestamp: Duration(seconds: 4), text: '狼牙月 伊人憔悴'),
          LyricLine(timestamp: Duration(seconds: 9), text: '我举杯 饮尽了风雪'),
          LyricLine(timestamp: Duration(seconds: 14), text: '是谁打翻前世柜 惹尘埃是非'),
        ]),
        isTrue,
      );
    },
  );

  test(
    'Auto-fallback switches across built-in lyrics sources (even un-ticked ones) when primary source misses lyrics, without touching song audio',
    () async {
      final song = SongInfo(
        id: 'wy_999888',
        title: '夜曲 (Remastered)',
        artist: '周杰伦 / Jay Chou',
        quality: AudioQuality.hiRes,
        duration: const Duration(minutes: 3, seconds: 46),
        initialPosition: Duration.zero,
        lyrics: const [
          LyricLine(timestamp: Duration.zero, text: '夜曲 - 周杰伦'),
          LyricLine(
            timestamp: Duration(seconds: 5),
            text: '正在通过享乐在线歌词引擎自动适配歌词...',
          ),
        ],
        onlineSource: 'wy',
        onlineMeta: const {'id': '999888'},
        fileUri: 'https://audio-cdn.example.com/yequ.flac',
      );

      // 用户仅勾选了「网易云歌词库」，模拟网易云、QQ音乐均无此歌词，自动切换到内置「酷狗 KRC 词库」成功拿到歌词
      final cfg = LyricsAdaptConfig(enabledSources: ['网易云歌词库']);
      final chain = LyricsAdaptService.buildProviderFallbackChain(
        song: song,
        config: cfg,
      );
      expect(chain, ['wy', 'tx', 'kg', 'kw', 'lrclib']);

      final triedProviders = <String>[];
      LyricsAdaptService.debugProviderOverride = ({
        required providerCode,
        required song,
        required queryTitle,
        required cleanArtist,
        required includeTranslation,
        required enableWordByWordTiming,
      }) async {
        triedProviders.add(providerCode);
        expect(queryTitle, '夜曲');
        expect(cleanArtist, '周杰伦');
        if (providerCode == 'kg') {
          return const [
            LyricLine(timestamp: Duration(seconds: 1), text: '一群嗜血的蚂蚁 被腐肉所吸引'),
            LyricLine(timestamp: Duration(seconds: 6), text: '我面无表情 看孤独的风景'),
            LyricLine(timestamp: Duration(seconds: 12), text: '失去你 爱恨开始分明'),
            LyricLine(timestamp: Duration(seconds: 18), text: '失去你 还有什么事好关心'),
            LyricLine(timestamp: Duration(seconds: 24), text: '当鸽子不再象征和平'),
          ];
        }
        return null; // wy 与 tx 返回空，模拟获取不到歌词
      };

      final origAudioUri = song.fileUri;
      final origOnlineSource = song.onlineSource;
      final adapted = await LyricsAdaptService.fetchLyricsForSong(
        song: song,
        config: cfg,
      );

      expect(triedProviders, ['wy', 'tx', 'kg']);
      expect(adapted, isNotNull);
      expect(adapted!.length, 5);
      expect(adapted.first.text, contains('一群嗜血的蚂蚁'));
      // 歌曲自身播放源与音频地址丝毫未变
      expect(song.fileUri, origAudioUri);
      expect(song.onlineSource, origOnlineSource);
    },
  );

  test(
    'Decodes encrypted Kugou krc1 binary + bilingual translation block and FLAC Vorbis embedded LYRICS',
    () {
      // 1. 构造真实 krc1 加密二进制（krc1 魔数 + zlib 压缩 + 16 字节密钥异或）
      final langJson = jsonEncode({
        'content': [
          {
            'type': 1,
            'lyricContent': [
              ['俱乐部不是找爱人的好地方'],
              ['所以酒吧才是我的去处'],
              ['我和朋友们在桌边痛饮'],
              ['喝得飞快然后慢下来交谈'],
            ],
          },
        ],
      });
      final langB64 = base64Encode(utf8.encode(langJson));
      final rawKrc = [
        '[ti:Shape of You]',
        '[language:$langB64]',
        '[9550,2400]<0,230,0>The <230,480,0>club <710,300,0>is <1010,400,0>not <1410,990,0>the place',
        '[12000,2200]<0,300,0>So <300,500,0>the <800,600,0>bar <1400,800,0>is where I go',
        '[14500,2300]<0,500,0>Me <500,600,0>and <1100,1200,0>my friends at the table',
        '[17000,2500]<0,700,0>Drinking <700,800,0>fast <1500,1000,0>and then we talk slow',
      ].join('\n');

      final deflated = zlib.encode(utf8.encode(rawKrc));
      const key = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105];
      final encrypted = <int>[
        0x6B, 0x72, 0x63, 0x31, // "krc1"
        for (int i = 0; i < deflated.length; i++) deflated[i] ^ key[i % 16],
      ];

      final decodedText = LyricsAdaptService.decodeKrcBytes(encrypted);
      expect(decodedText, isNotNull);
      final lines = LyricsAdaptService.parseKrcText(
        decodedText!,
        includeTranslation: true,
      );
      expect(lines.length, 4);
      expect(lines[0].timestamp, const Duration(milliseconds: 9550));
      expect(lines[0].text, contains('俱乐部不是找爱人的好地方'));
      expect(lines[0].text, contains('The club is not the place'));

      // 2. 构造带 VORBIS_COMMENT (blockType=4) 内嵌 LYRICS 标签的 FLAC 头部字节
      final vendor = utf8.encode('XiangYue');
      final comment = utf8.encode(
        'LYRICS=[00:01.00]天青色等烟雨\n[00:05.00]而我在等你\n[00:09.00]炊烟袅袅升起\n[00:13.00]隔江千万里',
      );
      final bb = BytesBuilder();
      bb.add([0x66, 0x4C, 0x61, 0x43]); // "fLaC"
      final blockBody = BytesBuilder();
      final lenBuf = ByteData(4);
      lenBuf.setUint32(0, vendor.length, Endian.little);
      blockBody.add(lenBuf.buffer.asUint8List());
      blockBody.add(vendor);
      lenBuf.setUint32(0, 1, Endian.little); // 1 comment
      blockBody.add(lenBuf.buffer.asUint8List());
      lenBuf.setUint32(0, comment.length, Endian.little);
      blockBody.add(lenBuf.buffer.asUint8List());
      blockBody.add(comment);
      final bodyBytes = blockBody.toBytes();
      bb.add([
        0x80 | 4, // last-metadata-block + type 4 (VORBIS_COMMENT)
        (bodyBytes.length >> 16) & 0xFF,
        (bodyBytes.length >> 8) & 0xFF,
        bodyBytes.length & 0xFF,
      ]);
      bb.add(bodyBytes);

      final extracted = LyricsAdaptService.extractEmbeddedLyricsFromBytes(
        bb.toBytes(),
      );
      expect(extracted, isNotNull);
      final parsedFlac = LyricsAdaptService.parseLrc(extracted!);
      expect(parsedFlac.length, 4);
      expect(parsedFlac[0].text, '天青色等烟雨');
    },
  );
}
