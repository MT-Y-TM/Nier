<p align="center">
  <img src="assests/app_logo.png" alt="Nier Logo" width="150" />
</p>

<h1 align="center">Nier</h1>

<p align="center">一个简洁、够用的 Android 代理客户端</p>

## 这是什么

Nier 是一款 Android 代理客户端。连接后它会接管设备的网络流量，按你的订阅规则自动选择线路，
也可以在需要时手动切换节点、查看实时连接与流量。

## 功能

- **订阅**：支持链接导入、多配置管理与一键刷新
- **模式**：直连 / 规则 / 全局三种模式随时切换
- **节点**：按分组选择节点，支持并发延迟测速、单列或双列展示、多种排序方式，并会记住每个分组最近的选择
- **覆写**：不修改原始订阅，也能调整规则、DNS、代理组、TUN 与通用参数；规则支持批量编辑、实时语法检查、快速录入与动作合法性校验
- **网络**：实时上下行速度、连接列表与断开、日志查看与关键字搜索
- **通知栏**：显示当前速度、本次连接流量、内存占用与工作模式
- **外观**：明暗主题、背景图片（自适应文字颜色、自由缩放旋转）、字体、圆角与液态玻璃输入框
- **更新**：应用内检查新版本，下载后可直接安装

## 技术栈

Flutter（Dart）· Riverpod · 内嵌 [mihomo](https://github.com/MetaCubeX/mihomo)（Go）内核 ·
Android VPNService / TUN · 本地私密存储

## 下载

前往 [Releases](https://github.com/MT-Y-TM/Nier/releases) 下载最新 APK。
目前仅支持 arm64-v8a 设备（近几年的 Android 手机基本都支持）。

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
