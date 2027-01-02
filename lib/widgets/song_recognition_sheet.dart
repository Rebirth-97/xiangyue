import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../services/mood_theme_engine.dart';
import '../services/song_recognition_service_web.dart'
    if (dart.library.io) '../services/song_recognition_service_io.dart';

/// 《享乐》听歌识曲与本机悬浮音频识别抽屉面板：
/// - 支持「本机音频内录识曲（Android 10+ AudioPlaybackCapture）」与「麦克风环境识曲」双模式
/// - 支持一键开启「桌面悬浮识曲窗」，可悬浮在抖音、B站、快手、浏览器等任意 App 上方识别正在播放的音频
/// - 识别成功后可直接一键在《享乐》中匹配音源播放或填入搜索框检索，并本地持久化最近 30 条识曲历史
class SongRecognitionSheet extends StatefulWidget {
  const SongRecognitionSheet({
    super.key,
    required this.palette,
    required this.onPlayRecognizedItem,
    this.onSearchRecognizedKeyword,
    this.onBeforeStartRecognition,
  });

  final MoodPalette palette;
  final void Function(RecognizedSongItem item, {bool syncProgress}) onPlayRecognizedItem;
  final ValueChanged<String>? onSearchRecognizedKeyword;
  final Future<void> Function(String mode)? onBeforeStartRecognition;

  @override
  State<SongRecognitionSheet> createState() => _SongRecognitionSheetState();
}

class _SongRecognitionSheetState extends State<SongRecognitionSheet> {
  String _selectedMode = 'internal';
  String? _tipBanner;

  @override
  void initState() {
    super.initState();
    final cur = SongRecognitionService.instance.state.value;
    _selectedMode = cur.mode;
    SongRecognitionService.instance.refreshPermissions();
  }

  Future<void> _toggleListen(SongRecognitionSnapshot snap) async {
    HapticFeedback.mediumImpact();
    if (snap.isListening) {
      await SongRecognitionService.instance.stopRecognition();
      return;
    }
    setState(() => _tipBanner = null);
    if (widget.onBeforeStartRecognition != null) {
      await widget.onBeforeStartRecognition!(_selectedMode);
    }
    final err = await SongRecognitionService.instance.startRecognition(
      mode: _selectedMode,
    );
    if (!mounted) return;
    if (err != null && err.isNotEmpty) {
      setState(() => _tipBanner = err);
    }
  }

