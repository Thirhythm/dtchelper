import 'dart:io';

import '../detection/tool_detector.dart';
import '../models/tool_definition.dart';
import '../system/environment_service.dart';
import '../system/process_runner.dart';
import '../tasks/task.dart';

/// 调用工具自身命令行安装编辑器扩展，并写入显示语言配置。
class ExtensionInstaller {
  const ExtensionInstaller({required this.environment});

  final EnvironmentService environment;

  /// 单个扩展失败只记录警告，不中断整体安装流程。
  Future<void> install(
    ToolDefinition tool,
    List<String> extensionIds,
    TaskContext context,
  ) async {
    if (extensionIds.isEmpty) return;

    final info = await const ToolDetector().detect(tool);
    final executable = info.executablePath;
    if (executable == null || !File(executable).existsSync()) {
      context.warning('未找到 ${tool.name} 可执行文件，跳过扩展安装');
      return;
    }

    final env = await environment.buildEnvironment();
    final options = {
      for (final extension in tool.extensions) extension.id: extension,
    };
    final template = tool.extensionArgs.isEmpty
        ? const ['--install-extension', '{{id}}', '--force']
        : tool.extensionArgs;
    final lower = executable.toLowerCase();
    final runInShell = lower.endsWith('.bat') || lower.endsWith('.cmd');

    for (final id in extensionIds) {
      context.checkCanceled();
      context.progress(0.96, '安装扩展 $id');
      try {
        final result = await ProcessRunner.run(
          executable,
          [for (final arg in template) renderTemplate(arg, {'id': id})],
          environment: env,
          timeout: const Duration(minutes: 10),
          runInShell: runInShell,
        );
        if (!result.ok) {
          context.warning('扩展 $id 安装失败，退出码 ${result.exitCode}');
          continue;
        }
        context.success('已安装扩展 $id');
        final locale = options[id]?.locale;
        if (locale != null && locale.isNotEmpty) {
          await _applyLocale(tool, locale, context);
        }
      } catch (error) {
        if (context.isCanceled) rethrow;
        context.warning('扩展 $id 安装失败：$error');
      }
    }
  }

  /// 将显示语言写入工具的配置文件（如 VS Code 的 argv.json）。
  Future<void> _applyLocale(
    ToolDefinition tool,
    String locale,
    TaskContext context,
  ) async {
    final spec = tool.localeFile;
    if (spec == null || spec.trim().isEmpty) return;

    final file = File(expandEnvironment(spec.trim()));
    final localePattern = RegExp(r'"locale"\s*:\s*"[^"]*"');
    try {
      await file.parent.create(recursive: true);
      var content = await file.exists() ? await file.readAsString() : '';
      if (content.trim().isEmpty) content = '{}\n';

      final lines = content.split('\n');
      var replaced = false;
      for (var index = 0; index < lines.length; index++) {
        final line = lines[index];
        if (line.trimLeft().startsWith('//')) continue;
        if (localePattern.hasMatch(line)) {
          lines[index] = line.replaceFirst(localePattern, '"locale": "$locale"');
          replaced = true;
        }
      }

      if (replaced) {
        content = lines.join('\n');
      } else {
        final close = content.lastIndexOf('}');
        final entry = '"locale": "$locale"';
        if (close < 0) {
          content = '{\n  $entry\n}\n';
        } else {
          final head = content.substring(0, close).trimRight();
          final separator = head.isEmpty || head.endsWith('{') ? '' : ',';
          content = '$head$separator\n  $entry\n${content.substring(close)}';
        }
      }

      await file.writeAsString(content);
      context.success('已设置显示语言：$locale');
    } catch (error) {
      context.warning('设置显示语言失败：$error');
    }
  }
}
