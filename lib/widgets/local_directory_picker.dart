import 'package:material_ui/material_ui.dart';
import 'app_themes.dart';
import 'package:flutter/services.dart';
import 'local_directory_browser_web.dart'
    if (dart.library.io) 'local_directory_browser_io.dart';

/// 本地存储多级目录选择弹窗：
/// 支持面包屑路径展示、快捷根目录切换、逐级进入子目录、返回上一级与非加密音频文件数量统计。
class LocalDirectoryPickerDialog extends StatefulWidget {
  const LocalDirectoryPickerDialog({
    super.key,
    required this.initialPath,
    this.title = '选择本地歌曲目录',
  });

  final String initialPath;
  final String title;

  static Future<String?> show(
    BuildContext context, {
    required String initialPath,
    String title = '选择本地歌曲目录',
  }) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => LocalDirectoryPickerDialog(
        initialPath: initialPath,
        title: title,
      ),
    );
  }

  @override
  State<LocalDirectoryPickerDialog> createState() => _LocalDirectoryPickerDialogState();
}

class _LocalDirectoryPickerDialogState extends State<LocalDirectoryPickerDialog> {
  static const Color _accentGreen = Color(0xFF00C83C);
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _borderSoft = Color(0xFFDDE8F3);

  late String _currentPath;
  DirectoryListResult? _result;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.initialPath.trim().isEmpty
        ? LocalDirectoryBrowser.defaultRoot
        : widget.initialPath.trim();
    _loadPath(_currentPath);
  }

  Future<void> _loadPath(String path) async {
    setState(() => _loading = true);
    final res = await LocalDirectoryBrowser.listDirectory(path);
    if (!mounted) return;
    setState(() {
      _currentPath = res.currentPath;
      _result = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final quickRoots = <({String label, String path})>[
      (label: '内部存储', path: '/storage/emulated/0'),
      (label: 'Music', path: '/storage/emulated/0/Music'),
      (label: 'Download', path: '/storage/emulated/0/Download'),
    ];

    return Theme(
      data: kLightDialogTheme,
      child: AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 6),
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        title: Row(
          children: [
            const Icon(Icons.folder_copy_rounded, color: _accentGreen, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.title,
                style: const TextStyle(
                  color: _inkPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: '关闭',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, color: _inkSecondary, size: 20),
            ),
          ],
        ),
        content: SizedBox(
          width: 360,
          height: 390,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 快捷根目录胶囊
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: quickRoots.map((qr) {
                    final active = _currentPath == qr.path;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(qr.label),
                        selected: active,
                        backgroundColor: const Color(0xFFF0F5FA),
                        selectedColor: _accentGreen.withValues(alpha: 0.15),
                        checkmarkColor: _accentGreen,
                        side: BorderSide(
                          color: active ? _accentGreen : const Color(0xFFD5E3F0),
                        ),
                        labelStyle: TextStyle(
                          color: active ? _accentGreen : _inkPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          _loadPath(qr.path);
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 8),

              // 当前路径栏 + 返回上一级
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F8FC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _borderSoft),
                ),
                child: Row(
                  children: [
                    if (res?.parentPath != null)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _loadPath(res!.parentPath!);
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Icon(Icons.arrow_upward_rounded, size: 18, color: _accentGreen),
                        ),
                      )
                    else
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(Icons.sd_storage_rounded, size: 16, color: _inkSecondary),
                      ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _currentPath,
                        style: const TextStyle(
                          color: _inkPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

              if (res?.notice != null) ...[
                const SizedBox(height: 6),
                Text(
                  res!.notice!,
                  style: const TextStyle(color: _inkSecondary, fontSize: 11, height: 1.35),
                ),
              ],
              const SizedBox(height: 8),

              // 子目录列表
              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: _accentGreen, strokeWidth: 2.5),
                      )
                    : (res == null || res.folders.isEmpty)
                        ? Container(
                            width: double.infinity,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF9FBFD),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: _borderSoft),
                            ),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.folder_open_rounded,
                                  color: Color(0xFF9EB3C7),
                                  size: 34,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  res != null && res.currentAudioCount > 0
                                      ? '当前目录已检测到 ${res.currentAudioCount} 首非加密音频\n可直接点击下方「选择当前目录」'
                                      : '当前目录下暂无子文件夹\n可直接点击下方「选择当前目录」',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: _inkSecondary, fontSize: 12),
                                ),
                              ],
                            ),
                          )
                        : Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFFF9FBFD),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: _borderSoft),
                            ),
                            child: ListView.separated(
                              itemCount: res.folders.length,
                              separatorBuilder: (context, index) =>
                                  const Divider(height: 1, color: _borderSoft),
                              itemBuilder: (context, i) {
                                final folder = res.folders[i];
                                return ListTile(
                                  dense: true,
                                  leading: const Icon(
                                    Icons.folder_rounded,
                                    color: Color(0xFF22B854),
                                    size: 22,
                                  ),
                                  title: Text(
                                    folder.name,
                                    style: const TextStyle(
                                      color: _inkPrimary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: folder.audioFileCount > 0
                                      ? Text(
                                          '${folder.audioFileCount} 首受支持音频',
                                          style: const TextStyle(
                                            color: _accentGreen,
                                            fontSize: 11,
                                          ),
                                        )
                                      : null,
                                  trailing: const Icon(
                                    Icons.chevron_right_rounded,
                                    color: _inkSecondary,
                                    size: 18,
                                  ),
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _loadPath(folder.fullPath);
                                  },
                                );
                              },
                            ),
                          ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消', style: TextStyle(color: _inkSecondary)),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _accentGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.of(context).pop(_currentPath),
            icon: const Icon(Icons.check_rounded, size: 17),
            label: const Text('选择当前目录', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
