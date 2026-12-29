import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/effective_node.dart';
import '../core/models.dart';
import '../features/overrides/override_providers.dart';
import '../features/proxies/proxies_providers.dart';
import '../providers.dart';
import 'app_performance_settings.dart';
import 'config_composer.dart';
import 'health_check_controller.dart';
import 'health_check_settings.dart';
import 'mcp_guide.dart';
import 'mcp_log_store.dart';
import 'mcp_server.dart';
import 'mcp_settings.dart';
import 'override_store.dart';
import 'profile_store.dart';
import 'proxy_selection_store.dart';
import 'routing_templates.dart';
import 'rule_validator.dart';

/// 内置 MCP 服务运行状态。
class McpRuntimeState {
  const McpRuntimeState({
    this.running = false,
    this.boundAddress,
    this.boundPort,
    this.error,
  });

  final bool running;
  final String? boundAddress;
  final int? boundPort;
  final String? error;
}

final mcpServiceProvider =
    StateNotifierProvider<McpServiceController, McpRuntimeState>((ref) {
      final controller = McpServiceController(ref);
      ref.listen<McpSettings>(mcpSettingsProvider, (previous, next) {
        unawaited(controller.syncWithSettings(previous, next));
      });
      ref.listen<bool>(appBackgroundedProvider, (previous, next) {
        if (previous == true && !next) {
          controller.flushDirtyUi();
        }
      });
      unawaited(controller.syncWithSettings(null, ref.read(mcpSettingsProvider)));
      return controller;
    });

class McpServiceController extends StateNotifier<McpRuntimeState> {
  McpServiceController(this._ref) : super(const McpRuntimeState()) {
    _server = NierMcpServer(
      onCallTool: _handleToolCall,
      onAuditLog: _recordAuditLog,
    );
  }

  void _recordAuditLog(McpCallLogEntry entry) {
    final maxMb = _ref.read(mcpSettingsProvider).safeMaxLogMb;
    unawaited(
      McpLogStore.instance().then((store) => store.append(entry, maxMb: maxMb)),
    );
  }

  final Ref _ref;
  late final NierMcpServer _server;
  String? _version;

  bool _dirtyOverrides = false;
  bool _dirtyProfiles = false;
  bool _dirtyTargets = false;
  bool _dirtyRules = false;
  bool _dirtyProxies = false;
  bool _dirtyConnections = false;

  void _markUiDirty({
    bool overrides = false,
    bool profiles = false,
    bool targets = false,
    bool rules = false,
    bool proxies = false,
    bool connections = false,
  }) {
    if (overrides) _dirtyOverrides = true;
    if (profiles) _dirtyProfiles = true;
    if (targets) _dirtyTargets = true;
    if (rules) _dirtyRules = true;
    if (proxies) _dirtyProxies = true;
    if (connections) _dirtyConnections = true;
    // UI 可见时立即刷新；后台/最小化时仅记录脏标记，恢复前台后自动补刷。
    if (!_ref.read(appBackgroundedProvider)) {
      flushDirtyUi();
    }
  }

  /// 将后台期间积累的脏状态一次性同步到界面 Provider。
  void flushDirtyUi() {
    if (_dirtyOverrides) {
      _dirtyOverrides = false;
      _ref.invalidate(overrideModulesProvider);
    }
    if (_dirtyProfiles) {
      _dirtyProfiles = false;
      _ref.invalidate(profilesProvider);
    }
    if (_dirtyTargets) {
      _dirtyTargets = false;
      _ref.invalidate(ruleActionTargetsProvider);
    }
    if (_dirtyRules) {
      _dirtyRules = false;
      _ref.invalidate(rulesProvider);
    }
    if (_dirtyProxies) {
      _dirtyProxies = false;
      _ref.invalidate(proxiesProvider);
      _ref.read(proxiesRefreshTickProvider.notifier).state++;
    }
    if (_dirtyConnections) {
      _dirtyConnections = false;
      _ref.invalidate(connectionsProvider);
    }
  }

