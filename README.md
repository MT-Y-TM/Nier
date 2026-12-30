<p align="center">
  <img src="assests/app_logo.png" alt="Nier Logo" width="150" />
</p>

<h1 align="center">Nier</h1>

<p align="center">一个简洁、够用的跨平台代理客户端</p>

## 这是什么

Nier 是一款跨平台的代理客户端。连接后它会接管设备的网络流量，按你的订阅规则自动选择线路。并且支持非常高自定义主题的能力，~~【自定义是你需要的全部】~~ 
目前支持  Android 与 Windows 。后续会考虑跟进 iOS、Mac OS、Linux 等平台。
你的下一款代理软件不必再进行寻找，只要使用了 Nier 就不再需要思考什么平台换什么代理软件。当然本项目是根据前辈们的应用搭建出来的，在这里需要特别鸣谢 Clash party、Clash verge、Flclash、Mihomo（排名不分前后，因为我自己使用了之后才觉得一些功能应该集成到一起并进行一定的改进，然后向全平台进发，解决有的时候在一端有非常好用的代理软件，但去到另一个平台无法体验到很好用的软件的问题）
可以做到全平台的核心功能全部都能够使用。我将其称之为 **⌈轮椅⌋**
本应用对内存小的设备非常友好，在 Windows 上实测到完全关闭 UI 时，整体内存使用（含 mihomo 内核运行）不超过 40MB。Android 端在平稳在后台时，内存占用为 130 MB左右。

## 界面预览

### 演示动画

| Windows 桌面端 | Android 移动端 |
| :---: | :---: |
| ![Windows 演示](docs/screenshots/windows-demo.gif) | ![Android 演示](docs/screenshots/android-demo.gif) |

### Windows 桌面端

| 首页 | 代理 | 连接 |
| :---: | :---: | :---: |
| ![Windows 首页](docs/screenshots/windows-home.png) | ![Windows 代理](docs/screenshots/windows-proxies.png) | ![Windows 连接](docs/screenshots/windows-connections.png) |

| 单应用网络监控（Debug） | 导出为分流模板 | 覆写模块 |
| :---: | :---: | :---: |
| ![Windows 单应用监控](docs/screenshots/windows-app-monitor.png) | ![Windows 导出分流模板](docs/screenshots/windows-export-template.png) | ![Windows 覆写](docs/screenshots/windows-overrides.png) |

| 覆写规则编辑与分流模板 | 设置 | |
| :---: | :---: | :---: |
| ![Windows 覆写编辑](docs/screenshots/windows-override-editor.png) | ![Windows 设置](docs/screenshots/windows-settings.png) | |

### Android 移动端

| 首页 | 代理 | 连接 |
| :---: | :---: | :---: |
| ![Android 首页](docs/screenshots/android-home.png) | ![Android 代理](docs/screenshots/android-proxies.png) | ![Android 连接](docs/screenshots/android-connections.png) |

| 单应用网络监控（Debug） | 导出为分流模板 | 覆写模块 |
| :---: | :---: | :---: |
| ![Android 单应用监控](docs/screenshots/android-app-monitor.png) | ![Android 导出分流模板](docs/screenshots/android-export-template.png) | ![Android 覆写](docs/screenshots/android-overrides.png) |

| 覆写规则编辑与分流模板 | 设置 | |
| :---: | :---: | :---: |
| ![Android 覆写编辑](docs/screenshots/android-override-editor.png) | ![Android 设置](docs/screenshots/android-settings.png) | |

## 功能

