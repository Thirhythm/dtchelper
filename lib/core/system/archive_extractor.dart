import 'dart:io';

import 'package:path/path.dart' as p;

import 'process_runner.dart';

/// 压缩包解压（优先使用 Windows 自带 tar，失败时回退到 Expand-Archive）。
class ArchiveExtractor {
  const ArchiveExtractor();

  Future<String> extract(File archive, Directory destination) async {
    await destination.create(recursive: true);

    final tar = await ProcessRunner.run(
      'tar.exe',
      ['-xf', archive.path, '-C', destination.path],
      timeout: const Duration(minutes: 20),
    );
    if (!tar.ok) {
      final ps = await ProcessRunner.powershell(
        'Expand-Archive -LiteralPath ${ProcessRunner.psQuote(archive.path)} '
        '-DestinationPath ${ProcessRunner.psQuote(destination.path)} -Force',
        timeout: const Duration(minutes: 30),
      );
      if (!ps.ok) {
        throw Exception('解压失败：${ps.combined.isEmpty ? tar.combined : ps.combined}');
      }
    }

    final entries = destination.listSync();
    if (entries.length == 1 && entries.first is Directory) {
      return entries.first.path;
    }
    return destination.path;
  }

  /// 拷贝目录内容（用于将解压结果整理到版本目录）。
  Future<void> moveDirectoryContents(Directory source, Directory destination) async {
    await destination.create(recursive: true);
    await for (final entity in source.list()) {
      final target = p.join(destination.path, p.basename(entity.path));
      if (entity is Directory) {
        await entity.rename(target);
      } else if (entity is File) {
        await entity.copy(target);
        await entity.delete();
      }
    }
  }
}
