import 'package:fluent_ui/fluent_ui.dart';

import 'pages/home_page.dart';
import 'pages/install_page.dart';
import 'pages/settings_page.dart';
import 'widgets/task_center.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  void _select(int index) => setState(() => _index = index);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: NavigationView(
            pane: NavigationPane(
              selected: _index,
              onChanged: _select,
              items: [
                PaneItem(
                  icon: const Icon(FluentIcons.home),
                  title: const Text('首页'),
                  body: HomePage(onOpenInstall: () => _select(1)),
                ),
                PaneItem(
                  icon: const Icon(FluentIcons.download),
                  title: const Text('工具链安装'),
                  body: const InstallPage(),
                ),
              ],
              footerItems: [
                PaneItem(
                  icon: const Icon(FluentIcons.settings),
                  title: const Text('设置'),
                  body: const SettingsPage(),
                ),
              ],
            ),
          ),
        ),
        const TaskDock(),
      ],
    );
  }
}
