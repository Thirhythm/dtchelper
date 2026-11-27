import 'package:yaml/yaml.dart';

import '../models/mirror.dart';
import '../models/tool_definition.dart';

/// 工具链配置校验失败。
class ToolConfigException implements Exception {
  const ToolConfigException(this.source, this.errors);

  final String source;
  final List<String> errors;

  @override
  String toString() => errors.map((error) => '$source：$error').join('；');
}

/// 将单个工具链 YAML 解析为定义；收集全部错误后一次性抛出。
class ToolConfigParser {
  ToolConfigParser._();

  static const Set<String> _sourceTypes = {
    'json',
    'listing',
    'textRegex',
    'githubRelease',
    'jsonIndex',
    'constant',
  };

  static ToolDefinition parse(String content, {required String source}) {
    Object? raw;
    try {
      raw = loadYaml(content);
    } catch (error) {
      throw ToolConfigException(source, ['YAML 解析失败：$error']);
    }

    final map = _asMap(raw);
    if (map == null) {
      throw ToolConfigException(source, ['顶层必须是键值映射']);
    }

    final errors = <String>[];
    final schema = map['schema'];
    if (schema != 1 && schema != '1') {
      errors.add('缺少或不受支持的 schema，应为 schema: 1');
    }

    final id = _text(map['id']) ?? '';
    if (id.isEmpty) {
      errors.add('缺少 id');
    } else if (!RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(id)) {
      errors.add('id 只能包含小写字母、数字、- 和 _');
    }

    final name = _text(map['name']) ?? '';
    if (name.isEmpty) errors.add('缺少 name');

    final description = _text(map['description']) ?? '';
    final categoryText = _text(map['category']) ?? 'languageSdk';
    final category = _category(categoryText);
    if (category == null) {
      errors.add(
        'category 不受支持：$categoryText（可选 languageSdk/devEnvironment/editor）',
      );
    }

    final iconText = _text(map['icon']);
    final iconAsset = iconText == null || iconText.isEmpty
        ? ''
        : (iconText.startsWith('assets/') ||
                  iconText.startsWith('http://') ||
                  iconText.startsWith('https://')
              ? iconText
              : 'assets/icons/$iconText');
    final homepage = _text(map['homepage']) ?? '';

    final detectMap = _asMap(map['detect']) ?? const {};
    final executable = _text(detectMap['executable']) ?? '';
    if (executable.isEmpty) errors.add('缺少 detect.executable');
    final versionArgs = _stringList(detectMap['versionArgs']);
    final versionRegex = _text(detectMap['versionRegex']);
    final detectVersion = !(_bool(detectMap['skipVersion']) ?? false);
    final knownPaths = _stringList(detectMap['knownPaths']);
    final managedBin = _text(detectMap['managedBin']) ?? '';

    final version = _parseVersion(map['version'], errors);

    final artifacts = _parseArtifacts(map['artifacts'], errors, 'artifacts');
    final install = _parseInstall(map['install'], errors);
    final uninstall = _parseUninstall(map['uninstall'], errors);
    final shortcut = _parseShortcut(map['shortcut'], errors);
    final mirrorEnv = _parseStringMap(map['mirrorEnv'], errors, 'mirrorEnv');
    final extensions = _parseExtensions(map['extensions'], errors);
    final addons = _parseAddons(map['addons'], errors);
    final extensionArgs = _stringList(map['extensionArgs']);
    final localeFile = _text(map['localeFile']);
    final warnings = _stringList(map['warnings']);
    final supportsVersionInput = _bool(map['allowVersionInput']) ?? true;

    final mirrors = <MirrorOption>[];
    final mirrorsRaw = map['mirrors'];
    if (mirrorsRaw is! List || mirrorsRaw.isEmpty) {
      errors.add('mirrors 不能为空');
    } else {
      for (var index = 0; index < mirrorsRaw.length; index++) {
        final mirror = _parseMirror(mirrorsRaw[index], errors, index);
        if (mirror != null) mirrors.add(mirror);
      }
    }

    final defaultMirrorId = _text(map['defaultMirror']);
    if (defaultMirrorId != null &&
        !mirrors.any((mirror) => mirror.id == defaultMirrorId)) {
      errors.add('defaultMirror 未在 mirrors 中定义：$defaultMirrorId');
    }

    if (errors.isNotEmpty) {
      throw ToolConfigException(source, errors);
    }

    return ToolDefinition(
      id: id,
      name: name,
      description: description,
      category: category!,
      iconAsset: iconAsset,
      executable: executable,
      versionArgs: versionArgs,
      versionRegex: versionRegex,
      detectVersion: detectVersion,
      knownPaths: knownPaths,
      managedBinRelative: managedBin,
      homepage: homepage,
      mirrors: mirrors,
      defaultMirrorId: defaultMirrorId,
      version: version,
      artifacts: artifacts,
      install: install,
      uninstall: uninstall,
      mirrorEnv: mirrorEnv,
      extensions: extensions,
      addons: addons,
      extensionArgs: extensionArgs,
      localeFile: localeFile,
      installWarnings: warnings,
      shortcut: shortcut,
      supportsVersionInput: supportsVersionInput,
      order: _int(map['order']) ?? 0,
      sourcePath: source,
    );
  }

