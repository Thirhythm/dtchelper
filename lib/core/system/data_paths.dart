import 'dart:io';

import 'package:path/path.dart' as p;

/// 应用数据目录约定。
class DataPaths {
  DataPaths._();

  static String get appData {
    final value = Platform.environment['APPDATA'];
    if (value != null && value.isNotEmpty) return value;
    return p.join(Directory.current.path, '.dtcHelperData');
  }

  static String get localAppData {
    final value = Platform.environment['LOCALAPPDATA'];
    if (value != null && value.isNotEmpty) return value;
    return p.join(Directory.current.path, '.dtcHelperLocal');
  }

  static String get root => p.join(appData, 'dtcHelper');
  static String get settingsFile => p.join(root, 'settings.json');
  static String get flowsDir => p.join(root, 'flows');
  static String get downloadsDir => p.join(root, 'downloads');
  static String get logsDir => p.join(root, 'logs');

  /// 用户自定义/覆盖的工具链 YAML 配置目录。
  static String get toolConfigsDir => p.join(root, 'toolchains');

  /// 用户级便携安装目录（LocalAppData，避免漫游同步大文件）。
  static String get toolchainsDir => p.join(localAppData, 'dtcHelper', 'toolchains');
  static String get tempDir => p.join(localAppData, 'dtcHelper', 'temp');

  static Future<void> ensure() async {
    for (final dir in [root, flowsDir, downloadsDir, logsDir, toolConfigsDir, toolchainsDir, tempDir]) {
      await Directory(dir).create(recursive: true);
    }
  }

  /// 下载缓存目录当前占用的字节数。
  static Future<int> downloadsCacheSize() async {
    final dir = Directory(downloadsDir);
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          total += await entity.length();
        } catch (_) {}
      }
    } catch (_) {}
    return total;
  }

  /// 清空下载缓存目录（保留目录本身，跳过被占用的文件）。
  static Future<void> clearDownloadsCache() async {
    final dir = Directory(downloadsDir);
    if (!await dir.exists()) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 受管安装的版本目录。
  static String toolVersionDir(String toolId, String version) =>
      p.join(toolchainsDir, toolId, version);

  static String toolCurrentFile(String toolId) => p.join(toolchainsDir, toolId, 'current.txt');

  static String toolCurrentDir(String toolId) => p.join(toolchainsDir, toolId, 'current');
}
