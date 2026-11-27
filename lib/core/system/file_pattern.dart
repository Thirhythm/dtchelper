import 'dart:io';

import 'package:path/path.dart' as p;

/// 展开包含 `*` 的文件路径模式，返回实际存在的路径。
///
/// 通配符仅用于路径中的文件名或目录名片段，如
/// `C:\tools\godot\current\Godot_v*_win64.exe`。不含通配符时仅在文件存在时返回。
List<String> expandFilePattern(String pattern) {
  if (!pattern.contains('*')) {
    return File(pattern).existsSync() ? [pattern] : const [];
  }

  final parts = pattern.split(p.separator);
  final results = <String>[];

  void walk(int index, String current) {
    if (index >= parts.length) {
      if (File(current).existsSync()) results.add(current);
      return;
    }
    final part = parts[index];
    if (part.contains('*')) {
      final dir = Directory(index == 0 ? part : current);
      if (!dir.existsSync()) return;
      final regex = RegExp(
        '^${RegExp.escape(part).replaceAll(r'\*', '.*')}\$',
        caseSensitive: false,
      );
      for (final entity in dir.listSync()) {
        final name = p.basename(entity.path);
        if (regex.hasMatch(name)) {
          walk(index + 1, index == 0 ? entity.path : p.join(current, name));
        }
      }
      return;
    }
    final next = index == 0
        ? part
        : (part.isEmpty ? current : p.join(current, part));
    walk(index + 1, next);
  }

  walk(0, '');
  return results;
}
