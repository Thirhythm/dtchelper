import 'dart:convert';
import 'dart:io';

import '../models/tool_definition.dart';
import 'elevation.dart';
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
    final entries = _splitPath(current);
    final normalizedNew = directories.map(_normalize).toList();

    entries.removeWhere((entry) => normalizedNew.any((dir) => _equals(entry, dir)));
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
    final entries = _splitPath(current).where((entry) => !predicate(entry)).toList();
    final value = entries.join(';');
    await setPath(value, scope);
    return value;
  }

  /// 组装供子进程使用的环境变量，额外目录优先加入 PATH。
  Future<Map<String, String>> buildEnvironment({List<String> extraPathDirs = const []}) async {
    final userPath = await getPath(InstallScope.user);
    final systemPath = await getPath(InstallScope.system);
    final processPath = Platform.environment['Path'] ?? Platform.environment['PATH'] ?? '';

    final merged = <String>[];
    void push(String value) {
      for (final entry in _splitPath(value)) {
        final normalized = _normalize(entry);
        if (normalized.isEmpty) continue;
        if (merged.any((existing) => _equals(existing, normalized))) continue;
        merged.add(normalized);
      }
    }

    for (final dir in extraPathDirs) {
      push(dir);
    }
    push(userPath);
    push(systemPath);
    push(processPath);

    return {
      ...Platform.environment,
      ...await _readUserVariables(),
      'Path': merged.join(';'),
      'PATH': merged.join(';'),
    };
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
        return {for (final entry in data.entries) '${entry.key}': '${entry.value}'};
      }
    } catch (_) {
      // 忽略解析失败，使用进程环境变量
    }
    return {};
  }

  static List<String> _splitPath(String value) {
    if (value.trim().isEmpty) return const [];
    return value.split(';').map((entry) => entry.trim()).where((entry) => entry.isNotEmpty).toList();
  }

  static String _normalize(String value) {
    var result = value.trim().replaceAll('/', '\\');
    while (result.length > 3 && result.endsWith('\\')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  static bool _equals(String a, String b) => _normalize(a).toLowerCase() == _normalize(b).toLowerCase();
}
