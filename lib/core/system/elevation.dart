import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'data_paths.dart';
import 'process_runner.dart';

class ElevationCanceledException implements Exception {
  const ElevationCanceledException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 通过 UAC 提权执行安装包或脚本。
class Elevation {
  Elevation._();

  static Future<int> run(
    String filePath,
    String arguments, {
    Duration timeout = const Duration(minutes: 30),
  }) async {
    await Directory(DataPaths.tempDir).create(recursive: true);
    final resultFile = File(
      p.join(DataPaths.tempDir, 'elevated_${DateTime.now().microsecondsSinceEpoch}.txt'),
    );

    final script = '''
\$ErrorActionPreference = 'Stop'
try {
  \$p = Start-Process -FilePath ${ProcessRunner.psQuote(filePath)} -ArgumentList ${ProcessRunner.psQuote(arguments)} -Verb RunAs -Wait -PassThru
  \$p.ExitCode | Out-File -LiteralPath ${ProcessRunner.psQuote(resultFile.path)} -Encoding utf8
} catch {
  "ERROR: \$(\$_.Exception.Message)" | Out-File -LiteralPath ${ProcessRunner.psQuote(resultFile.path)} -Encoding utf8
  exit 1
}
''';

    final output = await ProcessRunner.powershell(script, timeout: timeout);

    if (!await resultFile.exists()) {
      throw ElevationCanceledException(
        output.combined.isEmpty ? '未获得管理员授权，操作已取消' : '提权执行失败：${output.combined}',
      );
    }

    var content = (await resultFile.readAsString()).trim();
    // 去除 PowerShell Out-File 写入的 UTF-8 BOM。
    if (content.startsWith('\uFEFF')) {
      content = content.substring(1).trim();
    }
    try {
      await resultFile.delete();
    } catch (_) {}

    if (content.startsWith('ERROR:')) {
      final message = content.substring(6).trim();
      throw ElevationCanceledException('提权执行失败：$message');
    }

    return int.tryParse(content.split(RegExp(r'\r?\n')).first.trim()) ?? -1;
  }

  /// 以提权方式执行一段 PowerShell 脚本。
  static Future<int> runPowerShell(
    String script, {
    Duration timeout = const Duration(minutes: 30),
  }) async {
    await Directory(DataPaths.tempDir).create(recursive: true);
    final scriptFile = File(
      p.join(DataPaths.tempDir, 'elevated_${DateTime.now().microsecondsSinceEpoch}.ps1'),
    );
    // 写入 UTF-8 BOM，确保 Windows PowerShell 5 正确读取中文路径。
    await scriptFile.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(script)]);

    try {
      return await run(
        'powershell.exe',
        '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "${scriptFile.path}"',
        timeout: timeout,
      );
    } finally {
      try {
        if (await scriptFile.exists()) await scriptFile.delete();
      } catch (_) {}
    }
  }
}
