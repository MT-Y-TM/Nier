# Nier 架构说明

Nier 是一个支持 Android 与 Windows 的 Mihomo（Clash.Meta）代理客户端：Flutter 负责界面与配置管理，
Android 原生层负责 VPN/TUN 生命周期与进程内 Go 内核，Windows 端通过外部 `mihomo.exe`、系统代理与 Runner 窗口/托盘集成运行。

## 分层结构

```
┌─────────────────────────────────────────────────────────────┐
│ Flutter UI (lib/)                                            │
│  features/shell (左右滑页 / 可拖拽侧边栏 / 关闭弹窗)            │
│  home · proxies · connections (+app_network_monitor)           │
│  logs · profiles · overrides · settings · update · easter_egg  │
│  ui/ (fancy_motion / nier_select / nier_menu / title_bar)      │
│  theme_system/ (分卡主题、自适应遮罩、自适应封面解码、液态玻璃)  │
├─────────────────────────────────────────────────────────────┤
│ 状态管理与后台服务 (Riverpod / lib/services/)                 │
│  lib/providers.dart  CoreController / 当前配置 / 代理组       │
│  config_composer · routing_templates · clash_rule_format     │
│  automation_scheduler · app_routing_settings · auto_select   │
│  windows_admin · windows_apps · windows_integration          │
│  mcp_server · mcp_service · mcp_settings · mcp_log_store     │
│  single_instance · app_update_service · atom_release_parser  │
├─────────────────────────────────────────────────────────────┤
│ 桥接层 (lib/core/)                                           │
│  Android: MethodChannel "nier/core" + EventChannel "nier/events"│
│  Windows: windows_bridge.dart (REST/WebSocket + 进程与代理管理)│
│           windows/runner/flutter_window.cpp ("nier/window")  │
├─────────────────────────────────────────────────────────────┤
│ Android 原生 (android/app/src/main/kotlin/com/nier/client/)   │
│  NierPlugin      通道处理、VPN 授权、后台线程读取应用与图标    │
│  CoreManager     内核状态机、IO/测速线程池、流量轮询、节点解析 │
│  NierVpnService  VpnService.Builder 建立 TUN、应用分流、通知栏 │
│  NierTileService 系统控制中心快捷磁贴与状态实时同步            │
│  NierCore        JNI 声明（libniercore.so，含 ProcessResolver）│
├─────────────────────────────────────────────────────────────┤
│ Go 内核 (android/app/src/main/golang/)                        │
│  main.go / exports.go   C ABI 导出 + JNI 桥接                 │
│  core.go                配置加载/热重载/校验/补丁              │
│  tun.go                 sing_tun 监听器（fd 接管、DNS 劫持）   │
│  tunnel.go              模式切换、代理组、测速、连接、流量      │
│  log.go                 内核日志订阅                           │
│  jni_bridge.c           JNI 方法实现（native 层回调）          │
└─────────────────────────────────────────────────────────────┘
```

## 关键设计

### 1. 内核运行方式

- 通过 `go build -buildmode=c-shared` 把 mihomo（`github.com/metacubex/mihomo`）编译为
  `libniercore.so`，与 JNI 桥接 C 文件一起打进同一个共享库。
- Kotlin 侧 `System.loadLibrary("niercore")` 后通过 `external fun` 调用 JNI 符号
  `Java_com_nier_client_core_NierCore_*`。
- 构建参数：`-tags "foss with_gvisor cmfa"`，与 ClashMetaForAndroid 保持一致：
  - `with_gvisor` 启用 gVisor 网络栈；
  - `cmfa` 让 mihomo 以嵌入模式运行（启用 `features.CMFA` 并走应用侧 `process.DefaultPackageNameResolver` 包名回调）。
- Android 进程/包名解析通过 `ProcessResolver` JNI 桥接实现（`proguard-rules.pro` 显式保留接口）：
  - **Android 10+（API 29+）**：优先调用 `ConnectivityManager.getConnectionOwnerUid()` 再映射为包名；
  - **Android 9 及以下（API 24–28）及兜底**：调用 `process.FindProcessName` 获取 `/proc/net/*` 中的 UID（即使后续 `/proc/<pid>/fd` 被 SELinux 拒绝也保留有效 `uid`），再回调 `PackageManager.getPackagesForUid(uid)`。

