import 'dart:io';

import 'package:yaml/yaml.dart';

import '../system/data_paths.dart';

class FlowIssue {
  const FlowIssue(this.message, {this.isError = true, this.stepIndex});

  final String message;
  final bool isError;
  final int? stepIndex;

  @override
  String toString() => message;
}

class FlowStep {
  const FlowStep({
    required this.type,
    required this.name,
    required this.args,
  });

  final String type;
  final String name;
  final Map<String, Object?> args;

  String? getString(String key) {
    final value = args[key];
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  List<String> getStringList(String key) {
    final value = args[key];
    if (value is List) return value.map((item) => item.toString()).toList();
    return const [];
  }

  bool getBool(String key, {bool fallback = false}) {
    final value = args[key];
    return value is bool ? value : fallback;
  }

  num? getNumber(String key) {
    final value = args[key];
    return value is num ? value : num.tryParse('$value');
  }
}

class FlowConfig {
  const FlowConfig({
    required this.id,
    required this.name,
    this.description,
    this.variables = const {},
    this.steps = const [],
    this.filePath,
    this.builtin = false,
    this.issues = const [],
  });

  final String id;
  final String name;
  final String? description;
  final Map<String, String> variables;
  final List<FlowStep> steps;
  final String? filePath;
  final bool builtin;
  final List<FlowIssue> issues;

  bool get hasErrors => issues.any((issue) => issue.isError);
  bool get isValid => !hasErrors && steps.isNotEmpty;

  FlowConfig copyWith({List<FlowIssue>? issues}) => FlowConfig(
        id: id,
        name: name,
        description: description,
        variables: variables,
        steps: steps,
        filePath: filePath,
        builtin: builtin,
        issues: issues ?? this.issues,
      );
}

/// 流程内置变量。
class FlowBuiltins {
  FlowBuiltins._();

  static Map<String, String> values() => {
        'APPDATA': DataPaths.appData,
        'LOCALAPPDATA': DataPaths.localAppData,
        'USERPROFILE': Platform.environment['USERPROFILE'] ?? '',
        'TEMP': Platform.environment['TEMP'] ?? DataPaths.tempDir,
        'APP_ROOT': DataPaths.root,
        'TOOLCHAINS': DataPaths.toolchainsDir,
        'DOWNLOADS': DataPaths.downloadsDir,
        'FLOWS': DataPaths.flowsDir,
      };
}

/// 将 YAML 文本解析为流程配置（宽松解析，校验交给 FlowValidator）。
class FlowParser {
  FlowParser._();

  static FlowConfig parse(String content, {required String id, String? filePath, bool builtin = false}) {
    Object? root;
    try {
      root = loadYaml(content);
    } catch (error) {
      return FlowConfig(
        id: id,
        name: 'YAML 解析失败',
        filePath: filePath,
        builtin: builtin,
        issues: [FlowIssue('YAML 解析失败：$error')],
      );
    }

    if (root is! Map) {
      return FlowConfig(
        id: id,
        name: '格式错误',
        filePath: filePath,
        builtin: builtin,
        issues: const [FlowIssue('流程文件顶层必须是键值映射')],
      );
    }

    final map = _plainMap(root);
    final name = _asString(map['name']) ?? (builtin ? '未命名示例' : '未命名流程');
    final description = _asString(map['description']);
    final variables = <String, String>{};
    final rawVariables = map['variables'];
    if (rawVariables is Map) {
      rawVariables.forEach((key, value) {
        variables['$key'] = _asString(value) ?? '$value';
      });
    }

    final steps = <FlowStep>[];
    final rawSteps = map['steps'];
    if (rawSteps is List) {
      for (var index = 0; index < rawSteps.length; index++) {
        final raw = rawSteps[index];
        if (raw is! Map) {
          steps.add(FlowStep(type: '', name: '步骤 ${index + 1}', args: const {'__invalid__': true}));
          continue;
        }
        final stepMap = _plainMap(raw);
        final type = _asString(stepMap['type']) ?? '';
        final stepName = _asString(stepMap['name']) ?? _defaultStepName(type, index);
        final args = <String, Object?>{};
        stepMap.forEach((key, value) {
          if (key == 'type' || key == 'name') return;
          args[key] = value;
        });
        steps.add(FlowStep(type: type, name: stepName, args: args));
      }
    }

    final config = FlowConfig(
      id: id,
      name: name,
      description: description,
      variables: variables,
      steps: steps,
      filePath: filePath,
      builtin: builtin,
      issues: const [],
    );
    return config.copyWith(issues: FlowValidator.validate(config, raw: map));
  }

  static String _defaultStepName(String type, int index) {
    const labels = {
      'download': '下载',
      'extract': '解压',
      'run': '执行命令',
      'path': '配置 PATH',
      'env': '配置环境变量',
      'mkdir': '创建目录',
      'copy': '复制',
      'delete': '删除',
    };
    final label = labels[type] ?? '步骤';
    return '$label ${index + 1}';
  }

  static String? _asString(Object? value) {
    if (value == null) return null;
    if (value is String) return value.trim();
    return '$value';
  }

  static Map<String, Object?> _plainMap(Map<dynamic, dynamic> source) {
    final result = <String, Object?>{};
    source.forEach((key, value) {
      result['$key'] = _plain(value);
    });
    return result;
  }

