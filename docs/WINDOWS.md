# Windows 绿色版

Nier Windows 端与 Android 共用同一套 Flutter 界面、订阅/覆写/主题/定时任务代码。

## 构建

环境：

- Flutter 3.38.3（项目内使用 FVM）
- Visual Studio 2022 Build Tools（含 C++ 桌面开发工作负载）
- Windows 10/11 x64

```powershell
# 下载 mihomo v1.19.34 Windows 内核（仓库不提交 61MB 的二进制）
./tool/fetch_windows_core.ps1

fvm flutter pub get
fvm flutter build windows --release
```

产物：

```
build\windows\x64\runner\Release\nier.exe
```

绿色包直接压缩整个 `Release` 目录（包含 `nier.exe`、`core\mihomo.exe`、`data\`）。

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
- Android APK 更新安装、前台通知栏；
- TUN 全局接管（当前仅系统代理；TUN 需要 wintun 与管理员权限，尚未接入）。

其余订阅、覆写、规则模板（网址/域名）、节点选择与测速、连接列表、日志、主题、定时任务均复用现有逻辑。

## 桌面布局与字体

- 宽 < 700：复用手机底部导航布局；
- 宽 700~800：NavigationRail 收起标签；
- 宽 >= 800：NavigationRail 展开标签；
- 窗口最小尺寸 400×500，默认 900×640，避免缩到无法显示内容；
- Windows 默认字体按系统语言选择（中文 Microsoft YaHei UI、日文 Yu Gothic UI、韩文 Malgun Gothic、其他 Segoe UI Variable Display），用户可在「主题与外观 → 选择字体」中搜索系统字体、直接输入字体名，或选择 .ttf/.otf/.ttc 字体文件。
- 不内置任何可选字体；字体文件会复制到便携 data/fonts 并在启动时自动加载。
- 高级功能中可开启「更好看的动画！」：页面转场、连接圆环呼吸光晕、首页卡片依次入场和连接状态切换动画；默认关闭以降低桌面端壁纸重绘开销。
- 主题设置提供全局字体大小滑杆（40%～400%），影响应用内全部文字。
- Windows 主页面鼠标滚轮使用平滑滚动动画（spring 320ms），不会一跳到底。

## Geo 数据

- Windows 绿色版随包提供 core/geoip.metadb、core/GeoSite.dat 等 Geo 数据；	ool/fetch_windows_core.ps1 在构建时下载（GitHub 直连失败会尝试镜像）。
- 启动内核前会把 core 中的数据复制到 data/core-win，避免 mihomo 因网络受限尝试从 GitHub 下载 MMDB 而启动失败。
- Windows 配置校验只做本地 YAML 结构校验；实际配置错误由内核启动阶段返回。

## 内核设置与外部资源

- 内核设置默认使用 Clash 系端口：混合 7890、SOCKS 7891、HTTP 7892、监听 127.0.0.1:7893；均可在设置中修改/开关，并提供 IPv6 开关。
- 外部资源页面可查看内置/已更新的 Geo 数据，支持更新和恢复内置；更新文件保存在便携 data/resources，重新连接后生效。
- 关于页不再展示内核信息，应用版本显示在 Nier 标题右侧。