### 2. TUN 接管

1. Dart 端生成最终运行配置（原始配置 + 覆写合并）写入 `runtime.yaml`；
2. `NierVpnService` 收到启动 Intent 后建立 TUN：
   - 地址 `172.19.0.1/30`，路由 `0.0.0.0/0`（可选 IPv6 `fdfe:dcba:9876::1/126`、`::/0`），
   - DNS `172.19.0.2`，MTU 9000，`setBlocking(false)`；
   - 按 `appRoutingMode`（`off` / `allow` / `block`）调用 `addAllowedApplication` /
     `addDisallowedApplication` 配置应用分流，并确保 Nier 自身流量在黑白名单下仍可走 VPN；
   - `establish()?.detachFd()` 把 fd 交给 Go；
3. Go 侧调用 `sing_tun.New(LC.Tun{FileDescriptor: fd, ...}, tunnel.Tunnel)` 接管流量；
4. 内核发起的每个 socket 都通过 `dialer.DefaultSocketHook` 回调
   `VpnService.protect(fd)`，避免流量再次进入 TUN；
5. TUN 内部地址（`172.19.0.0/30`、`fdfe:dcba:9876::/126`）在拨号前被拦截，
   防止 DNS 等内部流量被当成普通流量再次送入 TUN 造成回环。
6. DNS：`dns-hijack` 同时劫持 `172.19.0.2:53` 与 `:853`（Android opportunistic
   Private DNS 会向 VPN DNS 地址发起 DoT）。

### 3. 模式切换与节点选择

- 直连/规则/全局通过 Go 导出 `nierSetMode` 调用 `tunnel.SetMode()` 实时切换，
  不重启内核、不重新导入配置；UI 通过 `nierQueryMode()` 同步实际状态。
- 节点选择由「规则命中的分组」决定：
  - 规则模式：规则按顺序匹配，最后一条 `MATCH` 规则的目标分组是默认出口；
    `GLOBAL` 分组只在全局模式生效。
  - 全局模式：所有流量使用 `GLOBAL` 分组的当前选择。
  - 直连模式：不经过节点。
  - URLTest/Fallback 等自动策略组现在也允许手动指定节点；连接异常时可触发自动容错切换（带 20 秒冷却避免反复测速）。
- 内核导出 `nierQueryRules` 返回当前生效规则，Flutter 侧（`lib/core/effective_node.dart`）
  与 Kotlin 侧（`CoreManager.resolveNodeSummary()`）均据此递归解析分组嵌套得到最终出口与延迟。
- 节点选择按配置 ID 持久化（`lib/services/proxy_selection_store.dart`）；开启「连接后自动选择最低延迟节点」
  （`lib/services/auto_select.dart`）后，连接完成测速时会自动为每个 `select` 分组切换到最低延迟可用节点。

### 4. 配置管理与覆写模块

```
AppSupport/profiles/<id>/
  config.yaml     原始配置（导入/刷新/编辑时写入）
  override.yaml   旧版单配置覆写（兼容读取，新版本不再写入）
  runtime.yaml    最终运行配置（每次启动/保存覆写模块时重新生成）
  meta.json       元信息（含 overrideIds、autoRefresh、refreshIntervalMinutes、refreshUseProxy）

AppSupport/overrides/
  modules.json    覆写模块列表（id/name/enabled/global/content/updatedAt）
```

覆写采用「模块 + 挂载」模型（参考 mihomo-party 的 Override）：

- 模块是独立的一份覆写 YAML，可启用/停用、排序、勾选「应用到所有配置」（全局）；
- 每个配置在 `meta.json` 的 `overrideIds` 中记录挂载的模块（按数组顺序生效）；
- 生成 `runtime.yaml` 时先应用全局模块（按模块列表顺序），再应用当前配置挂载的模块；
- 覆写合并规则（`lib/services/config_composer.dart`）：

