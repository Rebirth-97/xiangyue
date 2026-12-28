import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import '../models/mock_music_data.dart';

/// 叙事四象限情绪：悲 / 欢 / 离 / 合（驱动 IP 角色五官随歌词与歌曲氛围平滑渐变）
enum DramaticEmotion {
  sorrow('悲', '低回伤感'),
  joy('欢', '明快喜悦'),
  parting('离', '惆怅远行'),
  reunion('合', '温暖相伴');

  const DramaticEmotion(this.label, this.subtitle);

  final String label;
  final String subtitle;
}

/// 歌曲情绪分类（6 大柔和清透情绪主题）
enum SongMood {
  healing('治愈晴空', '轻盈明澈 · 舒缓放松'),
  joyful('元气暖阳', '明快雀跃 · 温暖活力'),
  romantic('温柔樱霞', '浪漫细腻 · 心动微甜'),
  melancholic('静谧雨夜', '深邃抒情 · 温柔怀旧'),
  energetic('极光律动', '清爽节奏 · 动感燃情'),
  ethereal('空灵星云', '澄澈静心 · 纯音意境');

  const SongMood(this.label, this.subtitle);

  final String label;
  final String subtitle;
}

/// 柔和、清爽、简约的全局播放界面主题色板（同时兼顾按钮色块与 IP 角色背景的和谐配色）
class MoodPalette {
  const MoodPalette({
    required this.mood,
    required this.bottomFogColor,
    required this.whiteIslandGradient,
    required this.whiteIslandBorder,
    required this.whiteIslandShadow,
    required this.featureZoneGradient,
    required this.featureZoneRim,
    required this.accentColor,
    required this.accentLightColor,
    required this.mainGrooveGradient,
    required this.ringGradient,
    required this.characterZoneGradient,
    required this.characterDecorPrimary,
    required this.characterDecorSecondary,
    required this.bubbleTint,
    required this.lyricInactiveColor,
    this.isVeryLightBackdrop = false,
  });

  final SongMood mood;

  /// 底部向上平滑渐隐的雾面渐变底色（与白色控制岛保持柔和层次差异）
  final Color bottomFogColor;

  /// 中央白色流体操控岛渐变、描边与投影
  final List<Color> whiteIslandGradient;
  final Color whiteIslandBorder;
  final Color whiteIslandShadow;

  /// 角落彩色流体功能区渐变与高光边
  final List<Color> featureZoneGradient;
  final Color featureZoneRim;

  /// 圆形控制按钮主色与浅亮辅色
  final Color accentColor;
  final Color accentLightColor;

  /// 主播放按钮深色外圈底槽渐变
  final List<Color> mainGrooveGradient;

  /// 发光环形进度条 SweepGradient 渐变色
  final List<Color> ringGradient;

  /// IP 角色深色弧形区域渐变（专门与男孩冰蓝卫衣/暖棕发色保持低饱和高级和谐）
  final List<Color> characterZoneGradient;
  final Color characterDecorPrimary;
  final Color characterDecorSecondary;

  /// 气泡通道玻璃泡主色调与非高亮歌词文字色
  final Color bubbleTint;
  final Color lyricInactiveColor;

  /// 当封面歌词区整体为极浅纯白/米白低反差底色时置 true，歌词自动切为深色高对比墨色
  final bool isVeryLightBackdrop;

  /// 6 套内置柔和清爽情绪色板（低刺眼度、清透留白、IP 角色背景专属调和）
  static MoodPalette forMood(SongMood mood) {
    switch (mood) {
      case SongMood.healing:
        return const MoodPalette(
          mood: SongMood.healing,
          bottomFogColor: Color(0xFFE9F2F8),
          whiteIslandGradient: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFFF5FAFE)],
          whiteIslandBorder: Color(0x55B8CFE4),
          whiteIslandShadow: Color(0x424B6E94),
          featureZoneGradient: [Color(0xFF42D67B), Color(0xFF2DC56A), Color(0xFF21B25D)],
          featureZoneRim: Color(0x559FF5BE),
          accentColor: Color(0xFF26BE63),
          accentLightColor: Color(0xFF5CE294),
          mainGrooveGradient: [Color(0xFF243B55), Color(0xFF172940), Color(0xFF101F33)],
          ringGradient: [Color(0xFF56E2F5), Color(0xFF3EEAB9), Color(0xFF39D876), Color(0xFF56E2F5)],
          characterZoneGradient: [Color(0xFF556B83), Color(0xFF41546C), Color(0xFF33455C)],
          characterDecorPrimary: Color(0xFF7BE8D8),
          characterDecorSecondary: Color(0xFFA8D8FF),
          bubbleTint: Color(0xFF58B2E4),
          lyricInactiveColor: Color(0xFF1F3C56),
        );

