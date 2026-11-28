# Nier

基于 Flutter + Mihomo 内核的 Android 代理客户端。

- 内核：内嵌 [mihomo](https://github.com/MetaCubeX/mihomo)（Go），通过 VpnService 建立 TUN
  接管设备流量，内核负责规则匹配、代理与转发。
- 客户端：Flutter（Riverpod 状态管理），支持订阅导入、直连/规则/全局模式、代理组与节点切换、
  延迟测速、连接列表、实时流量与日志、配置覆写（DNS / 规则 / 代理组 / TUN / 通用参数 / 自定义字段）。

## 当前状态

| 模块 | 状态 |
| --- | --- |
| Mihomo 内核内嵌与 JNI 桥接 | ✅ 真机验证 |
| Android VPNService / TUN 接管 | ✅ 真机验证 |
| 直连 / 规则 / 全局模式切换 | ✅ 真机验证 |
| 代理组、节点选择、延迟测速 | ✅ 真机验证 |
| 连接列表、流量统计、日志 | ✅ 真机验证 |
| 配置覆写与合并、校验 | ✅ 单元测试 + 真机验证 |
| 主题自定义系统（迁移自 next_ddl） | ✅ 已迁移 + 真机验证 |
| 订阅导入（链接 / 粘贴 YAML / 内置测试配置） | ✅ 真机验证 |
| 订阅自动更新 / 规则 Provider 更新 / 按应用分流 | ⏳ 待实现 |

架构与构建说明见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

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
