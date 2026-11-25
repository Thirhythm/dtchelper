import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/installer/version_resolver.dart';
import '../../core/models/mirror.dart';
import '../../core/models/tool_definition.dart';
import '../../core/models/toolchain_info.dart';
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
  String? _urlError;

  String _versionValue = '';
  List<VersionEntry> _versions = const [];
  bool _loadingVersions = false;
  String? _versionError;
  int _versionRequest = 0;

  ToolDefinition get _tool => widget.info.definition;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _scope = settings.defaultScope;
    _mirrorId = _tool.defaultMirror.id;
    _customUrl = TextEditingController();
    _configureEnv = settings.configureMirrorEnv;
    if (_tool.supportsVersionInput) {
      _loadingVersions = true;
      _loadVersions();
    }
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
              const Text('安装方式'),
              const SizedBox(height: 6),
              RadioGroup<InstallScope>(
                groupValue: _scope,
                onChanged: (value) {
                  if (value != null) setState(() => _scope = value);
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    RadioButton(value: InstallScope.user, content: Text('用户级')),
                    SizedBox(height: 4),
                    RadioButton(value: InstallScope.system, content: Text('系统级')),
                  ],
                ),
              ),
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
              if (_tool.mirrorEnv.isNotEmpty) ...[
                const SizedBox(height: 16),
                Checkbox(
                  checked: _configureEnv,
                  onChanged: (value) => setState(() => _configureEnv = value ?? false),
                  content: const Text('安装后配置镜像环境变量'),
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
            defaultScope: _scope,
            configureMirrorEnv: _configureEnv,
          ),
        );

    final version = _versionValue.trim();
    final selected = _findVersion(version);
    ref.read(toolchainsProvider.notifier).install(
          tool: tool,
          scope: _scope,
          mirror: mirror,
          configureEnv: _configureEnv,
          version: version.isEmpty ? null : version,
          downloadUrl: selected?.downloadUrl,
        );

    navigator.pop();
  }
}