      case SongMood.joyful:
        return const MoodPalette(
          mood: SongMood.joyful,
          bottomFogColor: Color(0xFFF7F0EA),
          whiteIslandGradient: [Color(0xFFFFFFFF), Color(0xFFFFFDFB), Color(0xFFFCF5EE)],
          whiteIslandBorder: Color(0x55E5C9B4),
          whiteIslandShadow: Color(0x3D8A654D),
          featureZoneGradient: [Color(0xFFF59D6C), Color(0xFFEB8756), Color(0xFFDF7645)],
          featureZoneRim: Color(0x55FFD2B5),
          accentColor: Color(0xFFE67F4E),
          accentLightColor: Color(0xFFF8B388),
          mainGrooveGradient: [Color(0xFF3E3548), Color(0xFF2B2435), Color(0xFF201A29)],
          ringGradient: [Color(0xFFFFCF86), Color(0xFFF9A474), Color(0xFFF28868), Color(0xFFFFCF86)],
          characterZoneGradient: [Color(0xFF6A5E70), Color(0xFF514759), Color(0xFF3F3748)],
          characterDecorPrimary: Color(0xFFFFD699),
          characterDecorSecondary: Color(0xFFFFB599),
          bubbleTint: Color(0xFFE59D73),
          lyricInactiveColor: Color(0xFF4A3830),
        );

      case SongMood.romantic:
        return const MoodPalette(
          mood: SongMood.romantic,
          bottomFogColor: Color(0xFFF6EEF4),
          whiteIslandGradient: [Color(0xFFFFFFFF), Color(0xFFFFFCFE), Color(0xFFFBF3F9)],
          whiteIslandBorder: Color(0x55DFC2D9),
          whiteIslandShadow: Color(0x3D7D5A76),
          featureZoneGradient: [Color(0xFFEB8BB2), Color(0xFFDF76A0), Color(0xFFD06690)],
          featureZoneRim: Color(0x55FFC8DE),
          accentColor: Color(0xFFD8709A),
          accentLightColor: Color(0xFFF3A7C7),
          mainGrooveGradient: [Color(0xFF3A314B), Color(0xFF292238), Color(0xFF1E182B)],
          ringGradient: [Color(0xFFFFB8D5), Color(0xFFE996C5), Color(0xFFCFA0EE), Color(0xFFFFB8D5)],
          characterZoneGradient: [Color(0xFF635675), Color(0xFF4D4260), Color(0xFF3B324C)],
          characterDecorPrimary: Color(0xFFFFBDD7),
          characterDecorSecondary: Color(0xFFD9C0FF),
          bubbleTint: Color(0xFFD890B8),
          lyricInactiveColor: Color(0xFF442F47),
        );

      case SongMood.melancholic:
        return const MoodPalette(
          mood: SongMood.melancholic,
          bottomFogColor: Color(0xFFECF1F8),
          whiteIslandGradient: [Color(0xFFFFFFFF), Color(0xFFFCFDFF), Color(0xFFF2F6FC)],
          whiteIslandBorder: Color(0x55BACCE4),
          whiteIslandShadow: Color(0x42445C7E),
          featureZoneGradient: [Color(0xFF729CE0), Color(0xFF5D89D2), Color(0xFF4D77C0)],
          featureZoneRim: Color(0x55BBD4FF),
          accentColor: Color(0xFF5A84CC),
          accentLightColor: Color(0xFF93B7F2),
          mainGrooveGradient: [Color(0xFF22334C), Color(0xFF172438), Color(0xFF101A2B)],
          ringGradient: [Color(0xFF8EC5FC), Color(0xFF7AA7F0), Color(0xFF96B2F8), Color(0xFF8EC5FC)],
          characterZoneGradient: [Color(0xFF4A5F7C), Color(0xFF374A64), Color(0xFF2A3B52)],
          characterDecorPrimary: Color(0xFF9AC5F8),
          characterDecorSecondary: Color(0xFFC5DCFF),
          bubbleTint: Color(0xFF6D9CE0),
          lyricInactiveColor: Color(0xFF223752),
        );

