import 'package:fluent_ui/fluent_ui.dart';

import 'ui/app_shell.dart';
import 'ui/theme.dart';

class DtcHelperApp extends StatelessWidget {
  const DtcHelperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return FluentApp(
      title: 'DTC Helper',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const AppShell(),
    );
  }
}
