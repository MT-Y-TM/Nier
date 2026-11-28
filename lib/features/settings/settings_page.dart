import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../theme_system/theme_system.dart';
import '../profiles/profiles_page.dart';

/// 设置页。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(coreControllerProvider);
    final status = state.status;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Text('设置', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        _SectionCard(
          title: '内核',
          children: [
            _InfoRow(label: '内核版本', value: status.coreAvailable ? status.coreVersion : '不可用'),
            _InfoRow(label: '运行状态', value: _stateLabel(status.state.name)),
            _InfoRow(label: '工作模式', value: status.mode.label),
            if (status.error != null) _InfoRow(label: '错误', value: status.error!),
          ],
        ),
        const SizedBox(height: 14),
        const ThemeSettingsCard(),
        const SizedBox(height: 14),
        _SectionCard(
          title: '配置',
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: const Text('配置管理'),
              subtitle: const Text('导入订阅、切换配置、查看原始配置'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ProfilesPage()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _SectionCard(
          title: '关于',
          children: [
            _InfoRow(label: 'Nier', value: '0.1.0'),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '基于 Flutter 与 Mihomo 内核的 Android 代理客户端。'
                'VPN 服务通过 Android VpnService 建立 TUN 设备，流量由内嵌 mihomo 内核接管与转发。',
                style: TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _stateLabel(String state) {
    switch (state) {
      case 'running':
        return '已连接';
      case 'starting':
        return '正在连接';
      case 'stopping':
        return '正在断开';
      case 'error':
        return '异常';
      default:
        return '未连接';
    }
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