| 覆写段 | 合并语义 |
| --- | --- |
| `dns` / `tun` | 段内深合并：Map 递归合并，列表整体替换（TUN 段目前仅 `stack` / `mtu` 会应用到实际 TUN 接口，其它字段由应用接管） |
| `general` | 顶层同名键深合并，禁止 rules/dns/tun 等专用键 |
| `rules.remove` + `rules.prepend/append` | 先从订阅原始规则中删除 `rules.remove` 命中的规则；最终顺序为：**分流模板规则 → 前置规则 → 追加规则 → 剩余订阅原始规则**（自动过滤 `#` 注释行） |
| `proxy-groups` | 按 name 合并：同名深合并，新组追加 |
| `proxy-groups-remove` | 按名称删除原始代理组 |
| `custom` | 其它任意顶层字段深合并，禁止 proxies / proxy-providers |
| `routing-templates` | 归属各自覆写模块的自定义分流模板；单目标直接前置规则，多目标自动生成 `url-test` 分组并在目标间自动切换；无效目标或非法规则容错忽略并给出提示，不阻断代理运行 |

编辑器支持规则实时语法高亮校验、批量查找替换（支持区分大小写与撤销）、Clash Verge / Clash Party 规则双向导入导出（`lib/services/clash_rule_format.dart`），运行中保存且模块影响当前配置时自动热加载。

运行中的订阅切换、订阅刷新或覆写热加载成功后，`CoreController` 会统一失效 `proxiesProvider`、`rulesProvider`、`connectionsProvider` 缓存，并重新应用目标订阅记住的节点选择；因此切换订阅不需要先断开连接。

### 5. 代理页与连接页展示

- 代理页分组默认折叠，展开状态保存在 `proxyExpandedProvider`；展示布局支持根据窗口宽度自适应多列，并持久化保存在 `lib/services/proxy_view_settings.dart`（含默认顺序 / A-Z / 延迟低到高排序）；
- 测速支持自定义并发（0~64，0 为不设上限，`lib/services/health_check_settings.dart`），支持点击单个节点延迟徽章单独测速（`testNodeDelay`）及每个分组的「定位当前使用中节点」按钮；
- 连接页搜索框固定在顶部，支持按排序条件（当前上传/下载、累计上传/下载）与升序/降序独立组合排序，并支持单条或全部断开；
- 点击「连接」标题可单选单个应用进入跨平台「单应用网络监控」页（`lib/features/connections/app_network_monitor_page.dart`）：宽屏为表格 + 右侧筛选/导出面板，窄屏精简去噪；打开期间通过 `appMonitorActiveProvider` 在切后台时保留路由树与轮询，以便无小窗的手机切去目标应用复现请求后回来一键导出为覆写模板；
- 代理组卡片标题栏使用 `clipBehavior: Clip.antiAlias` 确保 hover/水波纹圆角与卡片完全贴合。

### 6. Geo 数据

`GEOIP`/`GEOSITE` 规则依赖本地的地理数据库。应用在 `android/app/src/main/assets/geo/` 内置：

- `geoip.metadb`（约 8 MB）
- `geosite.dat`（约 4 MB）

`CoreManager` 首次启动时把它们复制到内核工作目录（`files/core/`）；
数据库缺失时内核才会回退到在线下载。

### 7. 应用分流与异步加载

- 应用分流（`lib/features/settings/app_routing_page.dart`、`lib/services/app_routing_settings.dart`）支持「关闭 / 仅代理所选 / 所选直连」三种模式，保存后若 VPN 正在运行会自动重连生效；
- Android 原生侧 `NierPlugin` 将 `listInstalledApps` 与 `appIcon` 放入后台线程池 `appExecutor` 执行，避免阻塞主线程；
- Dart 侧在页面首帧渲染完成后再发起加载，通过顶层函数 `parseAndSortAppsInIsolate` 在独立 `Isolate` 中完成 JSON 解析与「进入时已选应用置顶」排序，避免界面卡顿（覆写模板的 `app_picker.dart` 复用同一机制）。

### 8. 订阅导入、编辑与独立定时刷新

