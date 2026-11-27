import 'package:fluent_ui/fluent_ui.dart';

import '../../core/models/tool_definition.dart';
import '../../core/models/toolchain_info.dart';
import 'tool_card.dart';

/// 按类别分组展示工具链卡片。
class ToolGroupList extends StatelessWidget {
  const ToolGroupList({super.key, required this.infos});

  final List<ToolchainInfo> infos;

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
          _CategoryTitle(label: entries[index].key.label),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisExtent: 206,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: entries[index].value.length,
            itemBuilder: (context, itemIndex) {
              return ToolCard(info: entries[index].value[itemIndex]);
            },
          ),
          if (index < entries.length - 1) const SizedBox(height: 16),
        ],
      ],
    );
  }
}

class _CategoryTitle extends StatelessWidget {
  const _CategoryTitle({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: FluentTheme.of(context).resources.textFillColorSecondary,
        ),
      ),
    );
  }
}