      case SongMood.energetic:
        return const MoodPalette(
          mood: SongMood.energetic,
          bottomFogColor: Color(0xFFEAF5F4),
          whiteIslandGradient: [Color(0xFFFFFFFF), Color(0xFFFBFFFE), Color(0xFFF0FAF8)],
          whiteIslandBorder: Color(0x55B2DCD6),
          whiteIslandShadow: Color(0x423A6E6B),
          featureZoneGradient: [Color(0xFF37CBB8), Color(0xFF24B7A5), Color(0xFF19A493)],
          featureZoneRim: Color(0x559AF4E6),
          accentColor: Color(0xFF1FB2A0),
          accentLightColor: Color(0xFF65E0CF),
          mainGrooveGradient: [Color(0xFF1E3C46), Color(0xFF142B34), Color(0xFF0E2028)],
          ringGradient: [Color(0xFF5CEAF2), Color(0xFF3BE3BD), Color(0xFF42D69A), Color(0xFF5CEAF2)],
          characterZoneGradient: [Color(0xFF426570), Color(0xFF314F59), Color(0xFF253E47)],
          characterDecorPrimary: Color(0xFF68EFE0),
          characterDecorSecondary: Color(0xFF8CE2FF),
          bubbleTint: Color(0xFF43BFC2),
          lyricInactiveColor: Color(0xFF1B4046),
        );

