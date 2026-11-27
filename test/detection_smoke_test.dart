import 'dart:io';

import 'package:dtchelper/core/detection/tool_detector.dart';
import 'package:dtchelper/core/registry/tool_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('检测本机全部工具链', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await ToolRegistry.load();
    final infos = await const ToolDetector().detectAll();
    expect(infos.length, ToolRegistry.tools.length);
    for (final info in infos) {
      if (info.isInstalled) {
        if (info.definition.detectVersion) {
          expect(info.version, isNotNull, reason: info.definition.name);
        }
        expect(info.executablePath, isNotNull, reason: info.definition.name);
        expect(File(info.executablePath!).existsSync(), isTrue, reason: info.definition.name);
      }
    }
    // 输出现有环境，便于人工确认检测结果。
    for (final info in infos) {
      // ignore: avoid_print
      print('${info.definition.name}: ${info.state.name} ${info.version ?? ''} ${info.executablePath ?? ''}');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
