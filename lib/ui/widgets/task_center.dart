import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tasks/task.dart';
import '../../providers/task_queue_provider.dart';

/// 窗口底部任务状态栏，点击打开任务中心。
class TaskDock extends ConsumerWidget {
  const TaskDock({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = FluentTheme.of(context);
    final secondary = theme.resources.textFillColorSecondary;
    final queue = ref.watch(taskQueueProvider);
    final current = queue.current;
    final activeCount = queue.activeCount;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => showTaskCenter(context),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            border: Border(
              top: BorderSide(color: theme.resources.dividerStrokeColorDefault),
            ),
          ),
          child: Row(
            children: [
              _TaskLeading(task: current, activeCount: activeCount),
              const SizedBox(width: 10),
              Expanded(
                child: current == null
                    ? Text(
                        queue.tasks.isEmpty ? '后台任务：空闲' : '后台任务：全部完成',
                        style: TextStyle(fontSize: 13, color: secondary),
                      )
                    : Row(
                        children: [
                          Flexible(
                            child: Text(
                              current.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              current.message,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: secondary),
                            ),
                          ),
                        ],
                      ),
              ),
              if (current?.progress != null) ...[
                const SizedBox(width: 16),
                SizedBox(
                  width: 150,
                  child: ProgressBar(value: (current!.progress ?? 0) * 100),
                ),
              ],
              if (queue.tasks.isNotEmpty) ...[
                const SizedBox(width: 12),
                Text(
                  '${queue.tasks.length} 个任务',
                  style: TextStyle(fontSize: 12, color: secondary),
                ),
              ],
              const SizedBox(width: 8),
              Button(
                onPressed: () => showTaskCenter(context),
                child: const Text('任务中心'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskLeading extends StatelessWidget {
  const _TaskLeading({required this.task, required this.activeCount});

  final BackgroundTask? task;
  final int activeCount;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    if (task == null) {
      return Icon(FluentIcons.check_mark, size: 14, color: theme.resources.textFillColorSecondary);
    }
    if (task!.status == TaskStatus.running) {
      return SizedBox(
        width: 18,
        height: 18,
        child: ProgressRing(value: (task!.progress ?? 0) * 100, strokeWidth: 2.2),
      );
    }
    if (activeCount > 0) {
      return Icon(FluentIcons.clock, size: 14, color: theme.accentColor);
    }
    return Icon(FluentIcons.history, size: 14, color: theme.resources.textFillColorSecondary);
  }
}

Future<void> showTaskCenter(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => const TaskCenterDialog(),
  );
}

class TaskCenterDialog extends ConsumerStatefulWidget {
  const TaskCenterDialog({super.key});

  @override
  ConsumerState<TaskCenterDialog> createState() => _TaskCenterDialogState();
}

class _TaskCenterDialogState extends ConsumerState<TaskCenterDialog> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final secondary = theme.resources.textFillColorSecondary;
    final queue = ref.watch(taskQueueProvider);

    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 980, maxHeight: 620),
      content: SizedBox(
        width: 900,
        height: 520,
        child: Builder(
          builder: (context) {
            final tasks = queue.tasks;
            if (tasks.isEmpty) {
              return Center(
                child: Text('暂无后台任务', style: TextStyle(color: secondary)),
              );
            }

            BackgroundTask? selected;
            for (final task in tasks) {
              if (task.id == _selectedId) {
                selected = task;
                break;
              }
            }
            final activeTask = selected ?? tasks.first;

            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 280,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 0, 4),
                        child: Row(
                          children: [
                            const Text('任务列表', style: TextStyle(fontWeight: FontWeight.w600)),
                            const Spacer(),
                            Tooltip(
                              message: '清理已完成',
                              child: IconButton(
                                onPressed: () =>
                                    ref.read(taskQueueProvider.notifier).clearFinished(),
                                icon: const Icon(FluentIcons.delete, size: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(),
                      Expanded(
                        child: ListView.builder(
                          itemCount: tasks.length,
                          itemBuilder: (context, index) {
                            final task = tasks[index];
                            return _TaskTile(
                              task: task,
                              selected: task.id == activeTask.id,
                              onPressed: () => setState(() => _selectedId = task.id),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(width: 1, color: theme.resources.dividerStrokeColorDefault),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              activeTask.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (activeTask.isActive)
                            Button(onPressed: activeTask.cancel, child: const Text('取消')),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: '关闭',
                            child: IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(FluentIcons.chrome_close, size: 12),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        activeTask.message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: secondary),
                      ),
                      const SizedBox(height: 8),
                      const Divider(),
                      Expanded(
                        child: activeTask.logs.isEmpty
                            ? Center(child: Text('暂无日志', style: TextStyle(color: secondary)))
                            : ListView.builder(
                                itemCount: activeTask.logs.length,
                                itemBuilder: (context, index) {
                                  final log = activeTask.logs[activeTask.logs.length - 1 - index];
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _formatTime(log.time),
                                          style: TextStyle(fontSize: 12, color: secondary),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            log.message,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: _logColor(context, log.level),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        Button(onPressed: () => Navigator.of(context).pop(), child: const Text('关闭')),
      ],
    );
  }

  static String _formatTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.selected, required this.onPressed});

  final BackgroundTask task;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          color: selected ? theme.accentColor.withValues(alpha: 0.10) : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_statusIcon(task.status), size: 14, color: _statusColor(context, task.status)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                    Text(
                      _statusLabel(task.status),
                      style: TextStyle(fontSize: 12, color: _statusColor(context, task.status)),
                    ),
                    if (task.progress != null && task.isActive) ...[
                      const SizedBox(height: 4),
                      ProgressBar(value: (task.progress ?? 0) * 100),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _statusLabel(TaskStatus status) {
  switch (status) {
    case TaskStatus.queued:
      return '排队中';
    case TaskStatus.running:
      return '执行中';
    case TaskStatus.succeeded:
      return '已完成';
    case TaskStatus.failed:
      return '失败';
    case TaskStatus.canceled:
      return '已取消';
  }
}

IconData _statusIcon(TaskStatus status) {
  switch (status) {
    case TaskStatus.queued:
      return FluentIcons.clock;
    case TaskStatus.running:
      return FluentIcons.sync;
    case TaskStatus.succeeded:
      return FluentIcons.check_mark;
    case TaskStatus.failed:
      return FluentIcons.error;
    case TaskStatus.canceled:
      return FluentIcons.cancel;
  }
}

Color _statusColor(BuildContext context, TaskStatus status) {
  final theme = FluentTheme.of(context);
  switch (status) {
    case TaskStatus.queued:
      return theme.resources.textFillColorSecondary;
    case TaskStatus.running:
      return theme.accentColor;
    case TaskStatus.succeeded:
      return Colors.green;
    case TaskStatus.failed:
      return Colors.red;
    case TaskStatus.canceled:
      return theme.resources.textFillColorSecondary;
  }
}

Color _logColor(BuildContext context, LogLevel level) {
  final theme = FluentTheme.of(context);
  switch (level) {
    case LogLevel.info:
      return theme.resources.textFillColorPrimary;
    case LogLevel.success:
      return Colors.green;
    case LogLevel.warning:
      return Colors.orange;
    case LogLevel.error:
      return Colors.red;
  }
}
