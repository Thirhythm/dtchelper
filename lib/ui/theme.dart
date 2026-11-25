import 'package:fluent_ui/fluent_ui.dart';

const String _fontFamily = 'Microsoft YaHei';
const List<String> _fontFallback = ['Microsoft YaHei UI', 'Segoe UI'];

Typography _buildTypography(Brightness brightness) {
  final base = Typography.fromBrightness(brightness: brightness);
  TextStyle? apply(TextStyle? style) => style?.apply(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
      );

  return Typography.raw(
    display: apply(base.display),
    titleLarge: apply(base.titleLarge),
    title: apply(base.title),
    subtitle: apply(base.subtitle),
    bodyLarge: apply(base.bodyLarge),
    bodyStrong: apply(base.bodyStrong),
    body: apply(base.body),
    caption: apply(base.caption),
  );
}

FluentThemeData buildAppTheme(Brightness brightness) {
  return FluentThemeData(
    brightness: brightness,
    accentColor: Colors.blue,
    typography: _buildTypography(brightness),
    scaffoldBackgroundColor: brightness == Brightness.dark
        ? const Color(0xFF1B1B1F)
        : const Color(0xFFF6F7FB),
  );
}
