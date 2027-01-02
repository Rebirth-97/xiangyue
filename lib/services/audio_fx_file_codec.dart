import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../models/player_settings.dart';

/// 支持导入的第三方专业效果文件格式
enum AudioFxFileFormat {
  autoEqParametric('AutoEQ 参量均衡 (.txt)'),
  autoEqGraphic('AutoEQ 图形均衡 (.txt)'),
  viperVdc('蝰蛇 ViPER-DDC (.vdc)'),
  impulseResponseWav('脉冲响应卷积核 (.irs/.wav)'),
  xiangYueXyfx('享乐音效包 (.xyfx)'),
  shareCode('享乐调音口令 (XYEQ://v2)');

  const AudioFxFileFormat(this.label);
  final String label;
}

/// 效果文件解析与声学建模结果
class AudioFxFileImportResult {
  const AudioFxFileImportResult({
    required this.ok,
    this.format,
    this.presetName = '',
    this.summary = '',
    this.preset,
    this.detectedTags = const [],
    this.error,
  });

  final bool ok;
  final AudioFxFileFormat? format;
  final String presetName;
  final String summary;
  final CustomEqPreset? preset;
  final List<String> detectedTags;
  final String? error;
}

/// 《享乐》专业音效文件解析与声学建模编解码器：
/// - AutoEQ `.txt`（Parametric EQ RBJ 双二阶频响精确求解 + GraphicEQ 对数插值）
/// - ViPER4Android / JamesDSP `.vdc`（SR_48000 / SR_44100 双二阶滤波器组传递函数精确求解）
/// - 脉冲响应卷积核 `.irs` / `.wav`（16/24/32-bit PCM & IEEE Float 解码 + 20 频点 Goertzel 频谱建模 + 混响尾音/立体声宽度提取）
/// - 享乐一体化音效包 `.xyfx`（JSON 完整导出与导入）与 `XYEQ://v2` 口令兼容
class AudioFxFileCodec {
  AudioFxFileCodec._();

  static const List<double> _eq20 = AudioFxConfig.eq20Freqs;

