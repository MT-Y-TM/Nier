# Nier 架构说明

Nier 是一个 Android 优先的 Mihomo（Clash.Meta）代理客户端：Flutter 负责界面与配置管理，
Android 原生层负责 VPN/TUN 生命周期，mihomo 内核以 Go 共享库形式运行在应用进程内。

## 分层结构

```
┌─────────────────────────────────────────────────────────────┐
│ Flutter UI (lib/)                                            │
│  features/shell (左右滑页) · home · proxies · connections     │
│  features/logs · profiles · overrides · settings · update    │
│  theme_system/ (亮暗模式、壁纸自适应遮罩、液态玻璃)             │
├─────────────────────────────────────────────────────────────┤
│ 状态管理与后台服务 (Riverpod / lib/services/)                 │
│  lib/providers.dart  CoreController / 当前配置 / 代理组       │
│  config_composer · routing_templates · clash_rule_format     │
│  automation_scheduler · app_routing_settings · auto_select   │
├─────────────────────────────────────────────────────────────┤
│ 桥接层 (lib/core/)                                           │
│  NierBridge: MethodChannel "nier/core" + EventChannel        │
│              "nier/events"                                   │
├─────────────────────────────────────────────────────────────┤
│ Android 原生 (android/app/src/main/kotlin/com/nier/client/)   │
│  NierPlugin      通道处理、VPN 授权、后台线程读取应用与图标    │
│  CoreManager     内核状态机、IO/测速线程池、流量轮询、节点解析 │
│  NierVpnService  VpnService.Builder 建立 TUN、应用分流、通知栏 │
│  NierCore        JNI 声明（libniercore.so）                   │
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
  - `cmfa` 让 mihomo 以嵌入模式运行（不启动外部控制器、使用应用侧 DNS/进程回调约定），
    并避免编译 Android 上不可用的包名匹配逻辑。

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
  - URLTest/Fallback 等分组是自动策略，不支持手动指定节点。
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
| `rules.prepend/append/remove` | 删除指定原始规则后，前置 + 原始 + 后置（自动过滤 `#` 注释行） |
| `proxy-groups` | 按 name 合并：同名深合并，新组追加 |
| `proxy-groups-remove` | 按名称删除原始代理组 |
| `custom` | 其它任意顶层字段深合并，禁止 proxies / proxy-providers |
| `routing-templates` | 归属各自覆写模块的自定义分流模板；单目标直接前置规则，多目标自动生成 `url-test` 分组并在目标间自动切换；无效目标或非法规则容错忽略并给出提示，不阻断代理运行 |

编辑器支持规则实时语法高亮校验、批量查找替换（支持区分大小写与撤销）、Clash Verge / Clash Party 规则双向导入导出（`lib/services/clash_rule_format.dart`），运行中保存且模块影响当前配置时自动热加载。

### 5. 代理页与连接页展示

- 代理页分组默认折叠，展开状态保存在 `proxyExpandedProvider`；单列/双列布局与排序方式（默认顺序 / A-Z / 延迟低到高）持久化保存在 `lib/services/proxy_view_settings.dart`；
- 测速支持自定义并发（0~64，0 为不设上限，`lib/services/health_check_settings.dart`），连接成功后自动触发一轮并发测速；
- 连接页支持按排序条件（当前上传/下载、累计上传/下载）与升序/降序独立组合排序，并支持单条或全部断开。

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
- `lib/services/app_performance_settings.dart` 支持「后台释放界面内存」：应用切入后台时释放 Flutter 图片缓存与界面树，仅保留代理内核与前台服务，返回前台后自动恢复。

### 10. 应用更新

- 应用更新卡片整合在「关于」页面中；
- `lib/services/app_update_service.dart` 与 `lib/services/atom_release_parser.dart` 优先通过 GitHub Releases Atom Feed 检查 `MT-Y-TM/Nier` 的最新版本（避免未登录 API 60 次/小时限流），不可用时回退到 `releases/latest` 跳转解析，并缓存已验证版本；
- 下载 arm64 APK 到应用缓存目录后，通过 `lib/services/apk_installer.dart`（`open_filex`）可直接拉起系统安装器安装。

### 11. 通知与前台服务

VPN 前台服务使用 `nier_vpn_status` 通知渠道，通知内容包含：

- 标题行右侧（`setSubText`）：当前实际出口节点名称与延迟（如 `节点名 · 42ms` / `直连`）；
- 折叠正文：实时上传 / 下载速度；
- 展开正文：实时速度、本次连接累计上传 / 下载流量、应用进程内存占用（PSS）与当前工作模式。

流量轮询每 1 秒一次，通知栏每 5 秒在 `ioExecutor` 汇总内存与当前节点信息后更新，降低系统限流风险。
Android 13+ 在应用启动时申请 `POST_NOTIFICATIONS` 运行时权限。

### 12. 主题系统与壁纸可读性

- `lib/theme_system/` 支持亮暗模式（跟随系统 / 浅色 / 深色 / 跟随壁纸）、主色、字体、圆角、纯色/渐变/图片背景与液态玻璃输入框（本地 `third_party/kyant_glass` shader）；
- 默认模式（跟随系统 / 浅色 / 深色）下，`BackgroundReadabilityHost` 对绘制后的背景做 64×64 像素采样，并通过二分查找（`_solveVeilOpacity`）计算浅色白遮罩或深色黑遮罩达到 WCAG 4.5:1 对比度的最小透明度，在严格保留用户亮暗模式的前提下保障文字清晰可读；
- 选择「跟随壁纸」时，启用 `readableSurfaceTheme`（`lib/theme_system/contrast_theme.dart`）按壁纸明暗动态切换前景与浮层对比度配色。

### 13. 应用图标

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
