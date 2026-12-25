# Windows 绿色版

Nier Windows 端与 Android 共用同一套 Flutter 界面、订阅/覆写/主题/定时任务代码。

## 构建

环境：

- Flutter 3.50.4（项目内使用 FVM，Dart 3.14.4）
- Visual Studio 2022 Build Tools（含 C++ 桌面开发与 ATL 组件）
- Inno Setup 6（仅构建安装器时需要）
- Windows 10/11 x64

```powershell
# 下载 mihomo v1.19.34 Windows 内核（仓库不提交 61MB 的二进制）
./tool/fetch_windows_core.ps1

.\.fvm\flutter_sdk\bin\flutter.bat pub get
.\.fvm\flutter_sdk\bin\flutter.bat build windows --release
```

产物：

```
build\windows\x64\runner\Release\nier.exe
```

绿色包直接压缩整个 `Release` 目录（包含 `nier.exe`、`core\mihomo.exe`、`data\`）。

### 构建 Inno Setup 安装器

```powershell
& "H:\Flutter_Project\inno_setup\ISCC.exe" "/DMyAppVersion=0.2.2" "/DReleaseDir=..\build\windows\x64\runner\Release" "/DOutputDir=..\build\installer" "installer\nier.iss"
```

安装器特性（[`installer/nier.iss`](../installer/nier.iss)）：

- 简体中文向导（内置 `installer/Languages/ChineseSimplified.isl`，CI 与本地均无需联网下载）；
- 默认安装到 `{localappdata}\Programs\Nier`，无需管理员弹窗，便于应用内更新；
- 固定 `AppId` 记忆上次安装目录，设置 `DisableDirPage=no` 覆盖安装时仍走完整向导；
- 浏览目录保留 `Make New Folder` 按钮，确认后自动补齐 `\Nier` 子目录（不重复拼接）；
- 安装/卸载前自动终止运行中的 `nier.exe` 与 `mihomo.exe`；
- 排除 `data\` 下的订阅、覆写、外部资源、背景图、字体与 `shared_preferences.json`，覆盖升级不丢用户数据。

## 运行方式

Windows 没有 Android VpnService，因此采用：

1. 启动外部 `mihomo.exe`，监听一个本地 mixed-port；
2. 设置当前用户的系统代理（`HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`）指向该端口；
3. 断开连接、关闭窗口时恢复用户原有系统代理。

系统代理对遵循 Windows 代理设置的浏览器/客户端生效；不遵循系统代理的应用不会经过 Nier。
应用关闭时会通过 Runner 读取 `data\core-win\mihomo.pid` 结束本应用启动的内核，
并导入 `data\core-win\restore_proxy.reg` 恢复代理。

## 数据目录

绿色版所有应用数据都位于 exe 同级的 `data\`：

```
<解压目录>\
  nier.exe
  core\mihomo.exe
  data\
    flutter_assets\        Flutter 运行时资源
    profiles\              订阅与覆写文件
    overrides\             覆写模块
    core-win\              运行配置、端口/PID、系统代理备份
    shared_preferences.json
