import 'package:material_ui/material_ui.dart';

/// 预构建并缓存的浅色弹窗主题：避免输入法弹出动画期间弹窗每帧重建时反复构造 ThemeData 造成掉帧
final ThemeData kLightDialogTheme = ThemeData.light(useMaterial3: true);
