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
  await DataPaths.ensure();
  await ToolRegistry.load();
  await container.read(settingsProvider.notifier).load();
  await container.read(flowsProvider.notifier).load();
  unawaited(container.read(toolchainsProvider.notifier).refresh());
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const DtcHelperApp(),
    ),
  );
}