```

整个目录可直接备份、迁移或删除后重新开始。

## 平台差异

Windows 端暂不支持：

- Android 应用级分流（VpnService/UID 过滤）；
- Android 前台通知栏；
- TUN 全局接管（当前仅系统代理；TUN 需要 wintun 与管理员权限，尚未接入）。

Windows 端已支持：

- **应用内更新**：与移动端共用「设置 → 关于 → 应用更新」卡片，检查 GitHub Releases Atom Feed、下载 `nier-*-windows-x64-setup.exe` 安装包、直接拉起安装向导以及清理已下载的安装包缓存；
- 其余订阅、覆写、规则模板（网址/域名）、节点选择与测速、连接列表、日志、主题、定时任务均复用现有逻辑。

## 桌面布局、标题栏、托盘与字体

- 宽 < 700：复用手机底部导航布局；
- 宽 >= 700：左侧侧边栏支持点击 Logo 折叠/展开与拖拽自由调整宽度，记住展开宽度，并带果冻弹簧过渡（在图标 `NavigationRail` 与展开卡片面板间平滑切换）；
- 窗口最小尺寸 400×500，默认 900×640，避免缩到无法显示内容；
- **单实例与版本冲突**：同一时刻仅允许运行一个 Nier 实例，同版本启动直接唤醒已有窗口，不同版本启动会提示先关闭当前实例；
- **窗口标题栏**：在「主题与外观 → 窗口标题栏」中独立设置，支持 `原生`（随系统亮暗切换 DWM 颜色）、`透明`、`纯色`、`渐变`（方向/停止点/模糊可调）与 `图片`（含实时取景编辑器），并开放窗口按钮图标/悬停底色与窗口本体四角独立圆角裁剪；非原生模式下保留边缘缩放且最大化不遮挡任务栏；
- **系统托盘与关闭弹窗**：右键托盘支持订阅二级菜单、连接/断开、模式切换与快速测速；原生与自定义标题栏关闭窗口时统一弹出「本次关闭窗口想要如何做？」（`取消` / `停止程序` / `关闭窗口` + `记住并以后不再询问`）；
- **后台释放内存与 GPU**：最小化或隐藏到托盘时卸载 UI 树、清空 `imageCache`、截断内存日志并调用 Win32 `SetProcessWorkingSetSize` 回收工作集，同时保持代理内核正常运行；
- Windows 默认字体按系统语言选择（中文 Microsoft YaHei UI、日文 Yu Gothic UI、韩文 Malgun Gothic、其他 Segoe UI Variable Display），用户可在「主题与外观 → 选择字体」中搜索系统字体、直接输入字体名，或选择 .ttf/.otf/.ttc 字体文件；
- 不内置任何可选字体；字体文件会复制到便携 data/fonts 并在启动时自动加载；
- 高级功能中可开启「更好看的动画！」：果冻弹簧页面转场、连接圆环呼吸光晕、首页卡片与各页面元素每次进入时从上往下逐个入场动画；默认关闭以降低桌面端壁纸重绘开销；
- 主题设置提供全局字体大小滑杆（40%～400%），影响应用内全部文字；
- Windows 主页面、覆写编辑页等支持鼠标滚轮平滑滚动。

## 内置 MCP 服务

Windows 绿色版与安装版同样内置跨端 MCP 服务，无需额外下载 exe。入口为「设置 → 高级功能 → MCP 服务」：

- 基于 Streamable HTTP，端点 `http://127.0.0.1:19780/mcp`（端口可在 `1024～65535` 内修改，默认端口 `19780`）；
- 默认仅监听本机，可开启「允许局域网访问」监听 `0.0.0.0`，供手机等跨设备 MCP 客户端联调；
- 使用随机 Bearer Token 鉴权，可在卡片中复制 URL、Authorization Header、JSON 与 TOML 客户端配置，也支持热轮换 Token；
- 共 17 个工具，覆盖代理状态/启停/模式切换、订阅与节点选择、延迟测速、连接与近期日志排障、规则校验、覆写模块读写与热重载、`routing-templates` 自定义分流模板，以及 `nier_help` 使用指引；
- 服务随设置启停，不依赖额外的后台进程；修改代理相关状态后会同步刷新客户端界面。

架构与工具细节见 [`docs/ARCHITECTURE.md`](ARCHITECTURE.md)。

## Geo 数据

- Windows 绿色版随包提供 core/geoip.metadb、core/GeoSite.dat 等 Geo 数据；`tool/fetch_windows_core.ps1` 在构建时下载（GitHub 直连失败会尝试镜像）。
- 启动内核前会把 core 中的数据复制到 data/core-win，避免 mihomo 因网络受限尝试从 GitHub 下载 MMDB 而启动失败。
- Windows 配置校验只做本地 YAML 结构校验；实际配置错误由内核启动阶段返回。

## 内核设置与外部资源

- 内核设置默认使用 Clash 系端口：混合 7890、SOCKS 7891、HTTP 7892，均可在设置中修改/开关，并提供 IPv6 开关；外部控制器端口启动时动态分配空闲本地端口，避免与其他代理客户端（如 `7893`）冲突。
- 外部资源页面可查看内置/已更新的 Geo 数据，支持并发更新、实时进度条、取消下载与编辑自定义下载源（本地持久化）；更新文件保存在便携 `data/resources`，重新连接后生效。
- 关于页不展示内核信息，应用版本显示在 Nier 标题右侧，并整合桌面端「应用更新」卡片。