  static ToolCategory? _category(String value) {
    for (final category in ToolCategory.values) {
      if (category.name == value) return category;
    }
    return null;
  }

  static VersionSpec _parseVersion(Object? raw, List<String> errors) {
    final map = _asMap(raw);
    if (map == null) {
      errors.add('缺少 version');
      return const VersionSpec();
    }

    final fallback = _text(map['fallback']);
    final parts = <String, VersionPart>{};
    final partsRaw = _asMap(map['parts']);
    partsRaw?.forEach((name, value) {
      final partMap = _asMap(value);
      final pattern = _text(partMap?['pattern']);
      if (pattern == null || pattern.isEmpty) {
        errors.add('version.parts.$name 缺少 pattern');
        return;
      }
      parts[name] = VersionPart(
        pattern: pattern,
        defaultValue: _text(partMap?['default']),
      );
    });

    final sources = <VersionSource>[];
    final sourcesRaw = map['sources'];
    if (sourcesRaw is! List || sourcesRaw.isEmpty) {
      errors.add('version.sources 不能为空');
    } else {
      for (var index = 0; index < sourcesRaw.length; index++) {
        final source = _parseSource(sourcesRaw[index], errors, index);
        if (source != null) sources.add(source);
      }
    }

    final listSources = <VersionSource>[];
    final listRaw = map['list'];
    if (listRaw != null) {
      if (listRaw is! List || listRaw.isEmpty) {
        errors.add('version.list 必须是非空列表');
      } else {
        for (var index = 0; index < listRaw.length; index++) {
          final source = _parseSource(listRaw[index], errors, index, prefix: 'version.list');
          if (source != null) listSources.add(source);
        }
      }
    }

    return VersionSpec(
      fallback: fallback,
      sources: sources,
      listSources: listSources,
      parts: parts,
    );
  }

