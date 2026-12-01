// 工具链 YAML 配置与链接离线校验脚本。
//
// 用法：dart run tool/verify_configs.dart
//
// 校验内容：
// 1. 全部 YAML 通过 ToolConfigParser 解析（无配置错误）；
// 2. 每个镜像源可解析到最新版本，版本列表非空；
// 3. 主程序、附加组件、图标与主页链接全部可达（HEAD，失败回退 GET Range）。
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:dtchelper/core/installer/version_resolver.dart';
import 'package:dtchelper/core/models/mirror.dart';
import 'package:dtchelper/core/models/tool_definition.dart';
import 'package:dtchelper/core/registry/tool_config_parser.dart';
import 'package:dtchelper/core/system/download_client.dart';
import 'package:dtchelper/core/system/path_utils.dart';

final DownloadClient _downloads = const DownloadClient();
final VersionResolver _resolver = VersionResolver(_downloads);

int _errors = 0;
int _warnings = 0;

void _error(String message) {
  _errors++;
  stderr.writeln('[错误] $message');
}

void _warn(String message) {
  _warnings++;
  stdout.writeln('[警告] $message');
}

/// HEAD 不可用时回退 GET Range，尽量兼容禁止 HEAD 的服务器。
Future<bool> urlReachable(String url) async {
  if (await _downloads.exists(url)) return true;
  HttpClient? client;
  try {
    client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'dtchelper-verify/0.1';
    final request = await client
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 30));
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
    final response = await request.close().timeout(const Duration(seconds: 30));
    final code = response.statusCode;
    await response.drain<void>();
    return code >= 200 && code < 400;
  } catch (_) {
    return false;
  } finally {
    client?.close(force: true);
  }
}

/// 与 InstallService._buildArtifact 相同的地址构建逻辑。
String? buildArtifactUrl(
  ToolDefinition tool,
  InstallScope scope,
  MirrorOption mirror,
  String version,
) {
  final base = tool.artifactFor(scope);
  final override = mirror.artifacts[scope];
  if (base == null && override == null) return null;

  final fileNameTemplate = override?.fileName ?? base?.fileName;
  final urlTemplate = override?.url ?? base?.url;
  if (urlTemplate == null || urlTemplate.isEmpty) return null;

  final variables = <String, String>{
    ...tool.builtinVariables,
    'mirror': PathUtils.trimUrl(mirror.baseUrl),
    ...tool.versionVariables(version),
  };
  final fileName = fileNameTemplate != null && fileNameTemplate.isNotEmpty
      ? renderTemplate(fileNameTemplate, variables)
      : p.basename(Uri.parse(renderTemplate(urlTemplate, variables)).path);
  variables['fileName'] = fileName;
  return renderTemplate(urlTemplate, variables);
}

Future<void> checkTool(ToolDefinition tool) async {
  final prefix = '${tool.name}(${tool.id})';

  // 图标与主页。
  if (tool.iconAsset.startsWith('http')) {
    if (!await urlReachable(tool.iconAsset)) {
      _warn('$prefix 图标不可达：${tool.iconAsset}');
    }
  }
  if (tool.homepage.isNotEmpty && !await urlReachable(tool.homepage)) {
    _warn('$prefix 主页不可达：${tool.homepage}');
  }

  for (final mirror in tool.mirrors) {
    ResolvedVersion resolved;
    try {
      resolved = await _resolver.resolve(tool, mirror);
    } catch (error) {
      _error('$prefix 镜像 ${mirror.id} 版本解析失败：$error');
      continue;
    }
    final version = resolved.version;
    stdout.writeln('[版本] $prefix ${mirror.id} -> $version');

    // 版本列表（仅默认镜像，减少请求量）。
    if (mirror.id == tool.defaultMirror.id && tool.hasVersionList) {
      try {
        final entries = await _resolver.listVersions(tool, mirror);
        if (entries.isEmpty) {
          _error('$prefix 版本列表为空（${mirror.id}）');
        }
      } catch (error) {
        _error('$prefix 版本列表解析失败：$error');
      }
    }

    for (final scope in tool.installScopes) {
      var url = resolved.downloadUrl;
      url ??= buildArtifactUrl(tool, scope, mirror, version);
      if (url == null) {
        // 与 InstallService 一致：从版本目录中查找精确地址。
        try {
          final entries = await _resolver.listVersions(tool, mirror);
          for (final entry in entries) {
            if (entry.version == version && entry.downloadUrl != null) {
              url = entry.downloadUrl;
              break;
            }
          }
        } catch (_) {}
      }
      if (url == null) {
        _error('$prefix ${scope.name} 无法推导下载地址（${mirror.id}）');
        continue;
      }
      if (!await urlReachable(url)) {
        _error('$prefix ${scope.name} 下载地址不可达（${mirror.id}）：$url');
      }
    }

    // 附加组件。
    for (final addon in tool.addons) {
      final urlTemplate = addon.url;
      if (addon.isScript || urlTemplate == null) continue;
      try {
        final variables = <String, String>{
          ...tool.builtinVariables,
          'mirror': PathUtils.trimUrl(mirror.baseUrl),
          'installDir': r'C:\verify',
          ...tool.versionVariables(version),
        };
        final fileName = addon.fileName;
        if (fileName != null && fileName.isNotEmpty) {
          variables['fileName'] = renderTemplate(fileName, variables);
        }
        final url = renderTemplate(urlTemplate, variables);
        if (!await urlReachable(url)) {
          _error('$prefix 附加组件 ${addon.id} 不可达（${mirror.id}）：$url');
        }
      } catch (error) {
        _error('$prefix 附加组件 ${addon.id} 模板渲染失败：$error');
      }
    }
  }
}

Future<void> main() async {
  final dir = Directory('assets/toolchains');
  final files = await dir
      .list()
      .where((entity) => entity is File && entity.path.endsWith('.yaml'))
      .cast<File>()
      .toList();
  files.sort((a, b) => a.path.compareTo(b.path));

  final tools = <ToolDefinition>[];
  for (final file in files) {
    try {
      tools.add(
        ToolConfigParser.parse(await file.readAsString(), source: file.path),
      );
    } on ToolConfigException catch (error) {
      _error('$error');
    }
  }
  stdout.writeln('解析成功 ${tools.length}/${files.length} 个工具配置');

  // 并发校验（上限 4），避免触发远端限流。
  var index = 0;
  Future<void> worker() async {
    while (index < tools.length) {
      final tool = tools[index++];
      try {
        await checkTool(tool);
      } catch (error) {
        _error('${tool.name}(${tool.id}) 校验异常：$error');
      }
    }
  }

  await Future.wait([for (var i = 0; i < 4; i++) worker()]);

  stdout.writeln('');
  stdout.writeln('校验完成：$_errors 个错误，$_warnings 个警告');
  if (_errors > 0) exitCode = 1;
}
