import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../services/config_composer.dart';
import '../../services/profile_store.dart';

/// 配置覆写编辑器。
///
/// 原始配置保持不变；这里编辑的是独立的 override.yaml，
/// 保存后会重新合并生成 runtime.yaml，并在运行中热加载。
class OverrideEditorPage extends ConsumerStatefulWidget {
  const OverrideEditorPage({super.key, required this.profile});

  final Profile profile;

  @override
  ConsumerState<OverrideEditorPage> createState() => _OverrideEditorPageState();
}

class _OverrideEditorPageState extends ConsumerState<OverrideEditorPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  bool _loading = true;
  bool _saving = false;
  String? _loadError;

  // 规则
  final List<String> _rulesPrepend = [];
  final List<String> _rulesAppend = [];
  final List<String> _rulesRemove = [];

  // 其它 YAML 段
  final _dnsController = TextEditingController();
  final _tunMtuController = TextEditingController();
  String? _tunStack;
  final _generalController = TextEditingController();
  final _customController = TextEditingController();
  final _groupsController = TextEditingController();
  final _groupsRemoveController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 7, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _dnsController.dispose();
    _tunMtuController.dispose();
    _generalController.dispose();
    _customController.dispose();
    _groupsController.dispose();
    _groupsRemoveController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final store = await ProfileStore.instance();
      final override = await store.readOverride(widget.profile);
      if (!mounted) return;
      setState(() {
        _rulesPrepend.addAll(override.rulesPrepend);
        _rulesAppend.addAll(override.rulesAppend);
        _rulesRemove.addAll(override.rulesRemove);
        _dnsController.text = _dumpSection(override.dns);
        _tunStack = (override.tun['stack'] as String?)?.trim();
        final mtuValue = override.tun['mtu'];
        _tunMtuController.text = mtuValue == null ? '' : mtuValue.toString();
        _generalController.text = _dumpSection(override.general);
        _customController.text = _dumpSection(override.custom);
        _groupsController.text =
            override.proxyGroups.isEmpty ? '' : YamlWriter.write(override.proxyGroups);
        _groupsRemoveController.text = override.proxyGroupsRemove.join('\n');
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = '$e';
        _loading = false;
      });
    }
  }

  String _dumpSection(Map<String, dynamic> map) {
    return map.isEmpty ? '' : YamlWriter.write(map);
  }

  Map<String, dynamic> _parseSection(String text, String field) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const {};
    final loaded = loadYaml(trimmed);
    if (loaded == null) return const {};
    if (loaded is! Map) {
      throw FormatException('$field 必须是 YAML Map');
    }
    return toPlainMap(loaded);
  }

  List<Map<String, dynamic>> _parseGroups() {
    final trimmed = _groupsController.text.trim();
    if (trimmed.isEmpty) return const [];
    final loaded = loadYaml(trimmed);
    if (loaded is! List) {
      throw const FormatException('proxy-groups 必须是 YAML 列表');
    }
    final groups = <Map<String, dynamic>>[];
    for (var i = 0; i < loaded.length; i++) {
      final entry = loaded[i];
      if (entry is! Map) {
        throw FormatException('proxy-groups 第 ${i + 1} 项必须是 Map');
      }
      final group = toPlainMap(entry);
      if ((group['name'] as String?)?.trim().isEmpty ?? true) {
        throw FormatException('proxy-groups 第 ${i + 1} 项缺少 name');
      }
      groups.add(group);
    }
    return groups;
  }

  OverrideConfig _buildOverride() {
    return OverrideConfig(
      dns: _parseSection(_dnsController.text, 'dns'),
      tun: _buildTunSection(),
      general: _parseSection(_generalController.text, 'general'),
      custom: _parseSection(_customController.text, 'custom'),
      rulesPrepend: List.of(_rulesPrepend),
      rulesAppend: List.of(_rulesAppend),
      rulesRemove: List.of(_rulesRemove),
      proxyGroups: _parseGroups(),
      proxyGroupsRemove: _groupsRemoveController.text
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
    );
  }

  Future<void> _save({bool apply = true}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final override = _buildOverride();
      final store = await ProfileStore.instance();
      await store.saveOverride(widget.profile, override.isEmpty ? null : override.toYaml());

      // 保存后立即用内核校验最终配置
      final runtimeYaml = await store.composeRuntimeYaml(widget.profile);
      final tempError = _basicValidate(runtimeYaml);
      if (tempError != null) {
        _showMessage('配置校验失败: $tempError');
        return;
      }

      if (apply) {
        final status = ref.read(coreControllerProvider).status;
        if (status.state == CoreState.running) {
          await ref.read(coreControllerProvider.notifier).reloadConfig(widget.profile);
          if (!mounted) return;
          final error = ref.read(coreControllerProvider).message;
          _showMessage(error ?? '覆写已保存并热加载');
        } else {
          _showMessage('覆写已保存（连接后生效）');
        }
      } else {
        _showMessage('覆写已保存');
      }
      ref.invalidate(profilesProvider);
    } on FormatException catch (e) {
      _showMessage('覆写格式错误: ${e.message}');
    } catch (e) {
      _showMessage('保存失败: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _basicValidate(String yaml) {
    try {
      final loaded = loadYaml(yaml);
      if (loaded is! Map) return '最终配置不是 YAML Map';
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空覆写'),
        content: const Text('将删除该配置的所有覆写内容，恢复到订阅原始配置。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('清空')),
        ],
      ),
    );
    if (confirmed != true) return;
    final store = await ProfileStore.instance();
    await store.saveOverride(widget.profile, null);
    if (!mounted) return;
    setState(() {
      _rulesPrepend.clear();
      _rulesAppend.clear();
      _rulesRemove.clear();
      _dnsController.clear();
      _tunMtuController.clear();
      _tunStack = null;
      _generalController.clear();
      _customController.clear();
      _groupsController.clear();
      _groupsRemoveController.clear();
    });
    _showMessage('已清空覆写');
    final status = ref.read(coreControllerProvider).status;
    if (status.state == CoreState.running) {
      await ref.read(coreControllerProvider.notifier).reloadConfig(widget.profile);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addRule(List<String> target, String title, {String hint = '例如：DOMAIN-SUFFIX,example.com,DIRECT'}) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint, border: const OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (value == null || value.isEmpty) return;
    setState(() => target.add(value));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('配置覆写'),
            Text(
              widget.profile.name,
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '清空覆写',
            onPressed: _saving ? null : _reset,
            icon: const Icon(Icons.restart_alt),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _saving ? null : () => _save(),
              child: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('保存'),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(text: '规则'),
            Tab(text: 'DNS'),
            Tab(text: '代理组'),
            Tab(text: 'TUN'),
            Tab(text: '通用'),
            Tab(text: '自定义'),
            Tab(text: '预览'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(child: Text('读取覆写失败: $_loadError'))
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _buildRulesTab(),
                    _buildYamlTab(
                      title: 'DNS 覆写',
                      description: '与原始 dns 段做深合并：Map 递归合并，列表整体替换。',
                      controller: _dnsController,
                      template: 'nameserver:\n  - 8.8.8.8\nenhanced-mode: fake-ip\n',
                    ),
                    _buildGroupsTab(),
                    _buildTunTab(),
                    _buildYamlTab(
                      title: '通用参数覆写',
                      description: '覆盖原始配置的顶层字段（不能使用 rules/dns/tun 等专用键）。',
                      controller: _generalController,
                      template: 'log-level: debug\nipv6: false\nunified-delay: true\n',
                    ),
                    _buildYamlTab(
                      title: '自定义字段',
                      description: '深合并任意 mihomo 顶层字段，例如 sniffer、profile、hosts 等；'
                          '不能替换 proxies / proxy-providers。',
                      controller: _customController,
                      template: 'sniffer:\n  enable: true\n  sniff:\n    TLS:\n      ports: [443]\n',
                    ),
                    _buildPreviewTab(),
                  ],
                ),
    );
  }

  Widget _buildRulesTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _RuleSection(
          title: '前置规则',
          subtitle: '追加到原始规则最前面，优先级最高',
          rules: _rulesPrepend,
          onAdd: () => _addRule(_rulesPrepend, '添加前置规则'),
          onRemove: (index) => setState(() => _rulesPrepend.removeAt(index)),
          onMoveUp: (index) {
            if (index == 0) return;
            setState(() {
              final item = _rulesPrepend.removeAt(index);
              _rulesPrepend.insert(index - 1, item);
            });
          },
        ),
        const SizedBox(height: 12),
        _RuleSection(
          title: '追加规则',
          subtitle: '追加到原始规则最后面',
          rules: _rulesAppend,
          onAdd: () => _addRule(_rulesAppend, '添加追加规则', hint: '例如：DOMAIN-SUFFIX,example.com,节点选择'),
          onRemove: (index) => setState(() => _rulesAppend.removeAt(index)),
          onMoveUp: (index) {
            if (index == 0) return;
            setState(() {
              final item = _rulesAppend.removeAt(index);
              _rulesAppend.insert(index - 1, item);
            });
          },
        ),
        const SizedBox(height: 12),
        _RuleSection(
          title: '删除原始规则',
          subtitle: '内容与原始规则完全一致时删除',
          rules: _rulesRemove,
          onAdd: () => _addRule(_rulesRemove, '添加要删除的规则', hint: '复制原始配置中的整条规则'),
          onRemove: (index) => setState(() => _rulesRemove.removeAt(index)),
        ),
      ],
    );
  }

  Widget _buildGroupsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _SectionHeader(
          title: '代理组覆写',
          description: '按 name 合并：同名代理组深合并字段，新组追加。内容为 YAML 列表。',
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _groupsController,
          minLines: 10,
          maxLines: 20,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(
            labelText: 'proxy-groups',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
            hintText: '- name: 节点选择\n  type: select\n  proxies: [节点A, DIRECT]',
          ),
        ),
        const SizedBox(height: 20),
        _SectionHeader(
          title: '删除原始代理组',
          description: '每行一个代理组名称',
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _groupsRemoveController,
          minLines: 3,
          maxLines: 8,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(
            labelText: 'proxy-groups-remove',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
            hintText: '自动选择',
          ),
        ),
      ],
    );
  }

  /// 仅提交应用真正会使用的 TUN 字段（stack / mtu）。
  Map<String, dynamic> _buildTunSection() {
    final result = <String, dynamic>{};
    if (_tunStack != null && _tunStack!.isNotEmpty) {
      result['stack'] = _tunStack;
    }
    final mtuText = _tunMtuController.text.trim();
    if (mtuText.isNotEmpty) {
      final mtu = int.tryParse(mtuText);
      if (mtu == null || mtu < 1280 || mtu > 65535) {
        throw const FormatException('MTU 必须是 1280 到 65535 之间的整数');
      }
      result['mtu'] = mtu;
    }
    return result;
  }

  Widget _buildTunTab() {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _SectionHeader(
          title: 'TUN 覆写',
          description: 'TUN 设备由 Android VpnService 创建。这里的 stack 与 MTU 会应用到'
              '实际的 TUN 接口与内核监听器；其余 TUN 参数由应用统一接管，避免与 VpnService 冲突。',
        ),
        const SizedBox(height: 16),
        InputDecorator(
          decoration: const InputDecoration(
            labelText: '网络栈 (stack)',
            border: OutlineInputBorder(),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String?>(
              isExpanded: true,
              value: _tunStack,
              items: const [
                DropdownMenuItem<String?>(value: null, child: Text('跟随配置（默认 mixed）')),
                DropdownMenuItem<String?>(value: 'system', child: Text('system（系统栈）')),
                DropdownMenuItem<String?>(value: 'gvisor', child: Text('gvisor（用户态栈）')),
                DropdownMenuItem<String?>(value: 'mixed', child: Text('mixed（混合）')),
              ],
              onChanged: (value) => setState(() => _tunStack = value),
            ),
          ),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _tunMtuController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'MTU',
            hintText: '留空使用默认值 9000',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'MTU 会同时作用于 VpnService.Builder 与内核 TUN 监听器；不合适的值可能导致网络异常，'
          '建议保持默认，或在网络环境较复杂时使用 1500。',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildYamlTab({
    required String title,
    required String description,
    required TextEditingController controller,
    required String template,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _SectionHeader(title: title, description: description),
        const SizedBox(height: 10),
        TextField(
          controller: controller,
          minLines: 12,
          maxLines: 24,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(
            alignLabelWithHint: true,
            border: const OutlineInputBorder(),
            hintText: template,
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => setState(() => controller.text = template),
          icon: const Icon(Icons.content_paste, size: 18),
          label: const Text('使用示例模板'),
        ),
      ],
    );
  }

  Widget _buildPreviewTab() {
    return FutureBuilder<String>(
      future: _preview(),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('生成预览失败: ${snapshot.error}'),
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(
            snapshot.data ?? '',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
          ),
        );
      },
    );
  }

  Future<String> _preview() async {
    final store = await ProfileStore.instance();
    final base = await store.readOriginalMap(widget.profile);
    final override = _buildOverride();
    return ConfigComposer.composeToYaml(base, override);
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          description,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _RuleSection extends StatelessWidget {
  const _RuleSection({
    required this.title,
    required this.subtitle,
    required this.rules,
    required this.onAdd,
    required this.onRemove,
    this.onMoveUp,
  });

  final String title;
  final String subtitle;
  final List<String> rules;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;
  final ValueChanged<int>? onMoveUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                IconButton(onPressed: onAdd, icon: const Icon(Icons.add)),
              ],
            ),
            if (rules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('暂无', style: theme.textTheme.bodySmall),
              )
            else
              for (var i = 0; i < rules.length; i++)
                Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          rules[i],
                          style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                        ),
                      ),
                    ),
                    if (onMoveUp != null && i > 0)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onMoveUp!(i),
                        icon: const Icon(Icons.arrow_upward, size: 18),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onRemove(i),
                      icon: const Icon(Icons.delete_outline, size: 18),
                    ),
                  ],
                ),
          ],
        ),
      ),
    );
  }
}