- **订阅**：支持链接导入与 YAML 粘贴、多配置管理、编辑名称/链接/配置内容、单配置一键立即刷新与独立定时自动刷新（默认 30 分钟，可选是否走代理更新）
- **模式**：直连 / 规则 / 全局三种模式随时切换
- **节点**：按分组选择节点，支持可调节并发的延迟测速、单节点点击单独测速、一键定位当前使用中节点、连接后自动选择最低延迟节点与断连自动容错切换（20 秒冷却）、自动策略组手动指定节点、按窗口宽度自适应多列展示、多种排序方式，并持久记住展示偏好与每个分组最近的选择
- **分流**（Android / Windows）：支持应用级黑白名单（仅代理所选 / 所选直连，已选应用置顶、后台异步加载不卡顿）；Windows 端额外支持枚举系统已安装应用、拖入 `.lnk` 快捷方式或 `.exe`、浏览与手动输入路径/进程名，基于 `PROCESS-PATH` / `PROCESS-NAME` 生效；覆写中每个模块支持独立的自定义分流模板，多目标节点自动生成 `url-test` 分组自动切换可用节点，错误项自动容错忽略
- **单应用网络监控**（Android / Windows）：在「连接」页点击标题单选目标应用即可实时抓包监听，支持去重域名快速筛选、实时日志查看与一键导出为新建或合并覆写模板；Android 切去目标应用调试再切回时保持监控页存活并持续采集
- **覆写**：不修改原始订阅，也能调整规则、DNS、代理组、TUN 与通用参数；规则支持批量编辑、注释、实时语法检查、快速录入、查找替换（区分大小写与撤销）、Clash Verge / Clash Party 规则导入导出与动作合法性校验，完整路径自动生成 `PROCESS-PATH`，保存后自动生效，编辑页支持平滑滚动
- **内置 MCP 服务**（Android / Windows）：设置 → 高级功能 → MCP 服务，基于 Streamable HTTP（默认 `http://127.0.0.1:19780/mcp`，可修改端口与允许局域网访问），使用随机 Bearer Token 鉴权；提供 17 个工具，覆盖状态/启停/模式、订阅与节点、延迟测速、连接（含 `process` / `process_path` 字段）与日志排障、规则校验、覆写读写与热重载、`routing-templates` 模板及 `nier_help` 指引；内置本地审计日志（默认 `10 MB`，上限 `500 MB` 数字输入框，超限自动淘汰旧记录并支持查看与清空）
- **自动化与性能**：支持定时测速并自动切换最低延迟节点；保存内核设置后若正在运行自动后台重载；应用最小化或隐藏后台时释放界面树、图片缓存与多余日志并降低 GPU/内存占用（保留代理服务），恢复显示后自动重建
- **网络**：主页面支持左右滑动切换（无闪烁平滑过渡）；首页模式切换采用液态玻璃页签；实时上下行速度、连接列表（固定搜索框、按条件与升降序独立排序）与断开、日志查看与关键字搜索
- **通知栏与快捷磁贴**（Android）：标题行右侧展示当前连接节点与延迟，正文显示实时速度、本次连接流量、内存占用与工作模式；支持系统控制中心快捷磁贴一键启停并实时同步状态
- **桌面体验**（Windows）：支持 **TUN 虚拟网卡模式**（`mixed` / `system` / `gvisor`、计划任务 `Highest` 开机静默提权自启、启动阶段严格提权校验、关机重启后自动恢复上次连接状态）；单实例锁与版本冲突提示；系统托盘菜单（订阅二级菜单、连接/断开、模式切换、快速测速）；原生/透明/纯色/渐变/图片五档窗口标题栏与独立四角窗口圆角；Accordion 弹性最大化/还原动画、macOS 风格 Genie 最小化与 CRT 退出动画、拖拽缩放防抖；统一关闭窗口询问弹窗（支持记住默认行为）；可拖拽并记忆宽度的侧边栏（支持折叠与卡片式展开形态切换）
- **外观与动效**：主题设置独立分卡（亮暗模式 / 液态玻璃 / 字体 / 背景设置 / 窗口标题栏 / 控件圆角）；内置液态玻璃果冻 `NierSelect` 下拉选择框与 `NierMenuButton` 弹出菜单，全局按钮高度（`42px`）与输入框圆角严格跟随主题；背景图自适应最小覆盖解码与壁纸自适应遮罩；可开启「更好看的动画！」果冻弹簧动效
- **更新**：整合在「关于」页面中，Android 与 Windows 均通过 GitHub Releases Atom Feed 检查新版本，下载后可直接拉起安装器安装并支持清理已下载的安装包缓存；外部资源支持并发下载、进度展示、取消与自定义下载源

## 技术栈

Flutter（Dart）· Riverpod · 内嵌 [mihomo](https://github.com/MetaCubeX/mihomo)（Go）内核 ·
Android VPNService / TUN · 本地私密存储

## Windows

Windows 桌面端构建、运行方式与平台差异见 [`docs/WINDOWS.md`](docs/WINDOWS.md)。

## 下载

前往 [Releases](https://github.com/MT-Y-TM/Nier/releases) 下载最新 Android APK、Windows 安装包（`*-windows-x64-setup.exe`）或 Windows 便携 ZIP。
Android 目前仅支持 arm64-v8a 设备（如有需求我后续会新增编译包）。Windows 安装器为简体中文向导（基于 Inno Setup，升级时自动关闭运行中的进程、记忆安装目录并保留 `data` 用户数据）；便携 ZIP 解压后直接运行 `nier.exe`，配置同样保存在同级 `data` 目录。

## 使用提示

1. 首次使用：在首页导入订阅链接，等待配置下载完成；
2. 点击首页中间的开关连接，首次连接需要允许系统的 VPN 请求；
3. 规则模式下流量由规则自动分流，默认出口是规则里最后的 `MATCH` 分组；
4. 全局模式下所有流量都走 `GLOBAL` 分组，可在「代理」页切换节点；
5. 想在不改动订阅的前提下调整配置，可到「覆写」页创建模块并挂载到当前配置。

## 反馈

遇到问题或有功能建议，欢迎在 [Issues](https://github.com/MT-Y-TM/Nier/issues) 反馈。

## 许可

本项目内嵌的 [mihomo](https://github.com/MetaCubeX/mihomo) 以 GPL-3.0 许可发布。

## 关于软件名字的由来

~~其实通过图标你也知道为什么了~~
因为我在开始写这个软件的时候 《尼尔：机械纪元》 steam 上终于更新官中了，然后在体验这款游戏的时候，我很喜欢，于是我习惯性的将当时我比较喜欢的东西的名字直接拿过来给自己的账号/软件取名
真有你的啊！SE！
