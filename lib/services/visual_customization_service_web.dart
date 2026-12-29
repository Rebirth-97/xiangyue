import 'package:material_ui/material_ui.dart';

class LocalVisualFileEntry {
  const LocalVisualFileEntry({
    required this.name,
    required this.path,
    required this.sizeBytes,
  });

  final String name;
  final String path;
  final int sizeBytes;
}

class VisualCustomizationService {
  VisualCustomizationService._();

  static final ValueNotifier<String?> activeFontFamily = ValueNotifier<String?>(
    null,
  );

  static const List<String> supportedFontExtensions = <String>[
    '.ttf',
    '.otf',
    '.ttc',
  ];

  static const List<String> supportedImageExtensions = <String>[
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.bmp',
  ];

  static bool isFontFileName(String name) =>
      name.toLowerCase().endsWith('.ttf') ||
      name.toLowerCase().endsWith('.otf') ||
      name.toLowerCase().endsWith('.ttc');

  static bool isImageFileName(String name) =>
      name.toLowerCase().endsWith('.jpg') ||
      name.toLowerCase().endsWith('.jpeg') ||
      name.toLowerCase().endsWith('.png') ||
      name.toLowerCase().endsWith('.webp');

  static Future<bool> moveAppTaskToBack() async => false;

  static Future<({
    bool ok,
    bool cancelled,
    String? fileName,
    String? savedPath,
    String? error,
  })> pickVisualAssetWithSystemPicker({required String kind}) async => (
    ok: false,
    cancelled: true,
    fileName: null,
    savedPath: null,
    error: null,
  );

  static Future<List<LocalVisualFileEntry>> listFilesInDirectory(
    String dirPath, {
    required bool fontsOnly,
  }) async => const <LocalVisualFileEntry>[];

  static Future<({bool ok, String? family, String message})>
  applyGlobalFontFromFile(String? rawPath) async {
    activeFontFamily.value = null;
    return (ok: true, family: null, message: 'Web 默认字体');
  }
}
