import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/detection/tool_detector.dart';
import '../core/flow/flow_engine.dart';
import '../core/installer/install_service.dart';
import '../core/installer/uninstall_service.dart';
import '../core/installer/version_resolver.dart';
import '../core/system/archive_extractor.dart';
import '../core/system/download_client.dart';
import '../core/system/environment_service.dart';
import '../core/system/process_runner.dart';

/// 基础设施服务，供各状态 Notifier 复用。
final downloadClientProvider = Provider<DownloadClient>((ref) => const DownloadClient());

final archiveExtractorProvider = Provider<ArchiveExtractor>((ref) => const ArchiveExtractor());

final environmentServiceProvider = Provider<EnvironmentService>((ref) => const EnvironmentService());

final toolDetectorProvider = Provider<ToolDetector>((ref) => const ToolDetector());

final versionResolverProvider = Provider<VersionResolver>(
  (ref) => VersionResolver(ref.watch(downloadClientProvider)),
);

final installServiceProvider = Provider<InstallService>(
  (ref) => InstallService(
    downloads: ref.watch(downloadClientProvider),
    extractor: ref.watch(archiveExtractorProvider),
    environment: ref.watch(environmentServiceProvider),
    resolver: ref.watch(versionResolverProvider),
  ),
);

final uninstallServiceProvider = Provider<UninstallService>(
  (ref) => UninstallService(
    environment: ref.watch(environmentServiceProvider),
  ),
);

final flowEngineProvider = Provider<FlowEngine>(
  (ref) => FlowEngine(
    downloads: ref.watch(downloadClientProvider),
    extractor: ref.watch(archiveExtractorProvider),
    environment: ref.watch(environmentServiceProvider),
  ),
);

/// 在资源管理器中打开目录。
final openDirectoryProvider = Provider<Future<void> Function(String path)>(
  (ref) => (path) => ProcessRunner.run('explorer.exe', [path]),
);
