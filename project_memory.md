# dtcHelper 项目记忆

## 项目定位
Flutter Windows 桌面应用：本地开发者工具链的检测、安装与配置助手。

## 已确认需求（2026-11-24）
1. 首页展示本地工具链检测结果，并支持管理（重装/升级/打开目录）。
2. 支持安装语言 SDK、开发工具包、编辑器。
3. 安装/配置在应用内后台任务队列执行，不阻塞 UI，可查看实时进度与日志。
4. 支持导入自定义 YAML 配置流程文件，加载时做 Schema 结构校验。
5. 下载支持镜像源，内置常用国内镜像并允许用户自定义。

## 首期范围（已与用户确认）
- 工具：Node.js LTS + npm、Python 3.13 + pip、JDK 21 (Temurin)、Go、VS Code。
- 安装方式：
  - 用户级：官方压缩包解压到用户目录 + 修改用户 PATH，免管理员。
  - 系统级：官方安装包静默安装，需要 UAC 提权。
  - 两种都支持，按工具/用户选择。
  - 系统级不使用 winget，仅官方安装包。
- 版本策略：单版本（每类工具一个推荐 LTS），支持重装/升级，不做多版本共存/切换。
- 镜像：内置 npmmirror、清华 TUNA、Aliyun、goproxy.cn 等，支持自定义镜像 URL。
- 配置流程格式：YAML + 自定义 Schema 校验。

## 技术约定
- Flutter / Dart，Windows 桌面；状态管理使用 ChangeNotifier，不引入重框架。
- 目录结构：
  - lib/core/models、core/registry、core/detection、core/installer、core/tasks、core/flow、core/mirror、core/download、core/system
  - lib/services
  - lib/ui/pages、ui/widgets
- 持久化：%APPDATA%\dtcHelper（settings.json、flows/、downloads/、logs/）。
- 所有下载/安装/命令执行统一走后台 TaskQueue（Dart 异步 + Process.start），UI 只订阅状态。
- 系统级安装通过 PowerShell `Start-Process -Verb RunAs` 提权，输出重定向到临时日志轮询。

## 阶段计划
- P0 工程骨架：依赖、主题、路由、Windows 窗口配置、数据目录。
- P1 工具链检测：注册表/常见目录/PATH + 版本探测，首页卡片展示。
- P2 后台任务队列：任务模型、日志/进度流、下载（断点/进度）、解压、PATH/环境变量读写。
- P3 安装流程：用户级便携安装 + 系统级静默安装（UAC）。
- P4 YAML 配置流程引擎：解析、Schema 校验、变量替换、步骤执行、导入/保存/运行。
- P5 镜像源：内置镜像定义、选择/自定义、设置页。
- P6 编辑器（VS Code）安装、扩展配置、整体验证与构建。

## 实现约定补充
- 受管便携安装：%LOCALAPPDATA%\dtcHelper\toolchains\<toolId>\current，版本记录在 current.txt。
- 流程步骤类型：download / extract / run / path / env / mkdir / copy / delete；env 使用 key/value（步骤展示名仍用 name）。
- 内置变量：APPDATA、LOCALAPPDATA、USERPROFILE、TEMP、APP_ROOT、TOOLCHAINS、DOWNLOADS、FLOWS。
- 目录：lib/core/{models,registry,detection,installer,tasks,flow,mirror(settings),system}、lib/services、lib/ui/{pages,widgets}。
- 版本解析：Node 用 index.json；Python 用目录列表并 HEAD 校验安装器；JDK 用 Adoptium assets API；Go 用 dl JSON；VS Code 用 latest 重定向。
- 用户级安装：Node/JDK/Go 解压 zip；Python/VS Code 用官方安装器安装到用户目录。
- 系统级安装：msiexec /qn 或安装器静默参数，经 PowerShell RunAs 提权。

## UI 改版约定（2026-11-24）
- 设计系统切换为 Fluent UI（fluent_ui 4.17.0），跟随系统明暗，强调色系统蓝；不再直接依赖 material_ui。
- 侧边栏：首页、工具链安装；设置固定在侧边栏底部；窗口底部保留任务状态栏。
- 首页仅展示“本应用安装过”的工具链：安装成功后在 settings.json 的 `installs` 中记录（scope/version/installedAt），首页按记录过滤。
- 工具链安装页：展示全部工具（安装/升级/重新安装），页面下方用 Expander 内嵌自定义 YAML 流程（导入、运行、删除、流程目录）。
- UI 文案极致精简：移除页面副标题、卡片描述、汇总标签与长提示，只保留标题、状态、版本、路径和操作。
- 安装对话框、任务中心、设置页均改用 Fluent 控件；错误提示用 ContentDialog/InfoBar，不再使用 SnackBar。

## 当前进度（2026-11-24）
- P0-P6 首期功能已全部实现。
- Fluent UI 改版完成；flutter analyze 无问题；flutter test 11 项全部通过；flutter build windows --release 成功：build\windows\x64\runner\Release\dtchelper.exe。
- 已验证镜像版本解析（Node 26.13.1 / Python 3.13.17 / JDK 21.0.13.1+2 / Go 1.27.4 / VS Code latest）及下载地址可达。
- 未实测：真实安装落盘、UAC 提权、系统级静默安装、VS Code 完整下载；需在真实环境手动验证（避免擅自改动当前本机环境）。
- 2026-11-24 调整：镜像源定义下沉到各工具配置（ToolDefinition.mirrors/defaultMirrorId），删除 mirror_registry 与 settings.json 的 mirrorIds/customMirrorUrls；设置页不再配置镜像源；安装对话框仅在配置多个下载源时显示“下载源”，单一官方源（VS Code）不显示。

