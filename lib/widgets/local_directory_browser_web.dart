/// 单个目录条目模型
class DirectoryEntry {
  const DirectoryEntry({
    required this.name,
    required this.fullPath,
    required this.audioFileCount,
  });

  final String name;
  final String fullPath;
  final int audioFileCount;
}

/// 单个本地 .js 音源文件条目
class DirectoryJsFileEntry {
  const DirectoryJsFileEntry({
    required this.name,
    required this.fullPath,
    required this.sizeBytes,
  });

  final String name;
  final String fullPath;
  final int sizeBytes;
}

/// 目录列举结果
class DirectoryListResult {
  const DirectoryListResult({
    required this.currentPath,
    required this.parentPath,
    required this.folders,
    required this.currentAudioCount,
    this.jsFiles = const [],
    this.notice,
  });

  final String currentPath;
  final String? parentPath;
  final List<DirectoryEntry> folders;
  final int currentAudioCount;
  final List<DirectoryJsFileEntry> jsFiles;
  final String? notice;
}

/// Web 预览端标准 Android 目录树实现（支持多级展开与返回上一级）
class LocalDirectoryBrowser {
  static const String defaultRoot = '/storage/emulated/0';

  static const Map<String, List<({String name, int audioCount})>> _virtualTree = {
    '/storage/emulated/0': [
      (name: 'Music', audioCount: 42),
      (name: 'Download', audioCount: 18),
      (name: 'Documents', audioCount: 0),
      (name: 'Audiobooks', audioCount: 6),
      (name: 'Netease', audioCount: 15),
      (name: 'QQMusic', audioCount: 24),
    ],
    '/storage/emulated/0/Music': [
      (name: 'HiRes', audioCount: 28),
      (name: 'FLAC_Lossless', audioCount: 36),
      (name: 'DSD_Masters', audioCount: 12),
      (name: 'XiangYue', audioCount: 8),
    ],
    '/storage/emulated/0/Music/XiangYue': [
      (name: 'Downloads', audioCount: 8),
    ],
    '/storage/emulated/0/Download': [
      (name: 'HiRes_Albums', audioCount: 14),
      (name: 'Lossless', audioCount: 9),
    ],
    '/storage/emulated/0/Netease': [
      (name: 'cloudmusic', audioCount: 15),
    ],
    '/storage/emulated/0/QQMusic': [
      (name: 'song', audioCount: 24),
    ],
  };

  static Future<DirectoryListResult> listDirectory(
    String path, {
    bool includeJsFiles = false,
    List<String>? customFileExtensions,
  }) async {
    final normalized = _normalize(path);
    final children = _virtualTree[normalized] ?? const [];
    final folders = children
        .map(
          (c) => DirectoryEntry(
            name: c.name,
            fullPath: '$normalized/${c.name}',
            audioFileCount: c.audioCount,
          ),
        )
        .toList(growable: false);

    return DirectoryListResult(
      currentPath: normalized,
      parentPath: _parentOf(normalized),
      folders: folders,
      currentAudioCount: _audioCountFor(normalized),
      notice: 'Web 预览模式使用标准 Android 存储目录树；在手机端将直接读取真实本地存储目录。',
    );
  }

  static int _audioCountFor(String normalized) {
    for (final entry in _virtualTree.entries) {
      for (final child in entry.value) {
        if ('${entry.key}/${child.name}' == normalized) {
          return child.audioCount;
        }
      }
    }
    return 0;
  }

  static String _normalize(String raw) {
    var p = raw.trim().replaceAll('\\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p.isEmpty ? defaultRoot : p;
  }

  static String? _parentOf(String normalized) {
    if (normalized == defaultRoot || normalized == '/') return null;
    final idx = normalized.lastIndexOf('/');
    if (idx <= 0) return null;
    final parent = normalized.substring(0, idx);
    if (parent.length < defaultRoot.length) return defaultRoot;
    return parent;
  }
}
