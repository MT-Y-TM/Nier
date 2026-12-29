import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/mcp_log_store.dart';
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
  late final TextEditingController _maxLogMbController;
  bool _portFocused = false;
  bool _maxLogFocused = false;
  bool _showHeaderValue = false;
  int _logSizeBytes = 0;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(mcpSettingsProvider);
    _portController = TextEditingController(
      text: initial.safePort.toString(),
    );
    _maxLogMbController = TextEditingController(
      text: initial.safeMaxLogMb.toString(),
    );
    _refreshLogSize();
  }

  @override
  void dispose() {
    _portController.dispose();
    _maxLogMbController.dispose();
    super.dispose();
  }

  Future<void> _refreshLogSize() async {
    final store = await McpLogStore.instance();
    final bytes = await store.sizeBytes();
    if (mounted) setState(() => _logSizeBytes = bytes);
  }

  Future<void> _showAuditLogs() async {
    final store = await McpLogStore.instance();
    final entries = await store.readRecent(limit: 150);
    await _refreshLogSize();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('MCP 调用日志'),
        content: SizedBox(
          width: 520,
          height: 380,
          child: entries.isEmpty
              ? const Center(child: Text('暂无 MCP 调用记录'))
              : ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final e = entries[index];
                    final ts =
                        '${e.timestamp.month.toString().padLeft(2, '0')}-${e.timestamp.day.toString().padLeft(2, '0')} '
                        '${e.timestamp.hour.toString().padLeft(2, '0')}:${e.timestamp.minute.toString().padLeft(2, '0')}:${e.timestamp.second.toString().padLeft(2, '0')}';
                    final title = e.tool != null && e.tool!.isNotEmpty
                        ? '${e.tool} (${e.durationMs}ms)'
                        : '${e.method} (${e.durationMs}ms)';
                    final detail = [
                      ts,
                      '调用方: ${e.caller}',
                      if (e.remote.isNotEmpty) e.remote,
                      if (e.argsSummary != null && e.argsSummary!.isNotEmpty)
                        '参数: ${e.argsSummary}',
                      if (!e.ok && e.error != null) '错误: ${e.error}',
                    ].join('\n');
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        e.ok ? Icons.check_circle_outline : Icons.error_outline,
                        size: 18,
                        color: e.ok
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error,
                      ),
                      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        detail,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    );
                  },
                ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';

  Future<void> _saveMaxLogMb() async {
    final raw = int.tryParse(_maxLogMbController.text.trim());
    if (raw == null || raw < 1 || raw > maxMcpLogMbLimit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('日志上限范围需在 1～500 MB 之间'),
        ),
      );
      return;
    }
    await ref.read(mcpSettingsProvider.notifier).setMaxLogMb(raw);
    final store = await McpLogStore.instance();
    await store.enforceLimit(maxMb: raw);
    await _refreshLogSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Text('已保存日志上限：$raw MB'),
      ),
    );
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
    if (!_maxLogFocused &&
        _maxLogMbController.text != settings.safeMaxLogMb.toString()) {
      _maxLogMbController.text = settings.safeMaxLogMb.toString();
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
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '调用日志上限（1～500 MB）',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        '已用 ${_formatMb(_logSizeBytes)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Focus(
                          onFocusChange: (focused) => _maxLogFocused = focused,
                          child: TextField(
                            controller: _maxLogMbController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(
                              labelText: '最大日志大小 (MB)',
                              isDense: true,
                            ),
                            onSubmitted: (_) => _saveMaxLogMb(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _saveMaxLogMb,
                        child: const Text('应用'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '默认 10 MB，最大 500 MB；超出上限时自动删除最早记录再写入新日志。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _showAuditLogs,
                        icon: const Icon(Icons.history_rounded, size: 18),
                        label: const Text('查看调用日志'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final store = await McpLogStore.instance();
                          await store.clear();
                          await _refreshLogSize();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              duration: Duration(seconds: 2),
                              content: Text('已清空 MCP 调用日志'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        label: const Text('清空日志'),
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
