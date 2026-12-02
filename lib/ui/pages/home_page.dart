import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/settings_provider.dart';
import '../../providers/toolchains_provider.dart';
import '../widgets/tool_group_list.dart';

/// 首页：仅展示本应用安装过的工具链。
class HomePage extends ConsumerWidget {
  const HomePage({super.key, required this.onOpenInstall});

  final VoidCallback onOpenInstall;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(settingsProvider).installs;
    final infos = ref
        .watch(toolchainsProvider)
        .sortedInfos
        .where((info) => records.containsKey(info.definition.id))
        .toList();

    return ScaffoldPage(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      header: PageHeader(
        title: const Text('已配置工具链'),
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
      content: infos.isEmpty
          ? _EmptyState(onInstall: onOpenInstall)
          : SingleChildScrollView(
              padding: const EdgeInsets.only(top: 8, bottom: 24),
              child: ToolGroupList(infos: infos, scope: 'home'),
            ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onInstall});

  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final secondary = FluentTheme.of(context).resources.textFillColorSecondary;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(FluentIcons.package, size: 36, color: secondary),
          const SizedBox(height: 12),
          Text('暂无已配置工具链', style: TextStyle(color: secondary)),
          const SizedBox(height: 16),
          FilledButton(onPressed: onInstall, child: const Text('去安装')),
        ],
      ),
    );
  }
}
