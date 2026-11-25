import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/flow/flow_config.dart';
import '../core/system/data_paths.dart';
import 'app_providers.dart';
import 'task_queue_provider.dart';

/// 流程文件的加载、导入、删除与运行。
class FlowsNotifier extends Notifier<List<FlowConfig>> {
  @override
  List<FlowConfig> build() => _builtinFlows();

  Future<void> load() async {
    final flows = _builtinFlows();

    try {
      final dir = Directory(DataPaths.flowsDir);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final files = await dir
          .list()
          .where((entity) =>
              entity is File &&
              (entity.path.toLowerCase().endsWith('.yaml') ||
                  entity.path.toLowerCase().endsWith('.yml')))
          .cast<File>()
          .toList();
      files.sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
      for (final file in files) {
        try {
          final content = await file.readAsString();
          flows.add(FlowParser.parse(
            content,
            id: file.path,
            filePath: file.path,
          ));
        } catch (error) {
          flows.add(FlowConfig(
            id: file.path,
            name: p.basename(file.path),
            filePath: file.path,
            issues: [FlowIssue('读取失败：$error')],
          ));
        }
      }
    } catch (_) {
      // 读取目录失败时保留内置示例
    }

    state = List.unmodifiable(flows);
  }

  Future<FlowConfig> importFile(String sourcePath) async {
    final content = await File(sourcePath).readAsString();
    final parsed = FlowParser.parse(content, id: sourcePath, filePath: sourcePath);
    if (parsed.hasErrors) {
      final messages = parsed.issues.where((issue) => issue.isError).map((issue) => issue.message).join('\n');
      throw FormatException('流程文件校验失败：\n$messages');
    }

    await Directory(DataPaths.flowsDir).create(recursive: true);
    final target = _uniqueTarget(parsed.name);
    await File(sourcePath).copy(target);
    await load();
    return state.firstWhere(
      (flow) => flow.filePath == target,
      orElse: () => parsed,
    );
  }

  Future<void> delete(FlowConfig flow) async {
    final path = flow.filePath;
    if (path == null) return;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
    await load();
  }

  Future<void> openDirectory() async {
    await Directory(DataPaths.flowsDir).create(recursive: true);
    await ref.read(openDirectoryProvider)(DataPaths.flowsDir);
  }

  void run(FlowConfig flow) {
    ref.read(taskQueueProvider.notifier).enqueue(
      title: '流程：${flow.name}',
      meta: {'flowId': flow.id},
      action: (context) => ref.read(flowEngineProvider).run(flow, context),
    );
  }

  String _uniqueTarget(String name) {
    final safe = name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')
        .replaceAll(RegExp(r'\s+'), '-')
        .trim();
    final base = safe.isEmpty ? 'flow' : safe;
    var candidate = p.join(DataPaths.flowsDir, '$base.yaml');
    var index = 1;
    while (File(candidate).existsSync()) {
      candidate = p.join(DataPaths.flowsDir, '${base}_$index.yaml');
      index++;
    }
    return candidate;
  }

  List<FlowConfig> _builtinFlows() {
    const samples = <String, String>{
      'builtin:npm-mirror': r'''
schema: 1
name: npm 镜像配置（示例）
description: 将 NPM_CONFIG_REGISTRY 指向 npmmirror，并验证 npm 当前源。
variables:
  npmRegistry: https://registry.npmmirror.com
steps:
  - name: 写入镜像环境变量
    type: env
    key: NPM_CONFIG_REGISTRY
    value: ${npmRegistry}
    scope: user
  - name: 验证 npm 源
    type: run
    command: npm
    args: [config, get, registry]
    allowFailure: true
''',
      'builtin:vscode-language-pack': r'''
schema: 1
name: VS Code 中文语言包（示例）
description: 使用 code 命令行安装中文语言包扩展。
steps:
  - name: 安装中文语言包
    type: run
    command: code
    args: [--install-extension, ms-ceintl.vscode-language-pack-zh-hans, --force]
    allowFailure: true
    timeout: 300
''',
      'builtin:node-portable': r'''
schema: 1
name: Node.js 便携安装（示例）
description: 演示下载、解压、PATH 与验证的完整流程（安装到演示目录，不影响受管安装）。
variables:
  version: "22.18.0"
  mirror: https://npmmirror.com/mirrors/node
  installDir: ${TOOLCHAINS}/flow-node
steps:
  - name: 下载 Node.js 压缩包
    type: download
    url: ${mirror}/v${version}/node-v${version}-win-x64.zip
    dest: ${TEMP}/node-v${version}.zip
  - name: 解压到演示目录
    type: extract
    archive: ${TEMP}/node-v${version}.zip
    dest: ${installDir}
  - name: 加入用户 PATH
    type: path
    action: add
    path: ${installDir}/node-v${version}-win-x64
    scope: user
  - name: 验证 node 版本
    type: run
    command: node
    args: [--version]
''',
    };

    return samples.entries
        .map((entry) => FlowParser.parse(entry.value, id: entry.key, builtin: true))
        .toList();
  }
}

final flowsProvider = NotifierProvider<FlowsNotifier, List<FlowConfig>>(FlowsNotifier.new);
