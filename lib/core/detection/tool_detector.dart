import 'dart:io';

import 'package:path/path.dart' as p;

import '../installer/version_resolver.dart';
import '../models/tool_definition.dart';
import '../models/toolchain_info.dart';
import '../registry/tool_registry.dart';
import '../system/data_paths.dart';
import '../system/process_runner.dart';

/// 检测本机工具链：受管目录 → 常见安装目录 → PATH。
class ToolDetector {
  const ToolDetector();

  Future<List<ToolchainInfo>> detectAll() async {
    final results = await Future.wait(ToolRegistry.tools.map(detect));
    return results;
  }

  Future<ToolchainInfo> detect(ToolDefinition tool) async {
    final candidates = <String>[];
    final managed = _managedExecutable(tool);
    if (managed != null) candidates.add(managed);
    for (final known in tool.knownPaths) {
      candidates.addAll(_expandPattern(_expandEnv(known)));
    }
    candidates.addAll(await _whereCandidates(tool));

    final seen = <String>{};
    String? firstError;
    for (final candidate in candidates) {
      final normalized = p.normalize(candidate);
      if (!seen.add(normalized.toLowerCase())) continue;
      final file = File(normalized);
      if (!file.existsSync()) continue;

      final output = await ProcessRunner.run(
        normalized,
        tool.versionArgs,
        timeout: const Duration(seconds: 8),
        runInShell: normalized.toLowerCase().endsWith('.cmd') || normalized.toLowerCase().endsWith('.bat'),
      );
      final version = _parseVersion(tool, output.combined);
      if (version == null || version.isEmpty) {
        firstError ??= '无法读取版本输出';
        continue;
      }

      final outdated = _isOutdated(tool, version);
      return ToolchainInfo(
        definition: tool,
        state: outdated ? ToolchainState.outdated : ToolchainState.installed,
        version: version,
        executablePath: normalized,
        source: _sourceLabel(normalized),
        message: outdated ? '可升级到 ${tool.fallbackVersion}' : null,
      );
    }

    return ToolchainInfo(
      definition: tool,
      state: ToolchainState.missing,
      message: firstError ?? '未检测到安装',
    );
  }

  String? _managedExecutable(ToolDefinition tool) {
    final programFiles =
        Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
    final currentDirs = [
      DataPaths.toolCurrentDir(tool.id),
      p.join(programFiles, 'dtcHelper', 'toolchains', tool.id, 'current'),
    ];
    for (final dir in currentDirs) {
      final executable = p.join(dir, tool.managedBinRelative, tool.executable);
      if (File(executable).existsSync()) return executable;
    }
    return null;
  }

  /// 受管安装的版本号（current.txt），用于 UI 展示。
  static String? managedVersion(String toolId) {
    final file = File(DataPaths.toolCurrentFile(toolId));
    if (!file.existsSync()) return null;
    final value = file.readAsStringSync().trim();
    return value.isEmpty ? null : value;
  }

  Future<List<String>> _whereCandidates(ToolDefinition tool) async {
    final name = tool.executable.toLowerCase().endsWith('.exe')
        ? tool.executable.substring(0, tool.executable.length - 4)
        : tool.executable;
    final result = await ProcessRunner.run('where.exe', [name], timeout: const Duration(seconds: 8));
    if (!result.ok) return const [];
    return result.stdout
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.toLowerCase().contains('windowsapps'))
        .toList();
  }

  String? _parseVersion(ToolDefinition tool, String output) {
    if (output.trim().isEmpty) return null;
    final pattern = tool.versionRegex ?? r'(\d+\.\d+(?:\.\d+)?)';
    final match = RegExp(pattern, multiLine: true).firstMatch(output);
    if (match == null) return null;
    return (match.groupCount >= 1 ? match.group(1) : match.group(0))?.trim();
  }

  bool _isOutdated(ToolDefinition tool, String version) {
    final recommended = tool.fallbackVersion;
    if (recommended == null) return false;
    // 仅当本机版本低于推荐版本时提示升级，避免把更新的版本误判为过期。
    return VersionUtils.compare(version, recommended) < 0;
  }

  String _sourceLabel(String executablePath) {
    final lower = executablePath.toLowerCase();
    if (lower.startsWith(DataPaths.toolchainsDir.toLowerCase())) {
      return '受管安装（用户级）';
    }
    if (lower.contains(r'\program files') || lower.contains(r'\programdata')) {
      return '系统安装';
    }
    if (lower.contains(r'\appdata\local')) {
      return '用户安装';
    }
    return 'PATH 安装';
  }

  static String _expandEnv(String value) {
    return value.replaceAllMapped(RegExp(r'%([^%]+)%'), (match) {
      final key = match.group(1)!;
      final env = Platform.environment;
      for (final entry in env.entries) {
        if (entry.key.toLowerCase() == key.toLowerCase()) return entry.value;
      }
      return match.group(0)!;
    });
  }

  /// 支持 * 通配符的路径展开。
  static List<String> _expandPattern(String pattern) {
    if (!pattern.contains('*')) {
      return File(pattern).existsSync() ? [pattern] : const [];
    }

    final rawParts = pattern.split(r'\');
    final parts = rawParts;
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
      final next = index == 0 ? part : (part.isEmpty ? current : p.join(current, part));
      walk(index + 1, next);
    }

    walk(0, '');
    return results;
  }
}