      case SongMood.ethereal:
        return const MoodPalette(
          mood: SongMood.ethereal,
          bottomFogColor: Color(0xFFEEF3F5),
          whiteIslandGradient: [Color(0xFFFFFFFF), Color(0xFFFCFEFE), Color(0xFFF3F7F9)],
          whiteIslandBorder: Color(0x55C0D2DC),
          whiteIslandShadow: Color(0x3D526878),
          featureZoneGradient: [Color(0xFF7CB8A8), Color(0xFF66A695), Color(0xFF559484)],
          featureZoneRim: Color(0x55BFECE0),
          accentColor: Color(0xFF60A190),
          accentLightColor: Color(0xFF96CFC0),
          mainGrooveGradient: [Color(0xFF2B3F48), Color(0xFF1E2E36), Color(0xFF15222A)],
          ringGradient: [Color(0xFF9CE5D8), Color(0xFFAABFF2), Color(0xFFC5B8F5), Color(0xFF9CE5D8)],
          characterZoneGradient: [Color(0xFF50676C), Color(0xFF3D5258), Color(0xFF2E4046)],
          characterDecorPrimary: Color(0xFFA8E8DA),
          characterDecorSecondary: Color(0xFFC8D6FF),
          bubbleTint: Color(0xFF72B4B2),
          lyricInactiveColor: Color(0xFF28424A),
        );
    }
  }

  /// 基于全局固定主题强调色生成全界面统一色板（开启「全局统一主题配色」聚合开关时生效）
  static MoodPalette forFixedThemePreset(Color presetAccent) {
    final base = fromCoverColor(presetAccent, SongMood.healing);
    final hsl = HSLColor.fromColor(presetAccent);
    final hue = hsl.hue;
    final accentLight = HSLColor.fromAHSL(1.0, hue, 0.58, 0.72).toColor();
    final featTop = HSLColor.fromAHSL(1.0, hue, 0.56, 0.56).toColor();
    final featMid = presetAccent;
    final featBot = HSLColor.fromAHSL(1.0, (hue + 5) % 360, 0.52, 0.40).toColor();
    return MoodPalette(
      mood: SongMood.healing,
      bottomFogColor: base.bottomFogColor,
      whiteIslandGradient: base.whiteIslandGradient,
      whiteIslandBorder: base.whiteIslandBorder,
      whiteIslandShadow: base.whiteIslandShadow,
      featureZoneGradient: [featTop, featMid, featBot],
      featureZoneRim: base.featureZoneRim,
      accentColor: presetAccent,
      accentLightColor: accentLight,
      mainGrooveGradient: base.mainGrooveGradient,
      ringGradient: [accentLight, presetAccent, featTop, accentLight],
      characterZoneGradient: base.characterZoneGradient,
      characterDecorPrimary: accentLight,
      characterDecorSecondary: base.characterDecorSecondary,
      bubbleTint: presetAccent,
      lyricInactiveColor: base.lyricInactiveColor,
      isVeryLightBackdrop: false,
    );
  }

  /// 基于歌曲封面提取出的主色调生成柔和、清爽、不刺眼的定制色板（并对 IP 角色底色做专门和谐度调优）
  static MoodPalette fromCoverColor(
    Color seed,
    SongMood mood, {
    bool isVeryLightBackdrop = false,
  }) {
    final hsl = HSLColor.fromColor(seed);
    final hue = hsl.hue;
    // 严格约束饱和度与明度，杜绝高饱和荧光刺眼或浑浊发黑
    final softAccent = HSLColor.fromAHSL(
      1.0,
      hue,
      hsl.saturation.clamp(0.36, 0.56),
      hsl.lightness.clamp(0.46, 0.56),
    ).toColor();
    final featTop = HSLColor.fromAHSL(1.0, hue, 0.52, 0.60).toColor();
    final featMid = HSLColor.fromAHSL(1.0, hue, 0.48, 0.52).toColor();
    final featBot = HSLColor.fromAHSL(1.0, (hue + 6) % 360, 0.46, 0.45).toColor();
    final featRim = HSLColor.fromAHSL(0.38, hue, 0.58, 0.80).toColor();
    final accentLight = HSLColor.fromAHSL(1.0, hue, 0.54, 0.72).toColor();

    final bottomFog = HSLColor.fromAHSL(1.0, hue, 0.26, 0.945).toColor();
    final whiteTail = HSLColor.fromAHSL(1.0, hue, 0.34, 0.972).toColor();
    final whiteBorder = HSLColor.fromAHSL(0.34, hue, 0.32, 0.78).toColor();
    final whiteShadow = HSLColor.fromAHSL(0.24, hue, 0.28, 0.36).toColor();

    final grooveTop = HSLColor.fromAHSL(1.0, hue, 0.26, 0.24).toColor();
    final grooveMid = HSLColor.fromAHSL(1.0, hue, 0.28, 0.17).toColor();
    final grooveBot = HSLColor.fromAHSL(1.0, hue, 0.30, 0.12).toColor();

    final ringA = HSLColor.fromAHSL(1.0, (hue - 24 + 360) % 360, 0.72, 0.68).toColor();
    final ringB = HSLColor.fromAHSL(1.0, hue, 0.68, 0.62).toColor();
    final ringC = HSLColor.fromAHSL(1.0, (hue + 22) % 360, 0.65, 0.58).toColor();

    // IP 角色背景专属调和：与男孩冰蓝卫衣的冷雾蓝基底 (#485E74) 柔和混融，确保既呼应封面又极其衬托角色
    final charBaseTop = Color.lerp(
      HSLColor.fromAHSL(1.0, hue, 0.22, 0.38).toColor(),
      const Color(0xFF536980),
      0.32,
    )!;
    final charBaseMid = Color.lerp(
      HSLColor.fromAHSL(1.0, hue, 0.24, 0.30).toColor(),
      const Color(0xFF3E5268),
      0.32,
    )!;
    final charBaseBot = Color.lerp(
      HSLColor.fromAHSL(1.0, hue, 0.26, 0.23).toColor(),
      const Color(0xFF2F4056),
      0.32,
    )!;

    return MoodPalette(
      mood: mood,
      bottomFogColor: bottomFog,
      whiteIslandGradient: [Colors.white, Colors.white, whiteTail],
      whiteIslandBorder: whiteBorder,
      whiteIslandShadow: whiteShadow,
      featureZoneGradient: [featTop, featMid, featBot],
      featureZoneRim: featRim,
      accentColor: softAccent,
      accentLightColor: accentLight,
      mainGrooveGradient: [grooveTop, grooveMid, grooveBot],
      ringGradient: [ringA, ringB, ringC, ringA],
      characterZoneGradient: [charBaseTop, charBaseMid, charBaseBot],
      characterDecorPrimary: HSLColor.fromAHSL(1.0, hue, 0.56, 0.78).toColor(),
      characterDecorSecondary: HSLColor.fromAHSL(1.0, (hue + 28) % 360, 0.52, 0.84).toColor(),
      bubbleTint: HSLColor.fromAHSL(1.0, hue, 0.48, 0.62).toColor(),
      lyricInactiveColor: HSLColor.fromAHSL(1.0, hue, 0.32, 0.24).toColor(),
      isVeryLightBackdrop: isVeryLightBackdrop,
    );
  }

  static MoodPalette lerp(MoodPalette a, MoodPalette b, double t) {
    List<Color> lerpList(List<Color> x, List<Color> y) {
      final len = x.length < y.length ? x.length : y.length;
      return List<Color>.generate(len, (i) => Color.lerp(x[i], y[i], t)!);
    }

    return MoodPalette(
      mood: t < 0.5 ? a.mood : b.mood,
      bottomFogColor: Color.lerp(a.bottomFogColor, b.bottomFogColor, t)!,
      whiteIslandGradient: lerpList(a.whiteIslandGradient, b.whiteIslandGradient),
      whiteIslandBorder: Color.lerp(a.whiteIslandBorder, b.whiteIslandBorder, t)!,
      whiteIslandShadow: Color.lerp(a.whiteIslandShadow, b.whiteIslandShadow, t)!,
      featureZoneGradient: lerpList(a.featureZoneGradient, b.featureZoneGradient),
      featureZoneRim: Color.lerp(a.featureZoneRim, b.featureZoneRim, t)!,
      accentColor: Color.lerp(a.accentColor, b.accentColor, t)!,
      accentLightColor: Color.lerp(a.accentLightColor, b.accentLightColor, t)!,
      mainGrooveGradient: lerpList(a.mainGrooveGradient, b.mainGrooveGradient),
      ringGradient: lerpList(a.ringGradient, b.ringGradient),
      characterZoneGradient: lerpList(a.characterZoneGradient, b.characterZoneGradient),
      characterDecorPrimary: Color.lerp(a.characterDecorPrimary, b.characterDecorPrimary, t)!,
      characterDecorSecondary: Color.lerp(a.characterDecorSecondary, b.characterDecorSecondary, t)!,
      bubbleTint: Color.lerp(a.bubbleTint, b.bubbleTint, t)!,
      lyricInactiveColor: Color.lerp(a.lyricInactiveColor, b.lyricInactiveColor, t)!,
      isVeryLightBackdrop: t < 0.5 ? a.isVeryLightBackdrop : b.isVeryLightBackdrop,
    );
  }
}