- 订阅下载使用 Clash 系 User-Agent（`clash.meta/<version>`），自动兼容 Base64 编码订阅并校验内容非空；
- 每个配置在 `meta.json` 中独立维护 `autoRefresh`、`refreshIntervalMinutes`（默认 30 分钟，可自定义）与 `refreshUseProxy`；
- 配置管理页支持查看/编辑原 YAML 配置内容、修改名称与订阅链接，并在每个配置卡片上提供一键立即刷新按钮（刷新时按配置选项优先走本地代理，失败后自动回退直连）。

### 9. 自动化调度与后台内存

- `lib/services/automation_scheduler.dart` 由应用内分钟级计时器驱动，统一调度：
  - 连接期间按设定周期（5~120 分钟）自动测速并切换最低延迟节点；
  - 按各订阅独立设置的分钟间隔自动刷新订阅并热重载当前配置。
- `lib/services/app_performance_settings.dart` 与 `appBackgroundedProvider` 负责前后台/最小化内存与 GPU 优化（双端生效）：
  - 进入后台或最小化时使用 `TickerMode(enabled: false, child: SizedBox.shrink())` 卸载 UI 渲染树、清空并归零 `imageCache`、截断内存日志（保留最近 50 条）；Windows 端额外调用 Win32 `SetProcessWorkingSetSize` 回收工作集内存，仅保留代理内核与托盘/前台服务。
  - 恢复前台时自动重建界面并恢复正常渲染。

### 10. 应用更新

- 应用更新卡片（`lib/features/update/update_settings_card.dart`）整合在 Android 与 Windows 的「关于」页面中；
- `lib/services/app_update_service.dart` 与 `lib/services/atom_release_parser.dart` 优先通过 GitHub Releases Atom Feed 检查 `MT-Y-TM/Nier` 的最新版本（避免未登录 API 60 次/小时限流），不可用时回退到 `releases/latest` 跳转解析，并缓存已验证版本；
- Android 端下载 arm64 APK（`nier-<version>-arm64.apk`）并通过 `apk_installer.dart` 拉起系统安装器；
- Windows 端下载 Inno Setup 安装器（`nier-<version>-windows-x64-setup.exe`）并直接通过 `Process.start(..., mode: ProcessStartMode.detached)` 启动安装向导（安装脚本自动结束旧版 `nier.exe` / `mihomo.exe` 并记忆安装目录）；
- 两端均提供「清理安装包缓存」按钮，删除已下载的 `.apk`、`.exe` 与 `.part` 临时文件。

### 11. 通知与前台服务

VPN 前台服务使用 `nier_vpn_status` 通知渠道，通知内容包含：

- 标题行右侧（`setSubText`）：当前实际出口节点名称与延迟（如 `节点名 · 42ms` / `直连`）；
- 折叠正文：实时上传 / 下载速度；
- 展开正文：实时速度、本次连接累计上传 / 下载流量、应用进程内存占用（PSS）与当前工作模式。

流量轮询每 1 秒一次，通知栏每 5 秒在 `ioExecutor` 汇总内存与当前节点信息后更新，降低系统限流风险。
Android 13+ 在应用启动时申请 `POST_NOTIFICATIONS` 运行时权限。

### 12. 主题系统、动效与壁纸可读性

