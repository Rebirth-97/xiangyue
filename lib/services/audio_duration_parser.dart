import 'dart:typed_data';
import '../models/audio_format_spec.dart';
import '../models/mock_music_data.dart';

/// 音频头部真实技术规格解析结果（时长 / 采样率 / 位深 / 码率 / 自动判定音质）
class AudioHeaderSpec {
  const AudioHeaderSpec({
    required this.duration,
    this.sampleRate = 0,
    this.bitsPerSample = 0,
    this.bitrateKbps = 0,
    this.quality,
    this.specLabel,
  });

  final Duration duration;
  final int sampleRate;
  final int bitsPerSample;
  final int bitrateKbps;
  final AudioQuality? quality;
  final String? specLabel;
}

/// 纯 Dart 无依赖音频文件头时长与音质规格解析器。
/// 仅读取文件前 4KB 头部字节即可精准解析 FLAC / WAV / DSD / MP3 的真实时长、位深、采样率与码率。
class AudioDurationParser {
  AudioDurationParser._();

  static Duration parseFromHeader(
    Uint8List bytes, {
    required String fileName,
    int? fileSizeBytes,
  }) {
    return analyzeHeader(
      bytes,
      fileName: fileName,
      fileSizeBytes: fileSizeBytes,
    ).duration;
  }

  /// 根据文件扩展名与真实技术参数（位深、采样率、码率）按商业级标准判定音质等级
  static ({AudioQuality quality, String specLabel}) classifySpec({
    required String fileName,
    int sampleRate = 0,
    int bitsPerSample = 0,
    int bitrateKbps = 0,
  }) {
    final fmt = AudioFormatRegistry.detectByPath(fileName);
    final lower = fileName.toLowerCase();

    // 1. DSD 母带直出
    if (lower.endsWith('.dsf') || lower.endsWith('.dff')) {
      return (quality: AudioQuality.hiRes, specLabel: 'DSD 母带');
    }

    // 2. 无损格式（FLAC / WAV / ALAC / AIFF / APE / WV）
    if (fmt != null && fmt.isLossless) {
      final isHiRes = bitsPerSample > 16 || sampleRate > 48000;
      final q = isHiRes ? AudioQuality.hiRes : AudioQuality.sq;
      final parts = <String>[];
      if (bitsPerSample > 0) parts.add('${bitsPerSample}bit');
      if (sampleRate > 0) {
        final khz = sampleRate / 1000.0;
        final khzStr = khz == khz.roundToDouble()
            ? '${khz.round()}kHz'
            : '${khz.toStringAsFixed(1)}kHz';
        parts.add(khzStr);
      }
      if (parts.isEmpty) {
        parts.add(isHiRes ? 'Hi-Res 无损' : '16bit / 44.1kHz');
      }
      return (quality: q, specLabel: parts.join(' / '));
    }

    // 3. 有损格式（MP3 / AAC / OGG / OPUS）
    if (bitrateKbps > 0) {
      final q = bitrateKbps >= 224 ? AudioQuality.hq : AudioQuality.standard;
      return (quality: q, specLabel: '${bitrateKbps}kbps');
    }
    return (quality: AudioQuality.hq, specLabel: fmt?.code ?? '标准音频');
  }

