# Nier 架构说明

Nier 是一个 Android 优先的 Mihomo（Clash.Meta）代理客户端：Flutter 负责界面与配置管理，
Android 原生层负责 VPN/TUN 生命周期，mihomo 内核以 Go 共享库形式运行在应用进程内。

## 分层结构

```
┌─────────────────────────────────────────────────────────────┐
│ Flutter UI (lib/)                                            │
│  features/home · proxies · connections · logs · settings     │
│  features/profiles · overrides                               │
├─────────────────────────────────────────────────────────────┤
│ 状态管理层 (Riverpod)                                        │
│  lib/providers.dart  CoreController / 当前配置 / 代理组       │
├─────────────────────────────────────────────────────────────┤
│ 桥接层 (lib/core/)                                           │
│  NierBridge: MethodChannel "nier/core" + EventChannel        │
│              "nier/events"                                   │
├─────────────────────────────────────────────────────────────┤
│ Android 原生 (android/app/src/main/kotlin/com/nier/client/)   │
│  NierPlugin   MethodChannel/EventChannel 处理与 VPN 授权      │
│  CoreManager  内核状态机、IO 线程、流量轮询、日志转发          │
│  NierVpnService  VpnService.Builder 建立 TUN、fd 交给内核     │
│  NierCore     JNI 声明（libniercore.so）                      │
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
   - `establish()?.detachFd()` 把 fd 交给 Go；
3. Go 侧调用 `sing_tun.New(LC.Tun{FileDescriptor: fd, ...}, tunnel.Tunnel)` 接管流量；
4. 内核发起的每个 socket 都通过 `dialer.DefaultSocketHook` 回调
   `VpnService.protect(fd)`，避免流量再次进入 TUN；
5. TUN 内部地址（`172.19.0.0/30`、`fdfe:dcba:9876::/126`）在拨号前被拦截，
   防止 DNS 等内部流量被当成普通流量再次送入 TUN 造成回环。
6. DNS：`dns-hijack` 同时劫持 `172.19.0.2:53` 与 `:853`（Android opportunistic
   Private DNS 会向 VPN DNS 地址发起 DoT）。

### 3. 模式切换

- 直连/规则/全局通过 Go 导出 `nierSetMode` 调用 `tunnel.SetMode()` 实时切换，
  不重启内核、不重新导入配置；UI 通过 `nierQueryMode()` 同步实际状态。

### 3.1 节点选择与模式语义

与 mihomo 一致，节点选择由「规则命中的分组」决定，而不是全局只有一个按钮：

- 规则模式：规则按顺序匹配，最后一条 `MATCH` 规则的目标分组是默认出口；
  该分组（如本机订阅的「飞鸟云」）里选择节点即改变默认出口。`GLOBAL` 分组只在全局模式生效。
- 全局模式：所有流量使用 `GLOBAL` 分组的当前选择。
- 直连模式：不经过节点。
- URLTest/Fallback 等分组是自动策略，不支持手动指定节点。

为此内核新增 `nierQueryRules` 导出（返回当前生效规则的 type/payload/adapter），
Flutter 侧据此推断默认分组，并递归解析分组嵌套得到最终出口
（`lib/core/effective_node.dart`）；代理页按模式排序并自动展开相关分组，
首页展示实际出口与链路。
### 4. 配置管理与覆写模块

```
AppSupport/profiles/<id>/
  config.yaml     原始配置（只读，导入时写入，永不修改）
  override.yaml   旧版单配置覆写（兼容读取，新版本不再写入）
  runtime.yaml    最终运行配置（每次启动/保存覆写模块时重新生成）
  meta.json       元信息（含 overrideIds：挂载的覆写模块 id 列表）

AppSupport/overrides/
  modules.json    覆写模块列表（id/name/enabled/global/content/updatedAt）
