import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:smb_connect/smb_connect.dart';
import '../models/mock_music_data.dart';
import '../models/player_settings.dart';
import 'custom_audio_source_service_io.dart';
import 'lyrics_adapt_service_io.dart';

/// 真实音频文件离线下载服务（支持在线自定义音源流 / HTTP / SMB NAS 真实字节落盘 + 同名 .lrc 导出）
class RealDownloadService {
  RealDownloadService._();

  static Future<String> downloadSong({
    required SongInfo song,
    required PlayerSettings settings,
    required DownloadTask task,
    required void Function() onProgress,
    AudioQuality? overrideQuality,
    String? overrideDirectory,
    bool? overrideDownloadLyrics,
  }) async {
    final effectiveDir = (overrideDirectory != null && overrideDirectory.trim().isNotEmpty)
        ? overrideDirectory.trim()
        : settings.download.saveDirectory;
    final effectiveQuality = overrideQuality ?? settings.download.downloadQuality;
    final saveDir = await _resolveWritableDir(effectiveDir);
    final safeBase = '${song.artist} - ${song.title}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    String ext = _extForSong(song, effectiveQuality);

    String? httpUrl;
    if (song.isSwitchableOnlineTrack) {
      final activeSource = settings.customSources.where((s) => s.enabled).firstOrNull;
      if (activeSource == null) {
        throw Exception('请先在「自定义音源」中导入并启用一个 JS 音源');
      }
      final res = await CustomAudioSourceService.resolvePlayableUrl(
        source: activeSource,
        platformCode: song.onlineSource!,
        quality: effectiveQuality,
        musicInfo: song.onlineMeta ?? {'name': song.title, 'singer': song.artist},
      );
      if (!res.success || res.url == null) {
        throw Exception(res.message);
      }
      httpUrl = res.url;
      if (httpUrl!.contains('.flac')) ext = '.flac';
      if (httpUrl.contains('.mp3')) ext = '.mp3';
    } else if (song.fileUri != null && song.fileUri!.startsWith('http')) {
      httpUrl = song.fileUri;
    }

    final outFile = File('${saveDir.path}${Platform.pathSeparator}$safeBase$ext');

    if (httpUrl != null) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..badCertificateCallback = (_, _, _) => true;
      try {
        final req = await client.getUrl(Uri.parse(httpUrl));
        final resp = await req.close().timeout(const Duration(seconds: 20));
        final total = resp.contentLength;
        final sink = outFile.openWrite();
        int received = 0;
        await for (final chunk in resp) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            task.progress = (received / total).clamp(0.0, 0.99);
          } else {
            task.progress = (task.progress + 0.02).clamp(0.0, 0.95);
          }
          onProgress();
        }
        await sink.close();
      } finally {
        client.close(force: true);
      }
    } else if (song.fileUri != null && song.fileUri!.startsWith('smb://')) {
      LibrarySource? src;
      for (final s in settings.librarySources) {
        if (s.id == song.sourceId) {
          src = s;
          break;
        }
      }
      src ??= settings.librarySources.where((s) => s.type == LibrarySourceType.lanNas).firstOrNull;
      if (src == null) throw Exception('未找到对应的 SMB 曲库源配置');

      final afterScheme = song.fileUri!.substring(6);
      final slashIdx = afterScheme.indexOf('/');
      final smbPath = slashIdx >= 0 ? afterScheme.substring(slashIdx) : '/';
      final conn = await SmbConnect.connectAuth(
        host: src.hostOrPath.trim(),
        username: src.username.trim(),
        password: src.passwordOrToken,
        domain: '',
      ).timeout(const Duration(seconds: 10));
      try {
        final smbFile = await conn.file(smbPath);
        final raf = await conn.open(smbFile, mode: FileMode.read);
        try {
          final total = await raf.length();
          final sink = outFile.openWrite();
          int copied = 0;
          while (copied < total) {
            final toRead = (total - copied) > 65536 ? 65536 : (total - copied);
            final chunk = await raf.read(toRead);
            if (chunk.isEmpty) break;
            sink.add(chunk);
            copied += chunk.length;
            if (total > 0) {
              task.progress = (copied / total).clamp(0.0, 0.99);
              onProgress();
            }
          }
          await sink.close();
        } finally {
          await raf.close();
        }
      } finally {
        await conn.close();
      }
    } else if (song.fileUri != null && await File(song.fileUri!).exists()) {
      await File(song.fileUri!).copy(outFile.path);
    } else {
      throw Exception('该曲目没有可下载的有效音源地址');
    }

    // 勾选了同时下载歌词时，自动匹配并导出同名 .lrc 歌词文件（未播放过的歌曲也会即时跨内置音源拉取歌词）
    final shouldDownloadLyrics = overrideDownloadLyrics ?? settings.download.embedCoverAndLyrics;
    if (shouldDownloadLyrics) {
      List<LyricLine> lyricsToSave = song.lyrics;
      if (!LyricsAdaptService.hasRealTimedLyrics(lyricsToSave)) {
        final fetched = await LyricsAdaptService.fetchLyricsForSong(
          song: song,
          config: settings.lyrics,
        );
        if (fetched != null && LyricsAdaptService.hasRealTimedLyrics(fetched)) {
          lyricsToSave = fetched;
        }
      }
      if (LyricsAdaptService.hasRealTimedLyrics(lyricsToSave)) {
        final lrcBuf = StringBuffer();
        for (final l in lyricsToSave) {
          final m = (l.timestamp.inMinutes).toString().padLeft(2, '0');
          final s = (l.timestamp.inSeconds % 60).toString().padLeft(2, '0');
          final cs = ((l.timestamp.inMilliseconds % 1000) ~/ 10).toString().padLeft(2, '0');
          lrcBuf.writeln('[$m:$s.$cs]${l.text}');
        }
        final lrcFile = File('${saveDir.path}${Platform.pathSeparator}$safeBase.lrc');
        try {
          await lrcFile.writeAsString(lrcBuf.toString());
        } catch (_) {}
      }
    }

    task.progress = 1.0;
    task.status = DownloadStatus.completed;
    onProgress();
    return outFile.path;
  }

  static Future<Directory> _resolveWritableDir(String preferredPath) async {
    try {
      final dir = Directory(preferredPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final probe = File('${dir.path}${Platform.pathSeparator}.xiangyue_probe');
      await probe.writeAsString('ok');
      await probe.delete();
      return dir;
    } catch (_) {
      final extDir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final fallback = Directory('${extDir.path}${Platform.pathSeparator}Downloads');
      if (!await fallback.exists()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  static String _extForSong(SongInfo song, AudioQuality q) {
    final uri = (song.fileUri ?? '').toLowerCase();
    for (final ext in ['.flac', '.wav', '.mp3', '.m4a', '.aac', '.ogg', '.opus', '.dsf', '.ape']) {
      if (uri.endsWith(ext)) return ext;
    }
    return (q == AudioQuality.hiRes || q == AudioQuality.sq) ? '.flac' : '.mp3';
  }
}