  static Object? _plain(Object? value) {
    if (value is YamlMap) return _plainMap(value);
    if (value is YamlList) return value.map(_plain).toList();
    if (value is Map) return _plainMap(value);
    if (value is List) return value.map(_plain).toList();
    return value;
  }
}

/// 流程结构校验。
class FlowValidator {
  FlowValidator._();

  static const Set<String> supportedTypes = {
    'download',
    'extract',
    'run',
    'path',
    'env',
    'mkdir',
    'copy',
    'delete',
  };

  static const Map<String, List<String>> requiredArgs = {
    'download': ['url', 'dest'],
    'extract': ['archive', 'dest'],
    'run': ['command'],
    'path': ['action', 'path'],
    'env': ['key'],
    'mkdir': ['path'],
    'copy': ['from', 'to'],
    'delete': ['path'],
  };

  static List<FlowIssue> validate(FlowConfig config, {Map<String, Object?>? raw}) {
    final issues = <FlowIssue>[];

    if (raw != null) {
      final schema = raw['schema'];
      if (schema == null) {
        issues.add(const FlowIssue('缺少 schema 字段，应为 schema: 1'));
      } else if (schema != 1 && schema != '1') {
        issues.add(FlowIssue('不支持的 schema 版本：$schema（当前支持 1）'));
      }
    }

    if (config.name.trim().isEmpty) {
      issues.add(const FlowIssue('流程名称不能为空'));
    }
    if (config.steps.isEmpty) {
      issues.add(const FlowIssue('steps 不能为空'));
    }

    final knownVariables = {...FlowBuiltins.values().keys, ...config.variables.keys};
    final variableValues = <String, String>{...FlowBuiltins.values(), ...config.variables};
    final reported = <String>{};

    String expandKnown(String text) {
      var current = text;
      for (var depth = 0; depth < 5; depth++) {
        final next = current.replaceAllMapped(RegExp(r'\$\{([^}]+)\}'), (match) {
          final name = match.group(1)!.trim();
          return variableValues[name] ?? match.group(0)!;
        });
        if (next == current) break;
        current = next;
      }
      return current;
    }

    void checkVariables(String text, {int? stepIndex}) {
      final matches = RegExp(r'\$\{([^}]+)\}').allMatches(text);
      for (final match in matches) {
        final name = match.group(1)!.trim();
        if (!knownVariables.contains(name) && reported.add(name)) {
          issues.add(FlowIssue('引用了未定义的变量：$name', stepIndex: stepIndex));
        }
      }
    }

    config.variables.forEach((key, value) {
      if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(key)) {
        issues.add(FlowIssue('变量名不合法：$key（仅支持字母、数字、下划线）'));
      }
      checkVariables(value);
    });

    for (var index = 0; index < config.steps.length; index++) {
      final step = config.steps[index];
      final stepIndex = index + 1;
      if (step.args['__invalid__'] == true) {
        issues.add(FlowIssue('第 $stepIndex 个步骤格式错误，必须是键值映射', stepIndex: stepIndex));
        continue;
      }
      if (step.type.isEmpty) {
        issues.add(FlowIssue('第 $stepIndex 个步骤缺少 type', stepIndex: stepIndex));
        continue;
      }
      if (!supportedTypes.contains(step.type)) {
        issues.add(FlowIssue('第 $stepIndex 个步骤类型不受支持：${step.type}', stepIndex: stepIndex));
        continue;
      }

      for (final key in requiredArgs[step.type]!) {
        final value = step.args[key];
        if (value == null || '$value'.trim().isEmpty) {
          issues.add(FlowIssue('步骤「${step.name}」缺少必填字段 $key', stepIndex: stepIndex));
        }
      }

      for (final entry in step.args.entries) {
        _collectStrings(entry.value).forEach((text) => checkVariables(text, stepIndex: stepIndex));
      }

      if (step.type == 'download') {
        final url = step.getString('url');
        if (url != null) {
          final resolved = expandKnown(url);
          if (!resolved.contains(r'${')) {
            final uri = Uri.tryParse(resolved);
            if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
              issues.add(FlowIssue('步骤「${step.name}」的 url 必须是 http/https 地址', stepIndex: stepIndex));
            }
          }
        }
      }

      if (step.type == 'path') {
        final action = step.getString('action');
        if (action != 'add' && action != 'remove') {
          issues.add(FlowIssue('步骤「${step.name}」的 action 只能是 add 或 remove', stepIndex: stepIndex));
        }
      }

      final scope = step.getString('scope');
      if (scope != null && scope != 'user' && scope != 'system') {
        issues.add(FlowIssue('步骤「${step.name}」的 scope 只能是 user 或 system', stepIndex: stepIndex));
      }

      if (step.type == 'run') {
        final args = step.args['args'];
        if (args != null && args is! List) {
          issues.add(FlowIssue('步骤「${step.name}」的 args 必须是数组', stepIndex: stepIndex));
        }
        final timeout = step.args['timeout'];
        if (timeout != null && timeout is! num && num.tryParse('$timeout') == null) {
          issues.add(FlowIssue('步骤「${step.name}」的 timeout 必须是数字（秒）', stepIndex: stepIndex));
        }
      }
    }

    return issues;
  }

  static Iterable<String> _collectStrings(Object? value) sync* {
    if (value == null) return;
    if (value is String) {
      yield value;
    } else if (value is List) {
      for (final item in value) {
        yield* _collectStrings(item);
      }
    } else if (value is Map) {
      for (final item in value.values) {
        yield* _collectStrings(item);
      }
    }
  }
}
