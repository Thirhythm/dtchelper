import 'dart:convert';
import 'dart:io';

import '../models/tool_definition.dart';
import 'elevation.dart';
import 'path_utils.dart';
import 'process_runner.dart';

/// 读写用户/系统环境变量与 PATH。
class EnvironmentService {
  const EnvironmentService();

  static const String _pathName = 'Path';

  Future<String?> getVariable(String name, InstallScope scope) async {
    final target = scope == InstallScope.user ? 'User' : 'Machine';
    final result = await ProcessRunner.powershell(
      '[Environment]::GetEnvironmentVariable(${ProcessRunner.psQuote(name)}, ${ProcessRunner.psQuote(target)})',
    );
    if (!result.ok) return null;
    final value = result.stdout.trim();
    return value.isEmpty ? null : value;
  }

  Future<void> setVariable(String name, String value, InstallScope scope) async {
    if (scope == InstallScope.user) {
      final result = await ProcessRunner.powershell(
        '[Environment]::SetEnvironmentVariable(${ProcessRunner.psQuote(name)}, '
        '${ProcessRunner.psQuote(value)}, \'User\')',
      );
      if (!result.ok) {
        throw Exception('写入用户环境变量失败：${result.combined}');
      }
      return;
    }

    final code = await Elevation.runPowerShell(
      '[Environment]::SetEnvironmentVariable(${ProcessRunner.psQuote(name)}, '
      '${ProcessRunner.psQuote(value)}, \'Machine\')',
      timeout: const Duration(minutes: 3),
    );
    if (code != 0) {
      throw Exception('写入系统环境变量失败，退出码 $code');
    }
  }

  Future<void> removeVariable(String name, InstallScope scope) async {
    if (scope == InstallScope.user) {
      final result = await ProcessRunner.powershell(
        '[Environment]::SetEnvironmentVariable(${ProcessRunner.psQuote(name)}, \$null, \'User\')',
      );
      if (!result.ok) {
        throw Exception('删除用户环境变量失败：${result.combined}');
      }
      return;
    }
    final code = await Elevation.runPowerShell(
      '[Environment]::SetEnvironmentVariable(${ProcessRunner.psQuote(name)}, \$null, \'Machine\')',
      timeout: const Duration(minutes: 3),
    );
    if (code != 0) {
      throw Exception('删除系统环境变量失败，退出码 $code');
    }
  }

  Future<String> getPath(InstallScope scope) async =>
      (await getVariable(_pathName, scope)) ?? '';

  Future<void> setPath(String value, InstallScope scope) => setVariable(_pathName, value, scope);

  /// 将目录加入 PATH（去重、置前），返回新的 PATH。
  Future<String> addToPath(List<String> directories, {InstallScope scope = InstallScope.user}) async {
    final current = await getPath(scope);
    final entries = PathUtils.splitPath(current);

    entries.removeWhere(
      (entry) => directories.any((dir) => PathUtils.equals(entry, dir)),
    );
    final updated = [...directories, ...entries];
    final value = updated.join(';');
    await setPath(value, scope);
    return value;
  }

  /// 从 PATH 中移除满足条件的条目。
  Future<String> removeFromPath(
    bool Function(String entry) predicate, {
    InstallScope scope = InstallScope.user,
  }) async {
    final current = await getPath(scope);
    final entries = PathUtils.splitPath(current)
        .where((entry) => !predicate(entry))
        .toList();
    final value = entries.join(';');
    await setPath(value, scope);
    return value;
  }

  /// 组装供子进程使用的环境变量，额外目录优先加入 PATH。
  Future<Map<String, String>> buildEnvironment({List<String> extraPathDirs = const []}) async {
    final snapshot = await _readEnvironment();
    final processPath =
        Platform.environment['Path'] ?? Platform.environment['PATH'] ?? '';

    final merged = <String>[];
    void push(String value) {
      for (final entry in PathUtils.splitPath(value)) {
        final normalized = PathUtils.normalize(entry);
        if (normalized.isEmpty) continue;
        if (merged.any((existing) => PathUtils.equals(existing, normalized))) {
          continue;
        }
        merged.add(normalized);
      }
    }

    for (final dir in extraPathDirs) {
      push(dir);
    }
    push(snapshot.userPath);
    push(snapshot.systemPath);
    push(processPath);

    final pathValue = merged.join(';');
    return {
      ...Platform.environment,
      ...snapshot.userVariables,
      'Path': pathValue,
      'PATH': pathValue,
    };
  }

  /// 一次读取用户 PATH、系统 PATH 与用户环境变量，减少 PowerShell 调用。
  Future<_EnvironmentSnapshot> _readEnvironment() async {
    const script = r'''
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$systemPath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
$variables = [Environment]::GetEnvironmentVariables('User')
[pscustomobject]@{
  userPath = $userPath
  systemPath = $systemPath
  variables = $variables
} | ConvertTo-Json -Compress -Depth 4
''';
    final result = await ProcessRunner.powershell(
      script,
      timeout: const Duration(seconds: 30),
    );
    final output = result.stdout.trim();
    if (result.ok && output.isNotEmpty) {
      try {
        final data = jsonDecode(output);
        if (data is Map) {
          final variables = <String, String>{};
          final raw = data['variables'];
          if (raw is Map) {
            raw.forEach((key, value) {
              variables['$key'] = '$value';
            });
          }
          return _EnvironmentSnapshot(
            '${data['userPath'] ?? ''}'.trim(),
            '${data['systemPath'] ?? ''}'.trim(),
            variables,
          );
        }
      } catch (_) {
        // 回退到分次读取
      }
    }
    return _EnvironmentSnapshot(
      await getPath(InstallScope.user),
      await getPath(InstallScope.system),
      await _readUserVariables(),
    );
  }

  /// 读取当前用户注册表中的环境变量，确保新设置的镜像变量能传递给子进程。
  Future<Map<String, String>> _readUserVariables() async {
    final result = await ProcessRunner.powershell(
      r'[Environment]::GetEnvironmentVariables("User") | ConvertTo-Json -Compress',
    );
    if (!result.ok || result.stdout.trim().isEmpty) return {};
    try {
      final data = jsonDecode(result.stdout.trim());
      if (data is Map) {
        return {
          for (final entry in data.entries) '${entry.key}': '${entry.value}',
        };
      }
    } catch (_) {
      // 忽略解析失败，使用进程环境变量
    }
    return {};
  }
}

class _EnvironmentSnapshot {
  const _EnvironmentSnapshot(this.userPath, this.systemPath, this.userVariables);

  final String userPath;
  final String systemPath;
  final Map<String, String> userVariables;
}
