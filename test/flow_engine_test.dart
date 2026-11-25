import 'dart:io';

import 'package:dtchelper/core/flow/flow_config.dart';
import 'package:dtchelper/core/flow/flow_engine.dart';
import 'package:dtchelper/core/system/archive_extractor.dart';
import 'package:dtchelper/core/system/download_client.dart';
import 'package:dtchelper/core/system/environment_service.dart';
import 'package:dtchelper/core/tasks/task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('流程引擎执行 mkdir / run / delete 步骤', () async {
    final target = p.join(
      Platform.environment['TEMP'] ?? Directory.systemTemp.path,
      'dtc-flow-test-${DateTime.now().microsecondsSinceEpoch}',
    );

    final flow = FlowParser.parse('''
schema: 1
name: 引擎测试
variables:
  target: ${target.replaceAll('\\', '/')}
steps:
  - name: 创建目录
    type: mkdir
    path: \${target}
  - name: 输出内容
    type: run
    command: cmd
    args: [/c, echo, hello-flow]
  - name: 删除目录
    type: delete
    path: \${target}
''', id: 'engine-test');

    expect(flow.hasErrors, isFalse, reason: flow.issues.map((issue) => issue.message).join('; '));

    final task = BackgroundTask(id: 'task', title: 'flow', action: (_) async {});
    addTearDown(task.dispose);
    final engine = FlowEngine(
      downloads: const DownloadClient(),
      extractor: const ArchiveExtractor(),
      environment: const EnvironmentService(),
    );
    await engine.run(flow, TaskContext(task));

    expect(Directory(target).existsSync(), isFalse);
    expect(task.logs.any((entry) => entry.message.contains('hello-flow')), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
