import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../providers.dart';
import '../../theme_system/theme_system.dart';
import '../../services/profile_store.dart';

/// 打开配置导入面板。
Future<void> showImportSheet(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _ImportSheet(),
    ),
  );
}

class _ImportSheet extends ConsumerStatefulWidget {
  @override
  ConsumerState<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends ConsumerState<_ImportSheet> {
  final _nameController = TextEditingController();
  final _urlController = TextEditingController();
  final _yamlController = TextEditingController();
  bool _busy = false;
  int _tab = 0;

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _yamlController.dispose();
    super.dispose();
  }

  Future<void> _finish(Profile profile) async {
    await ref.read(currentProfileIdProvider.notifier).select(profile.id);
    ref.invalidate(profilesProvider);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _importUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return _toast('请输入订阅链接');
    setState(() => _busy = true);
    try {
      final response = await http.get(
        Uri.parse(url),
        headers: const {
          // 多数机场会按 UA 返回 Clash 配置；使用 Clash 系 UA 避免拿到空内容
          'User-Agent': 'clash.meta/1.19.34',
          'Accept': 'text/plain, application/yaml, */*',
        },
      ).timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _toast('下载失败: HTTP ${response.statusCode}');
        return;
      }
      final content = _decodeContent(response.bodyBytes, response.headers);
      if (content.trim().isEmpty) {
        _toast('订阅内容为空（HTTP $response.statusCode，可能被服务端拒绝）');
        return;
      }
      final store = await ProfileStore.instance();
      final name = _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : _nameFromResponse(response.headers, url);
      final profile = await store.addFromYaml(content, name: name, url: url, type: 'url');
      await _finish(profile);
    } catch (e) {
      _toast('导入失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importYaml() async {
    final yaml = _yamlController.text.trim();
    if (yaml.isEmpty) return _toast('请粘贴配置内容');
    setState(() => _busy = true);
    try {
      final store = await ProfileStore.instance();
      final name = _nameController.text.trim().isNotEmpty ? _nameController.text.trim() : '本地配置';
      final profile = await store.addFromYaml(yaml, name: name, type: 'manual');
      await _finish(profile);
    } catch (e) {
      _toast('导入失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createDirectTest() async {
    setState(() => _busy = true);
    try {
      final store = await ProfileStore.instance();
      final profile = await store.createDirectTestProfile();
      await _finish(profile);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _decodeContent(List<int> bytes, Map<String, String> headers) {
    final contentType = headers['content-type'] ?? '';
    final text = utf8.decode(bytes, allowMalformed: true);
    // 订阅常见做法：Base64 编码的 Clash 配置
    final trimmed = text.trim();
    if (!contentType.contains('yaml') && !trimmed.contains('proxies:') && !trimmed.contains('proxy-groups:')) {
      try {
        final decoded = utf8.decode(base64Decode(trimmed.replaceAll(RegExp(r'\s'), '')), allowMalformed: true);
        if (decoded.contains('proxies:') || decoded.contains('proxy-groups:')) {
          return decoded;
        }
      } catch (_) {
        // 不是 Base64，直接返回原文
      }
    }
    return text;
  }

  String _nameFromResponse(Map<String, String> headers, String url) {
    final title = headers['profile-title'];
    if (title != null && title.isNotEmpty) {
      try {
        return utf8.decode(base64Decode(title));
      } catch (_) {
        return title;
      }
    }
    final disposition = headers['content-disposition'];
    if (disposition != null && disposition.contains('filename=')) {
      return disposition.split('filename=').last.replaceAll('"', '').trim();
    }
    final host = Uri.tryParse(url)?.host;
    return host?.isNotEmpty == true ? host! : '订阅配置';
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('导入配置', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          GlassTextField(
            controller: _nameController,
            decoration: const InputDecoration(labelText: '名称（可选）', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('订阅链接')),
              ButtonSegment(value: 1, label: Text('粘贴 YAML')),
            ],
            selected: {_tab},
            onSelectionChanged: (values) => setState(() => _tab = values.first),
          ),
          const SizedBox(height: 16),
          if (_tab == 0) ...[
            GlassTextField(
              controller: _urlController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: '订阅地址',
                hintText: 'https://example.com/subscribe',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _importUrl,
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('下载并导入'),
            ),
          ] else ...[
            GlassTextField(
              controller: _yamlController,
              minLines: 6,
              maxLines: 12,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: const InputDecoration(
                labelText: 'Clash / Mihomo 配置内容',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _importYaml,
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('保存配置'),
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _createDirectTest,
            icon: const Icon(Icons.wifi_tethering),
            label: const Text('创建直连测试配置'),
          ),
          const SizedBox(height: 8),
          Text(
            '直连测试配置不经过任何代理节点，可用于验证 VPN / TUN 接管是否正常。',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