```

覆写采用「模块 + 挂载」模型（参考 mihomo-party 的 Override）：

- 模块是独立的一份覆写 YAML，可启用/停用、排序、勾选「应用到所有配置」（全局）；
- 每个配置在 `meta.json` 的 `overrideIds` 中记录挂载的模块（按数组顺序生效）；
- 生成 `runtime.yaml` 时先应用全局模块（按模块列表顺序），再应用当前配置挂载的模块；
- 模块内容解析失败时不应用运行配置，并提示具体是哪个模块出错。

覆写合并规则（`lib/services/config_composer.dart`）：

| 覆写段 | 合并语义 |
| --- | --- |
| `dns` / `tun` | 段内深合并：Map 递归合并，列表整体替换（TUN 段目前仅 `stack` / `mtu` 会应用到实际 TUN 接口，其它字段由应用接管） |
| `general` | 顶层同名键深合并，禁止 rules/dns/tun 等专用键 |
| `rules.prepend/append/remove` | 删除指定原始规则后，前置 + 原始 + 后置 |
| `proxy-groups` | 按 name 合并：同名深合并，新组追加 |
| `proxy-groups-remove` | 按名称删除原始代理组 |
| `custom` | 其它任意顶层字段深合并，禁止 proxies / proxy-providers |

编辑器中的规则支持批量多行输入（每行一条），保存前统一校验；运行中保存且模块影响当前配置时自动热加载。
保存/启动前会用内核 `UnmarshalRawConfig + ParseRawConfig` 校验最终配置，
校验失败不会应用，原始配置不受影响。

### 5. 代理页展示

- 分组默认全部折叠；展开状态保存在 `proxyExpandedProvider`（按分组名），
  避免列表重排/滚动时状态错位或互相触发；
- 支持单列 / 双列布局切换（`proxyGridProvider`）；
- 节点排序：默认 = 订阅原始 proxy-groups / proxies 顺序（内核在加载配置时记录分组顺序并通过
  `order` 字段返回）、A-Z、延迟低到高（`proxyNodeSortProvider`）；
- GLOBAL 分组在规则/直连模式下固定在最后并提示「仅全局模式」，避免误以为切换 GLOBAL 能改变规则模式出口；
- 测延迟按钮与分组测速按钮在请求期间显示转圈加载态。


### 5. Geo 数据

`GEOIP`/`GEOSITE` 规则依赖本地的地理数据库。部分网络环境无法访问
`meta-rules-dat` 的下载源，内核自带的自动下载会失败并导致配置无法加载。
因此应用在 `android/app/src/main/assets/geo/` 内置：

- `geoip.metadb`（约 8 MB）
- `geosite.dat`（约 4 MB）

`CoreManager` 首次启动时把它们复制到内核工作目录（`files/core/`）；
数据库缺失时内核才会回退到在线下载。

### 6. 订阅导入与刷新

订阅下载使用 Clash 系 User-Agent（`clash.meta/<version>`），部分机场会按 UA
返回配置内容，使用默认 UA 可能拿到空响应；导入前同时校验内容非空。
配置管理页的「刷新订阅」会重新下载并覆盖原配置（保留覆写模块与挂载关系），
当前配置正在运行时通过重载流程热更新。

### 7. 应用更新

`lib/services/app_update_service.dart` 通过 GitHub Releases API 检查
`MT-Y-TM/Nier` 的最新 release，优先选择 arm64 / universal 的 APK 资产，
下载到应用缓存目录。Android 端不在应用内直接调用系统安装器（未配置 FileProvider），
下载完成后展示保存路径并引导打开 Release 页面手动安装。

### 8. 通知与前台服务

VPN 前台服务使用 `nier_vpn_status` 通知渠道，通知内容包含：

- 实时上传 / 下载速度；
- 本次连接累计上传 / 下载流量；
- 应用进程内存占用（PSS）；
- 当前工作模式（直连/规则/全局）。

流量轮询每 1 秒一次，通知栏每 5 秒更新一次以降低系统限流风险。
Android 13+ 在应用启动时申请 `POST_NOTIFICATIONS` 运行时权限。

### 9. 签名与图标

- release 使用本地 keystore 签名，证书主体为 `CN=mt-y-tm`；
- `android/key.properties`（不入库）提供 `storePassword/keyPassword/keyAlias/storeFile`；
- keystore `android/app/nier-release.jks` 同样不入库，需在本地生成或备份；
- 应用图标由 `assests/app_logo.png` 生成，包含传统 mipmap 与自适应图标
  （`mipmap-anydpi-v26/ic_launcher.xml` + `ic_launcher_foreground.png`）。


## 构建

```powershell
# 1. 编译 Go 内核（依赖 Go 1.24+ 与 Android NDK）
.\tool\build_core.ps1                 # arm64-v8a
.\tool\build_core.ps1 -Abi arm64,armv7

# 2. 构建 APK
fvm flutter build apk --debug
# 或
fvm flutter run
```

产物：`android/app/src/main/jniLibs/<abi>/libniercore.so`（已加入 .gitignore，
由构建脚本生成，不提交到仓库）。

## 真机验证记录（Huawei COR-AL10 / Android 9 / arm64）

- VPN 授权、TUN 建立、通知前台服务：通过
- 直连/规则/全局模式实时切换（日志分别出现 `dial DIRECT` / 节点 / `dial GLOBAL`）：通过
- 经 SOCKS5 节点（PC 侧 `adb reverse` 暴露）转发真实 HTTP/HTTPS 流量：通过
- 代理组节点切换、延迟测速：通过
- 连接列表、流量统计、日志：通过
- 停止/重连、VPN 状态同步：通过
- release 构建（R8 混淆/资源压缩）下 JNI 与真实代理链路：通过
- 代理页：分组默认折叠、滚动不串展开、双列切换、延迟/A-Z/默认排序、测速转圈：通过
- 覆写模块：创建、批量规则、挂载到当前配置、保存后热加载，qq.com 命中 REJECT：通过
- 通知栏：实时速度/本次累计流量/内存占用/模式，5 秒刷新：通过
- 订阅刷新：重新下载并覆盖原配置，当前配置运行中热重载：通过
- 设置二级页：主题与外观、应用更新、关于；更新检查提示尚无 Release：通过
- release 签名 CN=mt-y-tm，应用图标替换：通过

## 已知限制 / 后续计划

- VPN 服务与 UI 共进程：在 EMUI 等激进回收的 ROM 上，从最近任务划掉应用会连带停止 VPN（后续可迁移到独立进程 + 状态 Provider，参考 ClashMetaForAndroid 的 :background 方案）。
- 目前仅打包 arm64-v8a 内核，armeabi-v7a/x86_64 需扩展构建脚本的 ABI。
- 订阅自动更新、规则 provider 更新、按应用分流（UID/包名规则）尚未实现。
- 应用更新只下载 APK，不直接调用系统安装器（未配置 FileProvider），需用户打开 Release 页面手动安装。
- 主题自定义系统已完成迁移（`lib/theme_system/`），仍可继续补充更多可配置项。
