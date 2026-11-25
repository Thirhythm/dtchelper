import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class ProcessOutput {
  const ProcessOutput({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;

  String get combined => [stdout, stderr].where((s) => s.trim().isNotEmpty).join('\n').trim();
}

/// 统一的子进程执行封装，负责超时、输出解码与隐藏窗口。
class ProcessRunner {
  ProcessRunner._();

  static String decodeBytes(List<int> bytes) {
    if (bytes.isEmpty) return '';
    try {
      return utf8.decode(bytes);
    } on FormatException {
      try {
        return systemEncoding.decode(bytes);
      } catch (_) {
        return utf8.decode(bytes, allowMalformed: true);
      }
    }
  }

  static Future<ProcessOutput> run(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    Duration timeout = const Duration(seconds: 30),
    bool runInShell = false,
  }) async {
    Process process;
    try {
      process = await Process.start(
        executable,
        args,
        workingDirectory: workingDirectory,
        environment: environment,
        includeParentEnvironment: true,
        runInShell: runInShell,
      );
    } catch (error) {
      return ProcessOutput(exitCode: -1, stdout: '', stderr: '启动进程失败：$error');
    }

    final outFuture = process.stdout.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (builder, chunk) {
        builder.add(chunk);
        return builder;
      },
    );
    final errFuture = process.stderr.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (builder, chunk) {
        builder.add(chunk);
        return builder;
      },
    );

    int exitCode;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      process.kill();
      exitCode = -1;
    }

    final outBytes = await outFuture.catchError((_) => BytesBuilder(copy: false));
    final errBytes = await errFuture.catchError((_) => BytesBuilder(copy: false));

    return ProcessOutput(
      exitCode: exitCode,
      stdout: decodeBytes(outBytes.takeBytes()),
      stderr: decodeBytes(errBytes.takeBytes()),
    );
  }

  /// 执行 PowerShell 脚本，统一 UTF-8 输出，避免中文乱码。
  static Future<ProcessOutput> powershell(
    String script, {
    Duration timeout = const Duration(seconds: 60),
  }) {
    final full = '\$ProgressPreference = "SilentlyContinue"; '
        '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; '
        '\$OutputEncoding = [System.Text.Encoding]::UTF8; '
        '$script';
    return run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', full],
      timeout: timeout,
    );
  }

  /// PowerShell 单引号字符串转义。
  static String psQuote(String value) => "'${value.replaceAll("'", "''")}'";
}
