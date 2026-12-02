import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/installer/version_resolver.dart';
import '../../core/models/mirror.dart';
import '../../core/models/tool_definition.dart';
import '../../core/models/toolchain_info.dart';
import '../../core/registry/tool_registry.dart';
import '../../providers/app_providers.dart';
import '../../providers/settings_provider.dart';
import '../../providers/toolchains_provider.dart';

class InstallToolDialog extends ConsumerStatefulWidget {
  const InstallToolDialog({super.key, required this.info});

  final ToolchainInfo info;

  @override
  ConsumerState<InstallToolDialog> createState() => _InstallToolDialogState();
}

class _InstallToolDialogState extends ConsumerState<InstallToolDialog> {
  late InstallScope _scope;
  late String _mirrorId;
  late TextEditingController _customUrl;
  late bool _configureEnv;
  late bool _createDesktopShortcut;
  late Set<String> _extensions;
  late Set<String> _addons;
  String? _urlError;

  /// 可搭配的编辑器（配置了该语言扩展的编辑器）。
  late List<ToolDefinition> _editorCandidates;
  ToolDefinition? _editor;
  Set<String> _editorExtensions = {};

  String _versionValue = '';
  List<VersionEntry> _versions = const [];
  bool _loadingVersions = false;
  String? _versionError;
  int _versionRequest = 0;

  /// 未安装的依赖工具，随主工具一并安装。
  List<_DependencyOption> _dependencies = const [];

