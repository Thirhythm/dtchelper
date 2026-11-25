import 'package:flutter/foundation.dart';

enum TaskStatus { queued, running, succeeded, failed, canceled }

enum LogLevel { info, success, warning, error }

class TaskLogEntry {
  TaskLogEntry(this.message, {this.level = LogLevel.info}) : time = DateTime.now();

  final DateTime time;
  final String message;
  final LogLevel level;
}

class TaskCanceledException implements Exception {
  const TaskCanceledException();
  @override
  String toString() => '任务已取消';
}

/// 任务取消令牌。
class CancellationToken {
  bool _canceled = false;
  bool get isCanceled => _canceled;
  void cancel() => _canceled = true;
}

/// 后台任务，持有日志、进度与取消状态。
class BackgroundTask extends ChangeNotifier {
  BackgroundTask({
    required this.id,
    required this.title,
    required this.action,
    this.meta = const {},
  });

  final String id;
  final String title;
  final Map<String, Object?> meta;
  final Future<void> Function(TaskContext context) action;
  final CancellationToken token = CancellationToken();
  final List<TaskLogEntry> logs = [];

  TaskStatus status = TaskStatus.queued;
  double? progress;
  String message = '排队中';
  DateTime? startedAt;
  DateTime? finishedAt;

  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isActive => status == TaskStatus.running || status == TaskStatus.queued;
  String? get toolId => meta['toolId'] as String?;

  void addLog(String text, {LogLevel level = LogLevel.info}) {
    logs.add(TaskLogEntry(text, level: level));
    if (logs.length > 800) {
      logs.removeRange(0, logs.length - 800);
    }
    message = text;
    _notify(force: true);
  }

  void setProgress(double? value, [String? text]) {
    progress = value?.clamp(0.0, 1.0);
    if (text != null) message = text;
    _notify();
  }

  void cancel() {
    if (!isActive) return;
    token.cancel();
    message = '正在取消…';
    _notify(force: true);
  }

  void _notify({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastNotify) < const Duration(milliseconds: 120)) {
      return;
    }
    _lastNotify = now;
    notifyListeners();
  }

  void _setStatus(TaskStatus value, String text) {
    status = value;
    message = text;
    _notify(force: true);
  }

  Future<void> run() async {
    if (status != TaskStatus.queued) return;
    startedAt = DateTime.now();
    _setStatus(TaskStatus.running, '执行中');
    final context = TaskContext(this);

    try {
      context.checkCanceled();
      await action(context);
      if (token.isCanceled) {
        _setStatus(TaskStatus.canceled, '已取消');
      } else {
        progress = 1;
        addLog('任务完成', level: LogLevel.success);
        _setStatus(TaskStatus.succeeded, '已完成');
      }
    } on TaskCanceledException {
      _setStatus(TaskStatus.canceled, '已取消');
    } catch (error, stack) {
      addLog('失败：$error', level: LogLevel.error);
      if (kDebugMode) {
        debugPrint('$stack');
      }
      _setStatus(token.isCanceled ? TaskStatus.canceled : TaskStatus.failed, token.isCanceled ? '已取消' : '执行失败');
    } finally {
      finishedAt = DateTime.now();
      _notify(force: true);
    }
  }
}

/// 传给任务体使用的上下文。
class TaskContext {
  TaskContext(this.task);

  final BackgroundTask task;

  bool get isCanceled => task.token.isCanceled;

  void checkCanceled() {
    if (isCanceled) throw const TaskCanceledException();
  }

  void log(String text, {LogLevel level = LogLevel.info}) => task.addLog(text, level: level);

  void success(String text) => task.addLog(text, level: LogLevel.success);

  void warning(String text) => task.addLog(text, level: LogLevel.warning);

  void error(String text) => task.addLog(text, level: LogLevel.error);

  void progress(double? value, [String? text]) => task.setProgress(value, text);
}
