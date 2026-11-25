import 'tool_config.dart';

/// 一个镜像源选项。
class MirrorOption {
  const MirrorOption({
    required this.id,
    required this.name,
    required this.baseUrl,
    this.note,
    this.artifacts = const {},
  });

  /// 安装时手动填写镜像地址的选项。
  static const custom = MirrorOption(
    id: 'custom',
    name: '自定义',
    baseUrl: '',
    note: '填写镜像根地址，例如 https://mirror.example.com/node',
  );

  final String id;
  final String name;
  final String baseUrl;
  final String? note;

  /// 该镜像下的安装包模板覆盖，按安装范围配置。
  final Map<InstallScope, ArtifactConfig> artifacts;

  bool get isCustom => id == 'custom';

  @override
  String toString() => '$name ($baseUrl)';
}
