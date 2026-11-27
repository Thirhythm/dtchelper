import 'package:path/path.dart' as p;

import '../system/process_runner.dart';
import '../tasks/task.dart';

/// 创建与删除 Windows 开始菜单/桌面快捷方式。
///
/// 安装与卸载共用同一套脚本，避免两处逻辑不一致。
class ShortcutManager {
  ShortcutManager._();

  static Future<void> create({
    required String name,
    required String target,
    required List<String> args,
    required bool createDesktop,
    required TaskContext context,
  }) async {
    final fileName = ProcessRunner.psQuote('$name.lnk');
    final desktopBlock = createDesktop
        ? r'''
$desktop = [Environment]::GetFolderPath('Desktop')
$desktopState = New-Shortcut (Join-Path $desktop $fileName)
Write-Output ('DESKTOP=' + $desktopState)
'''
        : '';
    final script =
        '''
\$ErrorActionPreference = 'Stop'
\$shell = New-Object -ComObject WScript.Shell
function New-Shortcut([string]\$path) {
  if (Test-Path -LiteralPath \$path) { return 'exists' }
  \$lnk = \$shell.CreateShortcut(\$path)
  \$lnk.TargetPath = ${ProcessRunner.psQuote(target)}
  \$lnk.WorkingDirectory = ${ProcessRunner.psQuote(p.dirname(target))}
  \$lnk.Arguments = ${ProcessRunner.psQuote(args.join(' '))}
  \$lnk.IconLocation = ${ProcessRunner.psQuote('$target,0')}
  \$lnk.Save()
  return 'created'
}
\$programs = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'
\$startState = New-Shortcut (Join-Path \$programs $fileName)
Write-Output ('START=' + \$startState)
$desktopBlock''';

    final result = await ProcessRunner.powershell(
      script,
      timeout: const Duration(seconds: 60),
    );
    if (!result.ok) {
      context.warning('创建快捷方式失败：${result.combined}');
      return;
    }

    final output = result.stdout.toUpperCase();
    if (output.contains('START=CREATED')) {
      context.success('已创建开始菜单快捷方式：$name');
    } else if (output.contains('START=EXISTS')) {
      context.log('开始菜单快捷方式已存在：$name');
    }
    if (!createDesktop) return;
    if (output.contains('DESKTOP=CREATED')) {
      context.success('已创建桌面快捷方式：$name');
    } else if (output.contains('DESKTOP=EXISTS')) {
      context.log('桌面快捷方式已存在：$name');
    }
  }

  static Future<void> remove({
    required String name,
    required TaskContext context,
  }) async {
    final fileName = ProcessRunner.psQuote('$name.lnk');
    final script =
        '''
\$ErrorActionPreference = 'SilentlyContinue'
\$targets = @(
  (Join-Path (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs') $fileName),
  (Join-Path ([Environment]::GetFolderPath('Desktop')) $fileName)
)
foreach (\$target in \$targets) {
  if (Test-Path -LiteralPath \$target) {
    Remove-Item -LiteralPath \$target -Force
    Write-Output ('REMOVED=' + \$target)
  }
}
''';
    final result = await ProcessRunner.powershell(
      script,
      timeout: const Duration(seconds: 30),
    );
    if (!result.ok) {
      context.warning('清理快捷方式失败：${result.combined}');
      return;
    }
    if (result.stdout.contains('REMOVED=')) {
      context.log('已删除 $name 快捷方式');
    }
  }
}