class MoodPaletteTween extends Tween<MoodPalette> {
  MoodPaletteTween({required super.begin, required super.end});

  @override
  MoodPalette lerp(double t) => MoodPalette.lerp(begin!, end!, t);
}

/// 歌曲情绪分析与封面提取柔色配色引擎
class MoodThemeEngine {
  MoodThemeEngine._();

  static final Map<String, ({Color color, bool veryLight})> _coverColorCache = {};
  static final Map<String, String> _resolvedCoverCache = {};

  /// 实时分析歌曲与当前歌词片段的「悲 · 欢 · 离 · 合」叙事情绪，驱动 IP 五官随剧情渐变
  static DramaticEmotion analyzeDramaticEmotion(
    SongInfo? song, {
    int activeLyricIndex = 0,
  }) {
    if (song == null) return DramaticEmotion.reunion;

    int scoreWords(String text, List<String> words) {
      int s = 0;
      for (final w in words) {
        if (text.contains(w)) s += w.length >= 2 ? 3 : 2;
      }
      return s;
    }

    const sorrowWords = [
      '悲', '痛', '泪', '哭', '伤', '苦', '碎', '煎熬', '难过', '绝望', '寒', '凄', '恨',
      '哀', '泣', '痛哭', '崩溃', '委屈', '心痛', '流泪', 'sad', 'cry', 'tear', 'pain', 'broken',
    ];
    const joyWords = [
      '欢', '笑', '乐', '喜', '甜', '晴', '阳光', '飞', '舞', '自由', '闪耀', '青春', '盛开',
      '嗨', '灿烂', '开心', '快乐', '微笑', '奔跑', '星光', 'happy', 'joy', 'smile', 'dance', 'shine', 'remix',
    ];
    const partingWords = [
      '离', '别', '走', '远方', '孤', '独', '思念', '遗憾', '散', '告别', '错过', '背影', '漂泊',
      '曲折', '风吹', '山风', '茫茫', '陌生', '渐远', '故乡', '离开', 'lonely', 'goodbye', 'miss', 'far', 'leave',
    ];
    const reunionWords = [
      '合', '同行', '相遇', '重逢', '拥抱', '牵手', '陪伴', '温柔', '爱', '一起', '守护', '家',
      '归', '并肩', '心动', '永远', '相伴', '暖', '拥入', '与你', 'love', 'together', 'home', 'hold', 'meet',
    ];

    final scores = <DramaticEmotion, double>{
      DramaticEmotion.sorrow: 0,
      DramaticEmotion.joy: 0,
      DramaticEmotion.parting: 0,
      DramaticEmotion.reunion: 0,
    };

    // 1. 歌曲整体基底（35% 权重）
    final baseText = '${song.title} ${song.artist}'.toLowerCase();
    scores[DramaticEmotion.sorrow] = scoreWords(baseText, sorrowWords) * 0.45;
    scores[DramaticEmotion.joy] = scoreWords(baseText, joyWords) * 0.45;
    scores[DramaticEmotion.parting] = scoreWords(baseText, partingWords) * 0.45;
    scores[DramaticEmotion.reunion] = scoreWords(baseText, reunionWords) * 0.45;

    final overallMood = analyzeSong(song);
    switch (overallMood) {
      case SongMood.melancholic:
        scores[DramaticEmotion.sorrow] = scores[DramaticEmotion.sorrow]! + 1.4;
        scores[DramaticEmotion.parting] = scores[DramaticEmotion.parting]! + 1.0;
        break;
      case SongMood.joyful:
      case SongMood.energetic:
        scores[DramaticEmotion.joy] = scores[DramaticEmotion.joy]! + 1.6;
        break;
      case SongMood.ethereal:
        scores[DramaticEmotion.parting] = scores[DramaticEmotion.parting]! + 1.1;
        scores[DramaticEmotion.reunion] = scores[DramaticEmotion.reunion]! + 0.8;
        break;
      case SongMood.healing:
      case SongMood.romantic:
        scores[DramaticEmotion.reunion] = scores[DramaticEmotion.reunion]! + 1.5;
        break;
    }

    // 2. 当前激活歌词滑动窗口（65% 权重：当前行 3x，相邻前后行 1x）
    if (song.lyrics.isNotEmpty) {
      final center = activeLyricIndex.clamp(0, song.lyrics.length - 1);
      final start = (center - 1).clamp(0, song.lyrics.length - 1);
      final end = (center + 2).clamp(0, song.lyrics.length - 1);
      for (int i = start; i <= end; i++) {
        final lineText = song.lyrics[i].text.toLowerCase();
        // 跳过词曲制作信息行
        if (lineText.startsWith('作词') ||
            lineText.startsWith('作曲') ||
            lineText.startsWith('编曲') ||
            lineText.startsWith('制作人')) {
          continue;
        }
        final w = i == center ? 2.4 : 0.75;
        scores[DramaticEmotion.sorrow] =
            scores[DramaticEmotion.sorrow]! + scoreWords(lineText, sorrowWords) * w;
        scores[DramaticEmotion.joy] =
            scores[DramaticEmotion.joy]! + scoreWords(lineText, joyWords) * w;
        scores[DramaticEmotion.parting] =
            scores[DramaticEmotion.parting]! + scoreWords(lineText, partingWords) * w;
        scores[DramaticEmotion.reunion] =
            scores[DramaticEmotion.reunion]! + scoreWords(lineText, reunionWords) * w;
      }
    }

    DramaticEmotion best = DramaticEmotion.reunion;
    double bestScore = -1;
    for (final e in scores.entries) {
      if (e.value > bestScore) {
        bestScore = e.value;
        best = e.key;
      }
    }
    return best;
  }

