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

    var timedOut = false;
    int exitCode;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      exitCode = -1;
      await _terminateProcessTree(process);
    }

    final buffers = Future.wait([
      outFuture.catchError((_) => BytesBuilder(copy: false)),
      errFuture.catchError((_) => BytesBuilder(copy: false)),
    ]);
    // 超时后子进程树可能仍占用输出管道，限制等待时间避免调用方被卡住。
    final collected = timedOut
        ? await buffers.timeout(
            const Duration(seconds: 1),
            onTimeout: () => [
              BytesBuilder(copy: false),
              BytesBuilder(copy: false),
            ],
          )
        : await buffers;
    final outBytes = collected[0];
    final errBytes = collected[1];

    return ProcessOutput(
      exitCode: exitCode,
      stdout: decodeBytes(outBytes.takeBytes()),
      stderr: decodeBytes(errBytes.takeBytes()),
    );
  }

  /// 超时后终止进程及其子进程，避免批处理/包装进程残留并占住输出管道。
  static Future<void> _terminateProcessTree(Process process) async {
    if (!Platform.isWindows) {
      try {
        process.kill();
      } catch (_) {}
      return;
    }
    try {
      final killer = await Process.start(
        'taskkill.exe',
        ['/PID', '${process.pid}', '/T', '/F'],
      );
      await killer.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          killer.kill();
          return -1;
        },
      );
    } catch (_) {
      try {
        process.kill();
      } catch (_) {}
    }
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
