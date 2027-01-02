import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import '../services/mood_theme_engine.dart';

/// 定时播放目标来源类型
enum ScheduledPlayTargetType {
  currentQueue('当前播放列表'),
  favorites('我喜欢 / 收藏夹'),
  customPlaylist('指定歌单 / 收藏夹'),
  specificSong('指定单曲');

  const ScheduledPlayTargetType(this.label);
  final String label;
}

/// 定时停止动作类型
enum ScheduledStopAction {
  stopPlaybackOnly('仅停止播放音乐'),
  stopAndCloseApp('停止播放并关闭 App');

  const ScheduledStopAction(this.label);
  final String label;
}

/// 定时播放任务配置
class ScheduledPlayConfig {
  const ScheduledPlayConfig({
    required this.triggerAt,
    required this.targetType,
    this.playlistId,
    this.playlistName,
    this.song,
  });

  final DateTime triggerAt;
  final ScheduledPlayTargetType targetType;
  final String? playlistId;
  final String? playlistName;
  final SongInfo? song;

  String get targetSummary {
    switch (targetType) {
      case ScheduledPlayTargetType.currentQueue:
        return '当前播放列表';
      case ScheduledPlayTargetType.favorites:
        return '我喜欢收藏夹';
      case ScheduledPlayTargetType.customPlaylist:
        return playlistName?.isNotEmpty == true ? '歌单「$playlistName」' : '自建歌单';
      case ScheduledPlayTargetType.specificSong:
        return song != null ? '单曲《${song!.title}》' : '指定单曲';
    }
  }
}

/// 定时停止 / 定时关闭 App 任务配置
class ScheduledStopConfig {
  const ScheduledStopConfig({
    required this.action,
    required this.stopAfterCurrentTrack,
    this.triggerAt,
    this.label = '',
  });

  final ScheduledStopAction action;
  final bool stopAfterCurrentTrack;
  final DateTime? triggerAt;
  final String label;
}

/// 《享乐》高级定时中心弹窗：
/// 1. 定时播放（支持自定义倒计时 / 指定时刻 + 自定义歌单 / 收藏夹 / 指定单曲）
/// 2. 定时停止播放音乐（支持渐弱停播 / 播完当前 / 自定义分钟）
/// 3. 定时停止并关闭 App（渐弱停播后彻底退出应用）
class ScheduledTimerSheet extends StatefulWidget {
  const ScheduledTimerSheet({
    super.key,
    required this.palette,
    required this.customPlaylists,
    required this.availableSongs,
    required this.favoriteCount,
    this.activePlayTask,
    this.activeStopTask,
    required this.onApplyScheduledPlay,
    required this.onCancelScheduledPlay,
    required this.onApplyScheduledStop,
    required this.onCancelScheduledStop,
  });

  final MoodPalette palette;
  final List<CustomPlaylist> customPlaylists;
  final List<SongInfo> availableSongs;
  final int favoriteCount;
  final ScheduledPlayConfig? activePlayTask;
  final ScheduledStopConfig? activeStopTask;
  final ValueChanged<ScheduledPlayConfig> onApplyScheduledPlay;
  final VoidCallback onCancelScheduledPlay;
  final ValueChanged<ScheduledStopConfig> onApplyScheduledStop;
  final VoidCallback onCancelScheduledStop;

  @override
  State<ScheduledTimerSheet> createState() => _ScheduledTimerSheetState();
}

class _ScheduledTimerSheetState extends State<ScheduledTimerSheet> {
  int _tab = 0; // 0 = 定时播放, 1 = 定时停播 / 关闭 App

  // 定时播放状态
  bool _useExactClockTime = false;
  int _playDelayMinutes = 15;
  TimeOfDay _playClockTime = TimeOfDay.fromDateTime(
    DateTime.now().add(const Duration(minutes: 30)),
  );
  ScheduledPlayTargetType _targetType = ScheduledPlayTargetType.currentQueue;
  String? _selectedPlaylistId;
  SongInfo? _selectedSong;
  String _songFilter = '';

  // 定时停播 / 关闭 App 状态
  ScheduledStopAction _stopAction = ScheduledStopAction.stopPlaybackOnly;
  bool _stopAfterTrack = false;
  int _stopMinutes = 30;

