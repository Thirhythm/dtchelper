import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/registry/tool_registry.dart';
import 'core/system/data_paths.dart';
import 'providers/flows_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/toolchains_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer();
  // 启动阶段任一步失败都不应阻止界面显示。
  try {
    await DataPaths.ensure();
  } catch (_) {}
  try {
    await ToolRegistry.load();
  } catch (_) {}
  try {
    await container.read(settingsProvider.notifier).load();
  } catch (_) {}
  try {
    await container.read(flowsProvider.notifier).load();
  } catch (_) {}
  unawaited(container.read(toolchainsProvider.notifier).refresh());
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const DtcHelperApp(),
    ),
  );
}
