import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;

import '../../core/models/toolchain_info.dart';
import '../../core/system/data_paths.dart';
import '../../core/tasks/task.dart';
import '../../providers/app_providers.dart';
import '../../providers/settings_provider.dart';
import '../../providers/task_queue_provider.dart';
import '../../providers/toolchains_provider.dart';
import 'install_dialog.dart';

class ToolCard extends ConsumerWidget {
  const ToolCard({super.key, required this.info});

  final ToolchainInfo info;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = FluentTheme.of(context);
    final accent = theme.accentColor;
    final secondary = theme.resources.textFillColorSecondary;
    final record = ref.watch(
      settingsProvider.select((settings) => settings.installs[info.definition.id]),
    );
    final activeTask = ref.watch(
      taskQueueProvider.select((queue) {
        final task = queue.activeTaskFor(info.definition.id);
        if (task == null) return null;
        return _TaskSnapshot(
          task: task,
          message: task.message,
          progress: task.progress,
          status: task.status,
        );
      }),
    );
    final installedVersion = info.version ?? record?.version;

    return Card(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: theme.brightness == Brightness.dark
                      ? const Color(0xFFF2F4F8)
                      : accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _ToolIcon(
                  source: info.definition.iconAsset,
                  fallbackColor: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  info.definition.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              _StatusChip(state: info.state),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: info.state == ToolchainState.checking
                ? Row(
                    children: [
                      const SizedBox(width: 16, height: 16, child: ProgressRing(strokeWidth: 2)),
                      const SizedBox(width: 10),
                      Text('检测中', style: TextStyle(color: secondary)),
                    ],
                  )
                : info.isInstalled
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (installedVersion != null) ...[
                                Text(
                                  'v$installedVersion',
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(width: 8),
                              ],
                              if (info.source != null)
                                Text(info.source!, style: TextStyle(fontSize: 12, color: secondary)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Tooltip(
                            message: info.executablePath ?? '',
                            child: Text(
                              info.executablePath ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: secondary),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        record?.version == null ? '未检测到安装' : '未检测到本地安装',
                        style: TextStyle(color: secondary),
                      ),
          ),
          if (activeTask != null)
            _ActiveTaskSection(task: activeTask.task)
          else
            _buildActions(context, ref, record),
        ],
      ),
    );
  }

  Widget _buildActions(
    BuildContext context,
    WidgetRef ref,
    InstallRecord? record,
  ) {
    final installed = info.isInstalled;
    final outdated = info.state == ToolchainState.outdated;
    return Row(
      children: [
        if (!installed)
          FilledButton(
            onPressed: info.state == ToolchainState.checking ? null : () => _openInstall(context),
            child: const Text('安装'),
          )
        else if (outdated)
          FilledButton(onPressed: () => _openInstall(context), child: const Text('升级'))
        else
          Button(onPressed: () => _openInstall(context), child: const Text('重新安装')),
        if (installed) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: '打开目录',
            child: IconButton(
              onPressed: () => _openDirectory(context, ref),
              icon: const Icon(FluentIcons.folder, size: 16),
            ),
          ),
        ],
        if (record != null) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: '卸载',
            child: IconButton(
              onPressed: () => _confirmUninstall(context, ref, record),
              icon: const Icon(FluentIcons.delete, size: 16),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _confirmUninstall(
    BuildContext context,
    WidgetRef ref,
    InstallRecord? record,
  ) async {
    if (record == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => ContentDialog(
        title: Text('卸载 ${info.definition.name}'),
        content: Text(
          '将删除本应用安装的 ${info.definition.name}'
          '${record.version == null ? '' : ' v${record.version}'}'
          '（${record.scope.label}），并清理相关的 PATH 与环境变量。',
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    ref.read(toolchainsProvider.notifier).uninstall(
          tool: info.definition,
          scope: record.scope,
          version: record.version,
        );
  }

  Future<void> _openInstall(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => InstallToolDialog(info: info),
    );
  }

  void _openDirectory(BuildContext context, WidgetRef ref) {
    final executable = info.executablePath;
    var target = DataPaths.toolchainsDir;
    if (executable != null) {
      if (executable.toLowerCase().startsWith(DataPaths.toolchainsDir.toLowerCase())) {
        target = DataPaths.toolCurrentDir(info.definition.id);
      } else {
        target = p.dirname(executable);
      }
    }
    ref.read(openDirectoryProvider)(target);
  }
}

/// 任务进度快照，用于让单张卡片只在自身任务变化时重建。
class _TaskSnapshot {
  const _TaskSnapshot({
    required this.task,
    required this.message,
    required this.progress,
    required this.status,
  });

  final BackgroundTask task;
  final String message;
  final double? progress;
  final TaskStatus status;

  @override
  bool operator ==(Object other) =>
      other is _TaskSnapshot &&
      identical(other.task, task) &&
      other.message == message &&
      other.progress == progress &&
      other.status == status;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(task), message, progress, status);
}

class _ActiveTaskSection extends StatelessWidget {
  const _ActiveTaskSection({required this.task});

  final BackgroundTask task;

  @override
  Widget build(BuildContext context) {
    final secondary = FluentTheme.of(context).resources.textFillColorSecondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProgressBar(value: (task.progress ?? 0) * 100),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                task.message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: secondary),
              ),
            ),
            Button(onPressed: task.cancel, child: const Text('取消')),
          ],
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.state});

  final ToolchainState state;

  @override
  Widget build(BuildContext context) {
    late final String label;
    late final Color color;
    switch (state) {
      case ToolchainState.checking:
        label = '检测中';
        color = FluentTheme.of(context).accentColor;
        break;
      case ToolchainState.missing:
        label = '未安装';
        color = FluentTheme.of(context).resources.textFillColorSecondary;
        break;
      case ToolchainState.installed:
        label = '已安装';
        color = Colors.green;
        break;
      case ToolchainState.outdated:
        label = '可升级';
        color = Colors.orange;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

/// 工具品牌图标：支持本地资源与网络 SVG，加载失败时回退为通用图标。
class _ToolIcon extends StatelessWidget {
  const _ToolIcon({required this.source, required this.fallbackColor});

  final String source;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(FluentIcons.package, size: 22, color: fallbackColor);
    if (source.isEmpty) return fallback;

    Widget onError(BuildContext context, Object error, StackTrace stackTrace) =>
        fallback;

    if (source.startsWith('http://') || source.startsWith('https://')) {
      return SvgPicture.network(
        source,
        width: 22,
        height: 22,
        placeholderBuilder: (_) => fallback,
        errorBuilder: onError,
      );
    }
    return SvgPicture.asset(
      source,
      width: 22,
      height: 22,
      placeholderBuilder: (_) => fallback,
      errorBuilder: onError,
    );
  }
}
