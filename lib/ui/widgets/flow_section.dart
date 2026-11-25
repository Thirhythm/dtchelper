import 'package:file_selector/file_selector.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/flow/flow_config.dart';
import '../../providers/flows_provider.dart';

/// 安装页下方的自定义 YAML 流程区域。
class FlowSection extends ConsumerStatefulWidget {
  const FlowSection({super.key});

  @override
  ConsumerState<FlowSection> createState() => _FlowSectionState();
}

class _FlowSectionState extends ConsumerState<FlowSection> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final flows = ref.watch(flowsProvider);
    final store = ref.read(flowsProvider.notifier);

    FlowConfig? selected;
    for (final flow in flows) {
      if (flow.id == _selectedId) {
        selected = flow;
        break;
      }
    }
    if (selected == null && flows.isNotEmpty) selected = flows.first;

    return Column(
      children: [
        Row(
          children: [
            const Spacer(),
            Button(onPressed: store.openDirectory, child: const Text('流程目录')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _importFlow, child: const Text('导入 YAML')),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 260,
                child: Card(
                  padding: EdgeInsets.zero,
                  child: flows.isEmpty
                      ? Center(
                          child: Text(
                            '暂无流程',
                            style: TextStyle(
                              color: FluentTheme.of(context).resources.textFillColorSecondary,
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: flows.length,
                          itemBuilder: (context, index) {
                            final flow = flows[index];
                            return _FlowTile(
                              flow: flow,
                              selected: flow.id == selected?.id,
                              onPressed: () => setState(() => _selectedId = flow.id),
                            );
                          },
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Card(
                  padding: const EdgeInsets.all(16),
                  child: selected == null
                      ? Center(
                          child: Text(
                            '请选择流程',
                            style: TextStyle(
                              color: FluentTheme.of(context).resources.textFillColorSecondary,
                            ),
                          ),
                        )
                      : _FlowDetail(
                          flow: selected,
                          onRun: () => store.run(selected!),
                          onDelete: selected.builtin ? null : () => _deleteFlow(selected!),
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _importFlow() async {
    try {
      const typeGroup = XTypeGroup(label: 'YAML 流程文件', extensions: ['yaml', 'yml']);
      final file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null) return;
      final imported = await ref.read(flowsProvider.notifier).importFile(file.path);
      if (!mounted) return;
      setState(() => _selectedId = imported.id);
    } catch (error) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => ContentDialog(
          title: const Text('导入失败'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(child: Text('$error')),
          ),
          actions: [
            Button(onPressed: () => Navigator.of(context).pop(), child: const Text('关闭')),
          ],
        ),
      );
    }
  }

  Future<void> _deleteFlow(FlowConfig flow) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => ContentDialog(
        title: Text('删除「${flow.name}」？'),
        content: const Text('流程文件将被删除。'),
        actions: [
          Button(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('删除')),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(flowsProvider.notifier).delete(flow);
    if (!mounted) return;
    setState(() => _selectedId = null);
  }
}

class _FlowTile extends StatelessWidget {
  const _FlowTile({
    required this.flow,
    required this.selected,
    required this.onPressed,
  });

  final FlowConfig flow;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final color = flow.hasErrors
        ? Colors.red
        : (flow.builtin ? theme.accentColor : theme.resources.textFillColorSecondary);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          color: selected ? theme.accentColor.withValues(alpha: 0.10) : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Icon(
                flow.hasErrors
                    ? FluentIcons.error
                    : (flow.builtin ? FluentIcons.certificate : FluentIcons.document),
                size: 16,
                color: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  flow.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Text(
                '${flow.steps.length}',
                style: TextStyle(
                  fontSize: 12,
                  color: theme.resources.textFillColorSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlowDetail extends StatelessWidget {
  const _FlowDetail({
    required this.flow,
    required this.onRun,
    this.onDelete,
  });

  final FlowConfig flow;
  final VoidCallback onRun;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final secondary = theme.resources.textFillColorSecondary;
    final errors = flow.issues.where((issue) => issue.isError).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                flow.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            if (onDelete != null)
              Tooltip(
                message: '删除流程',
                child: IconButton(
                  onPressed: onDelete,
                  icon: const Icon(FluentIcons.delete, size: 14),
                ),
              ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: flow.isValid ? onRun : null,
              child: const Text('运行'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (errors.isNotEmpty) ...[
          InfoBar(
            title: Text('校验未通过（${errors.length}）'),
            severity: InfoBarSeverity.error,
            content: Text(errors.map((issue) => issue.message).join('\n')),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: ListView.separated(
            itemCount: flow.steps.length,
            separatorBuilder: (context, index) => const Divider(),
            itemBuilder: (context, index) {
              final step = flow.steps[index];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text('${index + 1}', style: TextStyle(fontSize: 12, color: secondary)),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(step.name, style: const TextStyle(fontSize: 13)),
                          Text(
                            _stepSummary(step),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: secondary),
                          ),
                        ],
                      ),
                    ),
                    Text(step.type.toUpperCase(), style: TextStyle(fontSize: 11, color: secondary)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String _stepSummary(FlowStep step) {
    switch (step.type) {
      case 'download':
        return '${step.getString('url') ?? ''} → ${step.getString('dest') ?? ''}';
      case 'extract':
        return '${step.getString('archive') ?? ''} → ${step.getString('dest') ?? ''}';
      case 'run':
        final args = step.getStringList('args');
        return '${step.getString('command') ?? ''}${args.isEmpty ? '' : ' ${args.join(' ')}'}';
      case 'path':
        return '${step.getString('action')} ${step.getString('path')}';
      case 'env':
        return '${step.getString('key')}${step.args.containsKey('value') ? ' = ${step.getString('value')}' : '（删除）'}';
      case 'copy':
        return '${step.getString('from')} → ${step.getString('to')}';
      default:
        return step.getString('path') ?? step.getString('dest') ?? '';
    }
  }
}