  /// 将当前音效配置导出为 `.xyfx` 标准 JSON 文本
  static String exportXyfxJson(
    AudioFxConfig fx, {
    String? customName,
    String? note,
  }) {
    final name = (customName ?? fx.presetName).trim().isEmpty
        ? '享乐特调'
        : (customName ?? fx.presetName).trim();
    final payload = <String, dynamic>{
      'format': 'xiangyue.xyfx.v1',
      'exportedAt': DateTime.now().toIso8601String(),
      'name': name,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'useFine20Bands': fx.useFine20Bands,
      'bandGains': fx.bandGains.map(_round2).toList(),
      'fineBandGains20': fx.effective20Bands.map(_round2).toList(),
      'bassBoost': fx.bassBoost,
      'virtualizer': fx.virtualizer,
      'reverbPreset': fx.reverbPreset.name,
      'mbcMode': fx.mbcMode.name,
      'mbcStrength': _round2(fx.mbcStrength),
      'tubeWarmth': _round2(fx.tubeWarmth),
      'vocalEnhance': _round2(fx.vocalEnhance),
      'toneTilt': _round2(fx.toneTilt),
      'deEsser': _round2(fx.deEsser),
      'airExciter': _round2(fx.airExciter),
      'acousticProfile': fx.acousticProfile.name,
      'loudnessGainMb': fx.loudnessGainMb,
      'preAmpDb': _round2(fx.preAmpDb),
      'limiterEnabled': fx.limiterEnabled,
      'limiterThresholdDb': _round2(fx.limiterThresholdDb),
      'channelBalance': _round2(fx.channelBalance),
      'playbackSpeed': _round2(fx.playbackSpeed),
      'pitchSemitones': _round2(fx.pitchSemitones),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 从二进制字节自动识别并解析（支持 `.irs` / `.wav` 二进制与 UTF-8 文本格式）
  static AudioFxFileImportResult importFromBytes(
    Uint8List bytes, {
    required String fileName,
  }) {
    if (bytes.isEmpty) {
      return const AudioFxFileImportResult(ok: false, error: '文件内容为空');
    }
    final lower = fileName.trim().toLowerCase();
    final isRiff =
        bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x41 &&
        bytes[10] == 0x56 &&
        bytes[11] == 0x45;
    if (isRiff || lower.endsWith('.irs') || lower.endsWith('.wav')) {
      return parseImpulseResponseWav(bytes, fileName: fileName);
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    return importFromText(text, fileName: fileName);
  }

  /// 从文本自动识别并解析（支持 `.xyfx` / `XYEQ://v2` / `.vdc` / AutoEQ Parametric / GraphicEQ）
  static AudioFxFileImportResult importFromText(
    String rawText, {
    String? fileName,
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return const AudioFxFileImportResult(ok: false, error: '输入内容为空');
    }

    if (trimmed.contains('XYEQ://v2.')) {
      final tmp = AudioFxConfig();
      if (tmp.tryImportShareCode(trimmed, saveToCustomPresets: true) &&
          tmp.customPresets.isNotEmpty) {
        final cp = tmp.customPresets.first;
        return AudioFxFileImportResult(
          ok: true,
          format: AudioFxFileFormat.shareCode,
          presetName: cp.name,
          summary: '已识别享乐调音口令「${cp.name}」',
          preset: cp,
          detectedTags: const ['XYEQ://v2', '20段母带'],
        );
      }
    }

    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      final xyfxRes = parseXyfxJson(trimmed, fileName: fileName);
      if (xyfxRes.ok) return xyfxRes;
    }

    if (trimmed.contains('SR_48000:') ||
        trimmed.contains('SR_44100:') ||
        (fileName?.toLowerCase().endsWith('.vdc') ?? false)) {
      final vdcRes = parseViperVdc(trimmed, fileName: fileName);
      if (vdcRes.ok) return vdcRes;
    }

    if (RegExp(r'GraphicEQ\s*:', caseSensitive: false).hasMatch(trimmed)) {
      final gRes = parseAutoEqGraphic(trimmed, fileName: fileName);
      if (gRes.ok) return gRes;
    }

    if (RegExp(r'Filter\s+\d*\s*:', caseSensitive: false).hasMatch(trimmed)) {
      final pRes = parseAutoEqParametric(trimmed, fileName: fileName);
      if (pRes.ok) return pRes;
    }

    return const AudioFxFileImportResult(
      ok: false,
      error: '未识别到有效的 AutoEQ (.txt)、ViPER-DDC (.vdc)、卷积核 (.irs/.wav) 或 .xyfx 音效包',
    );
  }

  /// 解析享乐 `.xyfx` JSON 音效包
  static AudioFxFileImportResult parseXyfxJson(
    String rawJson, {
    String? fileName,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return const AudioFxFileImportResult(ok: false, error: '无效的 .xyfx JSON 结构');
      }
      final hasBands =
          decoded['fineBandGains20'] is List || decoded['bandGains'] is List;
      if (!hasBands) {
        return const AudioFxFileImportResult(ok: false, error: '缺少均衡器频段参数');
      }
      final rawName = (decoded['name'] as String?)?.trim();
      final name = _cleanPresetName(
        (rawName != null && rawName.isNotEmpty)
            ? rawName
            : (fileName ?? '导入音效包'),
      );
      final g20Raw = (decoded['fineBandGains20'] as List<dynamic>?)
          ?.map((e) => (e as num).toDouble().clamp(-12.0, 12.0))
          .toList();
      final g10Raw = (decoded['bandGains'] as List<dynamic>?)
          ?.map((e) => (e as num).toDouble().clamp(-12.0, 12.0))
          .toList();
      final List<double> g20;
      final List<double> g10;
      if (g20Raw != null && g20Raw.length == 20) {
        g20 = g20Raw;
        g10 = (g10Raw != null && g10Raw.length == 10)
            ? g10Raw
            : AudioFxConfig.interpolate20To10(g20);
      } else {
        g10 = List<double>.generate(
          10,
          (i) => (g10Raw != null && i < g10Raw.length) ? g10Raw[i] : 0.0,
        );
        g20 = AudioFxConfig.interpolate10To20(g10);
      }
      final preset = CustomEqPreset(
        id: 'fxfile_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        bandGains: g10,
        fineBandGains20: g20,
        useFine20Bands: (decoded['useFine20Bands'] as bool?) ?? true,
        bassBoost: ((decoded['bassBoost'] as num?)?.toInt() ?? 0).clamp(0, 1000),
        virtualizer:
            ((decoded['virtualizer'] as num?)?.toInt() ?? 0).clamp(0, 1000),
        reverbPreset: ReverbRoomPreset.fromName(decoded['reverbPreset'] as String?),
        mbcMode: MbcMode.fromName(decoded['mbcMode'] as String?),
        mbcStrength:
            ((decoded['mbcStrength'] as num?)?.toDouble() ?? 0.45).clamp(0.0, 1.0),
        tubeWarmth:
            ((decoded['tubeWarmth'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
        vocalEnhance:
            ((decoded['vocalEnhance'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
        toneTilt:
            ((decoded['toneTilt'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
        deEsser: ((decoded['deEsser'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
        airExciter:
            ((decoded['airExciter'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
        acousticProfile: HeadphoneAcousticProfile.fromName(
          decoded['acousticProfile'] as String?,
        ),
        loudnessGainMb:
            ((decoded['loudnessGainMb'] as num?)?.toInt() ?? 0).clamp(0, 1000),
        preAmpDb:
            ((decoded['preAmpDb'] as num?)?.toDouble() ?? 0.0).clamp(-12.0, 6.0),
        limiterEnabled: (decoded['limiterEnabled'] as bool?) ?? true,
        limiterThresholdDb:
            ((decoded['limiterThresholdDb'] as num?)?.toDouble() ?? -2.0).clamp(-6.0, -0.5),
        channelBalance:
            ((decoded['channelBalance'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
        playbackSpeed:
            ((decoded['playbackSpeed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
        pitchSemitones:
            ((decoded['pitchSemitones'] as num?)?.toDouble() ?? 0.0).clamp(-6.0, 6.0),
      );
      return AudioFxFileImportResult(
        ok: true,
        format: AudioFxFileFormat.xiangYueXyfx,
        presetName: name,
        summary: '已完整导入享乐音效包「$name」',
        preset: preset,
        detectedTags: const ['XYFX v1', '20段母带'],
      );
    } catch (e) {
      return AudioFxFileImportResult(ok: false, error: '解析 .xyfx 失败：$e');
    }
  }

  /// 解析 AutoEQ Parametric EQ `.txt`（基于 RBJ 双二阶公式精确求解 20 段频响）
  static AudioFxFileImportResult parseAutoEqParametric(
    String text, {
    String? fileName,
  }) {
    double preAmp = 0.0;
    final preMatch = RegExp(
      r'Preamp\s*:\s*([+-]?\d+(?:\.\d+)?)\s*dB',
      caseSensitive: false,
    ).firstMatch(text);
    if (preMatch != null) {
      preAmp = (double.tryParse(preMatch.group(1)!) ?? 0.0).clamp(-12.0, 6.0);
    }

    final filterRegex = RegExp(
      r'Filter\s+\d*\s*:\s*ON\s+(PK|LSC|LS|HSC|HS|LP|HP)\s+Fc\s+(\d+(?:\.\d+)?)\s*Hz\s+Gain\s+([+-]?\d+(?:\.\d+)?)\s*dB(?:\s+Q\s+(\d+(?:\.\d+)?))?',
      caseSensitive: false,
    );
    final filters = <({String type, double fc, double gainDb, double q})>[];
    for (final m in filterRegex.allMatches(text)) {
      final type = m.group(1)!.toUpperCase();
      final fc = double.tryParse(m.group(2)!) ?? 0.0;
      final gainDb = double.tryParse(m.group(3)!) ?? 0.0;
      final q = (double.tryParse(m.group(4) ?? '') ?? 0.707).clamp(0.1, 20.0);
      if (fc >= 15.0 && fc <= 22000.0) {
        filters.add((type: type, fc: fc, gainDb: gainDb, q: q));
      }
    }
    if (filters.isEmpty) {
      return const AudioFxFileImportResult(
        ok: false,
        error: '未在 AutoEQ 文本中解析到有效 Filter 滤波器条目',
      );
    }

    const double fs = 48000.0;
    final gains20 = List<double>.filled(20, 0.0);
    for (int i = 0; i < 20; i++) {
      final hz = _eq20[i];
      double sumDb = 0.0;
      for (final f in filters) {
        sumDb += _evalRbjFilterDb(
          type: f.type,
          fc: f.fc,
          gainDb: f.gainDb,
          q: f.q,
          evalHz: hz,
          fs: fs,
        );
      }
      gains20[i] = _round1(sumDb.clamp(-12.0, 12.0));
    }

    final g10 = AudioFxConfig.interpolate20To10(gains20);
    final name = _cleanPresetName(fileName ?? 'AutoEQ 校正');
    final preset = CustomEqPreset(
      id: 'autoeq_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      bandGains: g10,
      fineBandGains20: gains20,
      useFine20Bands: true,
      preAmpDb: _round1(preAmp),
    );
    return AudioFxFileImportResult(
      ok: true,
      format: AudioFxFileFormat.autoEqParametric,
      presetName: name,
      summary: '已解析 ${filters.length} 组参量滤波器（Preamp ${preAmp.toStringAsFixed(1)} dB），精确映射至 20 段母带曲线',
      preset: preset,
      detectedTags: [
        'AutoEQ 参量',
        '${filters.length} Filters',
        'Preamp ${preAmp.toStringAsFixed(1)}dB',
      ],
    );
  }

  /// 解析 AutoEQ GraphicEQ `.txt`（对数频率轴重采样至 20 段）
  static AudioFxFileImportResult parseAutoEqGraphic(
    String text, {
    String? fileName,
  }) {
    final m = RegExp(r'GraphicEQ\s*:\s*([^\r\n]+)', caseSensitive: false)
        .firstMatch(text);
    if (m == null) {
      return const AudioFxFileImportResult(ok: false, error: '未找到 GraphicEQ 数据行');
    }
    final points = <({double hz, double db})>[];
    for (final seg in m.group(1)!.split(';')) {
      final parts = seg.trim().split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final hz = double.tryParse(parts[0]);
      final db = double.tryParse(parts[1]);
      if (hz != null && db != null && hz > 0) {
        points.add((hz: hz, db: db));
      }
    }
    if (points.length < 3) {
      return const AudioFxFileImportResult(ok: false, error: 'GraphicEQ 频点数量不足');
    }
    points.sort((a, b) => a.hz.compareTo(b.hz));

    double sample(double hz) {
      if (hz <= points.first.hz) return points.first.db;
      if (hz >= points.last.hz) return points.last.db;
      final logHz = math.log(hz);
      for (int i = 0; i < points.length - 1; i++) {
        final p0 = points[i];
        final p1 = points[i + 1];
        if (hz >= p0.hz && hz <= p1.hz) {
          final denom = math.max(1e-6, math.log(p1.hz) - math.log(p0.hz));
          final t = ((logHz - math.log(p0.hz)) / denom).clamp(0.0, 1.0);
          return p0.db + (p1.db - p0.db) * t;
        }
      }
      return 0.0;
    }

    final gains20 = List<double>.generate(
      20,
      (i) => _round1(sample(_eq20[i]).clamp(-12.0, 12.0)),
    );
    final g10 = AudioFxConfig.interpolate20To10(gains20);
    final name = _cleanPresetName(fileName ?? 'GraphicEQ 曲线');
    final preset = CustomEqPreset(
      id: 'geq_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      bandGains: g10,
      fineBandGains20: gains20,
      useFine20Bands: true,
    );
    return AudioFxFileImportResult(
      ok: true,
      format: AudioFxFileFormat.autoEqGraphic,
      presetName: name,
      summary: '已解析 GraphicEQ ${points.length} 个频点并重采样至 20 段母带曲线',
      preset: preset,
      detectedTags: ['GraphicEQ', '${points.length} 频点'],
    );
  }

  /// 解析蝰蛇 ViPER-DDC (`.vdc`) 双二阶滤波器系数并求解 20 段频响
  static AudioFxFileImportResult parseViperVdc(
    String text, {
    String? fileName,
  }) {
    double fs = 48000.0;
    RegExpMatch? match =
        RegExp(r'SR_48000\s*:\s*([^\r\n]+)').firstMatch(text);
    if (match == null) {
      fs = 44100.0;
      match = RegExp(r'SR_44100\s*:\s*([^\r\n]+)').firstMatch(text);
    }
    if (match == null) {
      return const AudioFxFileImportResult(
        ok: false,
        error: '未在 .vdc 文件中找到 SR_48000 或 SR_44100 系数行',
      );
    }

    final coeffs = <double>[];
    for (final token in match.group(1)!.split(',')) {
      final v = double.tryParse(token.trim());
      if (v != null) coeffs.add(v);
    }
    final sectionCount = coeffs.length ~/ 5;
    if (sectionCount <= 0) {
      return const AudioFxFileImportResult(
        ok: false,
        error: '.vdc 文件系数数量不足 5 个（无法构成二阶滤波器）',
      );
    }

    final gains20 = List<double>.filled(20, 0.0);
    for (int i = 0; i < 20; i++) {
      final omega = 2.0 * math.pi * _eq20[i] / fs;
      final cos1 = math.cos(omega);
      final sin1 = math.sin(omega);
      final cos2 = math.cos(2.0 * omega);
      final sin2 = math.sin(2.0 * omega);

      double totalDb = 0.0;
      for (int s = 0; s < sectionCount; s++) {
        final base = s * 5;
        final b0 = coeffs[base];
        final b1 = coeffs[base + 1];
        final b2 = coeffs[base + 2];
        final a1 = coeffs[base + 3];
        final a2 = coeffs[base + 4];
        final numRe = b0 + b1 * cos1 + b2 * cos2;
        final numIm = -(b1 * sin1 + b2 * sin2);
        final denRe = 1.0 - a1 * cos1 - a2 * cos2;
        final denIm = a1 * sin1 + a2 * sin2;
        final numMag2 = numRe * numRe + numIm * numIm;
        final denMag2 = math.max(1e-12, denRe * denRe + denIm * denIm);
        totalDb += 10.0 * math.log(math.max(1e-12, numMag2 / denMag2)) / math.ln10;
      }
      gains20[i] = _round1(totalDb.clamp(-12.0, 12.0));
    }

    final g10 = AudioFxConfig.interpolate20To10(gains20);
    final name = _cleanPresetName(fileName ?? 'ViPER-DDC 校正');
    final preset = CustomEqPreset(
      id: 'vdc_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      bandGains: g10,
      fineBandGains20: gains20,
      useFine20Bands: true,
    );
    return AudioFxFileImportResult(
      ok: true,
      format: AudioFxFileFormat.viperVdc,
      presetName: name,
      summary: '已解析 ViPER-DDC $sectionCount 阶双二阶滤波器（${fs.toInt()} Hz），映射至 20 段母带曲线',
      preset: preset,
      detectedTags: ['ViPER-DDC', '$sectionCount 阶 Biquad', '${fs.toInt()}Hz'],
    );
  }

  /// 解析脉冲响应卷积核 `.irs` / `.wav`：提取 20 频点真实频谱特征 + 厅堂混响尾音 + 声场宽度
  static AudioFxFileImportResult parseImpulseResponseWav(
    Uint8List bytes, {
    required String fileName,
  }) {
    if (bytes.length < 44) {
      return const AudioFxFileImportResult(ok: false, error: '卷积核文件头不完整（小于 44 字节）');
    }
    final bd = ByteData.sublistView(bytes);
    if (bytes[0] != 0x52 ||
        bytes[1] != 0x49 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x46 ||
        bytes[8] != 0x57 ||
        bytes[9] != 0x41 ||
        bytes[10] != 0x56 ||
        bytes[11] != 0x45) {
      return const AudioFxFileImportResult(
        ok: false,
        error: '仅支持标准 RIFF/WAVE 格式的 .irs / .wav 脉冲响应核',
      );
    }

    int audioFormat = 0;
    int numChannels = 0;
    int sampleRate = 0;
    int bitsPerSample = 0;
    int dataOffset = -1;
    int dataSize = 0;

    int pos = 12;
    while (pos + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(pos, pos + 4));
      final chunkSize = bd.getUint32(pos + 4, Endian.little);
      final bodyStart = pos + 8;
      if (chunkId == 'fmt ' && bodyStart + 16 <= bytes.length) {
        audioFormat = bd.getUint16(bodyStart, Endian.little);
        numChannels = bd.getUint16(bodyStart + 2, Endian.little);
        sampleRate = bd.getUint32(bodyStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(bodyStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = bodyStart;
        dataSize = math.min(chunkSize, bytes.length - bodyStart);
        break;
      }
      pos = bodyStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (dataOffset < 0 ||
        sampleRate < 8000 ||
        numChannels < 1 ||
        bitsPerSample < 8) {
      return const AudioFxFileImportResult(
        ok: false,
        error: '未在 .irs/.wav 中找到有效的 PCM/Float 音频数据块',
      );
    }
    if (audioFormat != 1 && audioFormat != 3 && audioFormat != 0xFFFE) {
      return AudioFxFileImportResult(
        ok: false,
        error: '不支持的压缩 WAV 编码格式（format=$audioFormat），请使用标准 PCM/Float 卷积核',
      );
    }

    final bytesPerSample = bitsPerSample ~/ 8;
    final frameBytes = bytesPerSample * numChannels;
    if (frameBytes <= 0) {
      return const AudioFxFileImportResult(ok: false, error: '无效的采样帧字节数');
    }

    final totalFrames = dataSize ~/ frameBytes;
    final analyzedFrames = math.min(totalFrames, 16384);
    if (analyzedFrames < 16) {
      return const AudioFxFileImportResult(ok: false, error: '卷积核采样帧过短，无法提取声学特征');
    }

    final left = Float64List(analyzedFrames);
    final right = numChannels >= 2 ? Float64List(analyzedFrames) : null;

    double readSample(int offset) {
      if (audioFormat == 3 && bitsPerSample == 32) {
        return bd.getFloat32(offset, Endian.little);
      }
      if (bitsPerSample == 16) {
        return bd.getInt16(offset, Endian.little) / 32768.0;
      }
      if (bitsPerSample == 24) {
        int v = bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16);
        if ((v & 0x800000) != 0) v |= ~0xFFFFFF;
        return v / 8388608.0;
      }
      if (bitsPerSample == 32) {
        return bd.getInt32(offset, Endian.little) / 2147483648.0;
      }
      return (bytes[offset] - 128) / 128.0;
    }

    for (int f = 0; f < analyzedFrames; f++) {
      final base = dataOffset + f * frameBytes;
      left[f] = readSample(base);
      if (right != null) {
        right[f] = readSample(base + bytesPerSample);
      }
    }

    final rawDb = List<double>.filled(20, 0.0);
    for (int i = 0; i < 20; i++) {
      final hz = _eq20[i];
      if (hz >= sampleRate * 0.48) {
        rawDb[i] = i > 0 ? rawDb[i - 1] : 0.0;
        continue;
      }
      final magL = _goertzelMagnitude(left, hz, sampleRate.toDouble());
      final mag = right != null
          ? (magL + _goertzelMagnitude(right, hz, sampleRate.toDouble())) * 0.5
          : magL;
      rawDb[i] = 20.0 * math.log(math.max(1e-7, mag)) / math.ln10;
    }

    final refMid = [rawDb[7], rawDb[8], rawDb[9], rawDb[10]]..sort();
    final baseline = (refMid[1] + refMid[2]) * 0.5;
    final gains20 = List<double>.generate(
      20,
      (i) => _round1((rawDb[i] - baseline).clamp(-10.0, 10.0)),
    );
    final g10 = AudioFxConfig.interpolate20To10(gains20);

    double earlyEnergy = 0.0;
    double tailEnergy = 0.0;
    final splitFrame = math.min(analyzedFrames, (sampleRate * 0.035).round());
    for (int f = 0; f < analyzedFrames; f++) {
      final e = left[f] * left[f] + (right != null ? right[f] * right[f] : 0.0);
      if (f < splitFrame) {
        earlyEnergy += e;
      } else {
        tailEnergy += e;
      }
    }
    final tailRatio = tailEnergy / math.max(1e-9, earlyEnergy + tailEnergy);
    final ReverbRoomPreset reverbPreset;
    if (tailRatio > 0.45) {
      reverbPreset = ReverbRoomPreset.largeHall;
    } else if (tailRatio > 0.25) {
      reverbPreset = ReverbRoomPreset.mediumHall;
    } else if (tailRatio > 0.12) {
      reverbPreset = ReverbRoomPreset.mediumRoom;
    } else if (tailRatio > 0.05) {
      reverbPreset = ReverbRoomPreset.smallRoom;
    } else {
      reverbPreset = ReverbRoomPreset.off;
    }

    int virtualizer = 0;
    if (right != null) {
      double dot = 0.0;
      double normL = 0.0;
      double normR = 0.0;
      for (int f = 0; f < analyzedFrames; f++) {
        dot += left[f] * right[f];
        normL += left[f] * left[f];
        normR += right[f] * right[f];
      }
      final corr = dot / math.max(1e-9, math.sqrt(normL * normR));
      final width = (1.0 - corr.clamp(-1.0, 1.0)).clamp(0.0, 1.0);
      virtualizer = (width * 520).round().clamp(0, 520);
    }

    final durationMs = (totalFrames * 1000 / sampleRate).round();
    final name = _cleanPresetName(fileName);
    final preset = CustomEqPreset(
      id: 'irs_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      bandGains: g10,
      fineBandGains20: gains20,
      useFine20Bands: true,
      virtualizer: virtualizer,
      reverbPreset: reverbPreset,
    );
    return AudioFxFileImportResult(
      ok: true,
      format: AudioFxFileFormat.impulseResponseWav,
      presetName: name,
      summary:
          '已提取脉冲响应声学模型（${sampleRate}Hz ${bitsPerSample}bit ${numChannels}ch · ${durationMs}ms），映射 20 段频响 + 声场与混响',
      preset: preset,
      detectedTags: [
        'IRS/WAV 核',
        '${(sampleRate / 1000).toStringAsFixed(1)}kHz/${bitsPerSample}bit',
        if (reverbPreset != ReverbRoomPreset.off) reverbPreset.label,
        if (virtualizer >= 60) '声场 ${(virtualizer / 10).round()}%',
      ],
    );
  }

  /// 计算 RBJ Audio EQ Cookbook 二阶滤波器在目标频率 evalHz 处的幅度响应（dB）
  static double _evalRbjFilterDb({
    required String type,
    required double fc,
    required double gainDb,
    required double q,
    required double evalHz,
    required double fs,
  }) {
    if (gainDb.abs() < 1e-4 &&
        (type == 'PK' || type == 'LSC' || type == 'LS' || type == 'HSC' || type == 'HS')) {
      return 0.0;
    }
    final w0 = 2.0 * math.pi * fc / fs;
    final cosW0 = math.cos(w0);
    final sinW0 = math.sin(w0);
    final a = math.pow(10.0, gainDb / 40.0).toDouble();
    final alpha = sinW0 / (2.0 * q);
    final sqrtA = math.sqrt(a);

    late double b0, b1, b2, a0, a1, a2;
    switch (type) {
      case 'LSC':
      case 'LS':
        final twoSqrtAAlpha = 2.0 * sqrtA * alpha;
        b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha);
        b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0);
        b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha);
        a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha;
        a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0);
        a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha;
        break;
      case 'HSC':
      case 'HS':
        final twoSqrtAAlpha = 2.0 * sqrtA * alpha;
        b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha);
        b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0);
        b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha);
        a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha;
        a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0);
        a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha;
        break;
      case 'LP':
        b0 = (1.0 - cosW0) * 0.5;
        b1 = 1.0 - cosW0;
        b2 = (1.0 - cosW0) * 0.5;
        a0 = 1.0 + alpha;
        a1 = -2.0 * cosW0;
        a2 = 1.0 - alpha;
        break;
      case 'HP':
        b0 = (1.0 + cosW0) * 0.5;
        b1 = -(1.0 + cosW0);
        b2 = (1.0 + cosW0) * 0.5;
        a0 = 1.0 + alpha;
        a1 = -2.0 * cosW0;
        a2 = 1.0 - alpha;
        break;
      case 'PK':
      default:
        b0 = 1.0 + alpha * a;
        b1 = -2.0 * cosW0;
        b2 = 1.0 - alpha * a;
        a0 = 1.0 + alpha / a;
        a1 = -2.0 * cosW0;
        a2 = 1.0 - alpha / a;
        break;
    }

    final w = 2.0 * math.pi * evalHz / fs;
    final cos1 = math.cos(w);
    final sin1 = math.sin(w);
    final cos2 = math.cos(2.0 * w);
    final sin2 = math.sin(2.0 * w);

    final numRe = b0 + b1 * cos1 + b2 * cos2;
    final numIm = -(b1 * sin1 + b2 * sin2);
    final denRe = a0 + a1 * cos1 + a2 * cos2;
    final denIm = -(a1 * sin1 + a2 * sin2);
    final mag2 = (numRe * numRe + numIm * numIm) /
        math.max(1e-12, denRe * denRe + denIm * denIm);
    return 10.0 * math.log(math.max(1e-12, mag2)) / math.ln10;
  }

  /// Goertzel 单频点 DFT 幅度计算（高效提取卷积核频响特征）
  static double _goertzelMagnitude(Float64List samples, double hz, double fs) {
    final w = 2.0 * math.pi * hz / fs;
    final cosW = math.cos(w);
    final coeff = 2.0 * cosW;
    double q0 = 0.0;
    double q1 = 0.0;
    double q2 = 0.0;
    for (int i = 0; i < samples.length; i++) {
      q0 = coeff * q1 - q2 + samples[i];
      q2 = q1;
      q1 = q0;
    }
    final real = q1 - q2 * cosW;
    final imag = q2 * math.sin(w);
    return math.sqrt(real * real + imag * imag);
  }

  static String _cleanPresetName(String raw) {
    var name = raw.trim();
    name = name.replaceAll(RegExp(r'\.(txt|vdc|irs|wav|xyfx|json)$', caseSensitive: false), '');
    name = name.replaceAll(RegExp(r'[_]+'), ' ').trim();
    if (name.isEmpty) name = '导入音效';
    if (name.length > 16) name = name.substring(0, 16).trim();
    return name;
  }

  static double _round1(double v) => (v * 10.0).round() / 10.0;
  static double _round2(double v) => (v * 100.0).round() / 100.0;
}
