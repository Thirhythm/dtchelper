import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/mirror.dart';
import '../models/tool_definition.dart';
import '../system/archive_extractor.dart';
import '../system/data_paths.dart';
import '../system/download_client.dart';
import '../system/format.dart';
import '../system/path_utils.dart';
import '../tasks/task.dart';

/// 下载并安装工具的可选附加组件（如 Godot 导出模板）。
class AddonInstaller {
  const AddonInstaller({required this.downloads, required this.extractor});

  final DownloadClient downloads;
  final ArchiveExtractor extractor;

  Future<void> install({
    required ToolDefinition tool,
    required MirrorOption mirror,
    required String version,
    required String installDir,
    required Set<String> selectedIds,
    required TaskContext context,
  }) async {
    final selected = [
      for (final addon in tool.addons)
        if (selectedIds.contains(addon.id)) addon,
    ];
    if (selected.isEmpty) return;

    final variables = <String, String>{
      ...tool.builtinVariables,
      'mirror': PathUtils.trimUrl(mirror.baseUrl),
      'installDir': installDir,
      ...tool.versionVariables(version),
    };

    for (var index = 0; index < selected.length; index++) {
      final addon = selected[index];
      context.checkCanceled();
      final base = 0.9 + 0.04 * index / selected.length;
      final end = 0.9 + 0.04 * (index + 1) / selected.length;
      final addonVariables = {...variables};
      final fileNameTemplate = addon.fileName;
      final fileName =
          fileNameTemplate != null && fileNameTemplate.isNotEmpty
              ? renderTemplate(fileNameTemplate, addonVariables)
              : null;
      if (fileName != null) addonVariables['fileName'] = fileName;
      final url = renderTemplate(addon.url, addonVariables);
      final archive = File(
        p.join(
          DataPaths.downloadsDir,
          fileName ?? p.basename(Uri.parse(url).path),
        ),
      );

      try {
        context.progress(base, '下载 ${addon.name}');
        context.log('${addon.name} 下载地址：$url');
        await downloads.download(
          url,
          archive,
          isCanceled: () => context.isCanceled,
          onProgress: (received, total) {
            if (total != null && total > 0) {
              context.progress(
                base + (end - base) * (received / total),
                '${addon.name} ${formatBytes(received)} / ${formatBytes(total)}',
              );
            } else {
              context.progress(base, '${addon.name} ${formatBytes(received)}');
            }
          },
        );
        context.success('下载完成：${archive.path}');
        context.checkCanceled();

        final staging = Directory(
          p.join(
            DataPaths.tempDir,
            '${tool.id}_${addon.id}_${DateTime.now().millisecondsSinceEpoch}',
          ),
        );
        try {
          final root = await extractor.extract(archive, staging);
          final stripRoot = addon.stripRoot;
          final source = stripRoot == null || stripRoot.trim().isEmpty
              ? root
              : p.join(root, stripRoot.trim());
          final sourceDir = Directory(source);
          if (!await sourceDir.exists()) {
            throw Exception('${addon.name} 解压目录不存在：$source');
          }
          final target = Directory(
            expandEnvironment(renderTemplate(addon.target, variables)),
          );
          context.log('安装 ${addon.name} 到 ${target.path}');
          await _copyDirectory(sourceDir, target);
          context.success('已安装 ${addon.name}：${target.path}');
        } finally {
          try {
            if (await staging.exists()) await staging.delete(recursive: true);
          } catch (_) {}
        }
      } catch (error) {
        if (context.isCanceled) rethrow;
        context.warning('${addon.name} 安装失败：$error');
      }
    }
  }

  Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list()) {
      final path = p.join(target.path, p.basename(entity.path));
      if (entity is Directory) {
        await _copyDirectory(entity, Directory(path));
      } else if (entity is File) {
        await entity.copy(path);
      }
    }
  }
}