- `lib/theme_system/` 将主题设置拆分为同页独立卡片（亮暗模式 / 液态玻璃 / 字体 / 背景设置 / 窗口标题栏 / 控件圆角），支持跟随系统 / 浅色 / 深色 / 跟随壁纸、主色、字体、圆角、纯色/渐变/图片背景与液态玻璃（本地 `third_party/kyant_glass` shader）；
- `lib/theme_system/adaptive_cover_image.dart` 实现背景图自适应最小覆盖解码（对齐 `ResizeImagePolicy.cover` 思路），减少大图解码内存；
- 默认模式（跟随系统 / 浅色 / 深色）下，`BackgroundReadabilityHost` 对绘制后的背景做 64×64 像素采样，并通过二分查找（`_solveVeilOpacity`）计算浅色白遮罩或深色黑遮罩达到 WCAG 4.5:1 对比度的最小透明度，在严格保留用户亮暗模式的前提下保障文字清晰可读；
- 选择「跟随壁纸」时，启用 `readableSurfaceTheme`（`lib/theme_system/contrast_theme.dart`）按壁纸明暗动态切换前景与浮层对比度配色；
- `lib/ui/fancy_motion.dart` 提供果冻弹簧动画参数（`JellyMotion.defaultSpatial` / `bouncyCurve`）、`FancyReveal`、`JellyTap` 与 `showJellyDialog`；首页模式切换使用液态玻璃 `LiquidBottomTabs`；
- `lib/ui/nier_select.dart` 与 `lib/ui/nier_menu.dart` 提供圆角严格跟随主题 `cornerRadius` 的液态玻璃果冻下拉框与弹出菜单；全局主题（`lib/theme_system/app_theme.dart`）统一 5 类按钮高度为 `42px` 并补全所有状态的输入框主题圆角边框；
- `lib/features/easter_egg/` 提供可插拔彩蛋槽位与注册表骨架，并在 `0.2.4` 中注册了控件圆角彩蛋（纯 `CustomPainter` 矢量人物与时间轴跳动文案）。

### 13. Windows 桌面端集成

详见 [`docs/WINDOWS.md`](WINDOWS.md)，核心包括：

- **控制器端口动态分配与随机秘钥**（`lib/core/windows_bridge.dart`）：启动 `mihomo.exe` 时自动寻找空闲本地端口并随机生成 192 位 `secret`，默认启用 `find-process-mode: always`；
- **TUN 模式与提权自启**（`lib/services/windows_admin.dart`、`lib/services/windows_integration.dart`）：仅在开启 TUN 时申请管理员权限；开启开机自启时自动注册计划任务（`Nier`，`-RunLevel Highest`）静默提权启动；启动阶段若未获权限则直接退出当前非提权实例；重启后自动恢复上次连接状态（`nier.core.last_connected.v1`）；
- **Windows 应用分流与拖拽选择**（`lib/services/windows_apps.dart`、`windows/runner/flutter_window.cpp`）：通过开始菜单快捷方式与注册表枚举已安装应用，支持原生 `WM_DROPFILES` 拖入 `.lnk` / `.exe`、浏览选择与手动输入；完整路径自动生成 `PROCESS-PATH`，纯进程名生成 `PROCESS-NAME`；
- **单实例与版本冲突检查**（`lib/services/single_instance.dart`）：同版本重复启动时唤醒已有窗口，提权重启时支持 `--elevated-relaunch --wait-pid=` 等待旧实例释放锁；不同版本提示先关闭当前实例；
- **自定义 / 原生标题栏与窗口动画**（`lib/ui/windows_title_bar.dart`、`windows/runner/flutter_window.cpp`、`windows/runner/genie_animator.cpp`）：通过 `nier/window` 通道支持原生 DWM 亮暗同步、五档标题栏、边缘缩放、拖拽缩放防抖（`140ms`）、四角独立圆角裁剪、多屏感知 Genie 最小化/恢复、预计算 `StretchBlt` 的 Accordion 弹性最大化/还原动画与 CRT 退出动画；
- **统一关闭行为与托盘菜单**：原生与自定义标题栏共用「本次关闭窗口想要如何做？」询问弹窗（`取消` / `停止程序` / `关闭窗口` + `记住并以后不再询问`）；托盘右键菜单提供订阅二级菜单、连接/断开、模式切换与快速测速；
- **Inno Setup 安装器**（`installer/nier.iss`、`installer/Languages/ChineseSimplified.isl`）：简体中文向导、固定 `AppId` 记忆目录、保留新建文件夹按钮并自动补齐 `\Nier` 子目录、安装/卸载前仅终止自身目录下的 `nier.exe` / `mihomo.exe`（高权限占用时按需提权清理）、卸载清理计划任务、排除 `data\` 用户数据目录实现无损覆盖升级。

### 14. 内置 MCP 服务

- `lib/services/mcp_server.dart` 实现轻量级 Streamable HTTP MCP Server（仅依赖 `dart:io`，无额外可执行文件），端点路径为 `/mcp`，无状态 JSON-RPC 模式，不提供独立 SSE 推送流；
- `lib/services/mcp_service.dart` 管理服务生命周期与设置变更；`lib/services/mcp_settings.dart` 持久化端口、Bearer Token 与局域网访问开关；
- 在「设置 → 高级功能 → MCP 服务」中启用：
  - 默认监听 `127.0.0.1:19780`，端口可配置为 `1024～65535`；
  - 默认仅本机访问；可开启「允许局域网访问」监听 `0.0.0.0`，用于跨设备/手机端联调，需注意 Token 保密；
  - 使用随机 Bearer Token 鉴权（`Authorization: Bearer <token>`），支持热轮换；UI 可复制 URL、Header、JSON 与 TOML 配置；
- `lib/services/mcp_log_store.dart` 实现本地调用审计日志（`<appSupportDirectory>/mcp/calls.log`，JSONL 格式），串行写入记录调用方（优先记忆 `initialize` 上报的 `clientInfo`，否则回退 `Origin` / `User-Agent` / 远端 IP）、工具/方法、参数摘要、耗时与错误；上限默认 `10 MB`（支持 `1～500 MB` 数字输入设置），超限时先淘汰最早的完整记录再写入；
- 提供 17 个工具，覆盖状态/启停与模式切换、订阅与节点选择、延迟测速、连接（返回 `process` / `process_path`）与日志排障、规则校验、覆写模块读写热重载（`nier_save_override`、`nier_delete_override`）、`routing-templates` 自定义分流模板，以及 `nier_help` 自描述帮助；
- MCP 变更代理相关状态后会刷新客户端 UI；UI 不可见时按可见性策略避免无意义重建。

### 15. 应用图标

应用图标由 `assests/app_logo.png` 生成，包含传统 mipmap 与自适应图标
（`mipmap-anydpi-v26/ic_launcher.xml` + `ic_launcher_foreground.png`）。

## 构建

```powershell
# 1. 编译 Go 内核（依赖 Go 1.24+ 与 Android NDK）
.\tool\build_core.ps1                 # arm64-v8a
.\tool\build_core.ps1 -Abi arm64,armv7

