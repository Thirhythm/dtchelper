import 'dart:io';

import 'package:flutter/services.dart';

import '../models/tool_definition.dart';
import '../system/data_paths.dart';
import 'tool_config_parser.dart';

/// 单个工具链配置文件的加载问题。
class ToolConfigIssue {
  const ToolConfigIssue(this.file, this.message);

  final String file;
  final String message;

  @override
  String toString() => '$file：$message';
}

/// 配置加载结果。
class ToolConfigLoadResult {
  const ToolConfigLoadResult({required this.toolCount, required this.issues});

  final int toolCount;
  final List<ToolConfigIssue> issues;

  bool get hasIssues => issues.isNotEmpty;
}

/// 工具链注册表：内置资源 + 用户目录覆盖。
class ToolRegistry {
  ToolRegistry._();

  static const String builtinDir = 'assets/toolchains';

  static List<ToolDefinition> _tools = const [];
  static Map<String, ToolDefinition> _byId = const {};
  static List<ToolConfigIssue> _issues = const [];
  static bool _loaded = false;

  static List<ToolDefinition> get tools => _tools;

  static List<ToolConfigIssue> get issues => _issues;

  static bool get loaded => _loaded;

  static Future<ToolConfigLoadResult> load() async {
    final issues = <ToolConfigIssue>[];
    final byId = <String, ToolDefinition>{};
    final order = <String>[];

    void put(ToolDefinition tool) {
      if (!byId.containsKey(tool.id)) order.add(tool.id);
      byId[tool.id] = tool;
    }

    var builtinAssets = <String>[];
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      builtinAssets = manifest
          .listAssets()
          .where(
            (asset) =>
                asset.startsWith('$builtinDir/') &&
                (asset.endsWith('.yaml') || asset.endsWith('.yml')),
          )
          .toList()
        ..sort();
    } catch (error) {
      issues.add(ToolConfigIssue(builtinDir, '读取内置配置清单失败：$error'));
    }

    final builtinTools = <ToolDefinition>[];
    for (final asset in builtinAssets) {
      try {
        final content = await rootBundle.loadString(asset);
        builtinTools.add(ToolConfigParser.parse(content, source: asset));
      } catch (error) {
        issues.add(ToolConfigIssue(asset, '$error'));
      }
    }
    builtinTools.sort((a, b) {
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
    });
    for (final tool in builtinTools) {
      put(tool);
    }

    final userFiles = <File>[];
    try {
      final directory = Directory(DataPaths.toolConfigsDir);
      if (await directory.exists()) {
        await for (final entity in directory.list()) {
          if (entity is! File) continue;
          final lower = entity.path.toLowerCase();
          if (!lower.endsWith('.yaml') && !lower.endsWith('.yml')) continue;
          userFiles.add(entity);
        }
        userFiles.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      }
    } catch (error) {
      issues.add(ToolConfigIssue(DataPaths.toolConfigsDir, '读取用户配置失败：$error'));
    }

    for (final file in userFiles) {
      try {
        final content = await file.readAsString();
        put(ToolConfigParser.parse(content, source: file.path));
      } catch (error) {
        issues.add(ToolConfigIssue(file.path, '$error'));
      }
    }

    _tools = List.unmodifiable([for (final id in order) byId[id]!]);
    _byId = Map.unmodifiable(byId);
    _issues = List.unmodifiable(issues);
    _loaded = true;
    return ToolConfigLoadResult(toolCount: _tools.length, issues: _issues);
  }

  static ToolDefinition? byId(String id) => _byId[id];
}
