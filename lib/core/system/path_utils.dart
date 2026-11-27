import 'package:path/path.dart' as p;

/// 路径规范化与比较工具（Windows 路径不区分大小写）。
class PathUtils {
  PathUtils._();

  /// 统一分隔符并去掉末尾多余的反斜杠。
  static String normalize(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    var result = p.normalize(trimmed.replaceAll('/', '\\'));
    while (result.length > 3 && result.endsWith('\\')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  /// 用于比较的小写规范路径。
  static String normalizeForCompare(String value) =>
      normalize(value).toLowerCase();

  static bool equals(String a, String b) =>
      normalizeForCompare(a) == normalizeForCompare(b);

  /// 判断 [value] 是否位于 [prefix] 目录内（含目录本身）。
  static bool isInside(String value, String prefix) {
    final normalized = normalizeForCompare(value);
    final base = normalizeForCompare(prefix);
    return normalized == base || normalized.startsWith('$base\\');
  }

  /// 拆分 PATH 形式的字符串。
  static List<String> splitPath(String value) {
    if (value.trim().isEmpty) return const [];
    return value
        .split(';')
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList();
  }

  /// 去掉地址末尾的斜杠，便于拼接模板。
  static String trimUrl(String value) {
    var result = value.trim();
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }
}