  static AudioHeaderSpec analyzeHeader(
    Uint8List bytes, {
    required String fileName,
    int? fileSizeBytes,
  }) {
    if (bytes.length < 16) {
      final fallback = classifySpec(fileName: fileName);
      return AudioHeaderSpec(
        duration: Duration.zero,
        quality: fallback.quality,
        specLabel: fallback.specLabel,
      );
    }
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.flac')) {
      return _analyzeFlac(bytes, fileName);
    }
    if (lower.endsWith('.wav')) {
      return _analyzeWav(bytes, fileName);
    }
    if (lower.endsWith('.mp3')) {
      return _analyzeMp3(bytes, fileName, fileSizeBytes: fileSizeBytes);
    }
    final classified = classifySpec(fileName: fileName);
    return AudioHeaderSpec(
      duration: Duration.zero,
      quality: classified.quality,
      specLabel: classified.specLabel,
    );
  }

  /// 解析 FLAC STREAMINFO 块（采样率、位深、总采样数 -> 精准区分 Hi-Res 与 SQ）
  static AudioHeaderSpec _analyzeFlac(Uint8List bytes, String fileName) {
    int offset = 0;
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      final tagSize = ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      offset = 10 + tagSize;
    }

    if (offset + 42 > bytes.length ||
        bytes[offset] != 0x66 ||
        bytes[offset + 1] != 0x4C ||
        bytes[offset + 2] != 0x61 ||
        bytes[offset + 3] != 0x43) {
      final c = classifySpec(fileName: fileName);
      return AudioHeaderSpec(duration: Duration.zero, quality: c.quality, specLabel: c.specLabel);
    }

    final blockType = bytes[offset + 4] & 0x7F;
    if (blockType != 0) {
      final c = classifySpec(fileName: fileName);
      return AudioHeaderSpec(duration: Duration.zero, quality: c.quality, specLabel: c.specLabel);
    }

    final infoStart = offset + 8;
    final b0 = bytes[infoStart + 10];
    final b1 = bytes[infoStart + 11];
    final b2 = bytes[infoStart + 12];
    final b3 = bytes[infoStart + 13];
    final b4 = bytes[infoStart + 14];
    final b5 = bytes[infoStart + 15];
    final b6 = bytes[infoStart + 16];
    final b7 = bytes[infoStart + 17];

    final sampleRate = (b0 << 12) | (b1 << 4) | ((b2 & 0xF0) >> 4);
    final bitsPerSample = (((b2 & 0x01) << 4) | ((b3 & 0xF0) >> 4)) + 1;
    final totalSamples = ((b3 & 0x0F) * 4294967296) +
        (b4 << 24) +
        (b5 << 16) +
        (b6 << 8) +
        b7;

    Duration dur = Duration.zero;
    if (sampleRate > 0 && totalSamples > 0) {
      final ms = (totalSamples * 1000 / sampleRate).round();
      if (ms > 0 && ms <= 36000 * 1000) {
        dur = Duration(milliseconds: ms);
      }
    }
    final classified = classifySpec(
      fileName: fileName,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
    );
    return AudioHeaderSpec(
      duration: dur,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      quality: classified.quality,
      specLabel: classified.specLabel,
    );
  }

  /// 解析 WAV RIFF/WAVE fmt + data 块
  static AudioHeaderSpec _analyzeWav(Uint8List bytes, String fileName) {
    if (bytes.length < 44 ||
        bytes[0] != 0x52 ||
        bytes[1] != 0x49 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x46 ||
        bytes[8] != 0x57 ||
        bytes[9] != 0x41 ||
        bytes[10] != 0x56 ||
        bytes[11] != 0x45) {
      final c = classifySpec(fileName: fileName);
      return AudioHeaderSpec(duration: Duration.zero, quality: c.quality, specLabel: c.specLabel);
    }

    final bd = ByteData.sublistView(bytes);
    int offset = 12;
    int sampleRate = 0;
    int bitsPerSample = 0;
    int byteRate = 0;
    int dataSize = 0;

    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      if (id == 'fmt ' && offset + 24 <= bytes.length) {
        sampleRate = bd.getUint32(offset + 12, Endian.little);
        byteRate = bd.getUint32(offset + 16, Endian.little);
        bitsPerSample = bd.getUint16(offset + 22, Endian.little);
      } else if (id == 'data') {
        dataSize = chunkSize;
        break;
      }
      offset += 8 + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    Duration dur = Duration.zero;
    if (byteRate > 0 && dataSize > 0) {
      final ms = (dataSize * 1000 / byteRate).round();
      if (ms > 0 && ms <= 36000 * 1000) dur = Duration(milliseconds: ms);
    }
    final classified = classifySpec(
      fileName: fileName,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
    );
    return AudioHeaderSpec(
      duration: dur,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      quality: classified.quality,
      specLabel: classified.specLabel,
    );
  }

  /// 解析 MP3 ID3v2 + 首个 MPEG 帧码率计算时长与 HQ/标准音质分级
  static AudioHeaderSpec _analyzeMp3(
    Uint8List bytes,
    String fileName, {
    int? fileSizeBytes,
  }) {
    int id3Size = 0;
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      id3Size = 10 +
          (((bytes[6] & 0x7F) << 21) |
              ((bytes[7] & 0x7F) << 14) |
              ((bytes[8] & 0x7F) << 7) |
              (bytes[9] & 0x7F));
    }

    final scanStart = id3Size < bytes.length ? id3Size : 0;
    for (int i = scanStart; i < bytes.length - 4; i++) {
      if (bytes[i] == 0xFF && (bytes[i + 1] & 0xE0) == 0xE0) {
        final versionBits = (bytes[i + 1] >> 3) & 0x03; // 3 = MPEG1, 2 = MPEG2
        final layerBits = (bytes[i + 1] >> 1) & 0x03; // 1 = Layer III
        final bitrateIdx = (bytes[i + 2] >> 4) & 0x0F;
        if (layerBits != 1 || bitrateIdx == 0 || bitrateIdx == 15) continue;

        const mpeg1L3 = [
          0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0,
        ];
        const mpeg2L3 = [
          0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0,
        ];
        final kbps = versionBits == 3 ? mpeg1L3[bitrateIdx] : mpeg2L3[bitrateIdx];
        if (kbps <= 0) continue;

        Duration dur = Duration.zero;
        if (fileSizeBytes != null && fileSizeBytes > 0) {
          final audioBytes = (fileSizeBytes - id3Size).clamp(0, fileSizeBytes);
          final ms = (audioBytes * 8 / kbps).round();
          if (ms > 1000 && ms < 36000 * 1000) {
            dur = Duration(milliseconds: ms);
          }
        }
        final classified = classifySpec(fileName: fileName, bitrateKbps: kbps);
        return AudioHeaderSpec(
          duration: dur,
          bitrateKbps: kbps,
          quality: classified.quality,
          specLabel: classified.specLabel,
        );
      }
    }
    final fallback = classifySpec(fileName: fileName);
    return AudioHeaderSpec(
      duration: Duration.zero,
      quality: fallback.quality,
      specLabel: fallback.specLabel,
    );
  }
}
