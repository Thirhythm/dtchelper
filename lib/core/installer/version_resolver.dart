import 'dart:convert';

import '../models/mirror.dart';
import '../models/tool_definition.dart';
import '../system/download_client.dart';
import '../system/path_utils.dart';

class VersionUtils {
  VersionUtils._();

  static List<int> parts(String version) =>
      RegExp(r'\d+')
          .allMatches(version)
          .map((m) => int.tryParse(m.group(0)!) ?? 0)
          .toList();

  static int compare(String a, String b) {
    final left = _split(a);
    final right = _split(b);
    final versionCompare = _compareParts(left.version, right.version);
    if (versionCompare != 0) return versionCompare;
    return _compareParts(left.build, right.build);
  }

  static ({List<int> version, List<int> build}) _split(String value) {
    final segments = value.split('+');
    return (
      version: parts(segments.first),
      build: segments.length > 1
          ? parts(segments.sublist(1).join('+'))
          : const <int>[],
    );
  }

  static int _compareParts(List<int> left, List<int> right) {
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  static bool sameMajorMinor(String a, String b) {
    final left = parts(a);
    final right = parts(b);
    if (left.length < 2 || right.length < 2) return false;
    return left[0] == right[0] && left[1] == right[1];
  }
}

class ResolvedVersion {
  const ResolvedVersion(
    this.version, {
    this.fromFallback = false,
    this.note,
    this.downloadUrl,
  });

  final String version;
  final bool fromFallback;
  final String? note;

  /// 无法由版本号推导下载地址时（如 MinGW 便携包），直接返回解析出的地址。
  final String? downloadUrl;
}

/// 版本目录中的一项；[downloadUrl] 用于无法由版本号推导下载地址的工具。
class VersionEntry {
  const VersionEntry(this.version, {this.downloadUrl});

  final String version;
  final String? downloadUrl;
}

/// 按工具 YAML 中的声明式规则从镜像解析版本。
class VersionResolver {
  const VersionResolver(this._downloads);

  final DownloadClient _downloads;

  /// 获取可安装的版本列表（按版本号从新到旧）。
  Future<List<VersionEntry>> listVersions(
    ToolDefinition tool,
    MirrorOption mirror,
  ) async {
    final entries = <String, VersionEntry>{};
    final variables = tool.builtinVariables;
    for (final source in tool.version.listSources) {
      if (source.mirrorIds.isNotEmpty && !source.mirrorIds.contains(mirror.id)) {
        continue;
      }
      final found = await _collectSource(source, mirror, variables);
      if (found.isEmpty) continue;
      for (final entry in found) {
        if (entry.version.isEmpty) continue;
        final existing = entries[entry.version];
        if (existing == null ||
            (existing.downloadUrl == null && entry.downloadUrl != null)) {
          entries[entry.version] = entry;
        }
      }
    }
    final result = entries.values.toList()
      ..sort((a, b) => VersionUtils.compare(b.version, a.version));
    return result;
  }

  Future<List<VersionEntry>> _collectSource(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    switch (source.type) {
      case 'json':
        return _collectJson(source, mirror, variables);
      case 'listing':
        return _collectListing(source, mirror, variables);
      case 'textRegex':
        return _collectText(source, mirror, variables);
      case 'githubRelease':
        return _collectGithubReleases(source, mirror, variables);
      case 'jsonIndex':
        return _collectJsonIndex(source, mirror, variables);
      case 'constant':
        final value = source.value ?? '';
        return value.isEmpty ? const [] : [VersionEntry(value)];
      default:
        return const [];
    }
  }