  @override
  void initState() {
    super.initState();
    final activePlay = widget.activePlayTask;
    if (activePlay != null) {
      _targetType = activePlay.targetType;
      _selectedPlaylistId = activePlay.playlistId;
      _selectedSong = activePlay.song;
      final diff = activePlay.triggerAt.difference(DateTime.now()).inMinutes;
      if (diff >= 1 && diff <= 180) {
        _playDelayMinutes = diff;
      }
      _playClockTime = TimeOfDay.fromDateTime(activePlay.triggerAt);
    }
    if (_selectedPlaylistId == null && widget.customPlaylists.isNotEmpty) {
      _selectedPlaylistId = widget.customPlaylists.first.id;
    }
    if (_selectedSong == null && widget.availableSongs.isNotEmpty) {
      _selectedSong = widget.availableSongs.first;
    }
    final activeStop = widget.activeStopTask;
    if (activeStop != null) {
      _stopAction = activeStop.action;
      _stopAfterTrack = activeStop.stopAfterCurrentTrack;
      if (activeStop.triggerAt != null) {
        final diff = activeStop.triggerAt!.difference(DateTime.now()).inMinutes;
        if (diff >= 1 && diff <= 180) _stopMinutes = diff;
      }
    }
  }

  String _formatClock(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  DateTime _computePlayTriggerAt() {
    final now = DateTime.now();
    if (!_useExactClockTime) {
      return now.add(Duration(minutes: _playDelayMinutes.clamp(1, 720)));
    }
    var candidate = DateTime(
      now.year,
      now.month,
      now.day,
      _playClockTime.hour,
      _playClockTime.minute,
    );
    if (!candidate.isAfter(now)) {
      candidate = candidate.add(const Duration(days: 1));
    }
    return candidate;
  }

  Future<void> _pickClockTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _playClockTime,
    );
    if (picked != null && mounted) {
      setState(() {
        _playClockTime = picked;
        _useExactClockTime = true;
      });
    }
  }

  void _confirmScheduledPlay() {
    HapticFeedback.mediumImpact();
    CustomPlaylist? pickedPl;
    if (_targetType == ScheduledPlayTargetType.customPlaylist &&
        _selectedPlaylistId != null) {
      for (final p in widget.customPlaylists) {
        if (p.id == _selectedPlaylistId) {
          pickedPl = p;
          break;
        }
      }
    }
    final cfg = ScheduledPlayConfig(
      triggerAt: _computePlayTriggerAt(),
      targetType: _targetType,
      playlistId: pickedPl?.id,
      playlistName: pickedPl?.name,
      song: _targetType == ScheduledPlayTargetType.specificSong
          ? _selectedSong
          : null,
    );
    widget.onApplyScheduledPlay(cfg);
    Navigator.of(context).pop();
  }

  void _confirmScheduledStop() {
    HapticFeedback.mediumImpact();
    final mins = _stopMinutes.clamp(1, 240);
    final cfg = ScheduledStopConfig(
      action: _stopAction,
      stopAfterCurrentTrack: _stopAfterTrack,
      triggerAt: _stopAfterTrack
          ? null
          : DateTime.now().add(Duration(minutes: mins)),
      label: _stopAfterTrack
          ? (_stopAction == ScheduledStopAction.stopAndCloseApp
                ? '播完当前关闭App'
                : '播完当前')
          : (_stopAction == ScheduledStopAction.stopAndCloseApp
                ? '$mins分钟后关闭App'
                : '$mins分钟'),
    );
    widget.onApplyScheduledStop(cfg);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.palette.accentLightColor;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.84;

    return Container(
      key: const ValueKey('scheduled_timer_sheet'),
      constraints: BoxConstraints(maxHeight: maxH),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottomPad + bottomInset),
      decoration: BoxDecoration(
        color: const Color(0xFF0F1D2E),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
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
              Icon(Icons.alarm_rounded, color: accent, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '享乐 · 定时任务中心',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '支持定时播放指定歌单/收藏夹/单曲、定时停播与定时关闭 App',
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
          // 顶部 Tab 切换
          Container(
            height: 36,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                _tabPill(0, '定时播放', Icons.play_circle_outline_rounded, accent),
                _tabPill(1, '定时停播 / 关闭App', Icons.bedtime_outlined, accent),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: _tab == 0 ? _buildScheduledPlayBody(accent) : _buildScheduledStopBody(accent),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _tabPill(int index, String label, IconData icon, Color accent) {
    final active = _tab == index;
    return Expanded(
      child: GestureDetector(
        key: ValueKey('scheduled_timer_tab_$index'),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _tab = index);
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

  Widget _buildScheduledPlayBody(Color accent) {
    final activePlay = widget.activePlayTask;
    final filteredSongs = _songFilter.trim().isEmpty
        ? widget.availableSongs
        : widget.availableSongs
              .where(
                (s) =>
                    s.title.toLowerCase().contains(_songFilter.toLowerCase()) ||
                    s.artist.toLowerCase().contains(_songFilter.toLowerCase()),
              )
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (activePlay != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                Icon(Icons.alarm_on_rounded, color: accent, size: 16),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '已设定时播放：${_formatClock(activePlay.triggerAt)} 播放 ${activePlay.targetSummary}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('cancel_scheduled_play_btn'),
                  onPressed: () {
                    widget.onCancelScheduledPlay();
                    Navigator.of(context).pop();
                  },
                  child: const Text('取消', style: TextStyle(color: Color(0xFFFF8FA3), fontSize: 11.5)),
                ),
              ],
            ),
          ),
        const Text(
          '1. 启动时间',
          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final mins in const [5, 15, 30, 45, 60])
              ChoiceChip(
                key: ValueKey('scheduled_play_min_$mins'),
                label: Text('$mins 分钟后'),
                selected: !_useExactClockTime && _playDelayMinutes == mins,
                onSelected: (_) => setState(() {
                  _useExactClockTime = false;
                  _playDelayMinutes = mins;
                }),
              ),
            ActionChip(
              key: const ValueKey('scheduled_play_pick_clock_btn'),
              avatar: Icon(Icons.schedule_rounded, size: 15, color: accent),
              label: Text(
                _useExactClockTime
                    ? '指定时刻 ${_playClockTime.hour.toString().padLeft(2, '0')}:${_playClockTime.minute.toString().padLeft(2, '0')}'
                    : '指定时刻…',
              ),
              onPressed: _pickClockTime,
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          '2. 启动时自动播放内容',
          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in ScheduledPlayTargetType.values)
              ChoiceChip(
                key: ValueKey('scheduled_play_target_${t.name}'),
                label: Text(
                  t == ScheduledPlayTargetType.favorites
                      ? '${t.label} (${widget.favoriteCount})'
                      : t.label,
                ),
                selected: _targetType == t,
                onSelected: (_) => setState(() => _targetType = t),
              ),
          ],
        ),
        if (_targetType == ScheduledPlayTargetType.customPlaylist) ...[
          const SizedBox(height: 8),
          if (widget.customPlaylists.isEmpty)
            const Text(
              '暂无自建歌单或收藏夹，请先在播放列表中新建。',
              style: TextStyle(color: Colors.white54, fontSize: 11.5),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final pl in widget.customPlaylists)
                  ChoiceChip(
                    key: ValueKey('scheduled_play_pl_${pl.id}'),
                    label: Text('${pl.isFolder ? '📁 ' : ''}${pl.name} (${pl.tracks.length})'),
                    selected: _selectedPlaylistId == pl.id,
                    onSelected: (_) => setState(() => _selectedPlaylistId = pl.id),
                  ),
              ],
            ),
        ],
        if (_targetType == ScheduledPlayTargetType.specificSong) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('scheduled_play_song_search'),
            style: const TextStyle(color: Colors.white, fontSize: 12),
            decoration: InputDecoration(
              hintText: '搜索歌名或歌手以指定启动歌曲',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
              prefixIcon: const Icon(Icons.search_rounded, size: 17, color: Colors.white54),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (v) => setState(() => _songFilter = v),
          ),
          const SizedBox(height: 6),
          if (filteredSongs.isEmpty)
            const Text(
              '当前曲库暂无可选歌曲',
              style: TextStyle(color: Colors.white54, fontSize: 11.5),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 165),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: filteredSongs.length > 30 ? 30 : filteredSongs.length,
                itemBuilder: (ctx, i) {
                  final s = filteredSongs[i];
                  final selected = _selectedSong?.id == s.id;
                  return ListTile(
                    key: ValueKey('scheduled_play_song_${s.id}'),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    leading: Icon(
                      selected ? Icons.radio_button_checked_rounded : Icons.music_note_rounded,
                      size: 16,
                      color: selected ? accent : Colors.white54,
                    ),
                    title: Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? accent : Colors.white,
                        fontSize: 12,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      s.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 10.5),
                    ),
                    onTap: () => setState(() => _selectedSong = s),
                  );
                },
              ),
            ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('confirm_scheduled_play_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: const Color(0xFF0A1422),
              padding: const EdgeInsets.symmetric(vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: (_targetType == ScheduledPlayTargetType.specificSong &&
                        _selectedSong == null) ||
                    (_targetType == ScheduledPlayTargetType.customPlaylist &&
                        widget.customPlaylists.isEmpty)
                ? null
                : _confirmScheduledPlay,
            icon: const Icon(Icons.alarm_add_rounded, size: 18),
            label: Text(
              '开启定时播放（${_formatClock(_computePlayTriggerAt())}）',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildScheduledStopBody(Color accent) {
    final activeStop = widget.activeStopTask;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (activeStop != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                Icon(Icons.bedtime_rounded, color: accent, size: 16),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '当前已设：${activeStop.label}（${activeStop.action.label}）',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('cancel_scheduled_stop_btn'),
                  onPressed: () {
                    widget.onCancelScheduledStop();
                    Navigator.of(context).pop();
                  },
                  child: const Text('关闭', style: TextStyle(color: Color(0xFFFF8FA3), fontSize: 11.5)),
                ),
              ],
            ),
          ),
        const Text(
          '1. 到期执行动作',
          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final act in ScheduledStopAction.values)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: act == ScheduledStopAction.stopPlaybackOnly ? 8 : 0,
                  ),
                  child: GestureDetector(
                    key: ValueKey('scheduled_stop_action_${act.name}'),
                    onTap: () => setState(() => _stopAction = act),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      decoration: BoxDecoration(
                        color: _stopAction == act
                            ? accent.withValues(alpha: 0.22)
                            : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _stopAction == act ? accent : Colors.white12,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            act == ScheduledStopAction.stopAndCloseApp
                                ? Icons.power_settings_new_rounded
                                : Icons.pause_circle_outline_rounded,
                            size: 15,
                            color: _stopAction == act ? accent : Colors.white70,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              act.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _stopAction == act ? Colors.white : Colors.white70,
                                fontSize: 11.5,
                                fontWeight: _stopAction == act
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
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
        const SizedBox(height: 12),
        const Text(
          '2. 倒计时长',
          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final mins in const [10, 15, 30, 45, 60, 90])
              ChoiceChip(
                key: ValueKey('scheduled_stop_min_$mins'),
                label: Text('$mins 分钟'),
                selected: !_stopAfterTrack && _stopMinutes == mins,
                onSelected: (_) => setState(() {
                  _stopAfterTrack = false;
                  _stopMinutes = mins;
                }),
              ),
            ChoiceChip(
              key: const ValueKey('scheduled_stop_after_track'),
              label: const Text('播完当前曲目'),
              selected: _stopAfterTrack,
              onSelected: (_) => setState(() => _stopAfterTrack = true),
            ),
          ],
        ),
        if (!_stopAfterTrack) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('自定义分钟', style: TextStyle(color: Colors.white70, fontSize: 11.5)),
              const Spacer(),
              Text(
                '$_stopMinutes 分钟',
                style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          Slider(
            value: _stopMinutes.toDouble().clamp(1, 180),
            min: 1,
            max: 180,
            divisions: 179,
            activeColor: accent,
            onChanged: (v) => setState(() => _stopMinutes = v.round()),
          ),
        ],
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('confirm_scheduled_stop_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: _stopAction == ScheduledStopAction.stopAndCloseApp
                  ? const Color(0xFFFF5C77)
                  : accent,
              foregroundColor: _stopAction == ScheduledStopAction.stopAndCloseApp
                  ? Colors.white
                  : const Color(0xFF0A1422),
              padding: const EdgeInsets.symmetric(vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _confirmScheduledStop,
            icon: Icon(
              _stopAction == ScheduledStopAction.stopAndCloseApp
                  ? Icons.power_settings_new_rounded
                  : Icons.bedtime_rounded,
              size: 18,
            ),
            label: Text(
              _stopAfterTrack
                  ? (_stopAction == ScheduledStopAction.stopAndCloseApp
                        ? '开启：播完当前曲目后关闭 App'
                        : '开启：播完当前曲目后停止播放')
                  : (_stopAction == ScheduledStopAction.stopAndCloseApp
                        ? '开启：$_stopMinutes 分钟后停播并关闭 App'
                        : '开启：$_stopMinutes 分钟后渐弱停播'),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    );
  }
}
