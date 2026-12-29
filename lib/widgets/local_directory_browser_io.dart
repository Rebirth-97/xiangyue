import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../models/audio_format_spec.dart';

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

/// Android / 桌面端真实本地存储目录浏览器（基于 dart:io Directory.list，带权限异常优雅兜底）
class LocalDirectoryBrowser {
  static const MethodChannel _localMediaChannel = MethodChannel('com.xiangyue.music/local_media');

  static String get defaultRoot =>
      Platform.isAndroid ? '/storage/emulated/0' : Directory.current.path;

  static Future<List<DirectoryJsFileEntry>> _scanMatchingFilesInDir(
    String dirPath,
    List<String> extensions,
  ) async {
    if (extensions.isEmpty) return const [];
    final lowerExts = extensions.map((e) => e.toLowerCase()).toList();
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];
    final items = <({DirectoryJsFileEntry entry, DateTime modified})>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = _baseName(entity.path);
        final lower = name.toLowerCase();
        if (name.startsWith('.') || !lowerExts.any(lower.endsWith)) continue;
        try {
          final st = await entity.stat();
          items.add((
            entry: DirectoryJsFileEntry(
              name: name,
              fullPath: entity.path.replaceAll('\\', '/'),
              sizeBytes: st.size,
            ),
            modified: st.modified,
          ));
        } catch (_) {}
      }
    } catch (_) {}
    items.sort((a, b) => b.modified.compareTo(a.modified));
    return items.map((e) => e.entry).toList(growable: false);
  }

  static Future<DirectoryListResult> listDirectory(
    String path, {
    bool includeJsFiles = false,
    List<String>? customFileExtensions,
  }) async {
    final normalized = _normalize(path);
    final parent = _parentOf(normalized);
    final exts = customFileExtensions ?? (includeJsFiles ? const ['.js'] : const <String>[]);
    final jsFiles = exts.isNotEmpty
        ? await _scanMatchingFilesInDir(normalized, exts)
        : const <DirectoryJsFileEntry>[];

    if (Platform.isAndroid) {
      try {
        final raw = await _localMediaChannel.invokeMethod<String>('listLocalFolders', {
          'path': normalized,
        });
        if (raw != null && raw.isNotEmpty) {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          final granted = (map['granted'] as bool?) ?? false;
          final currentPath = (map['currentPath'] as String?) ?? normalized;
          final currentAudioCount = (map['currentAudioCount'] as num?)?.toInt() ?? 0;
          final rawFolders = (map['folders'] as List<dynamic>? ?? const []);
          final folders = rawFolders.whereType<Map<String, dynamic>>().map((f) {
            return DirectoryEntry(
              name: (f['name'] as String?) ?? '',
              fullPath: (f['fullPath'] as String?) ?? '',
              audioFileCount: (f['audioFileCount'] as num?)?.toInt() ?? 0,
            );
          }).where((e) => e.name.isNotEmpty).toList();
          return DirectoryListResult(
            currentPath: currentPath,
            parentPath: _parentOf(currentPath),
            folders: folders.isNotEmpty ? folders : _fallbackStandardFolders(currentPath),
            currentAudioCount: currentAudioCount,
            jsFiles: jsFiles,
            notice: granted ? null : '请授予「音乐和音频」权限以查看本机完整音频目录。',
          );
        }
      } catch (_) {
        // 回退到 dart:io 直接列举
      }
    }

    final dir = Directory(normalized);

    try {
      if (!await dir.exists()) {
        return DirectoryListResult(
          currentPath: normalized,
          parentPath: parent,
          folders: _fallbackStandardFolders(normalized),
          currentAudioCount: 0,
          notice: '目录尚未创建或不存在，可返回上一级或直接选择此路径。',
        );
      }

      final entries = await dir.list(followLinks: false).toList();
      final subDirs = <Directory>[];
      int currentAudioCount = 0;

      for (final entity in entries) {
        if (entity is Directory) {
          final name = _baseName(entity.path);
          if (!name.startsWith('.')) {
            subDirs.add(entity);
          }
        } else if (entity is File) {
          if (AudioFormatRegistry.isSupportedUnencryptedFile(entity.path)) {
            currentAudioCount++;
          }
        }
      }

      subDirs.sort(
        (a, b) => _baseName(a.path).toLowerCase().compareTo(_baseName(b.path).toLowerCase()),
      );

      final folders = <DirectoryEntry>[];
      for (final sub in subDirs) {
        int count = 0;
        try {
          await for (final child in sub.list(followLinks: false)) {
            if (child is File && AudioFormatRegistry.isSupportedUnencryptedFile(child.path)) {
              count++;
            }
          }
        } catch (_) {
          // 子目录受系统保护时忽略计数
        }
        folders.add(
          DirectoryEntry(
            name: _baseName(sub.path),
            fullPath: sub.path.replaceAll('\\', '/'),
            audioFileCount: count,
          ),
        );
      }

      return DirectoryListResult(
        currentPath: normalized,
        parentPath: parent,
        folders: folders,
        currentAudioCount: currentAudioCount,
        jsFiles: jsFiles,
      );
    } on FileSystemException {
      return DirectoryListResult(
        currentPath: normalized,
        parentPath: parent,
        folders: _fallbackStandardFolders(normalized),
        currentAudioCount: 0,
        notice: '当前目录需要系统存储读取权限；您可在手机应用权限中开启「音乐和音频」，或直接点选下方常用目录。',
      );
    } catch (_) {
      return DirectoryListResult(
        currentPath: normalized,
        parentPath: parent,
        folders: _fallbackStandardFolders(normalized),
        currentAudioCount: 0,
        notice: '无法列举该目录，请尝试切换其他存储目录。',
      );
    }
  }

  static List<DirectoryEntry> _fallbackStandardFolders(String base) {
    if (base == '/storage/emulated/0') {
      return const [
        DirectoryEntry(name: 'Music', fullPath: '/storage/emulated/0/Music', audioFileCount: 0),
        DirectoryEntry(
          name: 'Download',
          fullPath: '/storage/emulated/0/Download',
          audioFileCount: 0,
        ),
        DirectoryEntry(
          name: 'Audiobooks',
          fullPath: '/storage/emulated/0/Audiobooks',
          audioFileCount: 0,
        ),
      ];
    }
    return const [];
  }

  static String _normalize(String raw) {
    var p = raw.trim().replaceAll('\\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p.isEmpty ? defaultRoot : p;
  }

  static String _baseName(String path) {
    final clean = path.replaceAll('\\', '/');
    final idx = clean.lastIndexOf('/');
    return idx == -1 ? clean : clean.substring(idx + 1);
  }

  static String? _parentOf(String normalized) {
    if (Platform.isAndroid && (normalized == '/storage/emulated/0' || normalized == '/')) {
      return null;
    }
    final parent = Directory(normalized).parent.path.replaceAll('\\', '/');
    if (parent == normalized) return null;
    return parent;
  }
}
