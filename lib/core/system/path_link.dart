import 'dart:io';

import 'process_runner.dart';

/// Windows 目录联接（junction）操作，用于固定 current 入口。
class PathLink {
  PathLink._();

  static Future<void> createJunction(String linkPath, String targetPath) async {
    await Directory(linkPath).parent.create(recursive: true);
    final result = await ProcessRunner.powershell(
      'New-Item -ItemType Junction -Path ${ProcessRunner.psQuote(linkPath)} '
      '-Target ${ProcessRunner.psQuote(targetPath)} | Out-Null',
      timeout: const Duration(seconds: 30),
    );
    if (!result.ok) {
      throw Exception(
        '创建版本链接失败：${result.combined.isEmpty ? '退出码 ${result.exitCode}' : result.combined}',
      );
    }
  }

  /// 移除目录链接；若目标是普通目录则递归删除。
  static Future<void> remove(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;

    final quoted = ProcessRunner.psQuote(path);
    final result = await ProcessRunner.powershell(
      'if (Test-Path -LiteralPath $quoted) { '
      'try { Remove-Item -LiteralPath $quoted -Force -ErrorAction Stop } '
      'catch { Remove-Item -LiteralPath $quoted -Recurse -Force } }',
      timeout: const Duration(seconds: 30),
    );
    if (!result.ok) {
      throw Exception(
        '移除旧安装目录失败：${result.combined.isEmpty ? '退出码 ${result.exitCode}' : result.combined}',
      );
    }
  }
}
