import '../models/mock_music_data.dart';
import '../models/player_settings.dart';

class LyricsAdaptService {
  LyricsAdaptService._();

  static bool hasRealTimedLyrics(List<LyricLine> lyrics) => lyrics.length >= 4;

  static List<LyricLine> parseLrc(String lrcText, {String? translationLrc}) =>
      const [];

  static Future<List<LyricLine>?> fetchLyricsForSong({
    required SongInfo song,
    required LyricsAdaptConfig config,
  }) async => null;
}
