import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/system/data_paths.dart';
import '../core/tasks/task.dart';
import 'settings_provider.dart';

/// 后台任务队列快照，任务状态变化时整体替换以驱动 UI 刷新。
class TaskQueueState {
  const TaskQueueState({this.tasks = const []});

  /// 新任务在前。
  final List<BackgroundTask> tasks;

  bool get isBusy => tasks.any((task) => task.isActive);

  int get activeCount => tasks.where((task) => task.isActive).length;

  BackgroundTask? get current {
    for (final task in tasks) {
      if (task.status == TaskStatus.running) return task;
    }
    for (final task in tasks) {
      if (task.status == TaskStatus.queued) return task;
    }
    return null;
  }

  BackgroundTask? activeTaskFor(String toolId) {
    for (final task in tasks) {
      if (task.toolId == toolId && task.isActive) return task;
    }
    return null;
  }
}

/// 串行后台任务队列：同一时间只执行一个任务，避免安装冲突。
class TaskQueueNotifier extends Notifier<TaskQueueState> {
  final List<BackgroundTask> _tasks = [];
  bool _pumping = false;
  int _sequence = 0;

  @override
  TaskQueueState build() {
    ref.onDispose(() {
      for (final task in _tasks) {
        task.removeListener(_onTaskChanged);
        task.dispose();
      }
      _tasks.clear();
    });
    return const TaskQueueState();
  }

  BackgroundTask enqueue({
    required String title,
    required Future<void> Function(TaskContext context) action,
    Map<String, Object?> meta = const {},
  }) {
    _sequence += 1;
    final task = BackgroundTask(
      id: 'task_${DateTime.now().millisecondsSinceEpoch}_$_sequence',
      title: title,
      action: action,
      meta: meta,
    );
    _tasks.add(task);
    task.addListener(_onTaskChanged);
    _onTaskChanged();
    _pump();
    return task;
  }

  void clearFinished() {
    final removed = _tasks.where((task) => !task.isActive).toList();
    for (final task in removed) {
      task.removeListener(_onTaskChanged);
      _tasks.remove(task);
    }
    if (removed.isNotEmpty) _onTaskChanged();
  }

  void cancelAll() {
    for (final task in _tasks) {
      if (task.isActive) task.cancel();
    }
  }

  void _onTaskChanged() {
    if (!ref.mounted) return;
    state = TaskQueueState(tasks: List.unmodifiable(_tasks.reversed.toList()));
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (true) {
        BackgroundTask? next;
        for (final task in _tasks) {
          if (task.status == TaskStatus.queued) {
            next = task;
            break;
          }
        }
        if (next == null) break;
        await next.run();
        if (ref.read(settingsProvider).autoClearDownloadCache) {
          await DataPaths.clearDownloadsCache();
        }
      }
    } finally {
      _pumping = false;
      _onTaskChanged();
    }
  }
}

final taskQueueProvider = NotifierProvider<TaskQueueNotifier, TaskQueueState>(
  TaskQueueNotifier.new,
);