# 2. 构建 APK
fvm flutter build apk --release --target-platform android-arm64
# 或
fvm flutter run
```

产物：`android/app/src/main/jniLibs/<abi>/libniercore.so`（已加入 `.gitignore`，
由构建脚本生成，不提交到仓库）。

## 真机验证记录（Huawei COR-AL10 / Android 9 / arm64）

- VPN 授权、TUN 建立、通知前台服务（含标题行节点与延迟、速度/流量/内存/模式 5 秒刷新）：通过
- 直连/规则/全局模式实时切换、代理组节点切换、并发延迟测速与连接后自动选优：通过
- 连接列表（条件 + 升降序独立排序）、流量统计、日志过滤与搜索：通过
- release 构建下 JNI 与真实代理链路：通过
- 覆写模块：独立分流模板（多目标 `url-test` 与容错忽略）、批量查找替换、Clash Verge/Party 导入导出、保存后热加载：通过
- 应用分流：黑白名单模式、已选置顶、后台线程 + Isolate 异步加载无卡顿：通过
- 订阅管理：独立定时刷新（自定义分钟/代理更新）、编辑原 YAML 配置与一键立即刷新：通过
- 主题系统：浅色/深色/跟随系统/跟随壁纸切换、自适应遮罩可读性与液态玻璃输入框：通过
- 设置精简与「应用更新」合并进「关于」页：通过

## 已知限制 / 后续计划

- VPN 服务与 UI 共进程：在 EMUI 等激进回收的 ROM 上，从最近任务划掉应用会连带停止 VPN（后续可迁移到独立进程 + 状态 Provider，参考 ClashMetaForAndroid 的 `:background` 方案）。
- 目前仅打包 `arm64-v8a` 内核，`armeabi-v7a` / `x86_64` 可按需扩展构建脚本的 ABI。
- 定时任务依赖应用内后台计时器；若应用进程被系统彻底清理，下次启动后重新计时（后续可评估结合 Android `WorkManager`）。
- 客户端下载更新包后尚未对 GitHub Release 附带的 `.sha256` 文件做自动摘要校验。
