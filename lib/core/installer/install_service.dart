import 'dart:io';

import 'package:path/path.dart' as p;

import '../detection/tool_detector.dart';
import '../models/mirror.dart';
import '../models/tool_definition.dart';
import '../system/archive_extractor.dart';
import '../system/data_paths.dart';
import '../system/download_client.dart';
import '../system/elevation.dart';
import '../system/environment_service.dart';
import '../system/path_link.dart';
import '../system/process_runner.dart';
import '../tasks/task.dart';
import 'version_resolver.dart';

class _Artifact {
  const _Artifact({required this.url, required this.fileName});

  final String url;
  final String fileName;
}

class InstallRequest {
  const InstallRequest({
    required this.tool,
    required this.scope,
    required this.mirror,
    this.configureEnv = true,
    this.version,
    this.downloadUrl,
  });

  final ToolDefinition tool;
  final InstallScope scope;
  final MirrorOption mirror;
  final bool configureEnv;
  final String? version;

  /// 版本目录中携带的精确下载地址（无模板工具使用）。
  final String? downloadUrl;
}

/// 按工具 YAML 声明执行下载、安装、PATH 与环境变量配置。
class InstallService {
  InstallService({
    required this.downloads,
    required this.extractor,
    required this.environment,
    required this.resolver,
  });

  final DownloadClient downloads;
  final ArchiveExtractor extractor;
  final EnvironmentService environment;
  final VersionResolver resolver;

  Future<String> install(InstallRequest request, TaskContext context) async {
    final tool = request.tool;
    final scope = request.scope;

    context.log('开始安装 ${tool.name}（${scope.label}）');
    context.progress(0, '解析版本');

    String version;
    String? resolvedUrl = request.downloadUrl;
    final requested = request.version?.trim();
    if (requested != null && requested.isNotEmpty) {
      version = requested;
      context.log('使用指定版本 $version');
    } else {
      final resolved = await resolver.resolve(tool, request.mirror);
      version = resolved.version;
      resolvedUrl ??= resolved.downloadUrl;
      if (resolved.fromFallback) {
        context.warning('${resolved.note ?? '无法获取在线版本'}，使用内置版本 $version');
      } else {
        context.log('镜像解析到版本 $version');
      }
    }

    _Artifact artifact;
    if (resolvedUrl != null) {
      artifact = _artifactFromUrl(resolvedUrl);
    } else {
      try {
        artifact = _buildArtifact(tool, scope, request.mirror, version);
      } catch (_) {
        // 无下载地址模板的工具（如 MinGW）从版本目录中取精确地址。
        resolvedUrl = await _lookupDownloadUrl(tool, request.mirror, version);
        if (resolvedUrl == null) rethrow;
        artifact = _artifactFromUrl(resolvedUrl);
      }
    }
    context.log('下载地址：${artifact.url}');
    context.log('镜像源：${request.mirror.name}');

    final destination = File(p.join(DataPaths.downloadsDir, artifact.fileName));
    context.progress(0.02, '下载 ${artifact.fileName}');
    await downloads.download(
      artifact.url,
      destination,
      isCanceled: () => context.isCanceled,
      onProgress: (received, total) {
        if (total != null && total > 0) {
          context.progress(
            0.05 + 0.7 * (received / total),
            '下载中 ${_formatBytes(received)} / ${_formatBytes(total)}',
          );
        } else {
          context.progress(null, '下载中 ${_formatBytes(received)}');
        }
      },
    );
    context.success('下载完成：${destination.path}');
    context.checkCanceled();

    final action = tool.installFor(scope);
    if (action == null) {
      throw Exception('${tool.name} 未配置${scope.label}安装方式');
    }

    switch (action.mode) {
      case InstallMode.portable:
        await _installPortable(request, version, destination, action, context);
        break;
      case InstallMode.portableSystem:
        await _installPortableSystem(
          request,
          version,
          destination,
          action,
          context,
        );
        break;
      case InstallMode.installer:
        await _runInstaller(request, version, destination, action, context);
        break;
      case InstallMode.manager:
        await _installWithManager(
          request,
          version,
          destination,
          action,
          context,
        );
        break;
    }

    if (request.configureEnv && tool.mirrorEnv.isNotEmpty) {
      await _configureMirrorEnvironment(tool, context);
    }

    for (final warning in tool.installWarnings) {
      context.warning(warning);
    }

    var installedVersion = version;
    if (action.mode == InstallMode.installer ||
        action.mode == InstallMode.manager) {
      final info = await ToolDetector().detect(tool);
      if (info.isInstalled && (info.version?.isNotEmpty ?? false)) {
        installedVersion = info.version!;
      }
    }

    context.progress(1, '安装完成');
    context.success('${tool.name} 安装流程结束');
    return installedVersion;
  }

