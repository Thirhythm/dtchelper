import 'package:yaml/yaml.dart';

/// YAML 值读取工具：集中处理类型转换，并兼容单值与列表两种写法。
class YamlValue {
  YamlValue._();

  /// 转为普通键值映射；不是映射时返回 null。
  static Map<String, Object?>? asMap(Object? value) {
    if (value is YamlMap) {
      return {
        for (final entry in value.entries) '${entry.key}': plain(entry.value),
      };
    }
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': plain(entry.value),
      };
    }
    return null;
  }

  /// 递归去除 YAML 特有的集合类型。
  static Object? plain(Object? value) {
    if (value is YamlMap || value is Map) return asMap(value);
    if (value is YamlList || value is List) {
      return [for (final item in value as Iterable) plain(item)];
    }
    return value;
  }

  /// 将单个值视为列表，便于统一处理 `x: 1` 与 `x: [1, 2]`。
  static List<Object?> asList(Object? value) {
    if (value == null) return const [];
    if (value is List) return value;
    return [value];
  }

  static String? text(Object? value) {
    if (value == null) return null;
    if (value is String) return value.trim();
    return '$value'.trim();
  }

  /// 字符串列表；标量视为单元素列表，自动跳过空值。
  static List<String> stringList(Object? value) {
    final result = <String>[];
    for (final item in asList(value)) {
      final textValue = text(item);
      if (textValue != null && textValue.isNotEmpty) result.add(textValue);
    }
    return result;
  }

  static Map<String, String> stringMap(
    Object? value, {
    void Function(String key)? onInvalid,
  }) {
    final result = <String, String>{};
    final map = asMap(value);
    if (map == null) return result;
    map.forEach((key, item) {
      final textValue = text(item);
      if (key.trim().isEmpty || textValue == null) {
        onInvalid?.call(key);
        return;
      }
      result[key] = textValue;
    });
    return result;
  }

  static bool? boolValue(Object? value) {
    if (value is bool) return value;
    final lower = text(value)?.toLowerCase();
    if (lower == 'true') return true;
    if (lower == 'false') return false;
    return null;
  }

  static int? intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(text(value) ?? '');
  }
}