  static VersionSource? _parseSource(
    Object? raw,
    List<String> errors,
    int index, {
    String prefix = 'version.sources',
  }) {
    final context = '$prefix[$index]';
    final map = _asMap(raw);
    if (map == null) {
      errors.add('$context 必须是键值映射');
      return null;
    }

    final type = _text(map['type']) ?? '';
    if (!_sourceTypes.contains(type)) {
      errors.add('$context.type 不受支持：$type');
      return null;
    }

    final urls = _stringList(map['urls']);
    if (urls.isEmpty) {
      final single = _text(map['url']);
      if (single != null && single.isNotEmpty) urls.add(single);
    }

    final filters = <VersionFilter>[];
    final filtersRaw = map['filters'];
    if (filtersRaw is List) {
      for (final entry in filtersRaw) {
        final filterMap = _asMap(entry);
        final path = _text(filterMap?['path']);
        if (filterMap == null || path == null || path.isEmpty) {
          errors.add('$context.filters 项缺少 path');
          continue;
        }
        var matched = false;
        for (final op in const ['equals', 'notEquals', 'exists', 'matches']) {
          if (filterMap.containsKey(op)) {
            filters.add(
              VersionFilter(path: path, op: op, value: filterMap[op]),
            );
            matched = true;
          }
        }
        if (!matched) {
          errors.add(
            '$context.filters（$path）需要 equals/notEquals/exists/matches',
          );
        }
      }
    }

    final order = _text(map['order']) ?? 'first';
    if (order != 'max' && order != 'min' && order != 'first') {
      errors.add('$context.order 只能是 max/min/first');
    }

    ProbeSpec? probe;
    final probeMap = _asMap(map['probe']);
    if (probeMap != null) {
      final url = _text(probeMap['url']);
      if (url == null || url.isEmpty) {
        errors.add('$context.probe 缺少 url');
      } else {
        probe = ProbeSpec(url: url, limit: _int(probeMap['limit']) ?? 6);
      }
    }

    final pattern = _text(map['pattern']);
    final listing = _text(map['listing']);
    final api = _text(map['api']);
    final assetPattern = _text(map['assetPattern']);
    final downloadUrl = _text(map['downloadUrl']);
    final constant = _text(map['value']);
    final childUrl = _text(map['childUrl']);
    final childRoot = _text(map['childRoot']);

    switch (type) {
      case 'json':
      case 'listing':
      case 'textRegex':
        if (urls.isEmpty) errors.add('$context.urls 不能为空');
        if (type == 'listing' && (pattern == null || pattern.isEmpty)) {
          errors.add('$context 缺少 pattern');
        }
        if (type == 'textRegex' && (pattern == null || pattern.isEmpty)) {
          errors.add('$context 缺少 pattern');
        }
        break;
      case 'githubRelease':
        if (assetPattern == null || assetPattern.isEmpty) {
          errors.add('$context 缺少 assetPattern');
        }
        if (downloadUrl == null || downloadUrl.isEmpty) {
          errors.add('$context 缺少 downloadUrl');
        }
        if ((listing == null || listing.isEmpty) &&
            (api == null || api.isEmpty)) {
          errors.add('$context 需要 listing 或 api');
        }
        break;
      case 'jsonIndex':
        if (urls.isEmpty) errors.add('$context.urls 不能为空');
        if (childUrl == null || childUrl.isEmpty) {
          errors.add('$context 缺少 childUrl');
        }
        if (childRoot == null || childRoot.isEmpty) {
          errors.add('$context 缺少 childRoot');
        }
        if (_text(map['output']) == null || _text(map['output'])!.isEmpty) {
          errors.add('$context 缺少 output');
        }
        break;
      case 'constant':
        if (constant == null || constant.isEmpty) {
          errors.add('$context 缺少 value');
        }
        break;
    }

    return VersionSource(
      type: type,
      mirrorIds: _stringList(map['mirrorIds']),
      urls: urls,
      root: _text(map['root']),
      filters: filters,
      sortBy: _text(map['sortBy']),
      output: _text(map['output']),
      stripPrefix: _text(map['stripPrefix']),
      stripSuffix: _text(map['stripSuffix']),
      order: order,
      pattern: pattern,
      firstToken: _bool(map['firstToken']) ?? false,
      probe: probe,
      listing: listing,
      api: api,
      assetPattern: assetPattern,
      downloadUrl: downloadUrl,
      downloadField: _text(map['download']),
      value: constant,
      childUrl: childUrl,
      childRoot: childRoot,
    );
  }

  static Map<InstallScope, ArtifactConfig> _parseArtifacts(
    Object? raw,
    List<String> errors,
    String context,
  ) {
    final result = <InstallScope, ArtifactConfig>{};
    final map = _asMap(raw);
    if (map == null) return result;

    for (final scope in InstallScope.values) {
      final scopeMap = _asMap(map[scope.name]);
      if (scopeMap == null) continue;
      final fileName = _text(scopeMap['fileName']);
      final url = _text(scopeMap['url']);
      if ((fileName == null || fileName.isEmpty) &&
          (url == null || url.isEmpty)) {
        errors.add('$context.${scope.name} 至少需要 fileName 或 url');
        continue;
      }
      result[scope] = ArtifactConfig(fileName: fileName, url: url);
    }
    return result;
  }

