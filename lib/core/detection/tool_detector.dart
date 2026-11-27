import 'dart:io';

import 'package:path/path.dart' as p;

import '../installer/version_resolver.dart';
import '../models/tool_definition.dart';
import '../models/toolchain_info.dart';
import '../registry/tool_registry.dart';
import '../system/data_paths.dart';
import '../system/file_pattern.dart';
import '../system/process_runner.dart';

/// 检测本机工具链：受管目录 → 常见安装目录 → PATH。
class ToolDetector {
  const ToolDetector();

  /// 并行检测全部工具，限制并发数避免同时启动过多子进程。
  Future<List<ToolchainInfo>> detectAll() async {
    final tools = ToolRegistry.tools;
    if (tools.isEmpty) return const [];

    final results = List<ToolchainInfo?>.filled(tools.length, null);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= tools.length) return;
        results[index] = await detect(tools[index]);
      }
    }

    const concurrency = 4;
    await Future.wait([
      for (var i = 0; i < concurrency && i < tools.length; i++) worker(),
    ]);
    return [for (final info in results) info!];
  }

  Future<ToolchainInfo> detect(ToolDefinition tool) async {
    final seen = <String>{};
    final errors = <String>[];

    // 优先检查受管目录与常见安装位置，未命中时才查询 PATH。
    final localCandidates = <String>[];
    final managed = _managedExecutable(tool);
    if (managed != null) localCandidates.add(managed);
    for (final known in tool.knownPaths) {
      localCandidates.addAll(expandFilePattern(_expandEnv(known)));
    }
    final local = await _probe(tool, localCandidates, seen, errors);
    if (local != null) return local;

    final fromPath = await _probe(
      tool,
      await _whereCandidates(tool),
      seen,
      errors,
    );
    if (fromPath != null) return fromPath;

    return ToolchainInfo(
      definition: tool,
      state: ToolchainState.missing,
      message: errors.isEmpty ? '未检测到安装' : errors.first,
    );
  }

  Future<ToolchainInfo?> _probe(
    ToolDefinition tool,
    Iterable<String> candidates,
    Set<String> seen,
    List<String> errors,
  ) async {
    for (final candidate in candidates) {
      final normalized = p.normalize(candidate);
      if (!seen.add(normalized.toLowerCase())) continue;
      if (!File(normalized).existsSync()) continue;

      // 无法通过命令行输出版本的编辑器（如 Electron 应用）仅按文件存在判断。
      if (!tool.detectVersion) {
        return ToolchainInfo(
          definition: tool,
          state: ToolchainState.installed,
          version: managedVersion(tool.id),
          executablePath: normalized,
          source: _sourceLabel(normalized),
        );
      }

      final output = await ProcessRunner.run(
        normalized,
        tool.versionArgs,
        timeout: const Duration(seconds: 8),
        runInShell:
            normalized.toLowerCase().endsWith('.cmd') ||
            normalized.toLowerCase().endsWith('.bat'),
      );
      final version = _parseVersion(tool, output.combined);
      if (version == null || version.isEmpty) {
        if (errors.isEmpty) errors.add('无法读取版本输出');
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
    return null;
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
      final matches = expandFilePattern(executable);
      if (matches.isNotEmpty) return matches.first;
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
    if (tool.executable.contains('*')) return const [];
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
}