  /// 综合分析曲名、歌手、歌词文本与歌词节奏密度，输出歌曲情绪分类
  static SongMood analyzeSong(SongInfo? song) {
    if (song == null) return SongMood.healing;
    final buf = StringBuffer()
      ..write(song.title.toLowerCase())
      ..write(' ')
      ..write(song.artist.toLowerCase())
      ..write(' ');
    for (final l in song.lyrics.take(36)) {
      buf.write(l.text.toLowerCase());
      buf.write(' ');
    }
    final text = buf.toString();

    int scoreOf(List<String> words) {
      int total = 0;
      for (final w in words) {
        if (text.contains(w)) total += w.length >= 2 ? 2 : 1;
      }
      return total;
    }

    final scores = <SongMood, int>{
      SongMood.energetic: scoreOf([
        'remix', 'phonk', 'dj', 'bass', 'rock', 'rap', 'club', 'party', 'live',
        '电音', '燃', '炸', '节奏', '狂欢', '舞曲', '战', '热血', '冲', '摇滚', '说唱', 'beat',
      ]),
      SongMood.romantic: scoreOf([
        'love', 'sweet', 'kiss', 'heart', 'darling', 'baby', 'romance',
        '爱', '喜欢', '甜', '心动', '温柔', '浪漫', '告白', '牵手', '拥抱', '情书', '恋人', '玫瑰', '吻',
      ]),
      SongMood.melancholic: scoreOf([
        'sad', 'cry', 'rain', 'lonely', 'night', 'miss', 'goodbye', 'tears', 'broken',
        '雨', '夜', '泪', '思念', '孤独', '遗憾', '离别', '故乡', '煎熬', '痛', '失去', '回忆', '心碎', '凄美', '离开', '悲伤',
      ]),
      SongMood.joyful: scoreOf([
        'happy', 'smile', 'sun', 'summer', 'shine', 'dance', 'joy', 'bright', 'cheer',
        '开心', '快乐', '微笑', '阳光', '夏日', '晴天', '明媚', '欢快', '奔跑', '青春', '元气', '笑声',
      ]),
      SongMood.ethereal: scoreOf([
        'piano', 'ambient', 'dream', 'star', 'moon', 'instrumental', 'classic', 'ost',
        '纯音乐', '钢琴', '梦境', '星辰', '星空', '月光', '空灵', '云端', '冥想', '伴奏', '古筝', '大提琴',
      ]),
      SongMood.healing: scoreOf([
        'wind', 'morning', 'sea', 'sky', 'walk', 'hope', 'gentle',
        '同行', '微风', '清晨', '海边', '晴空', '治愈', '漫步', '陪伴', '希望', '光', '暖', '自由',
      ]),
    };

    // 根据歌词时间密度微调动感/抒情权重
    if (song.lyrics.length >= 12) {
      final spanSec = (song.lyrics.last.timestamp - song.lyrics.first.timestamp).inSeconds;
      if (spanSec > 30) {
        final linesPerMin = song.lyrics.length * 60.0 / spanSec;
        if (linesPerMin > 24) {
          scores[SongMood.energetic] = (scores[SongMood.energetic] ?? 0) + 2;
        } else if (linesPerMin < 11) {
          scores[SongMood.ethereal] = (scores[SongMood.ethereal] ?? 0) + 1;
        }
      }
    }

    SongMood best = SongMood.healing;
    int bestScore = 0;
    for (final entry in scores.entries) {
      if (entry.value > bestScore) {
        bestScore = entry.value;
        best = entry.key;
      }
    }
    return best;
  }