  static Map<InstallScope, InstallActionConfig> _parseInstall(
    Object? raw,
    List<String> errors,
  ) {
    final result = <InstallScope, InstallActionConfig>{};
    final map = _asMap(raw);
    if (map == null) {
      errors.add('缺少 install');
      return result;
    }

    for (final scope in InstallScope.values) {
      final context = 'install.${scope.name}';
      final actionMap = _asMap(map[scope.name]);
      // 允许工具只支持部分安装范围（如 Flutter 仅支持用户级）。
      if (actionMap == null) continue;

      final modeText = _text(actionMap['mode']) ?? '';
      final mode = _installMode(modeText);
      if (mode == null) {
        errors.add(
          '$context.mode 不受支持：$modeText（可选 portable/portable-system/installer/manager）',
        );
        continue;
      }

      final manager = _text(actionMap['manager']);
      if (mode == InstallMode.manager && (manager == null || manager.isEmpty)) {
        errors.add('$context 缺少 manager');
      }

      final executable = _text(actionMap['executable']);
      final args = _stringList(actionMap['args']);
      final env = _parseStringMap(actionMap['env'], errors, '$context.env');

      ConfigFileSpec? configFile;
      final configMap = _asMap(actionMap['configFile']);
      if (configMap != null) {
        final from = _text(configMap['from']);
        final to = _text(configMap['to']);
        if (from == null || from.isEmpty || to == null || to.isEmpty) {
          errors.add('$context.configFile 需要 from 和 to');
        } else {
          configFile = ConfigFileSpec(from: from, to: to);
        }
      }

      result[scope] = InstallActionConfig(
        mode: mode,
        manager: manager,
        executable: executable,
        args: args,
        env: env,
        configFile: configFile,
        path: _text(actionMap['path']),
        baseDir: _text(actionMap['baseDir']),
      );
    }
    if (result.isEmpty) {
      errors.add('install 需要至少声明 user 或 system 之一');
    }
    return result;
  }

  static UninstallSpec? _parseUninstall(Object? raw, List<String> errors) {
    final map = _asMap(raw);
    if (map == null) return null;
    return UninstallSpec(
      displayName: _text(map['displayName']),
      args: _stringList(map['args']),
    );
  }

  static ShortcutConfig? _parseShortcut(Object? raw, List<String> errors) {
    final map = _asMap(raw);
    if (map == null) return null;
    final target = _text(map['target']);
    if (target == null || target.isEmpty) {
      errors.add('shortcut 缺少 target');
      return null;
    }
    final name = _text(map['name']);
    return ShortcutConfig(
      target: target,
      name: name == null || name.isEmpty ? null : name,
      args: _stringList(map['args']),
      desktop: _bool(map['desktop']) ?? true,
    );
  }

  static InstallMode? _installMode(String value) {
    switch (value) {
      case 'portable':
        return InstallMode.portable;
      case 'portable-system':
      case 'portableSystem':
        return InstallMode.portableSystem;
      case 'installer':
        return InstallMode.installer;
      case 'manager':
        return InstallMode.manager;
      default:
        return null;
    }
  }

  static MirrorOption? _parseMirror(
    Object? raw,
    List<String> errors,
    int index,
  ) {
    final context = 'mirrors[$index]';
    final map = _asMap(raw);
    if (map == null) {
      errors.add('$context 必须是键值映射');
      return null;
    }

    final id = _text(map['id']) ?? '';
    final name = _text(map['name']) ?? '';
    final baseUrl = _text(map['baseUrl']) ?? '';
    if (id.isEmpty) errors.add('$context 缺少 id');
    if (name.isEmpty) errors.add('$context 缺少 name');
    if (baseUrl.isEmpty) {
      errors.add('$context 缺少 baseUrl');
    } else if (!baseUrl.startsWith('https://') &&
        !baseUrl.startsWith('http://')) {
      errors.add('$context.baseUrl 必须是 http(s) 地址');
    }

    final artifacts = _parseArtifacts(
      map['artifacts'],
      errors,
      '$context.artifacts',
    );

    if (id.isEmpty || name.isEmpty || baseUrl.isEmpty) return null;
    return MirrorOption(
      id: id,
      name: name,
      baseUrl: baseUrl,
      note: _text(map['note']),
      artifacts: artifacts,
    );
  }

