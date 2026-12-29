import 'package:material_ui/material_ui.dart';

/// 通用自定义颜色盘 & HEX 颜色值选择弹窗：
/// - 支持二维 HSV 饱和度/明度色盘拖动选色
/// - 支持全色域色相（Hue）滑条拖动
/// - 支持直接输入/粘贴 #RRGGBB 十六进制颜色值，并与色盘双向同步
class XiangYueColorPickerDialog extends StatefulWidget {
  const XiangYueColorPickerDialog({
    super.key,
    required this.title,
    required this.initialColor,
  });

  final String title;
  final int initialColor;

  static Future<int?> show(
    BuildContext context, {
    required String title,
    required int initialColor,
  }) {
    return showDialog<int>(
      context: context,
      builder: (_) => XiangYueColorPickerDialog(
        title: title,
        initialColor: initialColor,
      ),
    );
  }

  /// 将 32-bit ARGB 整型格式化为 `#RRGGBB` 大写字符串
  static String formatHex(int argb) {
    final rgb = argb & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  /// 解析用户输入的 HEX 字符串（支持 `#RRGGBB`、`RRGGBB`、`#AARRGGBB`），无效返回 null
  static int? parseHex(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^#'), '');
    if (cleaned.length == 6 && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(cleaned)) {
      return 0xFF000000 | int.parse(cleaned, radix: 16);
    }
    if (cleaned.length == 8 && RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(cleaned)) {
      return int.parse(cleaned, radix: 16) | 0xFF000000;
    }
    return null;
  }

  @override
  State<XiangYueColorPickerDialog> createState() =>
      _XiangYueColorPickerDialogState();
}

class _XiangYueColorPickerDialogState extends State<XiangYueColorPickerDialog> {
  static const Color _inkPrimary = Color(0xFF162A40);
  static const Color _inkSecondary = Color(0xFF5D748B);
  static const Color _accentGreen = Color(0xFF00C83C);

  late HSVColor _hsv;
  late TextEditingController _hexCtrl;
  bool _hexInvalid = false;

  @override
  void initState() {
    super.initState();
    final safeArgb = widget.initialColor | 0xFF000000;
    _hsv = HSVColor.fromColor(Color(safeArgb));
    _hexCtrl = TextEditingController(
      text: XiangYueColorPickerDialog.formatHex(safeArgb),
    );
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  int get _currentArgb => _hsv.toColor().toARGB32() | 0xFF000000;

  void _updateFromHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _hexInvalid = false;
      final hex = XiangYueColorPickerDialog.formatHex(_currentArgb);
      if (_hexCtrl.text.toUpperCase() != hex) {
        _hexCtrl.value = TextEditingValue(
          text: hex,
          selection: TextSelection.collapsed(offset: hex.length),
        );
      }
    });
  }

  void _handleHexChanged(String text) {
    final parsed = XiangYueColorPickerDialog.parseHex(text);
    if (parsed != null) {
      setState(() {
        _hsv = HSVColor.fromColor(Color(parsed));
        _hexInvalid = false;
      });
    } else {
      setState(() => _hexInvalid = true);
    }
  }

  void _updateSvFromOffset(Offset localPos, Size boxSize) {
    final s = (localPos.dx / boxSize.width).clamp(0.0, 1.0);
    final v = (1.0 - localPos.dy / boxSize.height).clamp(0.0, 1.0);
    _updateFromHsv(_hsv.withSaturation(s).withValue(v));
  }

  void _updateHueFromOffset(Offset localPos, double width) {
    final h = ((localPos.dx / width).clamp(0.0, 1.0)) * 360.0;
    _updateFromHsv(_hsv.withHue(h == 360.0 ? 359.9 : h));
  }

  @override
  Widget build(BuildContext context) {
    final currentColor = Color(_currentArgb);
    final r = (currentColor.r * 255).round();
    final g = (currentColor.g * 255).round();
    final b = (currentColor.b * 255).round();

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      title: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: currentColor,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFCBD9E6), width: 1.5),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _inkPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 300,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. 二维饱和度/明度色盘
              LayoutBuilder(
                builder: (context, constraints) {
                  final boxSize = Size(constraints.maxWidth, 168);
                  return GestureDetector(
                    key: const ValueKey('color_picker_sv_panel'),
                    onPanDown: (d) =>
                        _updateSvFromOffset(d.localPosition, boxSize),
                    onPanUpdate: (d) =>
                        _updateSvFromOffset(d.localPosition, boxSize),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: boxSize.width,
                        height: boxSize.height,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.white,
                                    HSVColor.fromAHSV(
                                      1.0,
                                      _hsv.hue,
                                      1.0,
                                      1.0,
                                    ).toColor(),
                                  ],
                                ),
                              ),
                            ),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.transparent, Colors.black],
                                ),
                              ),
                            ),
                            Positioned(
                              left: (_hsv.saturation * boxSize.width - 9).clamp(
                                0.0,
                                boxSize.width - 18,
                              ),
                              top: ((1.0 - _hsv.value) * boxSize.height - 9)
                                  .clamp(0.0, boxSize.height - 18),
                              child: Container(
                                width: 18,
                                height: 18,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: currentColor,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.5,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x66000000),
                                      blurRadius: 4,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),

              // 2. 全色域色相条 (Hue)
              LayoutBuilder(
                builder: (context, constraints) {
                  final barWidth = constraints.maxWidth;
                  return GestureDetector(
                    key: const ValueKey('color_picker_hue_bar'),
                    onPanDown: (d) =>
                        _updateHueFromOffset(d.localPosition, barWidth),
                    onPanUpdate: (d) =>
                        _updateHueFromOffset(d.localPosition, barWidth),
                    child: SizedBox(
                      height: 24,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 14,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              gradient: const LinearGradient(
                                colors: [
                                  Color(0xFFFF0000),
                                  Color(0xFFFFFF00),
                                  Color(0xFF00FF00),
                                  Color(0xFF00FFFF),
                                  Color(0xFF0000FF),
                                  Color(0xFFFF00FF),
                                  Color(0xFFFF0000),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: ((_hsv.hue / 360.0) * barWidth - 10).clamp(
                              0.0,
                              barWidth - 20,
                            ),
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: HSVColor.fromAHSV(
                                  1.0,
                                  _hsv.hue,
                                  1.0,
                                  1.0,
                                ).toColor(),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.5,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x55000000),
                                    blurRadius: 4,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),

              // 3. HEX 自定义颜色值输入与 RGB 实时读数
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: currentColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFCBD9E6),
                        width: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('color_picker_hex_input'),
                      controller: _hexCtrl,
                      onChanged: _handleHexChanged,
                      style: const TextStyle(
                        color: _inkPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: '自定义颜色值 (HEX)',
                        labelStyle: const TextStyle(
                          color: _inkSecondary,
                          fontSize: 12,
                        ),
                        hintText: '#3BF58A',
                        errorText: _hexInvalid ? '请输入 6 位十六进制色值' : null,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'RGB($r, $g, $b) · 可拖动上方色盘或直接输入十六进制色值',
                style: const TextStyle(color: _inkSecondary, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消', style: TextStyle(color: _inkSecondary)),
        ),
        FilledButton(
          key: const ValueKey('color_picker_confirm_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: _accentGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: _hexInvalid
              ? null
              : () => Navigator.of(context).pop(_currentArgb),
          child: const Text('应用颜色'),
        ),
      ],
    );
  }
}
