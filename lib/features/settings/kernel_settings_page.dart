import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../services/kernel_settings.dart';
import '../../services/single_instance.dart';
import '../../services/windows_admin.dart';
import '../../services/windows_integration.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../../ui/windows_title_bar.dart';

/// 内核设置：Clash 系默认端口与 IPv6。监听地址由应用内部固定。
class KernelSettingsPage extends ConsumerStatefulWidget {
  const KernelSettingsPage({super.key});

  @override
  ConsumerState<KernelSettingsPage> createState() => _KernelSettingsPageState();
}

class _KernelSettingsPageState extends ConsumerState<KernelSettingsPage> {
  late final TextEditingController _mixedCtrl;
  late final TextEditingController _socksCtrl;
  late final TextEditingController _httpCtrl;
  late final TextEditingController _tunMtuCtrl;
  bool? _isAdmin;
  bool _relaunching = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(kernelSettingsProvider);
    _mixedCtrl = TextEditingController(text: '${settings.mixedPort}');
    _socksCtrl = TextEditingController(text: '${settings.socksPort}');
    _httpCtrl = TextEditingController(text: '${settings.httpPort}');
    _tunMtuCtrl = TextEditingController(text: '${settings.tunMtu}');
    if (Platform.isWindows) {
      WindowsAdmin.isAdmin().then((admin) {
        if (mounted) setState(() => _isAdmin = admin);
      });
    }
  }

  @override
  void dispose() {
    _mixedCtrl.dispose();
    _socksCtrl.dispose();
    _httpCtrl.dispose();
    _tunMtuCtrl.dispose();
    super.dispose();
  }

  int? _parsePort(TextEditingController controller) {
    final value = int.tryParse(controller.text.trim());
    if (value == null || value < 1 || value > 65535) return null;
    return value;
  }

  Future<void> _save() async {
    if (_saving) return;
    final mixed = _parsePort(_mixedCtrl);
    final socks = _parsePort(_socksCtrl);
    final http = _parsePort(_httpCtrl);
    if (mixed == null || socks == null || http == null) {
      _snack('端口必须是 1～65535 的整数');
      return;
    }
    setState(() => _saving = true);
    // 提前捕获依赖对象与 ScaffoldMessenger，确保用户保存后立即退出页面时重载任务仍会完整执行。
    final settingsNotifier = ref.read(kernelSettingsProvider.notifier);
    final current = ref.read(kernelSettingsProvider);
    final core = ref.read(coreControllerProvider.notifier);
    final wasRunning =
        ref.read(coreControllerProvider).status.state == CoreState.running;
    final profilesFuture = ref.read(profilesProvider.future);
    final fallbackId = ref.read(currentProfileIdProvider);
    final integration = Platform.isWindows
        ? ref.read(windowsIntegrationProvider.notifier)
        : null;
    final messenger = ScaffoldMessenger.of(context);

    final mtu = int.tryParse(_tunMtuCtrl.text.trim()) ?? current.tunMtu;
    final next = current.copyWith(
      mixedPort: mixed,
      socksPort: socks,
      httpPort: http,
      tunMtu: mtu.clamp(1280, 9000),
    );
    try {
      await settingsNotifier.save(next);
      if (integration != null) {
        await integration.syncStartupPrivilegeMode(
          requireAdmin: next.tunEnabled,
        );
      }
      if (!wasRunning) {
        messenger.showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 3),
            content: Text('内核设置已保存'),
          ),
        );
        return;
      }
      messenger.showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('内核设置已保存，正在重新加载配置…'),
        ),
      );
      final profiles = await profilesFuture;
      if (profiles.isEmpty) return;
      final persistedId = await CurrentProfileController.readPersistedId();
      final id = persistedId ?? fallbackId;
      final target = profiles.firstWhere(
        (p) => p.id == id,
        orElse: () => profiles.first,
      );
      await core.disconnect();
      final ok = await core.connect(target);
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text(ok ? '已应用新内核设置并重新连接' : '重新连接失败，请检查日志或权限'),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text('重新加载配置失败：$e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _relaunchAsAdmin() async {
    if (_relaunching) return;
    setState(() => _relaunching = true);
    final ok = await WindowsAdmin.relaunchElevated();
    if (!mounted) return;
    if (ok) {
      // 先释放单实例锁再退出旧进程，确保新提权进程不会因锁冲突被拦截退出。
      await SingleInstanceGuard.dispose();
      await WindowsTitleBarBridge.forceQuit();
    } else {
      setState(() => _relaunching = false);
      _snack('未获得管理员权限，已取消重启');
    }
  }

  Future<void> _resetDefaults() async {
    final defaults = const KernelSettings();
    _mixedCtrl.text = '${defaults.mixedPort}';
    _socksCtrl.text = '${defaults.socksPort}';
    _httpCtrl.text = '${defaults.httpPort}';
    await ref.read(kernelSettingsProvider.notifier).save(defaults);
    if (mounted) setState(() {});
    _snack('已恢复 Clash 默认端口');
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }

  Widget _portField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(kernelSettingsProvider);
    final theme = Theme.of(context);
    final notifier = ref.read(kernelSettingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('内核设置'),
        actions: [
          TextButton(
            onPressed: _resetDefaults,
            child: const Text('恢复默认'),
          ),
        ],
      ),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          FancyReveal(
            index: 0,
            child: Card(
              child: Column(
              children: [
                SwitchListTile(
                  value: settings.mixedEnabled,
                  onChanged: (value) => notifier.update(
                    (current) => current.copyWith(mixedEnabled: value),
                  ),
                  secondary: Icon(
                    Icons.call_merge,
                    color: theme.colorScheme.primary,
                  ),
                  title: const Text('混合端口'),
                  subtitle: const Text('系统代理使用此端口'),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _portField(_mixedCtrl, '混合端口'),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  value: settings.socksEnabled,
                  onChanged: (value) => notifier.update(
                    (current) => current.copyWith(socksEnabled: value),
                  ),
                  secondary: Icon(
                    Icons.shuffle,
                    color: theme.colorScheme.primary,
                  ),
                  title: const Text('SOCKS 端口'),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _portField(_socksCtrl, 'SOCKS 端口'),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  value: settings.httpEnabled,
                  onChanged: (value) => notifier.update(
                    (current) => current.copyWith(httpEnabled: value),
                  ),
                  secondary: Icon(
                    Icons.http,
                    color: theme.colorScheme.primary,
                  ),
                  title: const Text('HTTP 端口'),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _portField(_httpCtrl, 'HTTP 端口'),
                ),
              ],
            ),
          ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 1,
            child: Card(
              child: SwitchListTile(
                value: settings.ipv6,
                onChanged: (value) => notifier.update(
                  (current) => current.copyWith(ipv6: value),
                ),
                secondary: Icon(
                  Icons.lan_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: const Text('IPv6'),
                subtitle: const Text('允许内核使用 IPv6 网络'),
              ),
            ),
          ),
          if (Platform.isWindows) ...[
            const SizedBox(height: 12),
            FancyReveal(
              index: 2,
              child: Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      value: settings.tunEnabled,
                      onChanged: (value) async {
                        await notifier.update(
                          (current) => current.copyWith(tunEnabled: value),
                        );
                        await ref
                            .read(windowsIntegrationProvider.notifier)
                            .syncStartupPrivilegeMode(requireAdmin: value);
                      },
                      secondary: Icon(
                        Icons.vpn_lock_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      title: const Text('TUN 模式（虚拟网卡）'),
                      subtitle: Text(
                        _isAdmin == true
                            ? '管理员权限：已获取（修改后重新连接生效）'
                            : '开启后启动时将自动申请管理员权限以创建 Wintun 虚拟网卡',
                      ),
                    ),
                    if (_isAdmin == false)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: OutlinedButton.icon(
                          onPressed: _relaunching ? null : _relaunchAsAdmin,
                          icon: _relaunching
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.admin_panel_settings_outlined),
                          label: Text(
                            _relaunching ? '正在重启…' : '以管理员身份重启',
                          ),
                        ),
                      ),
                    if (settings.tunEnabled) ...[
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('网络栈', style: theme.textTheme.labelMedium),
                            const SizedBox(height: 8),
                            SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(value: 'mixed', label: Text('mixed')),
                                ButtonSegment(value: 'system', label: Text('system')),
                                ButtonSegment(value: 'gvisor', label: Text('gvisor')),
                              ],
                              selected: {settings.tunStack},
                              onSelectionChanged: (sel) => notifier.update(
                                (c) => c.copyWith(tunStack: sel.first),
                              ),
                            ),
                            const SizedBox(height: 12),
                            _portField(_tunMtuCtrl, 'MTU（1280～9000）'),
                          ],
                        ),
                      ),
                      SwitchListTile(
                        dense: true,
                        value: settings.tunStrictRoute,
                        onChanged: (v) => notifier.update(
                          (c) => c.copyWith(tunStrictRoute: v),
                        ),
                        title: const Text('严格路由（strict-route）'),
                      ),
                      SwitchListTile(
                        dense: true,
                        value: settings.tunAutoRoute,
                        onChanged: (v) => notifier.update(
                          (c) => c.copyWith(tunAutoRoute: v),
                        ),
                        title: const Text('自动路由（auto-route）'),
                      ),
                      SwitchListTile(
                        dense: true,
                        value: settings.tunAutoDetectInterface,
                        onChanged: (v) => notifier.update(
                          (c) => c.copyWith(tunAutoDetectInterface: v),
                        ),
                        title: const Text('自动检测出口网卡'),
                      ),
                      SwitchListTile(
                        dense: true,
                        value: settings.tunSkipSystemProxy,
                        onChanged: (v) => notifier.update(
                          (c) => c.copyWith(tunSkipSystemProxy: v),
                        ),
                        title: const Text('TUN 时跳过系统代理设置'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          FancyReveal(
            index: 3,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(_saving ? '正在应用…' : '保存设置'),
            ),
          ),
          const SizedBox(height: 8),
          FancyReveal(
            index: 3,
            child: Text(
              'Clash 默认：混合 7890 / SOCKS 7891 / HTTP 7892。保存后若正在运行将自动重新加载配置。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