  Future<String?> _lookupDownloadUrl(
    ToolDefinition tool,
    MirrorOption mirror,
    String version,
  ) async {
    if (!tool.hasVersionList) return null;
    try {
      final entries = await resolver.listVersions(tool, mirror);
      for (final entry in entries) {
        if (entry.version == version && entry.downloadUrl != null) {
          return entry.downloadUrl;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  _Artifact _artifactFromUrl(String url) {
    final name = p.basename(Uri.parse(url).path);
    return _Artifact(url: url, fileName: name);
  }

  _Artifact _buildArtifact(
    ToolDefinition tool,
    InstallScope scope,
    MirrorOption mirror,
    String version,
  ) {
    final base = tool.artifactFor(scope);
    final override = mirror.artifacts[scope];
    if (base == null && override == null) {
      throw Exception('${tool.name} 未配置${scope.label}安装包');
    }

    final fileNameTemplate = override?.fileName ?? base?.fileName;
    final urlTemplate = override?.url ?? base?.url;
    if (urlTemplate == null || urlTemplate.isEmpty) {
      throw Exception('${tool.name} 未配置${scope.label}下载地址');
    }

    final variables = <String, String>{
      'mirror': _baseUrl(mirror),
      ...tool.versionVariables(version),
    };
    final fileName = fileNameTemplate != null && fileNameTemplate.isNotEmpty
        ? renderTemplate(fileNameTemplate, variables)
        : p.basename(Uri.parse(renderTemplate(urlTemplate, variables)).path);
    variables['fileName'] = fileName;
    final url = renderTemplate(urlTemplate, variables);
    return _Artifact(url: url, fileName: fileName);
  }

  Future<void> _installPortable(
    InstallRequest request,
    String version,
    File archive,
    InstallActionConfig action,
    TaskContext context,
  ) async {
    final tool = request.tool;
    final toolDir = Directory(p.join(DataPaths.toolchainsDir, tool.id));
    await toolDir.create(recursive: true);

    final staging = Directory(
      p.join(toolDir.path, '.staging_${DateTime.now().millisecondsSinceEpoch}'),
    );
    if (await staging.exists()) {
      await staging.delete(recursive: true);
    }

    context.progress(0.8, '解压安装包');
    context.log('解压到 ${staging.path}');
    final root = await extractor.extract(archive, staging);
    context.checkCanceled();

    final currentPath = DataPaths.toolCurrentDir(tool.id);
    final versionDir = Directory(
      DataPaths.toolVersionDir(tool.id, _versionDirName(version)),
    );

    context.log('移除旧版本入口 $currentPath');
    await PathLink.remove(currentPath);

    try {
      if (await versionDir.exists()) {
        await versionDir.delete(recursive: true);
      }
      if (p.equals(root, staging.path)) {
        await staging.rename(versionDir.path);
      } else {
        await Directory(root).rename(versionDir.path);
        if (await staging.exists()) {
          await staging.delete(recursive: true);
        }
      }
    } on FileSystemException catch (error) {
      throw Exception('整理安装目录失败：$error');
    }

    await _pruneVersions(toolDir, versionDir, context);
    await PathLink.createJunction(currentPath, versionDir.path);

    await File(DataPaths.toolCurrentFile(tool.id)).writeAsString(version);

    final binDir = p.join(currentPath, tool.managedBinRelative);
    context.log('配置用户 PATH：$binDir');
    await environment.removeFromPath(
      (entry) => entry.toLowerCase().startsWith(toolDir.path.toLowerCase()),
    );
    await environment.addToPath([binDir], scope: InstallScope.user);

    final variables = _installVariables(
      tool,
      request.mirror,
      version,
      currentPath,
    );
    for (final entry in action.env.entries) {
      final value = renderTemplate(entry.value, variables);
      await environment.setVariable(entry.key, value, InstallScope.user);
      context.success('已设置 ${entry.key}=$value');
    }
    await _applyConfigFile(action.configFile, versionDir.path, context);

    await _verify(tool, p.join(binDir, tool.executable), binDir, context);
    context.success('${tool.name} $version 已安装到 ${versionDir.path}');
  }

  /// 系统级便携安装：解压到 Program Files 并写入机器 PATH。
  Future<void> _installPortableSystem(
    InstallRequest request,
    String version,
    File archive,
    InstallActionConfig action,
    TaskContext context,
  ) async {
    final tool = request.tool;
    final staging = Directory(
      p.join(
        DataPaths.tempDir,
        '${tool.id}_sys_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );

    try {
      context.progress(0.8, '解压安装包');
      await staging.create(recursive: true);
      final root = await extractor.extract(archive, staging);
      context.checkCanceled();

      final parent = _systemToolchainsDir(tool.id);
      final target = p.join(parent, _versionDirName(version));
      final currentDir = _systemToolCurrentDir(tool.id);
      final binDir = p.join(currentDir, tool.managedBinRelative);
      final variables = _installVariables(
        tool,
        request.mirror,
        version,
        currentDir,
      );

      final extra = StringBuffer();
      final configFile = action.configFile;
      if (configFile != null) {
        extra.writeln('''
if ((Test-Path -LiteralPath (Join-Path \$target ${ProcessRunner.psQuote(configFile.from)})) -and -not (Test-Path -LiteralPath (Join-Path \$target ${ProcessRunner.psQuote(configFile.to)}))) {
  Copy-Item -LiteralPath (Join-Path \$target ${ProcessRunner.psQuote(configFile.from)}) -Destination (Join-Path \$target ${ProcessRunner.psQuote(configFile.to)}) -Force
}
''');
      }
      for (final entry in action.env.entries) {
        final value = renderTemplate(entry.value, variables);
        extra.writeln(
          "[Environment]::SetEnvironmentVariable(${ProcessRunner.psQuote(entry.key)}, "
          '${ProcessRunner.psQuote(value)}, \'Machine\')',
        );
      }

      final script =
          '''
\$ErrorActionPreference = 'Stop'
\$parent = ${ProcessRunner.psQuote(parent)}
\$target = ${ProcessRunner.psQuote(target)}
\$current = ${ProcessRunner.psQuote(currentDir)}
\$source = ${ProcessRunner.psQuote(root)}
New-Item -ItemType Directory -Force -Path \$parent | Out-Null
if (Test-Path -LiteralPath \$target) { Remove-Item -LiteralPath \$target -Recurse -Force }
New-Item -ItemType Directory -Force -Path \$target | Out-Null
Copy-Item -Path (Join-Path \$source '*') -Destination \$target -Recurse -Force
if (Test-Path -LiteralPath \$current) {
  try { Remove-Item -LiteralPath \$current -Force -ErrorAction Stop } catch { Remove-Item -LiteralPath \$current -Recurse -Force }
}
Get-ChildItem -LiteralPath \$parent -Directory | Where-Object { \$_.FullName -ne \$target -and \$_.Name -ne 'current' } | Remove-Item -Recurse -Force
New-Item -ItemType Junction -Path \$current -Target \$target | Out-Null
$extra
\$binDir = ${ProcessRunner.psQuote(binDir)}
\$prefix = ${ProcessRunner.psQuote(parent)}.ToLower()
\$entries = @([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';' | Where-Object { \$_ -and \$_.Trim() -ne '' -and -not \$_.Trim().ToLower().StartsWith(\$prefix) })
\$newPath = (@(\$binDir) + \$entries) -join ';'
[Environment]::SetEnvironmentVariable('Path', \$newPath, 'Machine')
''';

      context.progress(0.9, '写入系统目录（需要管理员权限）');
      final code = await Elevation.runPowerShell(
        script,
        timeout: const Duration(minutes: 20),
      );
      if (code != 0) {
        throw Exception('系统级安装失败，退出码 $code');
      }

      await _verify(tool, p.join(binDir, tool.executable), binDir, context);
      context.success('${tool.name} $version 已安装到 $target');
    } finally {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> _runInstaller(
    InstallRequest request,
    String version,
    File installer,
    InstallActionConfig action,
    TaskContext context,
  ) async {
    final tool = request.tool;
    final scope = request.scope;
    final variables = _installVariables(
      tool,
      request.mirror,
      version,
      '',
      installer: installer.path,
    );
    final args = [
      for (final arg in action.args) renderTemplate(arg, variables),
    ];
    var executable = action.executable ?? 'installer';
    if (executable == 'installer') {
      executable = installer.path;
    } else if (executable.toLowerCase() == 'msiexec') {
      executable = 'msiexec.exe';
    }

    context.progress(0.85, scope == InstallScope.system ? '等待管理员授权' : '运行安装程序');

    if (scope == InstallScope.user) {
      final result = await ProcessRunner.run(
        executable,
        args,
        timeout: const Duration(minutes: 30),
      );
      if (result.exitCode == 3010 || result.exitCode == 1641) {
        context.warning('安装完成，需要重启系统生效');
      } else if (!result.ok) {
        throw Exception(
          '安装程序退出码 ${result.exitCode}${result.combined.isEmpty ? '' : '：${result.combined}'}',
        );
      }
      context.success('安装程序执行完成');
    } else {
      context.log('将请求管理员权限，请在弹出的 UAC 窗口确认');
      final code = await Elevation.run(
        executable,
        _joinArgs(args),
        timeout: const Duration(minutes: 30),
      );
      if (code == 3010 || code == 1641) {
        context.warning('安装完成，需要重启系统生效');
      } else if (code != 0) {
        throw Exception('系统级安装失败，安装程序退出码 $code');
      }
      context.success('系统级安装程序执行完成');
    }

    await _verifyAfterInstaller(tool, context);
  }

  Future<void> _installWithManager(
    InstallRequest request,
    String version,
    File installer,
    InstallActionConfig action,
    TaskContext context,
  ) async {
    final manager = action.manager;
    if (manager != 'rustup') {
      throw Exception('不支持的安装管理器：${manager ?? '未指定'}');
    }

    final tool = request.tool;
    final variables = _installVariables(
      tool,
      request.mirror,
      version,
      '',
      installer: installer.path,
    );
    final args = [
      for (final arg in action.args) renderTemplate(arg, variables),
    ];
    final env = {
      for (final entry in action.env.entries)
        entry.key: renderTemplate(entry.value, variables),
    };

    if (request.scope == InstallScope.user) {
      context.progress(0.85, '下载 ${tool.name} 工具链');
      final result = await ProcessRunner.run(
        installer.path,
        args,
        environment: env,
        timeout: const Duration(minutes: 40),
      );
      if (!result.ok) {
        throw Exception(
          '$manager 安装失败，退出码 ${result.exitCode}${result.combined.isEmpty ? '' : '：${result.combined}'}',
        );
      }

      final pathTemplate = action.path;
      if (pathTemplate != null && pathTemplate.isNotEmpty) {
        final binDir = expandEnvironment(
          renderTemplate(pathTemplate, variables),
        );
        context.log('配置用户 PATH：$binDir');
        await environment.addToPath([binDir], scope: InstallScope.user);
        await _verify(
          tool,
          p.join(binDir, tool.executable),
          binDir,
          context,
          extraEnvironment: env,
        );
      }
    } else {
      final baseDir = expandEnvironment(
        renderTemplate(
          action.baseDir ?? r'%ProgramData%\dtcHelper\rust',
          variables,
        ),
      );
      final rustupHome = p.join(baseDir, 'rustup');
      final cargoHome = p.join(baseDir, 'cargo');
      final binDir = p.join(cargoHome, 'bin');
      final argList = args.map((arg) => ProcessRunner.psQuote(arg)).join(',');
      final script =
          '''
\$ErrorActionPreference = 'Stop'
\$env:RUSTUP_HOME = ${ProcessRunner.psQuote(rustupHome)}
\$env:CARGO_HOME = ${ProcessRunner.psQuote(cargoHome)}
\$env:RUSTUP_DIST_SERVER = ${ProcessRunner.psQuote(env['RUSTUP_DIST_SERVER'] ?? '')}
\$env:RUSTUP_UPDATE_ROOT = ${ProcessRunner.psQuote(env['RUSTUP_UPDATE_ROOT'] ?? '')}
New-Item -ItemType Directory -Force -Path \$env:RUSTUP_HOME, \$env:CARGO_HOME | Out-Null
\$p = Start-Process -FilePath ${ProcessRunner.psQuote(installer.path)} -ArgumentList @($argList) -Wait -PassThru -NoNewWindow
if (\$p.ExitCode -ne 0) { exit \$p.ExitCode }
[Environment]::SetEnvironmentVariable('RUSTUP_HOME', \$env:RUSTUP_HOME, 'Machine')
[Environment]::SetEnvironmentVariable('CARGO_HOME', \$env:CARGO_HOME, 'Machine')
\$binDir = ${ProcessRunner.psQuote(binDir)}
\$entries = @([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';' | Where-Object { \$_ -and \$_.Trim() -ne '' -and \$_.Trim().ToLower() -ne \$binDir.ToLower() })
\$newPath = (@(\$binDir) + \$entries) -join ';'
[Environment]::SetEnvironmentVariable('Path', \$newPath, 'Machine')
''';

      context.progress(0.85, '下载 ${tool.name} 工具链（需要管理员权限）');
      final code = await Elevation.runPowerShell(
        script,
        timeout: const Duration(minutes: 45),
      );
      if (code != 0) {
        throw Exception('系统级 ${tool.name} 安装失败，退出码 $code');
      }
      await _verify(
        tool,
        p.join(binDir, tool.executable),
        binDir,
        context,
        extraEnvironment: {
          'RUSTUP_HOME': rustupHome,
          'CARGO_HOME': cargoHome,
          ...env,
        },
      );
    }

    context.success('${tool.name} $version 安装完成');
  }

  static String _versionDirName(String version) {
    final safe = version.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return safe.isEmpty ? 'unknown' : safe;
  }

  Future<void> _pruneVersions(
    Directory toolDir,
    Directory keep,
    TaskContext context,
  ) async {
    await for (final entity in toolDir.list()) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (name == 'current' || name.startsWith('.staging_')) continue;
      if (p.equals(entity.path, keep.path)) continue;
      try {
        await entity.delete(recursive: true);
        context.log('已删除旧版本目录 ${entity.path}');
      } catch (_) {
        context.warning('无法删除旧版本目录 ${entity.path}');
      }
    }
  }

  Future<void> _applyConfigFile(
    ConfigFileSpec? spec,
    String directory,
    TaskContext context,
  ) async {
    if (spec == null) return;
    final target = File(p.join(directory, spec.to));
    if (await target.exists()) return;
    final source = File(p.join(directory, spec.from));
    if (await source.exists()) {
      await source.copy(target.path);
      context.log('已根据 ${spec.from} 生成 ${spec.to}');
    }
  }

  Map<String, String> _installVariables(
    ToolDefinition tool,
    MirrorOption mirror,
    String version,
    String installDir, {
    String? installer,
  }) {
    final variables = <String, String>{
      'mirror': _baseUrl(mirror),
      'installDir': installDir,
      ...tool.versionVariables(version),
    };
    if (installer != null) variables['installer'] = installer;
    return variables;
  }

  String get _programFiles =>
      Platform.environment['ProgramFiles'] ?? r'C:\Program Files';

  String _systemToolchainsDir(String toolId) =>
      p.join(_programFiles, 'dtcHelper', 'toolchains', toolId);

  String _systemToolCurrentDir(String toolId) =>
      p.join(_systemToolchainsDir(toolId), 'current');

  Future<void> _configureMirrorEnvironment(
    ToolDefinition tool,
    TaskContext context,
  ) async {
    context.log('配置 ${tool.name} 国内镜像环境变量');
    for (final entry in tool.mirrorEnv.entries) {
      await environment.setVariable(entry.key, entry.value, InstallScope.user);
      context.log('${entry.key}=${entry.value}');
    }
  }

  Future<void> _verify(
    ToolDefinition tool,
    String executable,
    String binDir,
    TaskContext context, {
    Map<String, String> extraEnvironment = const {},
  }) async {
    if (!File(executable).existsSync()) {
      context.warning('未找到安装后的可执行文件：$executable');
      return;
    }
    final env = await environment.buildEnvironment(extraPathDirs: [binDir]);
    env.addAll(extraEnvironment);
    final result = await ProcessRunner.run(
      executable,
      tool.versionArgs,
      environment: env,
      timeout: const Duration(seconds: 20),
      runInShell:
          executable.toLowerCase().endsWith('.cmd') ||
          executable.toLowerCase().endsWith('.bat'),
    );
    if (result.ok || result.combined.isNotEmpty) {
      final firstLine = result.combined.split(RegExp(r'\r?\n')).first;
      context.success('验证：$firstLine');
    } else {
      context.warning('安装完成，但版本验证失败（退出码 ${result.exitCode}）');
    }
  }

  Future<void> _verifyAfterInstaller(
    ToolDefinition tool,
    TaskContext context,
  ) async {
    context.log('等待安装结果生效…');
    await Future<void>.delayed(const Duration(seconds: 2));
    final info = await ToolDetector().detect(tool);
    if (info.isInstalled) {
      context.success('验证：${info.version}（${info.executablePath}）');
    } else {
      context.warning('安装程序已结束，但未检测到 ${tool.name}，请点击刷新检测确认');
    }
  }

  static String _baseUrl(MirrorOption mirror) {
    var base = mirror.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  static String _joinArgs(List<String> args) {
    return args
        .map((arg) {
          if (arg.isEmpty || arg.contains(' ') || arg.contains('\t')) {
            return '"${arg.replaceAll('"', r'\"')}"';
          }
          return arg;
        })
        .join(' ');
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
