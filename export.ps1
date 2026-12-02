# 导出 Windows Release 包：构建 -> 复制 VC++ 运行库（App-local）-> 校验依赖 DLL -> 压缩到用户 Downloads 目录
# 用法： powershell -ExecutionPolicy Bypass -File .\export.ps1
[CmdletBinding()]
param(
    [string]$OutputDir = (Join-Path $env:USERPROFILE 'Downloads')
)

$ErrorActionPreference = 'Stop'
$projectRoot = $PSScriptRoot
$releaseDir = Join-Path $projectRoot 'build\windows\x64\runner\Release'

# 查找 VC++ 运行库目录：优先 VS Redist（与构建工具集版本一致），回退系统已安装运行库
function Get-VcRuntimeDir {
    $crtDirs = @()
    if ($env:VCToolsRedistDir) {
        $crtDirs += Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue
    }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $vsPaths = & $vswhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        foreach ($vsPath in $vsPaths) {
            $redistRoot = Join-Path $vsPath 'VC\Redist\MSVC'
            if (-not (Test-Path $redistRoot)) { continue }
            $versionDirs = Get-ChildItem $redistRoot -Directory |
                Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending
            foreach ($versionDir in $versionDirs) {
                $crtDirs += Get-ChildItem (Join-Path $versionDir.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue
            }
        }
    }
    foreach ($dir in $crtDirs) {
        if (Test-Path (Join-Path $dir.FullName 'msvcp140.dll')) { return $dir.FullName }
    }
    if (Test-Path (Join-Path $env:WINDIR 'System32\msvcp140.dll')) {
        return (Join-Path $env:WINDIR 'System32')
    }
    return $null
}

Push-Location $projectRoot
try {
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        throw '未找到 flutter 命令，请确认 Flutter SDK 已加入 PATH'
    }

    # 从 windows/CMakeLists.txt 解析应用名（exe 名称）
    $cmakeFile = Join-Path $projectRoot 'windows\CMakeLists.txt'
    if (-not (Test-Path $cmakeFile)) {
        throw '未找到 windows/CMakeLists.txt，请确认这是 Flutter Windows 桌面项目'
    }
    $cmake = Get-Content $cmakeFile -Raw -Encoding UTF8
    if ($cmake -notmatch 'set\(BINARY_NAME\s+"([^"]+)"\)') {
        throw '无法从 windows/CMakeLists.txt 解析 BINARY_NAME'
    }
    $appName = $Matches[1]

    # 从 pubspec.yaml 读取版本号（不含 build 号）
    $pubspec = Get-Content (Join-Path $projectRoot 'pubspec.yaml') -Raw -Encoding UTF8
    if ($pubspec -notmatch '(?m)^version:\s*([0-9][^\s+]*)') {
        throw '无法从 pubspec.yaml 解析版本号'
    }
    $version = $Matches[1]

    Write-Host "构建 Windows Release (v$version) ..." -ForegroundColor Cyan
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build 失败（退出码 $LASTEXITCODE）"
    }

    # 校验产物
    if (-not (Test-Path (Join-Path $releaseDir "$appName.exe"))) {
        throw "未找到构建产物：$releaseDir\$appName.exe"
    }

    # App-local 部署 VC++ 运行库：复制到 exe 同目录，目标机无需安装 VC++ Redist
    $runtimeDlls = @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
    $runtimeDir = Get-VcRuntimeDir
    if (-not $runtimeDir) {
        throw '未找到 VC++ 运行库（msvcp140.dll），请安装 Visual Studio 的 MSVC 工具集或 VC++ Redistributable'
    }
    Write-Host "复制 VC++ 运行库（App-local）：$runtimeDir" -ForegroundColor Cyan
    foreach ($dll in $runtimeDlls) {
        $src = Join-Path $runtimeDir $dll
        if (-not (Test-Path $src)) {
            throw "运行库文件缺失：$src"
        }
        Copy-Item $src -Destination (Join-Path $releaseDir $dll) -Force
    }

    # 校验核心依赖与 App-local 运行库（插件 DLL 由构建生成，不在此硬编码）
    $requiredDlls = @('flutter_windows.dll') + $runtimeDlls
    foreach ($dll in $requiredDlls) {
        if (-not (Test-Path (Join-Path $releaseDir $dll))) {
            throw "缺少必需依赖：$dll"
        }
    }

    if (-not (Test-Path $OutputDir)) {
        New-Item -ItemType Directory -Path $OutputDir | Out-Null
    }

    $zipPath = Join-Path $OutputDir "$appName-$version-windows-x64.zip"
    if (Test-Path $zipPath) {
        Remove-Item $zipPath -Force
    }

    Write-Host "压缩产物到 $zipPath ..." -ForegroundColor Cyan
    Compress-Archive -Path (Join-Path $releaseDir '*') -DestinationPath $zipPath -CompressionLevel Optimal

    $sizeMb = (Get-Item $zipPath).Length / 1MB
    Write-Host ("完成：{0}（{1:N1} MB）" -f $zipPath, $sizeMb) -ForegroundColor Green
}
finally {
    Pop-Location
}
