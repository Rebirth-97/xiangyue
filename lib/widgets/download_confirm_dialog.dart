import 'package:material_ui/material_ui.dart';
import 'app_themes.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'local_directory_picker.dart';

/// 返回当前歌曲的详细播放来源描述
String describeSongSource(SongInfo song, PlayerSettings settings) {
  if (song.isSwitchableOnlineTrack) {
    final platformName = switch (song.onlineSource) {
      'tx' => 'QQ音乐在线',
      'wy' => '网易云在线',
      'kg' => '酷狗在线',
      'kw' => '酷我在线',
      _ => '在线平台',
    };
    final activeJs = settings.customSources.where((s) => s.enabled).firstOrNull;
    return activeJs != null ? '$platformName · ${activeJs.name}' : '$platformName（未启用JS音源）';
  }
  if (song.sourceId != null) {
    for (final src in settings.librarySources) {
      if (src.id == song.sourceId) {
        return '${src.type.label} · ${src.name} (${src.protocol})';
      }
    }
  }
  final uri = song.fileUri ?? '';
  if (uri.startsWith('smb://')) return '局域网 NAS (SMB)';
  if (uri.startsWith('http://') || uri.startsWith('https://')) return '远程服务器直链';
  if (uri.isNotEmpty) return '本机本地曲库';
  return '导入曲库';
}

/// 返回曲目列表单行用的简短来源标签
String shortSongSourceTag(SongInfo song, PlayerSettings settings) {
  if (song.isSwitchableOnlineTrack) {
    return switch (song.onlineSource) {
      'tx' => 'QQ在线',
      'wy' => '网易在线',
      'kg' => '酷狗在线',
      'kw' => '酷我在线',
      _ => '在线音源',
    };
  }
  if (song.sourceId != null) {
    for (final src in settings.librarySources) {
      if (src.id == song.sourceId) return src.name;
    }
  }
  final uri = song.fileUri ?? '';
  if (uri.startsWith('smb://')) return 'NAS';
  if (uri.isNotEmpty) return '本地';
  return '曲库';
}

/// 根据当前歌曲来源与启用的 JS 音源，返回该曲目实际可下载的音质列表
List<AudioQuality> availableDownloadQualitiesForSong(SongInfo song, PlayerSettings settings) {
  if (!song.isSwitchableOnlineTrack) {
    return [song.quality];
  }
  final activeJs = settings.customSources.where((s) => s.enabled).firstOrNull;
  if (activeJs == null || activeJs.supportedQualities.isEmpty) {
    return AudioQuality.values;
  }
  final matched = AudioQuality.values
      .where((q) => activeJs.supportedQualities.contains(q.lxQualityCode))
      .toList();
  return matched.isNotEmpty ? matched : AudioQuality.values;
}

/// 自定义下载结果
class DownloadPromptResult {
  const DownloadPromptResult({
    required this.quality,
    required this.directory,
    required this.makePermanent,
    required this.downloadLyrics,
  });

  final AudioQuality quality;
  final String directory;
  final bool makePermanent;
  final bool downloadLyrics;
}

/// 自定义下载弹窗：按当前音源返回的音质选择 + 自定义下载目录 + 每次提醒/永久生效勾选
class DownloadConfirmDialog {
  DownloadConfirmDialog._();

  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFE1ECF5);

  static Future<DownloadPromptResult?> show(
    BuildContext context, {
    required SongInfo song,
    required PlayerSettings settings,
  }) async {
    final qualities = availableDownloadQualitiesForSong(song, settings);
    AudioQuality selectedQuality = qualities.contains(settings.download.downloadQuality)
        ? settings.download.downloadQuality
        : qualities.first;
    String selectedDir = settings.download.saveDirectory;
    bool downloadLyrics = settings.download.embedCoverAndLyrics;
    bool makePermanent = false;
    final sourceDesc = describeSongSource(song, settings);

    return showDialog<DownloadPromptResult>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Theme(
          data: kLightDialogTheme,
          child: AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Row(
              children: [
                Icon(Icons.download_for_offline_rounded, color: _accentGreen, size: 22),
                SizedBox(width: 8),
                Text(
                  '自定义下载设置',
                  style: TextStyle(color: _inkPrimary, fontSize: 16.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            content: SizedBox(
              width: 350,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${song.title} · ${song.artist}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '当前来源：$sourceDesc',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _inkSecondary, fontSize: 11.5),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      song.isSwitchableOnlineTrack
                          ? '选择下载音质（当前音源支持）'
                          : '下载音质（固定曲库原文件格式）',
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: qualities.map((q) {
                        final active = selectedQuality == q;
                        final label = song.isSwitchableOnlineTrack
                            ? '${q.badgeLabel} (${q.description})'
                            : '${song.formatCode ?? q.badgeLabel} 原文件';
                        return ChoiceChip(
                          label: Text(label),
                          selected: active,
                          backgroundColor: const Color(0xFFF0F5FA),
                          selectedColor: _accentGreen.withValues(alpha: 0.15),
                          checkmarkColor: _accentGreen,
                          side: BorderSide(color: active ? _accentGreen : const Color(0xFFD5E3F0)),
                          labelStyle: TextStyle(
                            color: active ? _accentGreen : _inkPrimary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) => setDialogState(() => selectedQuality = q),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '下载保存目录',
                      style: TextStyle(
                        color: _inkPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F9FC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _borderSoft),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              selectedDir,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: _inkPrimary, fontSize: 11.5),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: _accentGreen,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () async {
                              final picked = await LocalDirectoryPickerDialog.show(
                                ctx,
                                initialPath: selectedDir,
                                title: '选择下载保存目录',
                              );
                              if (picked != null && picked.isNotEmpty) {
                                setDialogState(() => selectedDir = picked);
                              }
                            },
                            icon: const Icon(Icons.folder_open_rounded, size: 16),
                            label: const Text('更改', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: _accentGreen,
                      value: downloadLyrics,
                      onChanged: (v) => setDialogState(() => downloadLyrics = v ?? true),
                      title: const Text(
                        '同时下载歌词文件 (.lrc)',
                        style: TextStyle(color: _inkPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '自动匹配并导出与歌曲同名的标准时间戳 .lrc 歌词文件',
                        style: TextStyle(color: _inkSecondary, fontSize: 10.5),
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: _accentGreen,
                      value: makePermanent,
                      onChanged: (v) => setDialogState(() => makePermanent = v ?? false),
                      title: const Text(
                        '设为永久生效（不再每次弹窗提醒）',
                        style: TextStyle(color: _inkPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '勾选后下次将直接按此目录下载；如需恢复每次提醒，请前往「设置 → 下载管理」重新开启',
                        style: TextStyle(color: _inkSecondary, fontSize: 10.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消', style: TextStyle(color: _inkSecondary)),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: _accentGreen),
                onPressed: () {
                  Navigator.of(ctx).pop(
                    DownloadPromptResult(
                      quality: selectedQuality,
                      directory: selectedDir,
                      makePermanent: makePermanent,
                      downloadLyrics: downloadLyrics,
                    ),
                  );
                },
                icon: const Icon(Icons.download_rounded, size: 16, color: Colors.white),
                label: const Text('立即下载', style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
