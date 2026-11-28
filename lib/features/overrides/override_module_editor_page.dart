import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart';

import '../../core/models.dart';
import '../../models/override_module.dart';
import '../../providers.dart';
import '../../services/config_composer.dart';
import '../../services/override_store.dart';
import '../../services/profile_store.dart';
import '../../services/rule_validator.dart';
import '../../ui/app_layout.dart';
import 'override_providers.dart';

/// 覆写模块编辑器。
///
/// 内容使用 Nier 覆写协议（dns/tun/general/rules/proxy-groups/custom）。
/// 规则支持一次性批量粘贴（每行一条），保存前统一校验。
/// 传入 [moduleId] 时编辑已有模块；不传则为草稿，只有保存后才写入。
class OverrideModuleEditorPage extends ConsumerStatefulWidget {
  const OverrideModuleEditorPage({super.key, this.moduleId, this.draftName});

  final String? moduleId;
  final String? draftName;

  @override
  ConsumerState<OverrideModuleEditorPage> createState() => _OverrideModuleEditorPageState();
}

class _OverrideModuleEditorPageState extends ConsumerState<OverrideModuleEditorPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  late bool _isNew;
  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  OverrideModule? _module;

  final _rulesPrependCtrl = TextEditingController();
  final _rulesAppendCtrl = TextEditingController();
  final _rulesRemoveCtrl = TextEditingController();
  final _dnsCtrl = TextEditingController();
  final _groupsCtrl = TextEditingController();
  final _generalCtrl = TextEditingController();
  final _customCtrl = TextEditingController();
  final _tunMtuCtrl = TextEditingController();
  String? _tunStack;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 7, vsync: this);
    _isNew = widget.moduleId == null;
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _rulesPrependCtrl.dispose();
    _rulesAppendCtrl.dispose();
    _rulesRemoveCtrl.dispose();
    _dnsCtrl.dispose();
    _groupsCtrl.dispose();
    _generalCtrl.dispose();
    _customCtrl.dispose();
    _tunMtuCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_isNew) {
      if (!mounted) return;
      setState(() {
        _module = OverrideModule(
          id: '',
          name: widget.draftName?.trim().isNotEmpty == true ? widget.draftName!.trim() : '新建覆写',
          updatedAt: DateTime.now(),
        );
        _loading = false;
      });
      return;
    }
    try {
      final store = await OverrideStore.instance();
      final module = store.byId(widget.moduleId!);
      if (module == null) {
        throw StateError('覆写模块不存在或已被删除');
      }
      final override = OverrideConfig.fromYaml(module.content);
      if (!mounted) return;
      setState(() {
        _module = module;
        _rulesPrependCtrl.text = override.rulesPrepend.join('\n');
        _rulesAppendCtrl.text = override.rulesAppend.join('\n');
        _rulesRemoveCtrl.text = override.rulesRemove.join('\n');
        _dnsCtrl.text = override.dns.isEmpty ? '' : YamlWriter.write(override.dns);
        _generalCtrl.text = override.general.isEmpty ? '' : YamlWriter.write(override.general);
        _customCtrl.text = override.custom.isEmpty ? '' : YamlWriter.write(override.custom);
        _groupsCtrl.text =
            override.proxyGroups.isEmpty ? '' : YamlWriter.write(override.proxyGroups);
        _tunStack = (override.tun['stack'] as String?)?.trim();
        final mtu = override.tun['mtu'];
        _tunMtuCtrl.text = mtu == null ? '' : mtu.toString();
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
    final trimmed = _groupsCtrl.text.trim();
    if (trimmed.isEmpty) return const [];
    final loaded = loadYaml(trimmed);
    if (loaded is! List) {
      throw const FormatException('代理组覆写必须是 YAML 列表');
    }
    final groups = <Map<String, dynamic>>[];
    for (var i = 0; i < loaded.length; i++) {
      final entry = loaded[i];
      if (entry is! Map) {
        throw FormatException('代理组第 ${i + 1} 项必须是 Map');
      }
      final group = toPlainMap(entry);
      if ((group['name'] as String?)?.trim().isEmpty ?? true) {
        throw FormatException('代理组第 ${i + 1} 项缺少 name');
      }
      groups.add(group);
    }
    return groups;
  }

  List<String> _splitLines(String text) {
    return text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  Map<String, dynamic> _buildTunSection() {
    final result = <String, dynamic>{};
    if (_tunStack != null && _tunStack!.isNotEmpty) {
      result['stack'] = _tunStack;
    }
    final mtuText = _tunMtuCtrl.text.trim();
    if (mtuText.isNotEmpty) {
      final mtu = int.tryParse(mtuText);
      if (mtu == null || mtu < 1280 || mtu > 65535) {
        throw const FormatException('MTU 必须是 1280 到 65535 之间的整数');
      }
      result['mtu'] = mtu;
    }
    return result;
  }

  OverrideConfig _buildOverride() {
    return OverrideConfig(
      dns: _parseSection(_dnsCtrl.text, 'DNS'),
      general: _parseSection(_generalCtrl.text, '通用参数'),
      custom: _parseSection(_customCtrl.text, '自定义字段'),
      tun: _buildTunSection(),
      rulesPrepend: _splitLines(_rulesPrependCtrl.text),
      rulesAppend: _splitLines(_rulesAppendCtrl.text),
      rulesRemove: _splitLines(_rulesRemoveCtrl.text),
      proxyGroups: _parseGroups(),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final override = _buildOverride();
      final issues = [
        ...RuleValidator.validate('前置规则', override.rulesPrepend),
        ...RuleValidator.validate('追加规则', override.rulesAppend),
        ...RuleValidator.validate('删除规则', override.rulesRemove),
      ];
      if (issues.isNotEmpty) {
        _tabController.animateTo(0);
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('规则校验未通过'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final issue in issues.take(8))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('• ${issue.description}', style: const TextStyle(height: 1.4)),
                    ),
                  if (issues.length > 8)
                    Text('… 还有 ${issues.length - 8} 处问题'),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了')),
            ],
          ),
        );
        return;
      }

      final content = override.isEmpty ? '' : override.toYaml();
      // 保存前先自解析一遍，避免写入非法内容
      OverrideConfig.fromYaml(content);

      final store = await OverrideStore.instance();
      late OverrideModule module;
      if (_isNew) {
        // 新模块只有在这里才真正落库；取消/返回不会写入任何内容。
        module = await store.add(name: _module?.name, content: content);
        _module = module;
        _isNew = false;
      } else {
        final existing = store.byId(widget.moduleId!);
        if (existing == null) throw StateError('覆写模块不存在');
        module = existing.copyWith(content: content);
        await store.update(module);
      }

      // 运行中且该模块影响当前配置时热加载
      final currentId = ref.read(currentProfileIdProvider);
      final profiles = await (await ProfileStore.instance()).list();
      Profile? current;
      for (final profile in profiles) {
        if (profile.id == currentId) current = profile;
      }
      final running = ref.read(coreControllerProvider).status.state == CoreState.running;
      final affects = module.global || (current?.overrideIds.contains(module.id) ?? false);
      if (running && current != null && affects) {
        await ref.read(coreControllerProvider.notifier).reloadConfig(current);
      }
      ref.invalidate(overrideModulesProvider);
      if (!mounted) return;
      _snack(running && affects ? '覆写已保存并热加载' : '覆写已保存');
    } on FormatException catch (e) {
      _snack('格式错误：${e.message}');
    } catch (e) {
      _snack('保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final module = _module;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(module?.name ?? '覆写'),
            if (module != null)
              Text(
                module.global
                    ? '应用到所有配置'
                    : '按挂载顺序应用到指定配置',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _saving || _loading ? null : _save,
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
                      description: '与原始 dns 段深合并：Map 递归合并，列表整体替换。',
                      controller: _dnsCtrl,
                      template: 'nameserver:\n  - 8.8.8.8\nenhanced-mode: fake-ip\n',
                    ),
                    _buildGroupsTab(),
                    _buildTunTab(),
                    _buildYamlTab(
                      title: '通用参数覆写',
                      description: '覆盖原始配置的顶层字段（不能使用 rules/dns/tun 等专用键）。',
                      controller: _generalCtrl,
                      template: 'log-level: debug\nipv6: false\nunified-delay: true\n',
                    ),
                    _buildYamlTab(
                      title: '自定义字段',
                      description: '深合并任意 mihomo 顶层字段，例如 sniffer、profile、hosts 等；'
                          '不能替换 proxies / proxy-providers。',
                      controller: _customCtrl,
                      template: 'sniffer:\n  enable: true\n  sniff:\n    TLS:\n      ports: [443]\n',
                    ),
                    _buildPreviewTab(),
                  ],
                ),
    );
  }

  Widget _buildRulesTab() {
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        _SectionHeader(
          title: '规则覆写（批量编辑）',
          description: '每行一条规则，可以直接粘贴多行；保存时按行合并到最终配置。',
        ),
        const SizedBox(height: 12),
        _RuleBatchField(
          title: '前置规则',
          subtitle: '追加到原始规则最前面，优先级最高',
          controller: _rulesPrependCtrl,
          hint: 'DOMAIN-SUFFIX,example.com,REJECT',
        ),
        const SizedBox(height: 14),
        _RuleBatchField(
          title: '追加规则',
          subtitle: '追加到原始规则最后面（一般不需要，MATCH 兜底应留在最后）',
          controller: _rulesAppendCtrl,
          hint: 'DOMAIN-KEYWORD,google,节点选择',
        ),
        const SizedBox(height: 14),
        _RuleBatchField(
          title: '删除原始规则',
          subtitle: '每行一条，内容与原始规则完全一致时删除',
          controller: _rulesRemoveCtrl,
          hint: 'MATCH,DIRECT',
        ),
      ],
    );
  }

  Widget _buildGroupsTab() {
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        _SectionHeader(
          title: '代理组覆写',
          description: '按 name 合并：同名代理组深合并字段，新组追加。内容为 YAML 列表。',
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _groupsCtrl,
          minLines: 12,
          maxLines: 24,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(
            labelText: 'proxy-groups',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
            hintText: '- name: 节点选择\n  type: select\n  proxies: [节点A, DIRECT]',
          ),
        ),
      ],
    );
  }

  Widget _buildTunTab() {
    final theme = Theme.of(context);
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        _SectionHeader(
          title: 'TUN 覆写',
          description: 'TUN 设备由 Android VpnService 创建，这里的 stack 与 MTU 会应用到实际接口；'
              '其余 TUN 参数由应用统一接管。',
        ),
        const SizedBox(height: 16),
        InputDecorator(
          decoration: const InputDecoration(labelText: '网络栈 (stack)', border: OutlineInputBorder()),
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
          controller: _tunMtuCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'MTU',
            hintText: '留空使用默认值 9000',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'MTU 会同时作用于 VpnService.Builder 与内核 TUN 监听器，建议保持默认或使用 1500。',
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
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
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
    final override = _buildOverride();
    final profileStore = await ProfileStore.instance();
    final profiles = await profileStore.list();
    final currentId = ref.read(currentProfileIdProvider);
    Profile? current;
    for (final profile in profiles) {
      if (profile.id == currentId) current = profile;
    }
    if (current == null) {
      return ConfigComposer.composeToYaml(const {}, override);
    }
    final base = await profileStore.readOriginalMap(current);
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

class _RuleBatchField extends StatelessWidget {
  const _RuleBatchField({
    required this.title,
    required this.subtitle,
    required this.controller,
    required this.hint,
  });

  final String title;
  final String subtitle;
  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              minLines: 5,
              maxLines: 12,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(
                hintText: hint,
                alignLabelWithHint: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
