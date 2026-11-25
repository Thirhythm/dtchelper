import 'dart:io';

/// 工具类别。
enum ToolCategory {
  devEnvironment('开发环境'),
  languageSdk('语言 SDK'),
  editor('编辑器');

  const ToolCategory(this.label);
  final String label;
}

/// 安装范围。
enum InstallScope {
  user('用户级', '安装到当前用户目录，无需管理员权限'),
  system('系统级', '安装到系统目录，需要管理员权限（UAC）');

  const InstallScope(this.label, this.description);
  final String label;
  final String description;
}

/// 版本筛选条件。
class VersionFilter {
  const VersionFilter({required this.path, required this.op, this.value});

  final String path;

  /// equals / notEquals / exists / matches
  final String op;
  final Object? value;
}

/// 版本探测接口（Python 需额外确认安装器存在）。
class ProbeSpec {
  const ProbeSpec({required this.url, this.limit = 6});

  final String url;
  final int limit;
}

/// 单个版本来源。
class VersionSource {
  const VersionSource({
    required this.type,
    this.mirrorIds = const [],
    this.urls = const [],
    this.root,
    this.filters = const [],
    this.sortBy,
    this.output,
    this.stripPrefix,
    this.stripSuffix,
    this.order = 'first',
    this.pattern,
    this.firstToken = false,
    this.probe,
    this.listing,
    this.api,
    this.assetPattern,
    this.downloadUrl,
    this.downloadField,
    this.value,
    this.childUrl,
    this.childRoot,
  });

  /// json / listing / textRegex / githubRelease / jsonIndex / constant
  final String type;
  final List<String> mirrorIds;
  final List<String> urls;

  /// list / values / JSON 路径。
  final String? root;
  final List<VersionFilter> filters;
  final String? sortBy;
  final String? output;
  final String? stripPrefix;
  final String? stripSuffix;

  /// max / min / first
  final String order;

  /// 文本或资源名匹配正则（第一个捕获组为版本/字段值）。
  final String? pattern;
  final bool firstToken;
  final ProbeSpec? probe;

  /// githubRelease 使用的目录列表 / API 地址。
  final String? listing;
  final String? api;
  final String? assetPattern;

  /// 下载地址模板，支持 {{mirror}}、{{asset}}、{{tag}}。
  final String? downloadUrl;

  /// json 类型中下载地址所在的字段路径。
  final String? downloadField;

  /// constant 类型直接返回的版本。
  final String? value;

  /// jsonIndex 类型：逐项获取的子清单字段（如 releases.json）。
  final String? childUrl;

  /// jsonIndex 类型：子清单中版本列表的根字段（如 releases）。
  final String? childRoot;
}

/// 从完整版本号中提取的命名片段（如 JDK 的 baseVersion/build）。
class VersionPart {
  const VersionPart({required this.pattern, this.defaultValue});

  final String pattern;
  final String? defaultValue;
}

/// 版本解析规则。
class VersionSpec {
  const VersionSpec({
    this.fallback,
    this.sources = const [],
    this.listSources = const [],
    this.parts = const {},
  });

  final String? fallback;
  final List<VersionSource> sources;

  /// 可安装版本列表来源；为空表示该工具不支持历史版本选择。
  final List<VersionSource> listSources;
  final Map<String, VersionPart> parts;
}

/// 安装包模板。
class ArtifactConfig {
  const ArtifactConfig({this.fileName, this.url});

  final String? fileName;
  final String? url;
}

/// 安装方式。
enum InstallMode { portable, portableSystem, installer, manager }

/// 安装器类工具的卸载配置。
class UninstallSpec {
  const UninstallSpec({this.displayName, this.args = const []});

  /// 注册表 DisplayName 前缀匹配（用于定位卸载项）。
  final String? displayName;

  /// 注册表未提供安静卸载命令时追加的参数。
  final List<String> args;
}

/// 安装后把示例配置复制为正式配置（如 php.ini）。
class ConfigFileSpec {
  const ConfigFileSpec({required this.from, required this.to});

  final String from;
  final String to;
}

/// 单个安装范围的动作配置。
class InstallActionConfig {
  const InstallActionConfig({
    required this.mode,
    this.manager,
    this.executable,
    this.args = const [],
    this.env = const {},
    this.configFile,
    this.path,
    this.baseDir,
  });

  final InstallMode mode;

  /// manager 模式下的管理器类型（当前支持 rustup）。
  final String? manager;

  /// installer 模式下的可执行文件；installer 表示使用下载的安装包。
  final String? executable;
  final List<String> args;
  final Map<String, String> env;
  final ConfigFileSpec? configFile;

  /// manager 模式下用户级安装后加入 PATH 的目录。
  final String? path;

  /// manager 模式下系统级安装的根目录。
  final String? baseDir;
}

/// 模板渲染：{{name}} 形式。
String renderTemplate(String template, Map<String, String> variables) {
  return template.replaceAllMapped(
    RegExp(r'\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}'),
    (match) {
      final key = match.group(1)!;
      final value = variables[key];
      if (value == null) {
        throw Exception('未定义的模板变量：$key');
      }
      return value;
    },
  );
}

/// 展开 %ENV% 形式的 Windows 环境变量。
String expandEnvironment(String value) {
  return value.replaceAllMapped(RegExp(r'%([^%]+)%'), (match) {
    final key = match.group(1)!;
    for (final entry in Platform.environment.entries) {
      if (entry.key.toLowerCase() == key.toLowerCase()) return entry.value;
    }
    return match.group(0)!;
  });
}