  /// 从歌曲封面图像中快速提取柔和主色并生成协调色板（带缓存，纯 Flutter SDK 实现）
  static Future<MoodPalette> extractPaletteForCover({
    required String coverUri,
    required SongMood mood,
  }) async {
    final cached = _coverColorCache[coverUri];
    if (cached != null) {
      return MoodPalette.fromCoverColor(
        cached.color,
        mood,
        isVeryLightBackdrop: cached.veryLight,
      );
    }

    try {
      final ImageProvider provider = (coverUri.startsWith('http://') || coverUri.startsWith('https://'))
          ? NetworkImage(coverUri)
          : (!kIsWeb ? FileImage(File(coverUri)) as ImageProvider : NetworkImage(coverUri));

      final resized = ResizeImage(provider, width: 24, height: 24);
      final completer = Completer<ui.Image>();
      final stream = resized.resolve(const ImageConfiguration(size: Size(24, 24)));
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.complete(info.image);
        },
        onError: (err, _) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.completeError(err);
        },
      );
      stream.addListener(listener);

      final image = await completer.future.timeout(const Duration(seconds: 4));
      final imgW = image.width;
      final imgH = image.height;
      final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      if (byteData == null) return MoodPalette.forMood(mood);

      final bytes = byteData.buffer.asUint8List();
      double rSum = 0, gSum = 0, bSum = 0, weightSum = 0;
      // 专门采样封面中上部歌词覆盖带（y: 15%..70%）的感知亮度均值与方差，判定是否极浅纯白底
      double lumSum = 0, lumSqSum = 0;
      int lumCount = 0;
      final int bandTop = (imgH * 0.15).floor();
      final int bandBot = (imgH * 0.70).ceil();

      for (int idx = 0; idx + 3 < bytes.length; idx += 4) {
        final a = bytes[idx + 3];
        if (a < 180) continue;
        final px = idx ~/ 4;
        final py = imgW > 0 ? px ~/ imgW : 0;
        final r = bytes[idx];
        final g = bytes[idx + 1];
        final b = bytes[idx + 2];

        if (py >= bandTop && py <= bandBot) {
          final lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
          lumSum += lum;
          lumSqSum += lum * lum;
          lumCount++;
        }

        final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
        // 忽略极暗黑和极惨白像素，优先采样柔和有色彩倾向的区域
        if (hsl.lightness < 0.12 || hsl.lightness > 0.92) continue;
        final w = 0.35 + hsl.saturation * 1.8;
        rSum += r * w;
        gSum += g * w;
        bSum += b * w;
        weightSum += w;
      }

      bool veryLight = false;
      if (lumCount > 0) {
        final avgLum = lumSum / lumCount;
        final variance = (lumSqSum / lumCount - avgLum * avgLum).clamp(0.0, 1.0);
        final stdDev = math.sqrt(variance);
        veryLight = avgLum > 0.80 && stdDev < 0.12;
      }

      if (weightSum <= 0.1) return MoodPalette.forMood(mood);
      final dominant = Color.fromARGB(
        255,
        (rSum / weightSum).round().clamp(0, 255),
        (gSum / weightSum).round().clamp(0, 255),
        (bSum / weightSum).round().clamp(0, 255),
      );
      _coverColorCache[coverUri] = (color: dominant, veryLight: veryLight);
      return MoodPalette.fromCoverColor(
        dominant,
        mood,
        isVeryLightBackdrop: veryLight,
      );
    } catch (_) {
      return MoodPalette.forMood(mood);
    }
  }

  /// 为缺少封面的歌曲尝试自动从元数据或公开曲库解析专辑封面 URL（非阻塞）
  static Future<String?> resolveCoverUriIfMissing(SongInfo song) async {
    if (song.coverUri != null && song.coverUri!.isNotEmpty) return song.coverUri;
    final cached = _resolvedCoverCache[song.id];
    if (cached != null && cached.isNotEmpty) return cached;

    // 1. 先检查在线歌曲自带元数据
    final meta = song.onlineMeta;
    if (meta != null) {
      final direct = (meta['picUrl'] ?? meta['img'] ?? meta['cover'] ?? meta['albumImg'] ?? '')
          .toString()
          .trim();
      if (direct.startsWith('http')) {
        final clean = direct.replaceAll('{size}', '480');
        _resolvedCoverCache[song.id] = clean;
        return clean;
      }
      final albumMid = (meta['albummid'] ?? meta['albumMid'] ?? '').toString().trim();
      if (albumMid.length >= 6) {
        final url = 'https://y.gtimg.cn/music/photo_new/T002R500x500M000$albumMid.jpg';
        _resolvedCoverCache[song.id] = url;
        return url;
      }
    }

    if (kIsWeb) return null;

    // 2. 在线公共曲库轻量检索封面（仅 IO 端）
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final keyword = Uri.encodeQueryComponent('${song.title} ${song.artist}'.trim());
      final uri = Uri.parse(
        'https://music.163.com/api/search/get/web?s=$keyword&type=1&limit=3&offset=0',
      );
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', 'Mozilla/5.0');
      req.headers.set('Referer', 'https://music.163.com/');
      final resp = await req.close().timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final body = await resp.transform(utf8.decoder).join();
        final decoded = jsonDecode(body);
        final songs = ((decoded as Map?)?['result'] as Map?)?['songs'] as List?;
        if (songs != null && songs.isNotEmpty) {
          for (final item in songs) {
            if (item is! Map) continue;
            final album = item['album'] as Map?;
            final pic = (album?['picUrl'] ?? album?['artist']?['img1v1Url'] ?? '').toString();
            if (pic.startsWith('http')) {
              final httpsPic = pic.replaceFirst('http://', 'https://');
              _resolvedCoverCache[song.id] = httpsPic;
              return httpsPic;
            }
          }
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
    return null;
  }
}
