import 'mirror.dart';
import 'tool_config.dart';

export 'tool_config.dart';

/// 工具链定义。
class ToolDefinition {
  const ToolDefinition({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.iconAsset,
    required this.executable,
    required this.versionArgs,
    required this.knownPaths,
    required this.managedBinRelative,
    required this.homepage,
    required this.mirrors,
    required this.version,
    required this.artifacts,
    required this.install,
    this.uninstall,
    this.versionRegex,
    this.defaultMirrorId,
    this.mirrorEnv = const {},
    this.installWarnings = const [],
    this.supportsVersionInput = true,
    this.order = 0,
    this.sourcePath,
  });

  /// 稳定标识，用于设置、目录和流程变量。
  final String id;
  final String name;
  final String description;
  final ToolCategory category;

  /// 工具品牌图标（SVG 资源路径或网络 URL）。
  final String iconAsset;

  /// 可执行文件名（不含 .exe 也可）。
  final String executable;
  final List<String> versionArgs;

  /// 从版本命令输出中提取版本号的正则（第一个捕获组优先）。
  final String? versionRegex;

  /// 常见安装位置，支持 %ENV% 与通配符 *。
  final List<String> knownPaths;

  /// 受管安装目录下可执行文件相对路径（如 bin），空表示根目录。
  final String managedBinRelative;
  final String homepage;

  /// 该工具配置的下载源，首个/指定项为默认源。
  final List<MirrorOption> mirrors;

  /// 默认下载源 id，空时使用 [mirrors] 第一项。
  final String? defaultMirrorId;

  /// 版本解析规则。
  final VersionSpec version;

  /// 各安装范围的安装包模板。
  final Map<InstallScope, ArtifactConfig> artifacts;

  /// 各安装范围的安装动作。
  final Map<InstallScope, InstallActionConfig> install;

  /// 安装器类工具的卸载配置。
  final UninstallSpec? uninstall;

  /// 安装后可选的国内镜像环境变量。
  final Map<String, String> mirrorEnv;

  /// 安装完成后需要提示的额外信息。
  final List<String> installWarnings;

  /// 是否允许在安装对话框手动指定版本。
  final bool supportsVersionInput;

  /// 展示顺序，数值越小越靠前。
  final int order;

  /// 配置来源（资源路径或用户文件路径）。
  final String? sourcePath;

  /// 推荐版本（来自 YAML 的 version.fallback）。
  String? get fallbackVersion => version.fallback;

  MirrorOption get defaultMirror {
    for (final mirror in mirrors) {
      if (mirror.id == defaultMirrorId) return mirror;
    }
    return mirrors.first;
  }

  /// 是否有可切换的镜像源；仅配置单一官方源时安装时不展示选择。
  bool get hasMirrorChoice => mirrors.length > 1;

  /// 是否声明了可安装版本列表来源。
  bool get hasVersionList => version.listSources.isNotEmpty;

  /// 安装时可选的下载源，有多个源时追加自定义入口。
  List<MirrorOption> get mirrorOptions =>
      hasMirrorChoice ? [...mirrors, MirrorOption.custom] : mirrors;

  ArtifactConfig? artifactFor(InstallScope scope) => artifacts[scope];

  InstallActionConfig? installFor(InstallScope scope) => install[scope];

  /// 版本号可直接使用的模板变量。
  Map<String, String> versionVariables(String rawVersion) {
    final variables = <String, String>{
      'version': rawVersion,
      'toolchain': rawVersion.isEmpty ? 'stable' : rawVersion,
    };
    version.parts.forEach((name, part) {
      final match = RegExp(part.pattern, multiLine: true).firstMatch(rawVersion);
      final captured = match == null
          ? ''
          : (match.groupCount >= 1 ? (match.group(1) ?? '') : match.group(0) ?? '');
      final value = captured.trim();
      variables[name] = value.isEmpty ? (part.defaultValue ?? '') : value;
    });
    return variables;
  }
}
