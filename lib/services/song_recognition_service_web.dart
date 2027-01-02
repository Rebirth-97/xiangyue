import 'package:flutter/foundation.dart';
import '../models/song_recognition_models.dart';

export '../models/song_recognition_models.dart';

class SongRecognitionService {
  SongRecognitionService._();
  static final SongRecognitionService instance = SongRecognitionService._();

  final ValueNotifier<SongRecognitionSnapshot> state =
      ValueNotifier<SongRecognitionSnapshot>(
        const SongRecognitionSnapshot(supportsInternalCapture: false),
      );
  final ValueNotifier<List<RecognizedSongItem>> history =
      ValueNotifier<List<RecognizedSongItem>>(const []);

  void Function(RecognizedSongItem item, bool syncProgress)?
      onFloatingPlayRequested;
  void Function(RecognizedSongItem item)? onMatchPopupRequested;

  Future<void> loadHistory() async {}
  Future<void> recordHistoryItem(RecognizedSongItem item) async {}
  Future<void> clearHistory() async {
    history.value = const [];
  }

  Future<Map<String, dynamic>> refreshPermissions() async => const {};
  Future<String?> startRecognition({required String mode}) async =>
      '听歌识曲仅在 Android 端可用';
  Future<void> stopRecognition() async {}
  Future<String?> setFloatingRecognizer({
    required bool enable,
    String mode = 'internal',
  }) async => '悬浮识曲仅在 Android 端可用';
}