  ToolDefinition get _tool => widget.info.definition;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    final scopes = _tool.installScopes;
    // 默认安装方式不可用时回退到该工具支持的第一个范围。
    _scope = scopes.contains(settings.defaultScope) || scopes.isEmpty
        ? settings.defaultScope
        : scopes.first;
    _mirrorId = _tool.defaultMirror.id;
    _customUrl = TextEditingController();
    _configureEnv = settings.configureMirrorEnv;
    _createDesktopShortcut = _tool.shortcut?.desktop ?? false;
    _extensions = {
      for (final extension in _extensionsForInstall(_tool))
        if (extension.defaultEnabled) extension.id,
    };
    _addons = {
      for (final addon in _tool.addons)
        if (addon.defaultEnabled) addon.id,
    };
    _editorCandidates = [
      for (final info in ref.read(toolchainsProvider).sortedInfos)
        if (info.definition.isEditor &&
            info.definition.hasExtensionsFor(_tool.id))
          info.definition,
    ];
    _editor = _defaultEditor();
    if (_editor != null) {
      _editorExtensions = _defaultEditorExtensions(_editor!);
    }
    final installed = <String>{
      for (final info in ref.read(toolchainsProvider).sortedInfos)
        if (info.isInstalled) info.definition.id,
    };
    _dependencies = [
      for (final id in _tool.requires)
        if (!installed.contains(id) && ToolRegistry.byId(id) != null)
          _DependencyOption(ToolRegistry.byId(id)!)
            ..extensions = {
              for (final extension
                  in _extensionsForInstall(ToolRegistry.byId(id)!))
                if (extension.defaultEnabled) extension.id,
            },
    ];
    for (final dependency in _dependencies) {
      if (dependency.tool.supportsVersionInput) {
        dependency.loading = true;
        _loadDependencyVersions(dependency);
      }
    }
    if (_tool.supportsVersionInput) {
      _loadingVersions = true;
      _loadVersions();
    }
  }

  /// 默认选中第一个已安装的编辑器。
  ToolDefinition? _defaultEditor() {
    final state = ref.read(toolchainsProvider);
    for (final editor in _editorCandidates) {
      if (state.infoFor(editor.id)?.isInstalled ?? false) return editor;
    }
    return null;
  }

  /// 语言包类扩展（声明了 locale 的扩展）。
  bool _isLanguagePack(ToolExtension extension) =>
      extension.locale?.isNotEmpty ?? false;

  /// 安装编辑器时只提供语言包；安装其他工具时提供该工具对应的扩展。
  List<ToolExtension> _extensionsForInstall(ToolDefinition tool) {
    if (!tool.isEditor) return tool.extensions;
    return [
      for (final extension in tool.extensions)
        if (_isLanguagePack(extension)) extension,
    ];
  }

  Set<String> _defaultEditorExtensions(ToolDefinition editor) => {
        for (final extension in _editorExtensionOptions(editor))
          if (extension.defaultEnabled) extension.id,
      };

  /// 当前工具对应的编辑器扩展（不含语言包）。
  List<ToolExtension> _editorExtensionOptions(ToolDefinition editor) => [
        for (final extension in editor.extensions)
          if (!_isLanguagePack(extension) &&
              extension.languages.contains(_tool.id))
            extension,
      ];

  bool _editorInstalled(List<ToolchainInfo> infos, ToolDefinition editor) {
    for (final info in infos) {
      if (info.definition.id == editor.id) return info.isInstalled;
    }
    return false;
  }

  void _selectEditor(String id) {
    ToolDefinition? editor;
    for (final candidate in _editorCandidates) {
      if (candidate.id == id) {
        editor = candidate;
        break;
      }
    }
    setState(() {
      _editor = editor;
      _editorExtensions =
          editor == null ? <String>{} : _defaultEditorExtensions(editor);
    });
  }

  @override
  void dispose() {
    _customUrl.dispose();
    super.dispose();
  }

  MirrorOption get _mirror {
    if (_tool.hasMirrorChoice && _mirrorId == 'custom') {
      return MirrorOption(
        id: 'custom',
        name: '自定义',
        baseUrl: _customUrl.text.trim(),
      );
    }
    return _tool.mirrors.firstWhere(
      (option) => option.id == _mirrorId,
      orElse: () => _tool.defaultMirror,
    );
  }

  Future<void> _loadVersions() async {
    final requestId = ++_versionRequest;
    try {
      final entries = await ref
          .read(versionResolverProvider)
          .listVersions(_tool, _mirror);
      if (!mounted || requestId != _versionRequest) return;
      setState(() {
        _versions = entries;
        _loadingVersions = false;
        _versionError = null;
      });
    } catch (_) {
      if (!mounted || requestId != _versionRequest) return;
      setState(() {
        _versions = const [];
        _loadingVersions = false;
        _versionError = '无法获取版本列表，可直接输入版本号';
      });
    }
  }

  void _reloadVersions() {
    if (!_tool.supportsVersionInput) return;
    setState(() {
      _loadingVersions = true;
      _versionError = null;
      _versionValue = '';
    });
    _loadVersions();
  }

  Future<void> _loadDependencyVersions(_DependencyOption dependency) async {
    try {
      final entries = await ref
          .read(versionResolverProvider)
          .listVersions(dependency.tool, dependency.tool.defaultMirror);
      if (!mounted) return;
      setState(() {
        dependency.versions = entries;
        dependency.loading = false;
        dependency.error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        dependency.versions = const [];
        dependency.loading = false;
        dependency.error = '无法获取版本列表';
      });
    }
  }

  VersionEntry? _findVersion(String text) {
    for (final entry in _versions) {
      if (entry.version == text) return entry;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final options = _tool.mirrorOptions;
    final fixedVersion = !_tool.supportsVersionInput;
    final infos = ref.watch(toolchainsProvider).sortedInfos;
    final editorExtensions =
        _editor == null ? const <ToolExtension>[] : _editorExtensionOptions(_editor!);

    return ContentDialog(
      title: Text('安装 ${_tool.name}'),
      constraints: const BoxConstraints(maxWidth: 600),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_tool.installScopes.length > 1) ...[
                const Text('安装方式'),
                const SizedBox(height: 6),
                RadioGroup<InstallScope>(
                  groupValue: _scope,
                  onChanged: (value) {
                    if (value != null) setState(() => _scope = value);
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final scope in _tool.installScopes)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: RadioButton(
                            value: scope,
                            content: Text(scope.label),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (_tool.hasMirrorChoice) ...[
                const SizedBox(height: 16),
                const Text('下载源'),
                const SizedBox(height: 6),
                ComboBox<String>(
                  value: _mirrorId,
                  items: [
                    for (final option in options)
                      ComboBoxItem<String>(
                        value: option.id,
                        child: Text(option.isCustom ? '自定义镜像' : option.name),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    _versionRequest++;
                    setState(() => _mirrorId = value);
                    if (value != 'custom' ||
                        _customUrl.text.trim().isNotEmpty) {
                      _reloadVersions();
                    }
                  },
                ),
                if (_mirrorId == 'custom') ...[
                  const SizedBox(height: 8),
                  TextBox(
                    controller: _customUrl,
                    placeholder: 'https://mirror.example.com/${_tool.id}',
                    onChanged: (_) {
                      if (!_tool.supportsVersionInput) return;
                      _versionRequest++;
                      setState(() {
                        _versions = const [];
                        _versionValue = '';
                        _loadingVersions = false;
                        _versionError = null;
                      });
                    },
                  ),
                  if (_urlError != null) ...[
                    const SizedBox(height: 4),
                    Text(_urlError!, style: TextStyle(fontSize: 12, color: Colors.red)),
                  ],
                ],
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('版本'),
                  if (!fixedVersion && _loadingVersions) ...[
                    const SizedBox(width: 8),
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: ProgressRing(strokeWidth: 1.5),
                    ),
                  ],
                  const Spacer(),
                  if (!fixedVersion)
                    Tooltip(
                      message: '刷新版本列表',
                      child: IconButton(
                        onPressed: _loadingVersions ? null : _reloadVersions,
                        icon: const Icon(FluentIcons.refresh, size: 14),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (fixedVersion)
                Text(
                  '最新稳定版',
                  style: TextStyle(color: theme.resources.textFillColorSecondary),
                )
              else ...[
                ComboBox<String>(
                  value: _versionValue,
                  isExpanded: true,
                  items: [
                    const ComboBoxItem<String>(
                      value: '',
                      child: Text('最新版本'),
                    ),
                    for (final entry in _versions)
                      ComboBoxItem<String>(
                        value: entry.version,
                        child: Text(entry.version),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _versionValue = value);
                  },
                ),
                if (_versionError != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _versionError!,
                    style: TextStyle(fontSize: 12, color: Colors.orange),
                  ),
                ] else if (!_loadingVersions && _versions.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '共 ${_versions.length} 个版本',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.resources.textFillColorSecondary,
                    ),
                  ),
                ],
              ],
              if (_dependencies.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('依赖'),
                const SizedBox(height: 6),
                for (final dependency in _dependencies) ...[
                  Checkbox(
                    checked: dependency.enabled,
                    onChanged: (value) =>
                        setState(() => dependency.enabled = value ?? false),
                    content: Text('同时安装 ${dependency.tool.name}'),
                  ),
                  if (dependency.enabled) ...[
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.only(left: 28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '${dependency.tool.name} 版本',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.resources.textFillColorSecondary,
                                ),
                              ),
                              if (dependency.loading) ...[
                                const SizedBox(width: 8),
                                const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: ProgressRing(strokeWidth: 1.5),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          if (dependency.tool.supportsVersionInput)
                            ComboBox<String>(
                              value: dependency.version,
                              isExpanded: true,
                              items: [
                                const ComboBoxItem<String>(
                                  value: '',
                                  child: Text('最新版本'),
                                ),
                                for (final entry in dependency.versions)
                                  ComboBoxItem<String>(
                                    value: entry.version,
                                    child: Text(entry.version),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value == null) return;
                                setState(() => dependency.version = value);
                              },
                            )
                          else
                            Text(
                              '最新稳定版',
                              style: TextStyle(
                                color: theme.resources.textFillColorSecondary,
                              ),
                            ),
                          if (dependency.error != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              dependency.error!,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.orange,
                              ),
                            ),
                          ],
                          if (_extensionsForInstall(dependency.tool).isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              '${dependency.tool.name} 扩展',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.resources.textFillColorSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            for (final extension
                                in _extensionsForInstall(dependency.tool))
                              Checkbox(
                                checked:
                                    dependency.extensions.contains(extension.id),
                                onChanged: (value) => setState(() {
                                  if (value ?? false) {
                                    dependency.extensions.add(extension.id);
                                  } else {
                                    dependency.extensions.remove(extension.id);
                                  }
                                }),
                                content: Text(extension.name),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ],
              if (_editorCandidates.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('编辑器'),
                const SizedBox(height: 6),
                ComboBox<String>(
                  value: _editor?.id ?? '',
                  isExpanded: true,
                  items: [
                    const ComboBoxItem<String>(
                      value: '',
                      child: Text('不使用编辑器'),
                    ),
                    for (final editor in _editorCandidates)
                      ComboBoxItem<String>(
                        value: editor.id,
                        child: Text(
                          _editorInstalled(infos, editor)
                              ? editor.name
                              : '${editor.name}（未安装）',
                        ),
                      ),
                  ],
                  onChanged: (value) => _selectEditor(value ?? ''),
                ),
                if (_editor != null) ...[
                  if (!_editorInstalled(infos, _editor!)) ...[
                    const SizedBox(height: 6),
                    Text(
                      '${_editor!.name} 未安装，将同时安装',
                      style: TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                  ],
                  if (editorExtensions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${_editor!.name} 扩展',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.resources.textFillColorSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final extension in editorExtensions)
                      Checkbox(
                        checked: _editorExtensions.contains(extension.id),
                        onChanged: (value) => setState(() {
                          if (value ?? false) {
                            _editorExtensions.add(extension.id);
                          } else {
                            _editorExtensions.remove(extension.id);
                          }
                        }),
                        content: Text(extension.name),
                      ),
                  ],
                ],
              ],
              if (_tool.addons.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('附加内容'),
                const SizedBox(height: 6),
                for (final addon in _tool.addons)
                  Checkbox(
                    checked: _addons.contains(addon.id),
                    onChanged: (value) => setState(() {
                      if (value ?? false) {
                        _addons.add(addon.id);
                      } else {
                        _addons.remove(addon.id);
                      }
                    }),
                    content: Text(addon.name),
                  ),
              ],
              if (_extensionsForInstall(_tool).isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('语言包'),
                const SizedBox(height: 6),
                for (final extension in _extensionsForInstall(_tool))
                  Checkbox(
                    checked: _extensions.contains(extension.id),
                    onChanged: (value) => setState(() {
                      if (value ?? false) {
                        _extensions.add(extension.id);
                      } else {
                        _extensions.remove(extension.id);
                      }
                    }),
                    content: Text(extension.name),
                  ),
              ],
              if (_tool.mirrorEnv.isNotEmpty) ...[
                const SizedBox(height: 16),
                Checkbox(
                  checked: _configureEnv,
                  onChanged: (value) => setState(() => _configureEnv = value ?? false),
                  content: const Text('安装后配置镜像环境变量'),
                ),
              ],
              if (_tool.shortcut != null && _tool.shortcut!.desktop) ...[
                const SizedBox(height: 16),
                Checkbox(
                  checked: _createDesktopShortcut,
                  onChanged: (value) =>
                      setState(() => _createDesktopShortcut = value ?? false),
                  content: const Text('创建桌面快捷方式'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        Button(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('开始安装')),
      ],
    );
  }

  Future<void> _submit() async {
    final tool = _tool;
    final useCustom = tool.hasMirrorChoice && _mirrorId == 'custom';
    String? error;
    if (useCustom) {
      final url = _customUrl.text.trim();
      final uri = Uri.tryParse(url);
      if (url.isEmpty || uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        error = '请输入合法的 http(s) 镜像地址';
      }
    }
    if (error != null) {
      setState(() => _urlError = error);
      return;
    }
    setState(() => _urlError = null);

    final navigator = Navigator.of(context);
    final mirror = _mirror;

    await ref.read(settingsProvider.notifier).update(
          (settings) => settings.copyWith(
            // 仅单一安装范围的工具不覆盖用户默认设置。
            defaultScope: _tool.installScopes.length > 1 ? _scope : null,
            configureMirrorEnv: _configureEnv,
          ),
        );

    final version = _versionValue.trim();
    final selected = _findVersion(version);
    final editor = _editor;
    final editorExtensions = _editorExtensions.toList();

    // 先入队依赖，保证主工具安装时依赖已就绪（任务队列按顺序执行）。
    for (final dependency in _dependencies) {
      if (!dependency.enabled) continue;
      final scopes = dependency.tool.installScopes;
      final scope =
          scopes.isEmpty || scopes.contains(_scope) ? _scope : scopes.first;
      ref.read(toolchainsProvider.notifier).install(
            tool: dependency.tool,
            scope: scope,
            mirror: dependency.tool.defaultMirror,
            version: dependency.version.isEmpty ? null : dependency.version,
            downloadUrl: dependency.selectedVersion?.downloadUrl,
            extensions: dependency.extensions.toList(),
          );
    }

    if (editor != null &&
        !(ref.read(toolchainsProvider).infoFor(editor.id)?.isInstalled ??
            false)) {
      ref.read(toolchainsProvider.notifier).install(
            tool: editor,
            scope: _scope,
            mirror: editor.defaultMirror,
            extensions: [
              for (final extension in editor.extensions)
                if (_isLanguagePack(extension) && extension.defaultEnabled)
                  extension.id,
            ],
            createDesktopShortcut: editor.shortcut?.desktop ?? false,
          );
    }

    ref.read(toolchainsProvider.notifier).install(
          tool: tool,
          scope: _scope,
          mirror: mirror,
          configureEnv: _configureEnv,
          version: version.isEmpty ? null : version,
          downloadUrl: selected?.downloadUrl,
          extensions: _extensions.toList(),
          addons: _addons,
          editor: editor,
          editorExtensions: editorExtensions,
          createDesktopShortcut: tool.shortcut != null &&
              tool.shortcut!.desktop &&
              _createDesktopShortcut,
        );

    navigator.pop();
  }
}

/// 安装对话框中可一并安装的依赖工具及其版本、扩展选择。
class _DependencyOption {
  _DependencyOption(this.tool);

  final ToolDefinition tool;
  bool enabled = true;
  String version = '';
  List<VersionEntry> versions = const [];
  bool loading = false;
  String? error;
  Set<String> extensions = {};

  VersionEntry? get selectedVersion {
    for (final entry in versions) {
      if (entry.version == version) return entry;
    }
    return null;
  }
}