  Future<List<VersionEntry>> _collectJson(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    final entries = <VersionEntry>[];
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final data = jsonDecode(text);
        final items = _items(data, source.root);
        final filtered = items.where(
          (item) => source.filters.every((filter) => _matches(item, filter)),
        );
        for (final item in filtered) {
          final outputPath = source.output ?? source.sortBy ?? '';
          final raw = outputPath.isEmpty ? item : _path(item, outputPath);
          final value = _strip(raw?.toString().trim() ?? '', source);
          if (value.isEmpty) continue;
          final downloadUrl = _downloadField(item, source);
          // 声明了下载字段但该版本没有匹配的安装包时跳过，避免列出不可安装的版本。
          if (source.downloadField != null && downloadUrl == null) continue;
          entries.add(VersionEntry(value, downloadUrl: downloadUrl));
        }
      } catch (_) {
        continue;
      }
    }
    return entries;
  }

  Future<List<VersionEntry>> _collectListing(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    final entries = <VersionEntry>[];
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final pattern = RegExp(source.pattern!, multiLine: true);
        final versions = <String>{};
        for (final candidate in _listingCandidates(text)) {
          for (final match in pattern.allMatches(candidate)) {
            final value =
                (match.groupCount >= 1 ? match.group(1) : match.group(0))
                    ?.trim() ??
                '';
            if (value.isNotEmpty) versions.add(value);
          }
        }
        if (versions.isEmpty) continue;
        for (final version in versions) {
          entries.add(
            VersionEntry(
              version,
              downloadUrl: source.downloadUrl == null
                  ? null
                  : _render(
                      source.downloadUrl!,
                      mirror,
                      extra: {'version': version},
                      variables: variables,
                    ),
            ),
          );
        }
      } catch (_) {
        continue;
      }
    }
    return entries;
  }

  Future<List<VersionEntry>> _collectText(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    final entries = <VersionEntry>[];
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final pattern = RegExp(source.pattern!, multiLine: true);
        final versions = <String, String>{};
        for (final match in pattern.allMatches(text)) {
          var value =
              (match.groupCount >= 1 ? match.group(1) : match.group(0))?.trim() ??
              '';
          if (source.firstToken) {
            value = value.split(RegExp(r'\s+')).first;
          }
          if (value.isEmpty) continue;
          versions.putIfAbsent(value, () => match.group(0) ?? value);
        }
        if (versions.isEmpty) continue;
        for (final entry in versions.entries) {
          entries.add(
            VersionEntry(
              entry.key,
              downloadUrl: _templateDownloadUrl(
                source,
                mirror,
                entry.key,
                entry.value,
                variables,
              ),
            ),
          );
        }
      } catch (_) {
        continue;
      }
    }
    return entries;
  }

  Future<List<VersionEntry>> _collectGithubReleases(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    final entries = <VersionEntry>[];
    final assetPattern = RegExp(source.assetPattern!, multiLine: true);
    final seen = <String>{};

    void add(String version, String? downloadUrl) {
      if (version.isEmpty || !seen.add(version)) return;
      entries.add(VersionEntry(version, downloadUrl: downloadUrl));
    }

    if (source.api != null && source.api!.isNotEmpty) {
      try {
        final text = await _downloads.getString(source.api!);
        final data = jsonDecode(text);
        final releases = data is List
            ? data
            : (data is Map ? [data] : const <Object?>[]);
        for (final release in releases) {
          if (release is! Map) continue;
          if (release['draft'] == true || release['prerelease'] == true) {
            continue;
          }
          final tag = release['tag_name']?.toString() ?? '';
          final assets = release['assets'];
          if (assets is! List) continue;
          for (final asset in assets) {
            if (asset is! Map) continue;
            final name = asset['name']?.toString() ?? '';
            final match = assetPattern.firstMatch(name);
            if (match == null) continue;
            final version =
                (match.groupCount >= 1 ? match.group(1) : match.group(0))
                    ?.trim() ??
                '';
            if (version.isEmpty) continue;
            add(
              version,
              _render(
                source.downloadUrl!,
                mirror,
                extra: {'tag': tag, 'asset': name},
                variables: variables,
              ),
            );
            break;
          }
        }
      } catch (_) {
        // 继续尝试目录列表
      }
    }

    if (source.listing != null && source.listing!.isNotEmpty) {
      try {
        final text = await _downloads.getString(
          _render(source.listing!, mirror, variables: variables),
        );
        for (final match in RegExp(r'href="([^"]+)"').allMatches(text)) {
          final asset = match.group(1)!;
          final assetMatch = assetPattern.firstMatch(asset);
          if (assetMatch == null) continue;
          final version =
              (assetMatch.groupCount >= 1
                      ? assetMatch.group(1)
                      : assetMatch.group(0))!
                  .trim();
          add(
            version,
            _render(
              source.downloadUrl!,
              mirror,
              extra: {'asset': asset},
              variables: variables,
            ),
          );
        }
      } catch (_) {
        // 忽略
      }
    }
    return entries;
  }

  Future<List<VersionEntry>> _collectJsonIndex(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    final entries = <VersionEntry>[];
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final data = jsonDecode(text);
        final items = _items(data, source.root);
        final filtered = items.where(
          (item) => source.filters.every((filter) => _matches(item, filter)),
        );
        for (final item in filtered) {
          final child = _path(item, source.childUrl!)?.toString().trim() ?? '';
          if (child.isEmpty) continue;
          try {
            final childText = await _downloads.getString(child);
            final childData = jsonDecode(childText);
            final childItems = _items(childData, source.childRoot ?? 'list');
            for (final childItem in childItems) {
              final raw = _path(childItem, source.output ?? '');
              final value = _strip(raw?.toString().trim() ?? '', source);
              if (value.isNotEmpty) entries.add(VersionEntry(value));
            }
          } catch (_) {
            continue;
          }
        }
      } catch (_) {
        continue;
      }
    }
    return entries;
  }

  Future<ResolvedVersion> resolve(
    ToolDefinition tool,
    MirrorOption mirror,
  ) async {
    final spec = tool.version;
    final variables = tool.builtinVariables;
    for (final source in spec.sources) {
      if (source.mirrorIds.isNotEmpty && !source.mirrorIds.contains(mirror.id)) {
        continue;
      }
      try {
        final resolved = await _resolveSource(source, mirror, variables);
        if (resolved != null && resolved.version.isNotEmpty) {
          return resolved;
        }
      } catch (_) {
        // 尝试下一个来源
      }
    }
    if (spec.fallback != null) {
      return ResolvedVersion(
        spec.fallback!,
        fromFallback: true,
        note: '无法从镜像获取最新版本',
      );
    }
    throw Exception('无法获取 ${tool.name} 的版本信息，请检查网络或镜像地址');
  }

  Future<ResolvedVersion?> _resolveSource(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    switch (source.type) {
      case 'json':
        return _resolveJson(source, mirror, variables);
      case 'listing':
        return _resolveListing(source, mirror, variables);
      case 'textRegex':
        return _resolveText(source, mirror, variables);
      case 'githubRelease':
        return _resolveGithubRelease(source, mirror, variables);
      case 'constant':
        return ResolvedVersion(source.value ?? '');
      default:
        return null;
    }
  }

  Future<ResolvedVersion?> _resolveJson(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final data = jsonDecode(text);
        final items = _items(data, source.root);
        if (items.isEmpty) continue;

        final filtered = items
            .where(
              (item) =>
                  source.filters.every((filter) => _matches(item, filter)),
            )
            .where(
              (item) =>
                  source.downloadField == null ||
                  _downloadField(item, source) != null,
            )
            .toList();
        if (filtered.isEmpty) continue;

        final selected = _select(filtered, source);
        final outputPath = source.output ?? source.sortBy ?? '';
        final raw = outputPath.isEmpty ? selected : _path(selected, outputPath);
        final textValue = _strip(raw?.toString().trim() ?? '', source);
        if (textValue.isNotEmpty) {
          return ResolvedVersion(
            textValue,
            downloadUrl: _downloadField(selected, source),
          );
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  List<Object?> _items(Object? data, String? root) {
    if (root == null || root.isEmpty) {
      if (data is List) return data;
      return [data];
    }
    if (root == 'list') {
      return data is List ? data : const [];
    }
    if (root == 'values') {
      return data is Map ? data.values.toList() : const [];
    }
    final value = _path(data, root);
    if (value is List) return value;
    // 支持 npm registry 这类以映射形式存放的版本集合（如 versions）。
    if (value is Map) return value.values.toList();
    return const [];
  }

  Object? _select(List<Object?> items, VersionSource source) {
    if (source.order == 'first') return items.first;
    final sorted = [...items];
    sorted.sort((a, b) {
      final left =
          _path(a, source.sortBy ?? source.output ?? '')?.toString() ?? '';
      final right =
          _path(b, source.sortBy ?? source.output ?? '')?.toString() ?? '';
      return VersionUtils.compare(left, right);
    });
    return source.order == 'min' ? sorted.first : sorted.last;
  }

  bool _matches(Object? item, VersionFilter filter) {
    final value = _path(item, filter.path);
    switch (filter.op) {
      case 'exists':
        final expected = filter.value is bool ? filter.value as bool : true;
        return expected ? value != null : value == null;
      case 'equals':
        return _valueEquals(value, filter.value);
      case 'notEquals':
        return !_valueEquals(value, filter.value);
      case 'matches':
        if (value == null || filter.value == null) return false;
        return RegExp(
          filter.value.toString(),
          multiLine: true,
        ).hasMatch('$value');
      default:
        return false;
    }
  }

  bool _valueEquals(Object? left, Object? right) {
    if (left is bool || right is bool) return left == right;
    if (left is num && right is num) return left == right;
    return '$left' == '$right';
  }

  Future<ResolvedVersion?> _resolveListing(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final candidates = _listingCandidates(text);
        final pattern = RegExp(source.pattern!, multiLine: true);
        final versions = <String>{};
        for (final candidate in candidates) {
          final match = pattern.firstMatch(candidate);
          if (match == null) continue;
          final value =
              (match.groupCount >= 1 ? match.group(1) : match.group(0))
                  ?.trim() ??
              '';
          if (value.isNotEmpty) versions.add(value);
        }
        if (versions.isEmpty) continue;

        final sorted = versions.toList()
          ..sort((a, b) => VersionUtils.compare(b, a));
        final probe = source.probe;
        if (probe != null) {
          for (final version in sorted.take(probe.limit)) {
            final url = _render(
              probe.url,
              mirror,
              extra: {'version': version},
              variables: variables,
            );
            if (await _downloads.exists(url)) {
              return ResolvedVersion(version);
            }
          }
        }
        return ResolvedVersion(sorted.first);
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// 目录列表候选：支持 JSON 数组、HTML href 与对象存储 XML 前缀。
  List<String> _listingCandidates(String text) {
    final candidates = <String>[];
    if (text.trimLeft().startsWith('[')) {
      try {
        final data = jsonDecode(text);
        if (data is List) {
          for (final item in data) {
            if (item is Map) {
              final name = item['name']?.toString();
              if (name != null) candidates.add(name);
            } else if (item is String) {
              candidates.add(item);
            }
          }
        }
        if (candidates.isNotEmpty) return candidates;
      } catch (_) {
        // 回退到其他格式
      }
    }

    for (final match in RegExp(r'href="([^"]+)"').allMatches(text)) {
      candidates.add(match.group(1)!);
    }
    if (candidates.isNotEmpty) return candidates;

    for (final match in RegExp(r'<Prefix>([^<]+)</Prefix>').allMatches(text)) {
      candidates.add(match.group(1)!);
    }
    for (final match in RegExp(r'<Key>([^<]+)</Key>').allMatches(text)) {
      candidates.add(match.group(1)!);
    }
    return candidates;
  }

  Future<ResolvedVersion?> _resolveText(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    for (final urlTemplate in source.urls) {
      try {
        final text = await _downloads.getString(_render(urlTemplate, mirror, variables: variables));
        final pattern = RegExp(source.pattern!, multiLine: true);
        final matches = <({String version, String matched})>[];
        for (final match in pattern.allMatches(text)) {
          var value =
              (match.groupCount >= 1 ? match.group(1) : match.group(0))?.trim() ??
              '';
          if (source.firstToken) {
            value = value.split(RegExp(r'\s+')).first;
          }
          if (value.isEmpty) continue;
          matches.add((version: value, matched: match.group(0) ?? value));
        }
        if (matches.isEmpty) continue;

        var selected = matches.first;
        if (source.order == 'max' || source.order == 'min') {
          final sorted = [...matches]
            ..sort((a, b) => VersionUtils.compare(a.version, b.version));
          selected = source.order == 'min' ? sorted.first : sorted.last;
        }

        return ResolvedVersion(
          selected.version,
          downloadUrl: _templateDownloadUrl(
            source,
            mirror,
            selected.version,
            selected.matched,
            variables,
          ),
        );
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<ResolvedVersion?> _resolveGithubRelease(
    VersionSource source,
    MirrorOption mirror,
    Map<String, String> variables,
  ) async {
    final assetPattern = RegExp(source.assetPattern!, multiLine: true);

    if (source.listing != null && source.listing!.isNotEmpty) {
      try {
        final text = await _downloads.getString(
          _render(source.listing!, mirror, variables: variables),
        );
        for (final match in RegExp(r'href="([^"]+)"').allMatches(text)) {
          final asset = match.group(1)!;
          final assetMatch = assetPattern.firstMatch(asset);
          if (assetMatch == null) continue;
          final version =
              (assetMatch.groupCount >= 1
                      ? assetMatch.group(1)
                      : assetMatch.group(0))!
                  .trim();
          final url = _render(
            source.downloadUrl!,
            mirror,
            extra: {'asset': asset},
            variables: variables,
          );
          return ResolvedVersion(version, downloadUrl: url);
        }
      } catch (_) {
        // 继续尝试 API
      }
    }

    if (source.api != null && source.api!.isNotEmpty) {
      final text = await _downloads.getString(source.api!);
      final data = jsonDecode(text);
      if (data is! Map) return null;
      final tag = data['tag_name']?.toString() ?? '';
      final assets = data['assets'];
      if (assets is! List) return null;
      for (final asset in assets) {
        if (asset is! Map) continue;
        final name = asset['name']?.toString() ?? '';
        final assetMatch = assetPattern.firstMatch(name);
        if (assetMatch == null) continue;
        final version =
            (assetMatch.groupCount >= 1
                    ? assetMatch.group(1)
                    : assetMatch.group(0))!
                .trim();
        final url = _render(
          source.downloadUrl!,
          mirror,
          extra: {'tag': tag, 'asset': name},
          variables: variables,
        );
        return ResolvedVersion(version, downloadUrl: url);
      }
    }

    return null;
  }

  /// 文本匹配类版本源可通过 downloadUrl 模板生成精确下载地址。
  static String? _templateDownloadUrl(
    VersionSource source,
    MirrorOption mirror,
    String version,
    String matched,
    Map<String, String> variables,
  ) {
    final template = source.downloadUrl;
    if (template == null || template.isEmpty) return null;
    return _render(
      template,
      mirror,
      extra: {'version': version, 'match': matched},
      variables: variables,
    );
  }

  static String? _downloadField(Object? item, VersionSource source) {
    final field = source.downloadField;
    if (field == null || field.isEmpty) return null;
    final value = _path(item, field);
    if (value is List) {
      final match = source.downloadMatch;
      if (match == null || match.isEmpty) return null;
      final pattern = RegExp(match, multiLine: true);
      for (final entry in value) {
        final candidates = entry is Map
            ? entry.values.map((value) => value?.toString() ?? '')
            : <String>[entry?.toString() ?? ''];
        for (final candidate in candidates) {
          if (pattern.hasMatch(candidate)) return candidate;
        }
      }
      return null;
    }
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static Object? _path(Object? value, String path) {
    // 优先匹配包含点的字面量键（如 releases.json）。
    if (value is Map && value.containsKey(path)) return value[path];
    var current = value;
    for (final segment in path.split('.')) {
      if (segment.isEmpty) continue;
      if (current is Map) {
        current = current[segment];
      } else {
        return null;
      }
    }
    return current;
  }

  static String _strip(String value, VersionSource source) {
    var result = value;
    final prefix = source.stripPrefix;
    if (prefix != null && prefix.isNotEmpty && result.startsWith(prefix)) {
      result = result.substring(prefix.length);
    }
    final suffix = source.stripSuffix;
    if (suffix != null && suffix.isNotEmpty && result.endsWith(suffix)) {
      result = result.substring(0, result.length - suffix.length);
    }
    return result.trim();
  }

  static String _render(
    String template,
    MirrorOption mirror, {
    Map<String, String> extra = const {},
    Map<String, String> variables = const {},
  }) {
    return renderTemplate(template, {
      ...variables,
      'mirror': PathUtils.trimUrl(mirror.baseUrl),
      ...extra,
    });
  }
}
