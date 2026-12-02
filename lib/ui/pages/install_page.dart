import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/registry/tool_registry.dart';
import '../../providers/toolchains_provider.dart';
import '../widgets/flow_section.dart';
import '../widgets/tool_group_list.dart';

/// 工具链安装页：推荐工具安装 + 可展开的自定义流程。
class InstallPage extends ConsumerWidget {
  const InstallPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final infos = ref.watch(toolchainsProvider).sortedInfos;

    return ScaffoldPage(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      header: PageHeader(
        title: const Text('工具链安装'),
        commandBar: CommandBar(
          mainAxisAlignment: MainAxisAlignment.end,
          primaryItems: [
            CommandBarButton(
              icon: const Icon(FluentIcons.refresh, size: 14),
              label: const Text('重新检测'),
              onPressed: () => ref.read(toolchainsProvider.notifier).refresh(),
            ),
          ],
        ),
      ),
      content: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (ToolRegistry.issues.isNotEmpty) ...[
              InfoBar(
                severity: InfoBarSeverity.warning,
                title: Text('${ToolRegistry.issues.length} 个工具链配置无效，已跳过'),
                content: const Text('可在设置页重新加载配置并查看详情。'),
              ),
              const SizedBox(height: 12),
            ],
            ToolGroupList(infos: infos, scope: 'install'),
            const SizedBox(height: 16),
            Expander(
              leading: const Icon(FluentIcons.page, size: 14),
              header: const Text('自定义流程'),
              content: const SizedBox(
                height: 400,
                child: FlowSection(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
