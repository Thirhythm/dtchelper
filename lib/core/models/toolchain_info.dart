import 'tool_definition.dart';

/// 工具链检测状态。
enum ToolchainState { checking, missing, installed, outdated }

/// 单个工具链的检测结果。
class ToolchainInfo {
  const ToolchainInfo({
    required this.definition,
    required this.state,
    this.version,
    this.executablePath,
    this.source,
    this.message,
  });

  final ToolDefinition definition;
  final ToolchainState state;
  final String? version;
  final String? executablePath;
  final String? source;
  final String? message;

  bool get isInstalled => state == ToolchainState.installed || state == ToolchainState.outdated;

  ToolchainInfo copyWith({
    ToolchainState? state,
    String? version,
    String? executablePath,
    String? source,
    String? message,
  }) {
    return ToolchainInfo(
      definition: definition,
      state: state ?? this.state,
      version: version ?? this.version,
      executablePath: executablePath ?? this.executablePath,
      source: source ?? this.source,
      message: message ?? this.message,
    );
  }
}
