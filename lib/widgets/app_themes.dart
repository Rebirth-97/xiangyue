import 'package:material_ui/material_ui.dart';
import '../services/visual_customization_service_web.dart'
    if (dart.library.io) '../services/visual_customization_service_io.dart';

/// 预构建浅色弹窗主题基准，并自动叠加用户自定义的全局字体
final ThemeData _baseLightDialogTheme = ThemeData.light(useMaterial3: true);

ThemeData get kLightDialogTheme {
  final family = VisualCustomizationService.activeFontFamily.value;
  if (family == null || family.isEmpty) return _baseLightDialogTheme;
  return _baseLightDialogTheme.copyWith(
    textTheme: _baseLightDialogTheme.textTheme.apply(fontFamily: family),
    primaryTextTheme: _baseLightDialogTheme.primaryTextTheme.apply(
      fontFamily: family,
    ),
  );
}

ThemeData buildLightSheetTheme({Color? seedColor}) {
  final family = VisualCustomizationService.activeFontFamily.value;
  return ThemeData(
    brightness: Brightness.light,
    useMaterial3: true,
    fontFamily: family,
    colorScheme: seedColor != null
        ? ColorScheme.fromSeed(
            seedColor: seedColor,
            brightness: Brightness.light,
          )
        : null,
  );
}