  Future<void> _toggleFloating(bool enable) async {
    HapticFeedback.selectionClick();
    setState(() => _tipBanner = null);
    final err = await SongRecognitionService.instance.setFloatingRecognizer(
      enable: enable,
      mode: _selectedMode,
    );
    if (!mounted) return;
    if (err != null && err.isNotEmpty) {
      setState(() => _tipBanner = err);
    } else if (enable) {
      setState(
        () => _tipBanner = _selectedMode == 'internal'
            ? '悬浮识曲窗已开启！切到抖音/B站等 App 点击「开始识曲」即可识别本机正在播放的音频'
            : '麦克风悬浮识曲窗已开启！可在任意界面随时点按识曲',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.palette.accentLightColor;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.86;

    return Container(
      key: const ValueKey('song_recognition_sheet'),
      constraints: BoxConstraints(maxHeight: maxH),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottomPad),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1B2A),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border.all(color: accent.withValues(alpha: 0.30)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ValueListenableBuilder<SongRecognitionSnapshot>(
          valueListenable: SongRecognitionService.instance.state,
          builder: (context, snap, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.graphic_eq_rounded, color: accent, size: 22),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '享乐 · 听歌识曲',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '支持本机音频内录识曲、麦克风听音与全局悬浮识曲窗',
                            style: TextStyle(color: Colors.white60, fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // 音频采集模式切换：本机内录 vs 麦克风
                Container(
                  height: 36,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    children: [
                      _modeTab(
                        id: 'internal',
                        label: '本机音频内录',
                        icon: Icons.phonelink_ring_rounded,
                        accent: accent,
                        disabled: snap.isListening,
                      ),
                      _modeTab(
                        id: 'mic',
                        label: '麦克风识曲',
                        icon: Icons.mic_rounded,
                        accent: accent,
                        disabled: snap.isListening,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        // 中央动态脉冲识曲雷达按钮
                        GestureDetector(
                          key: const ValueKey('song_recognition_trigger_btn'),
                          onTap: () => _toggleListen(snap),
                          child: SizedBox(
                            height: 146,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 120),
                                  width: snap.isListening
                                      ? 104 + snap.level * 40
                                      : 102,
                                  height: snap.isListening
                                      ? 104 + snap.level * 40
                                      : 102,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: accent.withValues(
                                      alpha: snap.isListening ? 0.16 : 0.08,
                                    ),
                                  ),
                                ),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 120),
                                  width: snap.isListening
                                      ? 92 + snap.level * 22
                                      : 92,
                                  height: snap.isListening
                                      ? 92 + snap.level * 22
                                      : 92,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: snap.isListening
                                          ? [const Color(0xFFFF5C77), accent]
                                          : [accent, const Color(0xFF0EA5E9)],
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.35),
                                        blurRadius: 20,
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        snap.isListening
                                            ? Icons.stop_rounded
                                            : (_selectedMode == 'internal'
                                                  ? Icons.surround_sound_rounded
                                                  : Icons.mic_rounded),
                                        color: const Color(0xFF0A1422),
                                        size: 32,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        snap.isListening
                                            ? '${snap.elapsedSec}s 停止'
                                            : '点击识曲',
                                        style: const TextStyle(
                                          color: Color(0xFF0A1422),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Text(
                          snap.isListening
                              ? (_selectedMode == 'internal'
                                    ? '正在捕获本机正在播放的音频声纹…'
                                    : '正在通过麦克风采集音乐声纹…')
                              : (_selectedMode == 'internal'
                                    ? '内录模式直接捕获系统播放声音，无视周围环境噪音'
                                    : '麦克风模式适合识别音箱、电视或身边播放的歌曲'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                          ),
                        ),

                        if (_tipBanner != null ||
                            (snap.errorMessage.isNotEmpty &&
                                (snap.status == SongRecognitionStatus.error ||
                                    snap.status ==
                                        SongRecognitionStatus.noMatch))) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.amber.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Text(
                              _tipBanner ?? snap.errorMessage,
                              style: TextStyle(
                                color: Colors.amber.shade200,
                                fontSize: 11,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],

                        // 命中结果卡片
                        if (snap.lastMatch != null &&
                            snap.status == SongRecognitionStatus.matched) ...[
                          const SizedBox(height: 12),
                          _buildMatchCard(snap.lastMatch!, accent),
                        ],

                        const SizedBox(height: 12),
                        // 悬浮识别本机音频开关卡片
                        Container(
                          key: const ValueKey('floating_recognizer_card'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: snap.floatingVisible
                                  ? accent.withValues(alpha: 0.55)
                                  : Colors.white12,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.picture_in_picture_alt_rounded,
                                color: snap.floatingVisible
                                    ? accent
                                    : Colors.white70,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      '桌面悬浮识曲窗（识别本机正在播放音频）',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      snap.floatingVisible
                                          ? '已悬浮开启：切到抖音/B站/浏览器点「开始识曲」即可'
                                          : '开启后可悬浮在任意 App 上方，一键捕获并识别手机声音',
                                      style: const TextStyle(
                                        color: Colors.white60,
                                        fontSize: 10.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                key: const ValueKey(
                                  'floating_recognizer_switch',
                                ),
                                value: snap.floatingVisible,
                                activeThumbColor: accent,
                                onChanged: _toggleFloating,
                              ),
                            ],
                          ),
                        ),

                        // 最近识曲历史
                        ValueListenableBuilder<List<RecognizedSongItem>>(
                          valueListenable:
                              SongRecognitionService.instance.history,
                          builder: (context, items, _) {
                            if (items.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Text(
                                        '最近识曲记录',
                                        style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const Spacer(),
                                      TextButton(
                                        onPressed: () => SongRecognitionService
                                            .instance
                                            .clearHistory(),
                                        child: const Text(
                                          '清空',
                                          style: TextStyle(
                                            color: Colors.white54,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  for (final item in items.take(8))
                                    ListTile(
                                      dense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                      leading: Icon(
                                        item.mode == 'internal'
                                            ? Icons.phonelink_ring_rounded
                                            : Icons.mic_rounded,
                                        size: 16,
                                        color: accent,
                                      ),
                                      title: Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      subtitle: Text(
                                        item.artist.isNotEmpty
                                            ? item.artist
                                            : '未知歌手',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white54,
                                          fontSize: 10.5,
                                        ),
                                      ),
                                      trailing: Icon(
                                        Icons.play_circle_fill_rounded,
                                        color: accent,
                                        size: 22,
                                      ),
                                      onTap: () {
                                        Navigator.of(context).pop();
                                        widget.onPlayRecognizedItem(item, syncProgress: false);
                                      },
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _modeTab({
    required String id,
    required String label,
    required IconData icon,
    required Color accent,
    required bool disabled,
  }) {
    final active = _selectedMode == id;
    return Expanded(
      child: GestureDetector(
        key: ValueKey('song_rec_mode_$id'),
        onTap: disabled
            ? null
            : () {
                HapticFeedback.selectionClick();
                setState(() => _selectedMode = id);
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? accent : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: active ? const Color(0xFF0A1422) : Colors.white70,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: active ? const Color(0xFF0A1422) : Colors.white70,
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMatchCard(RecognizedSongItem item, Color accent) {
    return Container(
      key: const ValueKey('song_recognition_match_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: accent, size: 17),
              const SizedBox(width: 6),
              Text(
                '识别成功',
                style: TextStyle(
                  color: accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            item.album.isNotEmpty
                ? '${item.artist} · ${item.album}'
                : item.artist,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 10),
          if (item.hasValidOffset) ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('song_rec_sync_play_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: const Color(0xFF0A1422),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onPlayRecognizedItem(item, syncProgress: true);
                },
                icon: const Icon(Icons.sync_rounded, size: 17),
                label: Text(
                  '同步进度播放（约 ${item.formatEstimatedPosition()}）',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('song_rec_play_match_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: item.hasValidOffset
                        ? Colors.white.withValues(alpha: 0.14)
                        : accent,
                    foregroundColor: item.hasValidOffset
                        ? Colors.white
                        : const Color(0xFF0A1422),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onPlayRecognizedItem(item, syncProgress: false);
                  },
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    item.hasValidOffset ? '从头播放' : '立即在享乐播放',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              if (widget.onSearchRecognizedKeyword != null) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey('song_rec_fill_search_btn'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: accent.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onSearchRecognizedKeyword!(item.searchKeyword);
                  },
                  child: const Text('搜全网音源', style: TextStyle(fontSize: 12)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
