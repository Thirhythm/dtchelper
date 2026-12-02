import 'package:fluent_ui/fluent_ui.dart';

import '../../core/models/tool_definition.dart';
import '../../core/models/toolchain_info.dart';
import 'tool_card.dart';

/// 各页面分类栏目的折叠状态（页面作用域 → 已折叠的分类），切换页面后仍保留。
final Map<String, Set<String>> _collapsedCategories = {};

/// 按类别分组展示工具链卡片。
class ToolGroupList extends StatelessWidget {
  const ToolGroupList({super.key, required this.infos, required this.scope});

  final List<ToolchainInfo> infos;

  /// 页面作用域，用于区分不同页面的折叠状态。
  final String scope;

  @override
  Widget build(BuildContext context) {
    final groups = <ToolCategory, List<ToolchainInfo>>{};
    for (final category in ToolCategory.values) {
      final items = [
        for (final info in infos)
          if (info.definition.category == category) info,
      ];
      if (items.isNotEmpty) groups[category] = items;
    }
    final entries = groups.entries.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < entries.length; index++) ...[
          _CategorySection(
            key: ValueKey(entries[index].key),
            scope: scope,
            label: entries[index].key.label,
            infos: entries[index].value,
          ),
          if (index < entries.length - 1) const SizedBox(height: 12),
        ],
      ],
    );
  }
}

/// 可折叠的工具链分类。
class _CategorySection extends StatelessWidget {
  const _CategorySection({
    super.key,
    required this.scope,
    required this.label,
    required this.infos,
  });

  final String scope;
  final String label;
  final List<ToolchainInfo> infos;

  @override
  Widget build(BuildContext context) {
    return Expander(
      initiallyExpanded: !(_collapsedCategories[scope]?.contains(label) ?? false),
      onStateChanged: (expanded) {
        final collapsed = _collapsedCategories.putIfAbsent(scope, () => <String>{});
        if (expanded) {
          collapsed.remove(label);
        } else {
          collapsed.add(label);
        }
      },
      header: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: FluentTheme.of(context).resources.textFillColorSecondary,
        ),
      ),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 420,
            mainAxisExtent: 206,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: infos.length,
          itemBuilder: (context, itemIndex) {
            return ToolCard(info: infos[itemIndex]);
          },
        ),
      ),
    );
  }
}