  Future<void> syncWithSettings(McpSettings? previous, McpSettings next) async {
    if (!next.enabled) {
      await _server.stop();
      if (!mounted) return;
      state = const McpRuntimeState(running: false);
      return;
    }

    // 仅 Token 变化时无需重启监听端口。
    final sameBind =
        _server.isRunning &&
        previous != null &&
        previous.enabled &&
        previous.host == next.host &&
        previous.safePort == next.safePort;
    if (sameBind) {
      _server.updateToken(next.token);
      return;
    }

    try {
      _version ??= await _readVersion();
      _server.updateVersion(_version!);
      await _server.start(
        host: next.host,
        port: next.safePort,
        token: next.token,
      );
      if (!mounted) return;
      state = McpRuntimeState(
        running: true,
        boundAddress: _server.boundAddress,
        boundPort: _server.boundPort,
      );
      debugPrint('[MCP] 已启动 http://${next.host}:${next.safePort}/mcp');
    } catch (error) {
      if (!mounted) return;
      state = McpRuntimeState(
        running: false,
        error: '启动失败：$error',
      );
      debugPrint('[MCP] 启动失败: $error');
    }
  }

  Future<String> _readVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return '';
    }
  }

  Future<McpToolResult> _handleToolCall(
    String name,
    Map<String, dynamic> args,
  ) async {
    try {
      switch (name) {
        case 'nier_help':
          final topic = args['topic'] as String?;
          return McpToolResult.ok(buildMcpHelpText(topic));
        case 'nier_get_status':
          return await _getStatus();
        case 'nier_set_running':
          return await _setRunning(args);
        case 'nier_set_mode':
          return await _setMode(args);
        case 'nier_list_profiles':
          return await _listProfiles();
        case 'nier_switch_profile':
          return await _switchProfile(args);
        case 'nier_list_proxies':
          return await _listProxies(args);
        case 'nier_select_proxy':
          return await _selectProxy(args);
        case 'nier_test_delay':
          return await _testDelay(args);
        case 'nier_get_connections':
          return await _getConnections(args);
        case 'nier_close_connections':
          return await _closeConnections(args);
        case 'nier_get_recent_logs':
          return _getRecentLogs(args);
        case 'nier_list_rules':
          return await _listRules(args);
        case 'nier_validate_rules':
          return await _validateRules(args);
        case 'nier_list_overrides':
          return await _listOverrides(args);
        case 'nier_save_override':
          return await _saveOverride(args);
        case 'nier_delete_override':
          return await _deleteOverride(args);
        default:
          return McpToolResult.error('未知工具: $name。可调用 nier_help 查看可用工具列表。');
      }
    } catch (error) {
      return McpToolResult.error('执行 $name 失败: $error');
    }
  }

  Future<McpToolResult> _getStatus() async {
    final coreState = _ref.read(coreControllerProvider);
    final isRunning = coreState.status.state == CoreState.running;
    EffectiveNode? effective = _ref.read(effectiveNodeProvider);
    if (isRunning && effective == null) {
      try {
        final bridge = _ref.read(bridgeProvider);
        final results = await Future.wait([
          bridge.queryProxies(),
          bridge.queryRules(),
        ]);
        effective = resolveEffectiveNode(
          groups: results[0] as List<ProxyGroup>,
          rules: results[1] as List<ProxyRule>,
          mode: coreState.status.mode,
        );
      } catch (_) {
        // 忽略即时解析失败，保留 null
      }
    }
    final currentId = _ref.read(currentProfileIdProvider);
    Profile? currentProfile;
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    for (final p in profiles) {
      if (p.id == currentId) {
        currentProfile = p;
        break;
      }
    }
    return McpToolResult.ok({
      'running': coreState.status.state == CoreState.running,
      'state': coreState.status.state.name,
      'mode': coreState.status.mode.wire,
      'core_version': coreState.status.coreVersion,
      'error': coreState.status.error,
      'current_profile': currentProfile == null
          ? null
          : {
              'id': currentProfile.id,
              'name': currentProfile.name,
            },
      'effective_node': effective == null
          ? null
          : {
              'group': effective.targetGroup,
              'node': effective.leaf,
              'chain': effective.chainText,
              'delay': effective.delay,
            },
      'traffic': {
        'up_speed': coreState.traffic.upSpeed,
        'down_speed': coreState.traffic.downSpeed,
        'up_total': coreState.traffic.upTotalText,
        'down_total': coreState.traffic.downTotalText,
        'up_bps': coreState.traffic.up,
        'down_bps': coreState.traffic.down,
        'up_total_bytes': coreState.traffic.upTotal,
        'down_total_bytes': coreState.traffic.downTotal,
      },
    });
  }

  Future<McpToolResult> _setRunning(Map<String, dynamic> args) async {
    final running = args['running'];
    if (running is! bool) {
      return const McpToolResult.error('参数 running 必须是 boolean');
    }
    final controller = _ref.read(coreControllerProvider.notifier);
    if (!running) {
      await controller.disconnect();
      return const McpToolResult.ok({'ok': true, 'running': false});
    }

    final store = await ProfileStore.instance();
    final profiles = await store.list();
    if (profiles.isEmpty) {
      return const McpToolResult.error('当前没有任何订阅配置，请先在 Nier 中导入订阅。');
    }
    final targetId = (args['profile_id'] as String?)?.trim() ??
        _ref.read(currentProfileIdProvider);
    Profile? target;
    if (targetId != null && targetId.isNotEmpty) {
      for (final p in profiles) {
        if (p.id == targetId) {
          target = p;
          break;
        }
      }
    }
    target ??= profiles.first;
    await _ref.read(currentProfileIdProvider.notifier).select(target.id);
    final ok = await controller.connect(target);
    if (!ok) {
      return McpToolResult.error(
        _ref.read(coreControllerProvider).message ?? '启动代理失败',
      );
    }
    return McpToolResult.ok({
      'ok': true,
      'running': true,
      'profile_id': target.id,
      'profile_name': target.name,
    });
  }

  Future<McpToolResult> _setMode(Map<String, dynamic> args) async {
    final raw = (args['mode'] as String?)?.trim().toLowerCase();
    if (raw != 'direct' && raw != 'rule' && raw != 'global') {
      return const McpToolResult.error('参数 mode 必须是 direct、rule 或 global');
    }
    final mode = ProxyMode.parse(raw);
    final ok = await _ref.read(coreControllerProvider.notifier).setMode(mode);
    if (!ok) {
      return McpToolResult.error(
        _ref.read(coreControllerProvider).message ?? '切换模式失败',
      );
    }
    return McpToolResult.ok({'ok': true, 'mode': mode.wire});
  }

  Future<McpToolResult> _listProfiles() async {
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    final currentId = _ref.read(currentProfileIdProvider);
    return McpToolResult.ok({
      'current_profile_id': currentId,
      'profiles': [
        for (final p in profiles)
          {
            'id': p.id,
            'name': p.name,
            'type': p.type,
            'is_current': p.id == currentId,
            'updated_at': p.updatedAt.toIso8601String(),
            if (p.userInfo != null)
              'quota': {
                'used_bytes': p.userInfo!.used,
                'total_bytes': p.userInfo!.total,
                'remaining_bytes': p.userInfo!.remaining,
                'expire': p.userInfo!.expireDate?.toIso8601String(),
              },
          },
      ],
    });
  }

  Future<McpToolResult> _switchProfile(Map<String, dynamic> args) async {
    final id = (args['profile_id'] as String?)?.trim() ?? '';
    if (id.isEmpty) {
      return const McpToolResult.error('缺少必填参数 profile_id');
    }
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    Profile? target;
    for (final p in profiles) {
      if (p.id == id) {
        target = p;
        break;
      }
    }
    if (target == null) {
      return McpToolResult.error('未找到订阅 ID: $id');
    }
    await _ref.read(currentProfileIdProvider.notifier).select(target.id);
    _markUiDirty(profiles: true);

    final status = await _ref.read(bridgeProvider).status();
    var reloaded = false;
    if (status.state == CoreState.running) {
      final ok = await _ref
          .read(coreControllerProvider.notifier)
          .reloadConfig(target);
      if (!ok) {
        return McpToolResult.error(
          _ref.read(coreControllerProvider).message ?? '热重载新订阅失败',
        );
      }
      _markUiDirty(rules: true, proxies: true, connections: true, targets: true);
      reloaded = true;
    }
    return McpToolResult.ok({
      'ok': true,
      'profile_id': target.id,
      'profile_name': target.name,
      'reloaded': reloaded,
    });
  }

  Future<McpToolResult> _listProxies(Map<String, dynamic> args) async {
    final filterGroup = (args['group'] as String?)?.trim();
    final groups = await _ref.read(bridgeProvider).queryProxies();
    final filtered = filterGroup == null || filterGroup.isEmpty
        ? groups
        : groups.where((g) => g.name == filterGroup).toList();
    return McpToolResult.ok({
      'groups': [
        for (final g in filtered)
          {
            'name': g.name,
            'type': g.type,
            'now': g.now,
            'nodes': [
              for (final n in g.proxies)
                {
                  'name': n.name,
                  'type': n.type,
                  'delay': n.delay,
                },
            ],
          },
      ],
    });
  }

  Future<McpToolResult> _selectProxy(Map<String, dynamic> args) async {
    final group = (args['group'] as String?)?.trim() ?? '';
    final node = (args['node'] as String?)?.trim() ?? '';
    if (group.isEmpty || node.isEmpty) {
      return const McpToolResult.error('参数 group 与 node 均为必填');
    }
    final ok = await _ref.read(bridgeProvider).selectProxy(group, node);
    if (!ok) {
      return McpToolResult.error('切换节点失败，请确认分组「$group」与节点「$node」存在。');
    }
    final profileId = _ref.read(currentProfileIdProvider);
    if (profileId != null && profileId.isNotEmpty) {
      final store = await ProxySelectionStore.instance();
      await store.save(profileId, group, node);
    }
    _markUiDirty(proxies: true);
    return McpToolResult.ok({'ok': true, 'group': group, 'node': node});
  }

  Future<McpToolResult> _testDelay(Map<String, dynamic> args) async {
    final node = (args['node'] as String?)?.trim() ?? '';
    final group = (args['group'] as String?)?.trim() ?? '';
    if (node.isNotEmpty) {
      final delay = await _ref.read(bridgeProvider).testNodeDelay(node);
      _markUiDirty(proxies: true);
      return McpToolResult.ok({
        'node': node,
        'delay': delay,
        'timeout': delay == 65535,
      });
    }

    final List<ProxyGroup>? groups;
    if (group.isNotEmpty) {
      groups = await _ref.read(bridgeProvider).healthCheck(
            group: group,
            concurrency: await healthCheckConcurrencyFromPrefs(),
          );
    } else {
      groups = await _ref
          .read(healthCheckControllerProvider.notifier)
          .run(showProgress: false);
    }
    if (groups == null) {
      return const McpToolResult.error('当前已有测速任务正在进行或代理未运行');
    }
    _markUiDirty(proxies: true);
    final list = group.isEmpty
        ? groups
        : groups.where((g) => g.name == group).toList();
    return McpToolResult.ok({
      'groups': [
        for (final g in list)
          {
            'name': g.name,
            'now': g.now,
            'nodes': [
              for (final n in g.proxies)
                {'name': n.name, 'delay': n.delay},
            ],
          },
      ],
    });
  }

  Future<McpToolResult> _getConnections(Map<String, dynamic> args) async {
    final search = (args['search'] as String?)?.trim() ?? '';
    final limit = ((args['limit'] as num?)?.toInt() ?? 50).clamp(1, 200);
    final snapshot = await _ref.read(bridgeProvider).queryConnections();
    final filtered = search.isEmpty
        ? snapshot.connections
        : snapshot.connections.where((c) => c.matchesSearch(search)).toList();
    final items = filtered.take(limit).toList();
    return McpToolResult.ok({
      'total_count': filtered.length,
      'upload_total_bytes': snapshot.uploadTotal,
      'download_total_bytes': snapshot.downloadTotal,
      'connections': [
        for (final c in items)
          {
            'id': c.id,
            'network': c.network,
            'type': c.type,
            'host': c.host,
            'destination': c.destination,
            'source': c.source,
            'chains': c.chains,
            'rule': c.rule,
            'rule_payload': c.rulePayload,
            'process': c.process,
            'process_path': c.processPath,
            'upload': c.upload,
            'download': c.download,
          },
      ],
    });
  }

  Future<McpToolResult> _closeConnections(Map<String, dynamic> args) async {
    final id = (args['id'] as String?)?.trim() ?? '';
    final bridge = _ref.read(bridgeProvider);
    if (id.isNotEmpty) {
      final ok = await bridge.closeConnection(id);
      _markUiDirty(connections: true);
      return McpToolResult.ok({'ok': ok, 'closed_id': id});
    }
    await bridge.closeAllConnections();
    _markUiDirty(connections: true);
    return const McpToolResult.ok({'ok': true, 'closed_all': true});
  }

  McpToolResult _getRecentLogs(Map<String, dynamic> args) {
    final limit = ((args['limit'] as num?)?.toInt() ?? 50).clamp(1, 200);
    final levelFilter = ((args['level'] as String?) ?? 'all').toLowerCase();
    final logs = _ref.read(coreControllerProvider).logs;

    int rank(String level) {
      switch (level.toLowerCase()) {
        case 'debug':
          return 1;
        case 'info':
          return 2;
        case 'warning':
        case 'warn':
          return 3;
        case 'error':
          return 4;
        default:
          return 0;
      }
    }

    final minRank = levelFilter == 'all' ? 0 : rank(levelFilter);
    final filtered = minRank == 0
        ? logs
        : logs.where((e) => rank(e.level) >= minRank).toList();
    final slice = filtered.length <= limit
        ? filtered
        : filtered.sublist(filtered.length - limit);

    return McpToolResult.ok({
      'count': slice.length,
      'logs': [
        for (final entry in slice)
          {
            'time': entry.time.toIso8601String(),
            'level': entry.level,
            'message': entry.message,
          },
      ],
    });
  }

  Future<McpToolResult> _listRules(Map<String, dynamic> args) async {
    final search = (args['search'] as String?)?.trim().toLowerCase() ?? '';
    final limit = ((args['limit'] as num?)?.toInt() ?? 100).clamp(1, 500);
    final rules = await _ref.read(bridgeProvider).queryRules();
    final filtered = search.isEmpty
        ? rules
        : rules
              .where(
                (r) =>
                    r.type.toLowerCase().contains(search) ||
                    r.payload.toLowerCase().contains(search) ||
                    r.adapter.toLowerCase().contains(search),
              )
              .toList();
    final slice = filtered.take(limit).toList();
    return McpToolResult.ok({
      'total_count': filtered.length,
      'rules': [
        for (final r in slice)
          {'type': r.type, 'payload': r.payload, 'adapter': r.adapter},
      ],
    });
  }

  Future<McpToolResult> _validateRules(Map<String, dynamic> args) async {
    final raw = args['rules'];
    if (raw is! List) {
      return const McpToolResult.error('参数 rules 必须是字符串数组');
    }
    final rules = raw.map((e) => e.toString()).toList();
    final checkActions = args['check_actions'] == true;
    Set<String>? knownTargets;
    if (checkActions) {
      final groups = await _ref.read(bridgeProvider).queryProxies();
      knownTargets = {
        'DIRECT',
        'REJECT',
        'REJECT-DROP',
        'PASS',
        'COMPATIBLE',
        for (final g in groups) g.name,
      };
    }
    final issues = RuleValidator.validate(
      'rules',
      rules,
      knownTargets: knownTargets,
    );
    return McpToolResult.ok({
      'valid': issues.isEmpty,
      'issue_count': issues.length,
      'issues': [
        for (final i in issues)
          {
            'line': i.line,
            'rule': i.rule,
            'message': i.message,
          },
      ],
    });
  }

  Future<McpToolResult> _listOverrides(Map<String, dynamic> args) async {
    final targetId = (args['id'] as String?)?.trim() ?? '';
    final includeContent =
        args['include_content'] == true || targetId.isNotEmpty;
    final overrideStore = await OverrideStore.instance();
    final profileStore = await ProfileStore.instance();
    final profiles = await profileStore.list();

    final modules = targetId.isEmpty
        ? overrideStore.modules
        : overrideStore.modules.where((m) => m.id == targetId).toList();

    return McpToolResult.ok({
      'overrides': [
        for (final m in modules)
          () {
            final mounted = [
              for (final p in profiles)
                if (p.overrideIds.contains(m.id)) p,
            ];
            return {
              'id': m.id,
              'name': m.name,
              'enabled': m.enabled,
              'global': m.global,
              'profile_ids': [for (final p in mounted) p.id],
              'profile_names': [for (final p in mounted) p.name],
              'updated_at': m.updatedAt.toIso8601String(),
              if (includeContent) 'content': m.content,
            };
          }(),
      ],
    });
  }

  Future<McpToolResult> _saveOverride(Map<String, dynamic> args) async {
    final content = args['content'];
    if (content is! String) {
      return const McpToolResult.error('参数 content 必须是 YAML 字符串');
    }

    // 保存前校验覆写 YAML 结构与规则语法。
    final OverrideConfig parsed;
    try {
      parsed = OverrideConfig.fromYaml(content);
    } catch (error) {
      return McpToolResult.error('覆写 YAML 校验失败: $error');
    }
    final ruleIssues = [
      ...RuleValidator.validate('rules.prepend', parsed.rulesPrepend),
      ...RuleValidator.validate('rules.append', parsed.rulesAppend),
    ];
    if (ruleIssues.isNotEmpty) {
      return McpToolResult.error({
        'message': '规则语法校验失败',
        'issues': [
          for (final i in ruleIssues)
            {
              'section': i.section,
              'line': i.line,
              'rule': i.rule,
              'message': i.message,
            },
        ],
      });
    }

    final store = await OverrideStore.instance();
    final id = (args['id'] as String?)?.trim() ?? '';
    final name = (args['name'] as String?)?.trim();
    final enabled = args['enabled'] is bool ? args['enabled'] as bool : null;
    final global = args['global'] is bool ? args['global'] as bool : null;
    final hasProfileIds = args.containsKey('profile_ids');
    final profileIds = args['profile_ids'] is List
        ? (args['profile_ids'] as List).map((e) => e.toString()).toList()
        : null;
    final apply = args['apply'] is bool ? args['apply'] as bool : true;

    var module = id.isEmpty ? null : store.byId(id);
    if (id.isNotEmpty && module == null) {
      return McpToolResult.error('未找到覆写模块 ID: $id');
    }
    if (module == null) {
      module = await store.add(name: name, content: content);
      if (enabled != null || global != null) {
        module = module.copyWith(enabled: enabled, global: global);
        await store.update(module);
      }
    } else {
      module = module.copyWith(
        name: name?.isNotEmpty == true ? name : null,
        content: content,
        enabled: enabled,
        global: global,
      );
      await store.update(module);
    }

    if (hasProfileIds && profileIds != null) {
      await store.setMounts(
        module: module,
        global: global ?? module.global,
        profileIds: profileIds,
      );
    }

    final templateResult = composeTemplatesSafe(parsed.routingTemplates);
    final generatedGroups = [
      for (final g in templateResult.proxyGroups)
        if (g['name'] is String) g['name'] as String,
    ];

    final reloadError = apply ? await _reloadIfRunning() : null;
    _markUiDirty(
      overrides: true,
      profiles: hasProfileIds,
      targets: true,
      rules: apply,
      proxies: apply,
      connections: apply,
    );

    final profileStore = await ProfileStore.instance();
    final mountedProfiles = [
      for (final p in await profileStore.list())
        if (p.overrideIds.contains(module.id)) p,
    ];

    if (reloadError != null) {
      return McpToolResult.error({
        'saved': true,
        'id': module.id,
        'name': module.name,
        'profile_ids': [for (final p in mountedProfiles) p.id],
        'profile_names': [for (final p in mountedProfiles) p.name],
        'generated_groups': generatedGroups,
        if (templateResult.warnings.isNotEmpty)
          'template_warnings': templateResult.warnings,
        'reloaded': false,
        'error': reloadError,
      });
    }
    return McpToolResult.ok({
      'ok': true,
      'id': module.id,
      'name': module.name,
      'enabled': module.enabled,
      'global': module.global,
      'profile_ids': [for (final p in mountedProfiles) p.id],
      'profile_names': [for (final p in mountedProfiles) p.name],
      'generated_groups': generatedGroups,
      if (templateResult.warnings.isNotEmpty)
        'template_warnings': templateResult.warnings,
      'reloaded': apply,
    });
  }

  Future<McpToolResult> _deleteOverride(Map<String, dynamic> args) async {
    final id = (args['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) {
      return const McpToolResult.error('缺少必填参数 id');
    }
    final store = await OverrideStore.instance();
    if (store.byId(id) == null) {
      return McpToolResult.error('未找到覆写模块 ID: $id');
    }
    await store.remove(id);
    final apply = args['apply'] is bool ? args['apply'] as bool : true;
    final reloadError = apply ? await _reloadIfRunning() : null;
    _markUiDirty(
      overrides: true,
      profiles: true,
      targets: true,
      rules: apply,
      proxies: apply,
      connections: apply,
    );
    if (reloadError != null) {
      return McpToolResult.error({
        'deleted': true,
        'id': id,
        'reloaded': false,
        'error': reloadError,
      });
    }
    return McpToolResult.ok({'ok': true, 'id': id, 'reloaded': apply});
  }

  Future<String?> _reloadIfRunning() async {
    final status = await _ref.read(bridgeProvider).status();
    if (status.state != CoreState.running) return null;
    var currentId = _ref.read(currentProfileIdProvider);
    final profileStore = await ProfileStore.instance();
    final profiles = await profileStore.list();
    if (profiles.isEmpty) return null;
    currentId ??= profiles.first.id;
    Profile? current;
    for (final p in profiles) {
      if (p.id == currentId) {
        current = p;
        break;
      }
    }
    if (current == null) return null;
    final ok = await _ref
        .read(coreControllerProvider.notifier)
        .reloadConfig(current);
    if (!ok) {
      return _ref.read(coreControllerProvider).message ?? '热重载失败';
    }
    return null;
  }

  @override
  void dispose() {
    unawaited(_server.stop());
    super.dispose();
  }
}
