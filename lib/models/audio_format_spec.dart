/// 非加密主流音频格式专业规格定义与解码注册表。
/// 全面支持无损母带（FLAC/WAV/ALAC/AIFF/APE/DSD/WavPack）与标准有损格式（MP3/AAC/OGG/OPUS）。
class SupportedAudioFormat {
  const SupportedAudioFormat({
    required this.code,
    required this.name,
    required this.extensions,
    required this.isLossless,
    required this.isHiResCapable,
    required this.maxSpec,
    required this.description,
  });

  final String code;
  final String name;
  final List<String> extensions;
  final bool isLossless;
  final bool isHiResCapable;
  final String maxSpec;
  final String description;
}

class AudioFormatRegistry {
  AudioFormatRegistry._();

  /// 全部已支持的非加密专业音频格式列表
  static const List<SupportedAudioFormat> allFormats = [
    SupportedAudioFormat(
      code: 'FLAC',
      name: 'FLAC 无损音频',
      extensions: ['.flac'],
      isLossless: true,
      isHiResCapable: true,
      maxSpec: '32bit / 384kHz',
      description: '主流开源无损压缩格式，支持内嵌封面与 Vorbis 歌词标签',
    ),
    SupportedAudioFormat(
      code: 'DSD',
      name: 'DSD 母带直出',
      extensions: ['.dsf', '.dff'],
      isLossless: true,
      isHiResCapable: true,
      maxSpec: '1bit / 5.6MHz (DSD128)',
      description: 'SACD 母带级脉冲密度调制格式，支持 DoP / 原生源码直通',
    ),
    SupportedAudioFormat(
      code: 'WAV',
      name: 'WAV (PCM)',
      extensions: ['.wav'],
      isLossless: true,
      isHiResCapable: true,
      maxSpec: '32bit Float / 384kHz',
      description: '无压缩线性 PCM 原始音频流，零解码损耗',
    ),
    SupportedAudioFormat(
      code: 'ALAC',
      name: 'Apple Lossless',
      extensions: ['.m4a', '.alac'],
      isLossless: true,
      isHiResCapable: true,
      maxSpec: '24bit / 192kHz',
      description: '苹果开源无损编码，兼容高解析度母带封装',
    ),
    SupportedAudioFormat(
      code: 'AIFF',
      name: 'AIFF 无压缩',
      extensions: ['.aiff', '.aif'],
      isLossless: true,
      isHiResCapable: true,
      maxSpec: '24bit / 192kHz',
      description: '专业录音室标准无压缩音频格式，完整保留 ID3 元数据',
    ),
    SupportedAudioFormat(
      code: 'APE',
      name: 'Monkey\'s Audio',
      extensions: ['.ape'],
      isLossless: true,
      isHiResCapable: false,
      maxSpec: '24bit / 96kHz',
      description: '高压缩比无损格式，兼容 CUE 分轨索引',
    ),
    SupportedAudioFormat(
      code: 'WV',
      name: 'WavPack',
      extensions: ['.wv'],
      isLossless: true,
      isHiResCapable: true,
      maxSpec: '32bit Float / 384kHz',
      description: '混合/无损高解析度格式，支持 DSD 封装',
    ),
    SupportedAudioFormat(
      code: 'MP3',
      name: 'MPEG-1 Layer III',
      extensions: ['.mp3'],
      isLossless: false,
      isHiResCapable: false,
      maxSpec: '320kbps CBR/VBR',
      description: '最通用标准音频格式，兼容 ID3v2 歌词与封面',
    ),
    SupportedAudioFormat(
      code: 'AAC',
      name: 'Advanced Audio Coding',
      extensions: ['.aac', '.m4a'],
      isLossless: false,
      isHiResCapable: false,
      maxSpec: '320kbps / 48kHz',
      description: '高效率有损编码，同等码率下解析力优于 MP3',
    ),
    SupportedAudioFormat(
      code: 'OGG',
      name: 'Ogg Vorbis',
      extensions: ['.ogg'],
      isLossless: false,
      isHiResCapable: false,
      maxSpec: '500kbps Q10',
      description: '开源高音质流媒体格式，频响自然通透',
    ),
    SupportedAudioFormat(
      code: 'OPUS',
      name: 'Opus Audio',
      extensions: ['.opus'],
      isLossless: false,
      isHiResCapable: false,
      maxSpec: '510kbps / 48kHz',
      description: '新一代低延迟高压缩比标准编码格式',
    ),
  ];

  static List<SupportedAudioFormat> get losslessFormats =>
      allFormats.where((f) => f.isLossless).toList(growable: false);

  static List<SupportedAudioFormat> get standardFormats =>
      allFormats.where((f) => !f.isLossless).toList(growable: false);

  /// 根据文件路径或扩展名识别非加密音频格式（不识别加密专有格式如 .ncm/.qmc/.kgm）
  static SupportedAudioFormat? detectByPath(String pathOrFileName) {
    final lower = pathOrFileName.trim().toLowerCase();
    for (final fmt in allFormats) {
      for (final ext in fmt.extensions) {
        if (lower.endsWith(ext)) {
          return fmt;
        }
      }
    }
    return null;
  }

  /// 校验是否为受支持的非加密音频扩展名
  static bool isSupportedUnencryptedFile(String pathOrFileName) =>
      detectByPath(pathOrFileName) != null;
}
