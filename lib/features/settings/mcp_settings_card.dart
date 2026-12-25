import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/mcp_service.dart';
import '../../services/mcp_settings.dart';

/// 高级功能页内的「MCP 服务」配置卡片（跨端共用）。
class McpSettingsCard extends ConsumerStatefulWidget {
  const McpSettingsCard({super.key});

  @override
  ConsumerState<McpSettingsCard> createState() => _McpSettingsCardState();
}

class _McpSettingsCardState extends ConsumerState<McpSettingsCard> {
  late final TextEditingController _portController;
  bool _portFocused = false;
  bool _showHeaderValue = false;

  @override
  void initState() {
    super.initState();
    _portController = TextEditingController(
      text: ref.read(mcpSettingsProvider).safePort.toString(),
    );
  }

  @override
  void dispose() {
    _portController.dispose();
    super.dispose();
  }

  void _copy(BuildContext context, String text, String message) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }

  Future<void> _savePort() async {
    final raw = int.tryParse(_portController.text.trim());
    if (raw == null || raw < 1024 || raw > 65535) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('端口范围需在 1024～65535 之间'),
        ),
      );
      return;
    }
    await ref.read(mcpSettingsProvider.notifier).setPort(raw);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Text('已保存 MCP 端口：$raw'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = ref.watch(mcpSettingsProvider);
    final runtime = ref.watch(mcpServiceProvider);
    final controller = ref.read(mcpSettingsProvider.notifier);

    if (!_portFocused &&
        _portController.text != settings.safePort.toString()) {
      _portController.text = settings.safePort.toString();
    }

    final statusText = !settings.enabled
        ? '已关闭'
        : runtime.running
        ? '运行中 · http://${settings.host}:${runtime.boundPort ?? settings.safePort}/mcp'
        : (runtime.error ?? '启动中…');

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            value: settings.enabled,
            onChanged: (value) => controller.setEnabled(value),
            secondary: Icon(
              Icons.hub_outlined,
              color: theme.colorScheme.primary,
            ),
            title: const Text('MCP 服务'),
            subtitle: Text(
              statusText,
              style: TextStyle(
                color: runtime.error != null
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (settings.enabled) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Focus(
                          onFocusChange: (focused) => _portFocused = focused,
                          child: TextField(
                            controller: _portController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(
                              labelText: '监听端口',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (_) => _savePort(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _savePort,
                        child: const Text('应用'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    value: settings.allowLan,
                    onChanged: (value) => controller.setAllowLan(value),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('允许局域网访问'),
                    subtitle: Text(
                      settings.allowLan
                          ? '监听 0.0.0.0（可用于跨设备/手机端联调，请注意 Token 保密）'
                          : '仅监听 127.0.0.1（推荐）',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '连接参数（流式 HTTP / Streamable HTTP）',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _CopyFieldRow(
                    label: 'URL',
                    value: settings.endpointUrl,
                    onCopy: () => _copy(
                      context,
                      settings.endpointUrl,
                      '已复制 MCP URL',
                    ),
                  ),
                  _CopyFieldRow(
                    label: 'Header 键',
                    value: 'Authorization',
                    onCopy: () => _copy(
                      context,
                      'Authorization',
                      '已复制 Header 键',
                    ),
                  ),
                  _CopyFieldRow(
                    label: 'Header 值',
                    value: _showHeaderValue
                        ? 'Bearer ${settings.token}'
                        : 'Bearer ••••••••••••••••',
                    trailing: IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: _showHeaderValue ? '隐藏' : '显示',
                      onPressed: () => setState(
                        () => _showHeaderValue = !_showHeaderValue,
                      ),
                      icon: Icon(
                        _showHeaderValue
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 16,
                      ),
                    ),
                    onCopy: () => _copy(
                      context,
                      'Bearer ${settings.token}',
                      '已复制 Header 值（Bearer Token）',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(136, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _copy(
                          context,
                          settings.clientConfigJson,
                          '已复制 JSON 配置',
                        ),
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('复制 JSON'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(136, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _copy(
                          context,
                          settings.clientConfigToml,
                          '已复制 TOML 配置',
                        ),
                        icon: const Icon(Icons.code, size: 18),
                        label: const Text('复制 TOML'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(136, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () async {
                          await controller.regenerateToken();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              duration: Duration(seconds: 3),
                              content: Text('已重置 Bearer Token，请同步更新客户端配置'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('重置 Token'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '连接后会自动读取内置指令，也可调用 nier_help 查看用法与覆写协议。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CopyFieldRow extends StatelessWidget {
  const _CopyFieldRow({
    required this.label,
    required this.value,
    required this.onCopy,
    this.trailing,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
          ),
          ?trailing,
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '复制$label',
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 16),
          ),
        ],
      ),
    );
  }
}
