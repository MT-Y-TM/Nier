import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart';

import '../../models/override_module.dart';
import '../../providers.dart';
import '../../theme_system/theme_system.dart';
import '../../services/clash_rule_format.dart';
import '../../services/config_composer.dart';
import '../../services/override_store.dart';
import '../../services/profile_store.dart';
import 'app_picker.dart';
import '../../services/routing_templates.dart';
import '../../services/rule_search_replace.dart';
import '../../services/rule_validator.dart';
import '../../services/runtime_actions.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../../ui/smooth_scroll.dart';
import 'override_providers.dart';
import 'rule_editing_controller.dart';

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

  final RuleEditingController _rulesPrependCtrl = RuleEditingController();
  final RuleEditingController _rulesAppendCtrl = RuleEditingController();
  final RuleEditingController _rulesRemoveCtrl = RuleEditingController();
  final _dnsCtrl = TextEditingController();
  final _groupsCtrl = TextEditingController();
  final _generalCtrl = TextEditingController();
  final _customCtrl = TextEditingController();
  final _tunMtuCtrl = TextEditingController();
  String? _tunStack;
  List<RoutingTemplate> _routingTemplates = [];

  // 快速录入状态
  final _quickAddressCtrl = TextEditingController();
  final _ruleSearchCtrl = TextEditingController();
  static const _allRuleSections = ['前置规则', '追加规则', '删除规则'];
  final Set<String> _searchSections = {'前置规则', '追加规则', '删除规则'};
  final _ruleReplaceCtrl = TextEditingController();
  bool _ruleCaseSensitive = false;
  Map<String, String>? _lastReplaceSnapshot;
  String _quickType = 'DOMAIN-SUFFIX';
  String? _quickTarget;
  bool _quickNoResolve = false;

  /// 是否校验规则动作（策略组/节点）在当前配置中存在。
  bool _checkRuleTargets = false;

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
    _quickAddressCtrl.dispose();
    _ruleSearchCtrl.dispose();
    _ruleReplaceCtrl.dispose();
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
        _routingTemplates = [...override.routingTemplates];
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
      routingTemplates: _routingTemplates,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final override = _buildOverride();
        Set<String>? knownTargets;
      if (_checkRuleTargets) {
        knownTargets = (await ref.read(ruleActionTargetsProvider.future)).toSet();
      }
      final issues = [
        ...RuleValidator.validate('前置规则', override.rulesPrepend, knownTargets: knownTargets),
        ...RuleValidator.validate('追加规则', override.rulesAppend, knownTargets: knownTargets),
        ...RuleValidator.validate('删除规则', override.rulesRemove, knownTargets: knownTargets),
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
        _isNew = false;
      } else {
        final existing = store.byId(widget.moduleId!);
        if (existing == null) throw StateError('覆写模块不存在');
        module = existing.copyWith(content: content);
        await store.update(module);
      }

      // currentProfileId 可能仍在异步恢复；回退到第一个配置，避免保存成功
      // 但模块未挂载、热重载实际没有应用。
      var autoMounted = false;
      if (!module.global) {
        final profileId = await _profileForMount();
        if (profileId != null) {
          final profileStore = await ProfileStore.instance();
          final current = (await profileStore.list())
              .where((profile) => profile.id == profileId)
              .firstOrNull;
          if (current != null && !current.overrideIds.contains(module.id)) {
            await store.setMounts(
              module: module,
              global: false,
              profileIds: [profileId],
            );
            module = store.byId(module.id) ?? module;
            autoMounted = true;
          }
        }
      }
      _module = module;

      ref.invalidate(overrideModulesProvider);
      final reloadError = await reloadCurrentProfileIfRunning(ref);
      if (!mounted) return;
      final availableTargets =
          (await ref.read(ruleActionTargetsProvider.future)).toSet();
      final templateCheck = composeTemplatesSafe(
        override.routingTemplates,
        availableTargets: availableTargets.length <= 2 ? null : availableTargets,
      );
      if (!mounted) return;
      final appliedSuffix = autoMounted ? '，已应用到当前配置' : '';
      if (reloadError != null) {
        _snack('覆写已保存，但热重载失败：$reloadError');
        return;
      }
      if (templateCheck.warnings.isNotEmpty) {
        _snack('覆写已保存$appliedSuffix（已自动忽略 ${templateCheck.warnings.length} 项无效分流模板配置：${templateCheck.warnings.first}）');
      } else {
        _snack('覆写已保存$appliedSuffix');
      }
    } on FormatException catch (e) {
      _snack('格式错误：${e.message}');
    } catch (e) {
      _snack('保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _profileForMount() async {
    final current = ref.read(currentProfileIdProvider);
    if (current != null) return current;
    final profiles = await ProfileStore.instance();
    final list = await profiles.list();
    return list.isEmpty ? null : list.first.id;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final module = _module;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        title: Text(module?.name ?? '覆写'),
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
                    SmoothScrollScope(child: _buildRulesTab()),
                    SmoothScrollScope(
                      child: _buildYamlTab(
                        title: 'DNS 覆写',
                        controller: _dnsCtrl,
                        template: 'nameserver:\n  - 8.8.8.8\nenhanced-mode: fake-ip\n',
                      ),
                    ),
                    SmoothScrollScope(child: _buildGroupsTab()),
                    SmoothScrollScope(child: _buildTunTab()),
                    SmoothScrollScope(
                      child: _buildYamlTab(
                        title: '通用参数覆写',
                        controller: _generalCtrl,
                        template: 'log-level: debug\nipv6: false\nunified-delay: true\n',
                      ),
                    ),
                    SmoothScrollScope(
                      child: _buildYamlTab(
                        title: '自定义字段',
                        controller: _customCtrl,
                        template: 'sniffer:\n  enable: true\n  sniff:\n    TLS:\n      ports: [443]\n',
                      ),
                    ),
                    SmoothScrollScope(child: _buildPreviewTab()),
                  ],
                ),
    );
  }

  Widget _buildRulesTab() {
    final knownTargets = _checkRuleTargets
        ? ref.watch(ruleActionTargetsProvider).valueOrNull?.toSet()
        : null;
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        FancyReveal(index: 0, child: _buildTargetCheckCard()),
        const SizedBox(height: 12),
        FancyReveal(index: 1, child: _buildRoutingTemplatesCard()),
        const SizedBox(height: 12),
        FancyReveal(index: 2, child: _buildQuickFill()),
        const SizedBox(height: 12),
        FancyReveal(index: 3, child: _buildClashInteropCard()),
        const SizedBox(height: 12),
        FancyReveal(index: 4, child: _buildRuleSearchCard()),
        const SizedBox(height: 16),
        FancyReveal(
          index: 5,
          child: _RuleBatchField(
            title: '前置规则',
            section: '前置规则',
            controller: _rulesPrependCtrl,
            hint: 'DOMAIN-SUFFIX,example.com,REJECT',
            knownTargets: knownTargets,
          ),
        ),
        const SizedBox(height: 14),
        FancyReveal(
          index: 6,
          child: _RuleBatchField(
            title: '追加规则',
            section: '追加规则',
            controller: _rulesAppendCtrl,
            hint: 'DOMAIN-KEYWORD,google,节点选择',
            knownTargets: knownTargets,
          ),
        ),
        const SizedBox(height: 14),
        FancyReveal(
          index: 7,
          child: _RuleBatchField(
            title: '删除原始规则',
            section: '删除规则',
            controller: _rulesRemoveCtrl,
            hint: 'MATCH,DIRECT',
            knownTargets: knownTargets,
          ),
        ),
      ],
    );
  }

  Widget _buildClashInteropCard() {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Clash Verge / Clash Party 互通',
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('clash-import-button'),
                  onPressed: _showClashImportDialog,
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('导入规则'),
                ),
                OutlinedButton.icon(
                  key: const Key('clash-export-button'),
                  onPressed: _showClashExportDialog,
                  icon: const Icon(Icons.file_upload_outlined),
                  label: const Text('导出规则'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showClashImportDialog() async {
    final inputCtrl = TextEditingController();
    var prepend = true;
    final applied = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) {
          final parsed = ClashRuleFormatter.parse(inputCtrl.text);
          final count = parsed.where((r) => !r.startsWith('#')).length;
          return AlertDialog(
            title: const Text('导入 Clash 规则'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      key: const Key('clash-import-input'),
                      controller: inputCtrl,
                      minLines: 6,
                      maxLines: 12,
                      onChanged: (_) => setLocal(() {}),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: "rules:\n  - 'DOMAIN-SUFFIX,example.com,DIRECT'\n或直接粘贴规则行",
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: true, label: Text('前置规则')),
                        ButtonSegment(value: false, label: Text('追加规则')),
                      ],
                      selected: {prepend},
                      onSelectionChanged: (v) => setLocal(() => prepend = v.first),
                    ),
                    const SizedBox(height: 8),
                    Text('识别到 $count 条规则'),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('clash-import-confirm'),
                onPressed: count == 0 ? null : () => Navigator.pop(dialogContext, true),
                child: const Text('导入'),
              ),
            ],
          );
        },
      ),
    );
    final rules = ClashRuleFormatter.parse(inputCtrl.text);
    inputCtrl.dispose();
    if (applied != true || !mounted) return;

    final controller = prepend ? _rulesPrependCtrl : _rulesAppendCtrl;
    final existing = _splitLines(controller.text);
    final existingSet = existing.toSet();
    final fresh = <String>[];
    var duplicates = 0;
    for (final rule in rules) {
      if (!rule.startsWith('#') && (existingSet.contains(rule) || fresh.contains(rule))) {
        duplicates++;
        continue;
      }
      fresh.add(rule);
    }
    final invalid = fresh
        .where((r) => !r.startsWith('#') && RuleValidator.errorFor(r) != null)
        .length;
    setState(() {
      controller.text = [...existing, ...fresh].join('\n');
    });
    final added = fresh.where((r) => !r.startsWith('#')).length;
    _snack('已导入 $added 条规则到${prepend ? '前置' : '追加'}规则'
        '${duplicates > 0 ? '，跳过重复 $duplicates 条' : ''}'
        '${invalid > 0 ? '，$invalid 条语法有误已标红' : ''}');
  }

  Future<void> _showClashExportDialog() async {
    var format = ClashRuleFormat.party;
    var scope = 'all';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) {
          final rules = <String>[
            if (scope == 'all' || scope == 'prepend') ..._splitLines(_rulesPrependCtrl.text),
            if (scope == 'all' || scope == 'append') ..._splitLines(_rulesAppendCtrl.text),
          ];
          final output = ClashRuleFormatter.format(rules, format);
          return AlertDialog(
            title: const Text('导出为 Clash 规则'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SegmentedButton<ClashRuleFormat>(
                      segments: [
                        for (final f in ClashRuleFormat.values)
                          ButtonSegment(value: f, label: Text(f.label)),
                      ],
                      selected: {format},
                      onSelectionChanged: (v) => setLocal(() => format = v.first),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'all', label: Text('全部')),
                        ButtonSegment(value: 'prepend', label: Text('前置')),
                        ButtonSegment(value: 'append', label: Text('追加')),
                      ],
                      selected: {scope},
                      onSelectionChanged: (v) => setLocal(() => scope = v.first),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        border: Border.all(color: Theme.of(context).dividerColor),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        output,
                        key: const Key('clash-export-output'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('关闭'),
              ),
              FilledButton.icon(
                key: const Key('clash-export-copy'),
                onPressed: rules.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: output));
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        _snack('已复制 ${format.label} 格式规则（${rules.where((r) => !r.startsWith('#')).length} 条）');
                      },
                icon: const Icon(Icons.copy),
                label: const Text('复制'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRoutingTemplatesCard() {
    final theme = Theme.of(context);
    final templates = _routingTemplates;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.alt_route, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '自定义分流模板',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '新建模板',
                  onPressed: () => _showRoutingTemplateDialog(),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            if (templates.isEmpty)
              Text(
                '暂无模板',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final template in templates)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(template.name),
                  subtitle: Text(
                    '${template.apps.length} 个应用 · ${template.domains.length} 个网址 → '
                    '${template.targets.join('、')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '编辑模板',
                        onPressed: () => _showRoutingTemplateDialog(template),
                        icon: const Icon(Icons.edit_outlined, size: 20),
                      ),
                      IconButton(
                        tooltip: '转为前置规则',
                        onPressed: () => _applyRoutingTemplate(template),
                        icon: const Icon(Icons.playlist_add_check, size: 20),
                      ),
                      IconButton(
                        tooltip: '删除模板',
                        onPressed: () => setState(() {
                          _routingTemplates = _routingTemplates
                              .where((item) => item.id != template.id)
                              .toList();
                        }),
                        icon: const Icon(Icons.delete_outline, size: 20),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  void _applyRoutingTemplate(RoutingTemplate template) {
    final rules = template.buildRules();
    if (rules.isEmpty) {
      _snack('模板中没有可生成的应用或网址');
      return;
    }
    final existing = _splitLines(_rulesPrependCtrl.text);
    final existingSet = existing.toSet();
    final fresh = rules.where((rule) => !existingSet.contains(rule)).toList();
    if (fresh.isEmpty) {
      _snack('模板规则已存在于前置规则中');
      return;
    }
    _rulesPrependCtrl.text = [...existing, ...fresh].join('\n');
    _snack('已应用「${template.name}」，添加 ${fresh.length} 条规则');
  }

  Future<void> _showRoutingTemplateDialog([RoutingTemplate? existing]) async {
    final targetsAsync = ref.read(ruleActionTargetsProvider);
    final targets = targetsAsync.valueOrNull ?? const ['DIRECT', 'REJECT'];
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final domainsCtrl = TextEditingController(
      text: existing?.domains.join('\n') ?? '',
    );
    final selectedApps = <String>{...?existing?.apps};
    final selectedTargets = <String>[...?existing?.targets];

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) {
          Future<void> pickApps() async {
            final picked = await showInstalledAppPicker(
              dialogContext,
              initial: selectedApps,
            );
            if (picked == null) return;
            setLocal(() {
              selectedApps
                ..clear()
                ..addAll(picked);
            });
          }

          Future<void> pickTargets() async {
            final picked = await _showTargetMultiPicker(
              dialogContext,
              targets,
              selectedTargets,
            );
            if (picked == null) return;
            setLocal(() {
              selectedTargets
                ..clear()
                ..addAll(picked);
            });
          }

          return AlertDialog(
            title: Text(existing == null ? '新建分流模板' : '编辑分流模板'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '模板名称',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '应用：已选 ${selectedApps.length} 个',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: pickApps,
                        icon: const Icon(Icons.apps, size: 18),
                        label: const Text('选择应用'),
                      ),
                    ],
                  ),
                  if (selectedApps.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final packageName in selectedApps)
                          InputChip(
                            label: Text(
                              packageName,
                              style: const TextStyle(fontSize: 11),
                            ),
                            onDeleted: () =>
                                setLocal(() => selectedApps.remove(packageName)),
                          ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: domainsCtrl,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      labelText: '网址/域名（每行一个，可批量粘贴）',
                      hintText: 'example.com\nhttps://www.example.org/path',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '目标：${selectedTargets.isEmpty ? '未选择' : selectedTargets.join('、')}',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: pickTargets,
                        icon: const Icon(Icons.alt_route, size: 18),
                        label: const Text('选择节点/代理组'),
                      ),
                    ],
                  ),
                  if (selectedTargets.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final target in selectedTargets)
                          InputChip(
                            label: Text(target, style: const TextStyle(fontSize: 11)),
                            onDeleted: () =>
                                setLocal(() => selectedTargets.remove(target)),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  if (nameCtrl.text.trim().isEmpty) return;
                  if (selectedApps.isEmpty && domainsCtrl.text.trim().isEmpty) {
                    return;
                  }
                  if (selectedTargets.isEmpty) return;
                  Navigator.pop(dialogContext, true);
                },
                child: Text(existing == null ? '保存模板' : '保存修改'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true) {
      final domains = domainsCtrl.text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      final template = RoutingTemplate(
        id: existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: nameCtrl.text.trim(),
        apps: selectedApps.toList(),
        domains: domains,
        targets: selectedTargets,
      );
      setState(() {
        if (existing == null) {
          _routingTemplates = [..._routingTemplates, template];
        } else {
          _routingTemplates = [
            for (final item in _routingTemplates)
              if (item.id == template.id) template else item,
          ];
        }
      });
    }
    nameCtrl.dispose();
    domainsCtrl.dispose();
  }

  Future<List<String>?> _showTargetMultiPicker(
    BuildContext context,
    List<String> targets,
    List<String> initial,
  ) {
    final selected = <String>{...initial};
    return showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('选择节点/代理组'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: targets.length,
              itemBuilder: (context, index) {
                final target = targets[index];
                return CheckboxListTile(
                  dense: true,
                  value: selected.contains(target),
                  onChanged: (value) => setLocal(() {
                    if (value ?? false) {
                      selected.add(target);
                    } else {
                      selected.remove(target);
                    }
                  }),
                  title: Text(target),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, selected.toList()),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTargetCheckCard() {
    final theme = Theme.of(context);
    final targets = ref.watch(ruleActionTargetsProvider).valueOrNull;
    void toggle() => setState(() => _checkRuleTargets = !_checkRuleTargets);
    return Card(
      child: InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            children: [
              Icon(Icons.fact_check_outlined, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('校验动作是否合法', style: theme.textTheme.titleSmall),
                    if (_checkRuleTargets && targets != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${targets.length} 个可选目标',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Switch(
                value: _checkRuleTargets,
                onChanged: (value) => setState(() => _checkRuleTargets = value),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _applyRuleReplace() async {
    final query = _ruleSearchCtrl.text.trim();
    if (query.isEmpty) return;
    final controllers = {
      '前置规则': _rulesPrependCtrl,
      '追加规则': _rulesAppendCtrl,
      '删除规则': _rulesRemoveCtrl,
    };
    var totalLines = 0;
    var totalOccurrences = 0;
    final results = <String, RuleReplaceResult>{};
    for (final entry in controllers.entries) {
      if (!_searchSections.contains(entry.key)) continue;
      final result = replaceRuleLines(
        entry.value.text.split('\n'),
        query,
        _ruleReplaceCtrl.text,
        caseSensitive: _ruleCaseSensitive,
      );
      results[entry.key] = result;
      totalLines += result.lineCount;
      totalOccurrences += result.occurrenceCount;
    }
    if (totalLines == 0) {
      _snack('没有可替换的规则');
      return;
    }

    if (totalLines > 1 || totalOccurrences > 1) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('批量替换规则'),
          content: Text(
            '将修改 $totalLines 行，共替换 $totalOccurrences 处。\n'
            '替换后可立即撤销。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('替换'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    final snapshot = {
      for (final entry in controllers.entries) entry.key: entry.value.text,
    };
    setState(() {
      for (final entry in results.entries) {
        if (!entry.value.changed) continue;
        controllers[entry.key]!.text = entry.value.lines.join('\n');
      }
    });
    _lastReplaceSnapshot = snapshot;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Text('已替换 $totalOccurrences 处（$totalLines 行）'),
        action: SnackBarAction(label: '撤销', onPressed: _undoRuleReplace),
      ),
    );
  }

  void _undoRuleReplace() {
    final snapshot = _lastReplaceSnapshot;
    if (snapshot == null) return;
    final controllers = {
      '前置规则': _rulesPrependCtrl,
      '追加规则': _rulesAppendCtrl,
      '删除规则': _rulesRemoveCtrl,
    };
    setState(() {
      for (final entry in snapshot.entries) {
        controllers[entry.key]?.text = entry.value;
      }
    });
    _lastReplaceSnapshot = null;
  }

  Future<void> _editSearchResult(String section, int line, String rule) async {
    final controllers = {
      '前置规则': _rulesPrependCtrl,
      '追加规则': _rulesAppendCtrl,
      '删除规则': _rulesRemoveCtrl,
    };
    final controller = controllers[section];
    if (controller == null) return;
    final lines = controller.text.split('\n');
    var index = line - 1;
    if (index < 0 || index >= lines.length || lines[index].trim() != rule) {
      index = lines.indexWhere((item) => item.trim() == rule);
    }
    if (index < 0) {
      _snack('规则位置已变化，请重新搜索');
      return;
    }
    final editCtrl = TextEditingController(text: rule);
    String? error;
    final saved = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('编辑$section'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: editCtrl,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '规则内容',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setLocal(() => error = null),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  '第 ${index + 1} 行 · 修改后会立即体现在当前覆写中',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final value = editCtrl.text.trim();
                final validation = RuleValidator.errorFor(value);
                if (validation != null) {
                  setLocal(() => error = validation);
                  return;
                }
                Navigator.pop(dialogContext, value);
              },
              child: const Text('保存修改'),
            ),
          ],
        ),
      ),
    );
    editCtrl.dispose();
    if (saved == null || !mounted) return;
    lines[index] = saved;
    setState(() {
      controller.text = lines.join('\n');
    });
    _snack('已更新第 ${index + 1} 条规则');
  }

  Widget _buildRuleSearchCard() {
    final theme = Theme.of(context);
    final controllers = {
      '前置规则': _rulesPrependCtrl,
      '追加规则': _rulesAppendCtrl,
      '删除规则': _rulesRemoveCtrl,
    };
    return ListenableBuilder(
      listenable: Listenable.merge([
        ...controllers.values,
        _ruleSearchCtrl,
        _ruleReplaceCtrl,
      ]),
      builder: (context, _) {
        final queryText = _ruleSearchCtrl.text.trim();
        final query = _ruleCaseSensitive
            ? queryText
            : queryText.toLowerCase();
        final results = <({String section, int line, String rule})>[];
        if (query.isNotEmpty) {
          for (final entry in controllers.entries) {
            if (!_searchSections.contains(entry.key)) continue;
            final lines = entry.value.text.split('\n');
            for (var index = 0; index < lines.length; index++) {
              final rule = lines[index].trim();
              if (rule.isEmpty || rule.startsWith('#')) continue;
              final haystack = _ruleCaseSensitive ? rule : rule.toLowerCase();
              if (!haystack.contains(query)) continue;
              results.add((section: entry.key, line: index + 1, rule: rule));
            }
          }
        }

        final replaceMatches = countRuleMatches(
          [
            for (final entry in controllers.entries)
              if (_searchSections.contains(entry.key))
                ...entry.value.text.split('\n'),
          ],
          queryText,
          caseSensitive: _ruleCaseSensitive,
        );

        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.search, size: 20, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      '搜索规则',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                GlassTextField(
                  controller: _ruleSearchCtrl,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '输入关键字，例如 qq.com、REJECT',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _ruleSearchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除搜索',
                            onPressed: () => setState(_ruleSearchCtrl.clear),
                            icon: const Icon(Icons.close, size: 18),
                          ),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _ruleReplaceCtrl,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '替换为（留空表示删除匹配内容）',
                    prefixIcon: Icon(Icons.find_replace, size: 20),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    FilterChip(
                      label: const Text('区分大小写'),
                      selected: _ruleCaseSensitive,
                      onSelected: (value) =>
                          setState(() => _ruleCaseSensitive = value),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('rule-replace-all'),
                      onPressed: queryText.isEmpty || replaceMatches == 0
                          ? null
                          : _applyRuleReplace,
                      icon: const Icon(Icons.done_all, size: 18),
                      label: Text(
                        replaceMatches == 0
                            ? '全部替换'
                            : '全部替换（$replaceMatches 处）',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final section in _allRuleSections)
                      FilterChip(
                        label: Text(section),
                        selected: _searchSections.contains(section),
                        onSelected: (value) => setState(() {
                          if (value) {
                            _searchSections.add(section);
                          } else {
                            _searchSections.remove(section);
                          }
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (query.isNotEmpty) ...[
                  Text(
                    '找到 ${results.length} 条规则',
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(height: 4),
                  for (final result in results.take(20))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            margin: const EdgeInsets.only(top: 1),
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              result.section,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              result.rule,
                              style: theme.textTheme.labelSmall?.copyWith(
                                
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '编辑这条规则',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            onPressed: () => _editSearchResult(
                              result.section,
                              result.line,
                              result.rule,
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                          ),
                        ],
                      ),
                    ),
                  if (results.length > 20)
                    Text(
                      '… 还有 ${results.length - 20} 条，缩小关键字范围查看更多',
                      style: theme.textTheme.labelSmall,
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
  bool get _quickSupportsNoResolve => const {
        'GEOIP',
        'IP-ASN',
        'IP-CIDR',
        'IP-CIDR6',
        'IP-SUFFIX',
        'RULE-SET',
      }.contains(_quickType);

  Widget _buildQuickFill() {
    final theme = Theme.of(context);
    final targetsAsync = ref.watch(ruleActionTargetsProvider);
    final targets = targetsAsync.valueOrNull ?? const ['DIRECT', 'REJECT'];
    final target = targets.contains(_quickTarget) ? _quickTarget! : targets.first;
    final type = _quickType;
    final addresses = _quickAddressCtrl.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final optionSuffix = _quickSupportsNoResolve && _quickNoResolve ? ',no-resolve' : '';
    final preview = type == 'MATCH'
        ? 'MATCH,$target'
        : addresses.isEmpty
            ? '$type,<${RuleValidator.payloadHints[type] ?? '内容'}>,$target$optionSuffix'
            : addresses.length == 1
                ? '$type,${addresses.first},$target$optionSuffix'
                : '将生成 ${addresses.length} 条规则（每行一条地址）';

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_fix_high_outlined, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '快速录入',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 12),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: '匹配方式',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: type,
                  isExpanded: true,
                  items: [
                    for (final item in RuleValidator.ruleTypes.toList()..sort())
                      DropdownMenuItem(value: item, child: Text(item)),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _quickType = value;
                      if (!_quickSupportsNoResolve) _quickNoResolve = false;
                    });
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
            GlassTextField(
              controller: _quickAddressCtrl,
              enabled: type != 'MATCH',
              minLines: 1,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: type == 'MATCH' ? '匹配内容（MATCH 不需要填写）' : '匹配内容',
                hintText: RuleValidator.payloadHints[type] ?? '',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '动作（策略组 / 节点）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: target,
                        isExpanded: true,
                        items: [
                          for (final item in targets)
                            DropdownMenuItem(value: item, child: Text(item)),
                        ],
                        onChanged: (value) => setState(() => _quickTarget = value),
                      ),
                    ),
                  ),
                ),
                if (_quickSupportsNoResolve) ...[
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('no-resolve'),
                    selected: _quickNoResolve,
                    onSelected: (value) => setState(() => _quickNoResolve = value),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                preview,
                style: theme.textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _addQuickRule(prepend: true),
                  icon: const Icon(Icons.playlist_add, size: 18),
                  label: const Text('添加到前置规则'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _addQuickRule(prepend: false),
                  icon: const Icon(Icons.playlist_add, size: 18),
                  label: const Text('添加到追加规则'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _addQuickRule({required bool prepend}) {
    final targets = ref.read(ruleActionTargetsProvider).valueOrNull ?? const ['DIRECT', 'REJECT'];
    final target = targets.contains(_quickTarget) ? _quickTarget! : targets.first;
    final type = _quickType;
    final addresses = _quickAddressCtrl.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final knownTargets = _checkRuleTargets
        ? ref.read(ruleActionTargetsProvider).valueOrNull?.toSet()
        : null;

    final generated = <String>[];
    if (type == 'MATCH') {
      generated.add('MATCH,$target');
    } else {
      if (addresses.isEmpty) {
        _snack('请先填写要匹配的内容');
        return;
      }
      final optionSuffix = _quickSupportsNoResolve && _quickNoResolve ? ',no-resolve' : '';
      for (final address in addresses) {
        // 允许在快速录入里直接粘贴 # 注释行。
        if (address.startsWith('#')) {
          generated.add(address);
          continue;
        }
        final line = '$type,$address,$target$optionSuffix';
        final error = RuleValidator.errorFor(line, knownTargets: knownTargets);
        if (error != null) {
          _snack('「$address」无法添加：$error');
          return;
        }
        generated.add(line);
      }
    }

    final controller = prepend ? _rulesPrependCtrl : _rulesAppendCtrl;
    final existing = controller.text.trimRight();
    controller.text = existing.isEmpty ? generated.join('\n') : '$existing\n${generated.join('\n')}';
    _quickAddressCtrl.clear();
    final added = generated.where((line) => !line.startsWith('#')).length;
    _snack('已添加 $added 条规则到${prepend ? '前置' : '追加'}规则');
  }

  Widget _buildGroupsTab() {
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        const _SectionHeader(title: '代理组覆写'),
        const SizedBox(height: 10),
        GlassTextField(
          controller: _groupsCtrl,
          minLines: 12,
          maxLines: 24,
          style: const TextStyle(fontSize: 12),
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
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        const _SectionHeader(title: 'TUN 覆写'),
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
        GlassTextField(
          controller: _tunMtuCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'MTU',
            hintText: '留空使用默认值 9000',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  Widget _buildYamlTab({
    required String title,
    String? description,
    required TextEditingController controller,
    required String template,
  }) {
    return ListView(
      padding: AppLayout.pagePadding(context, top: 16, bottom: 32),
      children: [
        _SectionHeader(title: title, description: description),
        const SizedBox(height: 10),
        GlassTextField(
          controller: controller,
          minLines: 12,
          maxLines: 24,
          style: const TextStyle(fontSize: 12),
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
            style: const TextStyle(fontSize: 11),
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
    final base = current == null
        ? const <String, dynamic>{}
        : await profileStore.readOriginalMap(current);
    return ConfigComposer.composeToYaml(base, override);
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.description});

  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (description != null) ...[
          const SizedBox(height: 4),
          Text(
            description!,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _RuleBatchField extends StatelessWidget {
  const _RuleBatchField({
    required this.title,
    required this.section,
    required this.controller,
    required this.hint,
    this.knownTargets,
  });

  final String title;
  final String section;
  final RuleEditingController controller;
  final String hint;
  final Set<String>? knownTargets;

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
            const SizedBox(height: 10),
            GlassTextField(
              controller: controller,
              minLines: 5,
              maxLines: 14,
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                hintText: hint,
                alignLabelWithHint: true,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final lines = value.text
                    .split('\n')
                    .map((line) => line.trim())
                    .where((line) => line.isNotEmpty)
                    .toList();
                if (lines.isEmpty) {
                  return Text(
                    '暂无规则',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                }
                final issues = RuleValidator.validate(section, lines, knownTargets: knownTargets);
                if (issues.isEmpty) {
                  return Row(
                    children: [
                      Icon(Icons.check_circle_outline, size: 16, color: Colors.green),
                      const SizedBox(width: 6),
                      Text(
                        '${lines.length} 条规则语法正确',
                        style: theme.textTheme.labelSmall?.copyWith(color: Colors.green),
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final issue in issues.take(3))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          '第 ${issue.line} 行：${issue.message}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    if (issues.length > 3)
                      Text(
                        '… 还有 ${issues.length - 3} 处语法错误',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
