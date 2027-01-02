import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiangyue_music/models/player_settings.dart';
import 'package:xiangyue_music/services/library_scanner_io.dart';

void main() {
  group('本地曲库扫描数量上限回归校验', () {
    test('单次扫描曲目上限已大幅放宽（远超旧版 500 / 800 限制）', () {
      expect(LibraryScannerService.maxSongsPerScan, greaterThanOrEqualTo(20000));
    });

    test('本地目录包含超过 800 首音频文件时全部扫描返回，不再被截断', () async {
      final tempDir = await Directory.systemTemp.createTemp('xiangyue_local_950_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      const totalFiles = 950;
      for (int i = 1; i <= totalFiles; i++) {
        final f = File(
          '${tempDir.path}${Platform.pathSeparator}歌手$i - 曲目$i.mp3',
        );
        await f.writeAsBytes(const <int>[0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
      }

      final source = LibrarySource(
        id: 'src_local_test_950',
        name: '本地大曲库测试',
        type: LibrarySourceType.localPath,
        hostOrPath: tempDir.path,
        protocol: 'LOCAL',
        scanSubfolders: true,
        ignoreShortAudio: false,
      );

      final result = await LibraryScannerService.scanSource(source);
      expect(result.success, isTrue);
      expect(result.songs.length, totalFiles);
    });
  });
}
