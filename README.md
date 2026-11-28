# Nier

基于 Flutter + Mihomo 内核的 Android 代理客户端。

- 内核：内嵌 [mihomo](https://github.com/MetaCubeX/mihomo)（Go），通过 VpnService 建立 TUN
  接管设备流量，内核负责规则匹配、代理与转发。
- 客户端：Flutter（Riverpod 状态管理），支持订阅导入与刷新、直连/规则/全局模式、代理组与节点切换、
  延迟测速、连接列表、实时流量与日志、配置覆写模块（DNS / 规则 / 代理组 / TUN / 通用参数 / 自定义字段）、
  通知栏状态、主题外观、应用更新。

## 当前状态

| 模块 | 状态 |
| --- | --- |
| Mihomo 内核内嵌与 JNI 桥接 | ✅ 真机验证 |
| Android VPNService / TUN 接管 | ✅ 真机验证 |
| 直连 / 规则 / 全局模式切换 | ✅ 真机验证 |
| 代理组、节点选择、延迟测速（单列/双列、三种排序） | ✅ 真机验证 |
| 连接列表、流量统计、日志 | ✅ 真机验证 |
| 覆写模块（挂载 / 排序 / 批量规则 / 热加载） | ✅ 单元测试 + 真机验证 |
| 通知栏（速度 / 本次流量 / 内存 / 模式） | ✅ 真机验证 |
| 订阅导入与刷新 | ✅ 真机验证 |
| 主题自定义系统（迁移自 next_ddl） | ✅ 已迁移 + 真机验证 |
| 应用更新（GitHub Releases） | ✅ 已实现（仓库暂无 Release，检查时提示尚无版本） |
| 应用签名（mt-y-tm）与图标 | ✅ 真机验证 |
| 订阅自动更新 / 规则 Provider 更新 / 按应用分流 | ⏳ 待实现 |

架构与构建说明见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 覆写模块

「覆写」是顶级模块（底部导航第 5 个标签），不再绑定在单个配置里：

- 每个模块是一份独立覆写，可启用/停用、上移/下移、全局应用或挂载到指定配置；
- 生成运行配置时按「全局模块 → 当前配置挂载模块」顺序叠加；
- 规则支持批量多行编辑（前置 / 追加 / 删除），保存时按行合并；
- 运行中保存且影响当前配置时自动热加载；旧版单配置 `override.yaml` 仍会被兼容读取。

## 通知栏

连接后通知栏显示实时上传/下载速度、本次连接累计流量、应用内存占用与当前模式；
Android 13+ 启动时会申请通知权限，通知栏内容每 5 秒刷新一次。

## 构建与签名

```powershell
.\tool\build_core.ps1          # 编译 arm64-v8a 内核
fvm flutter build apk --release --target-platform android-arm64
```

release 构建会剔除 armeabi-v7a / x86_64 的插件桩库，产物只含 arm64-v8a（约 96 MB）。

release 使用本地 keystore（证书 `CN=mt-y-tm`）签名：

- `android/key.properties` 提供 `storePassword/keyPassword/keyAlias/storeFile`；
- keystore 默认位于 `android/app/nier-release.jks`；
- 两者都已加入 `.gitignore`，不会提交到仓库；新环境需自行生成 keystore 或恢复备份，
  缺失时构建会回退到 debug 签名。


## 节点选择逻辑（与 mihomo 语义一致）

- **规则模式**：流量按规则分流。最后一条 MATCH 规则指向的分组（本机订阅中为「飞鸟云」）
  是默认出口，去「代理」页顶部的 **默认规则** 分组里选节点即可生效；
  代理页会自动把该分组排到最前并展开。切换 GLOBAL **不会**影响规则模式。
- **全局模式**：所有流量走 GLOBAL 分组，切换 GLOBAL 里的节点即可；
  代理页会把 GLOBAL 排到最前并展开，提示当前出口。
- **直连模式**：不经过任何节点。
- **自动策略分组**（URLTest / Fallback / LoadBalance 等）由内核自动选择，不能手动指定节点；
  UI 会显示「自动策略」标签并给出提示。
- 首页「规则节点 / 全局节点」显示当前模式下**实际生效的出口节点及链路**
  （例如 台湾01家宽 → 自动选择 → 飞鸟云 → GLOBAL），并提供「选择节点」跳转。
## 开发环境

- Flutter：使用项目 FVM（Flutter 3.38.3 / Dart 3.10.1），命令统一用 `fvm flutter ...`
- Android SDK：`local.properties` 中配置 `sdk.dir`；NDK 28.2.13676358
- Go：1.24+（用于编译内核），默认 `H:\tools\go` 或 PATH 中的 `go`
- 编译内核：`.\tool\build_core.ps1`（输出 `android/app/src/main/jniLibs/arm64-v8a/libniercore.so`）
- 构建 APK：`fvm flutter build apk --debug`

## 目录

```
lib/
  core/            与原生内核通信的桥接与数据模型
  features/        首页 / 代理组 / 连接 / 日志 / 设置 / 配置 / 覆写
  services/        配置仓库、覆写合并（config_composer）
  theme/           主题（后续由 theme_system 接管）
  provider...       Riverpod providers
android/app/src/main/
  kotlin/com/nier/client/   MainActivity、NierPlugin、CoreManager、NierVpnService、NierCore
  golang/                   mihomo 内嵌内核（c-shared + JNI bridge）
tool/build_core.ps1         内核交叉编译脚本
docs/ARCHITECTURE.md        架构与设计说明
```

## 许可

本项目内嵌的 mihomo 以 GPL-3.0 发布；分发本应用时需遵守相应许可证要求。

## GitHub Actions 发布流程

`.github/workflows/release.yml` 在推送 tag 时依次执行：

1. **Quality**：`flutter analyze` + `flutter test`；
2. **Build Android**：安装 NDK 28.2 与 Go 1.24，用 `tool/build_core.sh` 编译 arm64 内核，
   再构建 release APK（`--target-platform android-arm64`），校验 ABI 与生成 SHA256；
3. **Publish Release**：校验 tag 与 `pubspec.yaml` 版本一致后，把
   `nier-<tag>-arm64.apk`（含 `.sha256`）发布到 GitHub Release。

也支持在 Actions 页面手动 `Run workflow`：只跑质量检查与 APK 构建并上传 artifact，不创建 Release。

### 仓库 Secrets（Settings → Secrets and variables → Actions）

| 名称 | 说明 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | `android/app/nier-release.jks` 的 Base64 文本 |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | key 别名（当前为 `nier`） |
| `ANDROID_KEY_PASSWORD` | key 密码 |

无需额外 Repository Variables；`GITHUB_TOKEN` 由 Actions 自动提供（workflow 已声明 `contents: write`）。

> 不要提交 keystore、密码或 Base64 文本到仓库。Base64 可在本地用
> `[Convert]::ToBase64String([IO.File]::ReadAllBytes("android/app/nier-release.jks"))` 生成。

### 发布新版本

```powershell
# 1. 修改 pubspec.yaml 的 version（例如 0.1.1+2）
# 2. 提交后打 tag 并推送（推送 tag 即触发构建与发布）
git tag v0.1.1
git push origin v0.1.1
```