  static List<ToolExtension> _parseExtensions(
    Object? raw,
    List<String> errors,
  ) {
    final result = <ToolExtension>[];
    if (raw == null) return result;
    if (raw is! List) {
      errors.add('extensions 必须是列表');
      return result;
    }
    for (var index = 0; index < raw.length; index++) {
      final context = 'extensions[$index]';
      final map = _asMap(raw[index]);
      if (map == null) {
        errors.add('$context 必须是键值映射');
        continue;
      }
      final id = _text(map['id']) ?? '';
      if (id.isEmpty) {
        errors.add('$context 缺少 id');
        continue;
      }
      result.add(
        ToolExtension(
          id: id,
          name: _text(map['name']) ?? id,
          defaultEnabled: _bool(map['default']) ?? false,
          locale: _text(map['locale']),
          languages: _stringList(map['languages']),
        ),
      );
    }
    return result;
  }

  static List<ToolAddon> _parseAddons(Object? raw, List<String> errors) {
    final result = <ToolAddon>[];
    if (raw == null) return result;
    if (raw is! List) {
      errors.add('addons 必须是列表');
      return result;
    }
    for (var index = 0; index < raw.length; index++) {
      final context = 'addons[$index]';
      final map = _asMap(raw[index]);
      if (map == null) {
        errors.add('$context 必须是键值映射');
        continue;
      }
      final id = _text(map['id']) ?? '';
      final url = _text(map['url']);
      final target = _text(map['target']);
      if (id.isEmpty) errors.add('$context 缺少 id');
      if (url == null || url.isEmpty) errors.add('$context 缺少 url');
      if (target == null || target.isEmpty) errors.add('$context 缺少 target');
      if (id.isEmpty ||
          url == null ||
          url.isEmpty ||
          target == null ||
          target.isEmpty) {
        continue;
      }
      result.add(
        ToolAddon(
          id: id,
          name: _text(map['name']) ?? id,
          defaultEnabled: _bool(map['default']) ?? false,
          url: url,
          fileName: _text(map['fileName']),
          target: target,
          stripRoot: _text(map['stripRoot']),
        ),
      );
    }
    return result;
  }

  static Map<String, String> _parseStringMap(
    Object? raw,
    List<String> errors,
    String context,
  ) {
    final result = <String, String>{};
    final map = _asMap(raw);
    if (map == null) return result;
    map.forEach((key, value) {
      final text = _text(value);
      if (key.trim().isEmpty || text == null) {
        errors.add('$context.$key 必须是字符串');
        return;
      }
      result[key] = text;
    });
    return result;
  }

  static Map<String, Object?>? _asMap(Object? value) {
    if (value is YamlMap) {
      return {
        for (final entry in value.entries) '${entry.key}': _plain(entry.value),
      };
    }
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': _plain(entry.value),
      };
    }
    return null;
  }

  static Object? _plain(Object? value) {
    if (value is YamlMap || value is Map) return _asMap(value);
    if (value is YamlList || value is List) {
      return [for (final item in value as Iterable) _plain(item)];
    }
    return value;
  }

  static String? _text(Object? value) {
    if (value == null) return null;
    if (value is String) return value.trim();
    return '$value'.trim();
  }

  static List<String> _stringList(Object? value) {
    if (value is! List) return <String>[];
    return [
      for (final item in value)
        if (_text(item) != null && _text(item)!.isNotEmpty) _text(item)!,
    ];
  }

  static bool? _bool(Object? value) {
    if (value is bool) return value;
    final text = _text(value)?.toLowerCase();
    if (text == 'true') return true;
    if (text == 'false') return false;
    return null;
  }

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(_text(value) ?? '');
  }
}
