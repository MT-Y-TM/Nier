import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/kernel_settings.dart';
import '../../ui/app_layout.dart';

/// 内核设置：Clash 系默认端口、监听地址与 IPv6。
class KernelSettingsPage extends ConsumerStatefulWidget {
  const KernelSettingsPage({super.key});

  @override
  ConsumerState<KernelSettingsPage> createState() => _KernelSettingsPageState();
}

class _KernelSettingsPageState extends ConsumerState<KernelSettingsPage> {
  late final TextEditingController _mixedCtrl;
  late final TextEditingController _socksCtrl;
  late final TextEditingController _httpCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _controllerCtrl;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(kernelSettingsProvider);
    _mixedCtrl = TextEditingController(text: '${settings.mixedPort}');
    _socksCtrl = TextEditingController(text: '${settings.socksPort}');
    _httpCtrl = TextEditingController(text: '${settings.httpPort}');
    _hostCtrl = TextEditingController(text: settings.controllerHost);
    _controllerCtrl = TextEditingController(text: '${settings.controllerPort}');
  }

  @override
  void dispose() {
    _mixedCtrl.dispose();
    _socksCtrl.dispose();
    _httpCtrl.dispose();
    _hostCtrl.dispose();
    _controllerCtrl.dispose();
    super.dispose();
  }

  int? _parsePort(TextEditingController controller) {
    final value = int.tryParse(controller.text.trim());
    if (value == null || value < 1 || value > 65535) return null;
    return value;
  }

  Future<void> _save() async {
    final mixed = _parsePort(_mixedCtrl);
    final socks = _parsePort(_socksCtrl);
    final http = _parsePort(_httpCtrl);
    final controller = _parsePort(_controllerCtrl);
    final host = _hostCtrl.text.trim();
    if (mixed == null || socks == null || http == null || controller == null) {
      _snack('端口必须是 1～65535 的整数');
      return;
    }
    if (host.isEmpty) {
      _snack('监听地址不能为空');
      return;
    }
    final current = ref.read(kernelSettingsProvider);
    await ref.read(kernelSettingsProvider.notifier).save(
          current.copyWith(
            mixedPort: mixed,
            socksPort: socks,
            httpPort: http,
            controllerHost: host,
            controllerPort: controller,
          ),
        );
    _snack('内核端口已保存，重新连接后生效');
  }

  Future<void> _resetDefaults() async {
    final defaults = const KernelSettings();
    _mixedCtrl.text = '${defaults.mixedPort}';
    _socksCtrl.text = '${defaults.socksPort}';
    _httpCtrl.text = '${defaults.httpPort}';
    _hostCtrl.text = defaults.controllerHost;
    _controllerCtrl.text = '${defaults.controllerPort}';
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
          Card(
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
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.dns_outlined, color: theme.colorScheme.primary),
                      const SizedBox(width: 12),
                      Text('监听地址', style: theme.textTheme.titleSmall),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '应用通过该地址管理 mihomo 内核',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _hostCtrl,
                          decoration: const InputDecoration(
                            labelText: '主机',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _portField(_controllerCtrl, '端口'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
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
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('保存端口设置'),
          ),
          const SizedBox(height: 8),
          Text(
            'Clash 默认：混合 7890 / SOCKS 7891 / HTTP 7892 / 监听 127.0.0.1:7893。修改后需重新连接生效。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
