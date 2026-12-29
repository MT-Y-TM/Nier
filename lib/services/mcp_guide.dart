/// Nier MCP 精简自描述指引（控制上下文开销）。
const String mcpServerInstructions = '''
Nier MCP（Mihomo/Clash 代理客户端控制）。
常用顺序：
- 查状态：`nier_get_status`
- 切节点：`nier_list_proxies` → (`nier_test_delay`) → `nier_select_proxy`
- 写规则/覆写：`nier_validate_rules` → `nier_list_overrides` → `nier_save_override`（默认自动热重载）
- 排障：`nier_get_status` → `nier_get_connections` / `nier_list_rules` / `nier_get_recent_logs`
注意：未获用户明确要求不要停止代理或切到 `direct`，也不要主动打开/展示 Nier 窗口（保持后台/隐藏可减少内存占用）；细节调用 `nier_help(topic)`。
''';

const Map<String, String> mcpHelpTopics = {
  'quickstart': '''
常用操作：
1. 状态/模式：`nier_get_status` / `nier_set_mode(direct|rule|global)` / `nier_set_running(bool)`
2. 选节点：`nier_list_proxies(group?)` → `nier_test_delay(group?|node?)`（有效延迟 `0 < delay < 65535`）→ `nier_select_proxy(group, node)`
3. 换订阅：`nier_list_profiles` → `nier_switch_profile(profile_id)`
4. 查规则/连接/日志：`nier_list_rules(search?)`、`nier_get_connections(search?)`（返回 `process` / `process_path`，可用包名或 exe 名筛选）、`nier_get_recent_logs(level?, limit?)`
''',
  'overrides': '''
覆写 YAML 协议（`nier_save_override`）：
```yaml
rules:
  prepend:
    - DOMAIN-SUFFIX,example.com,DIRECT
    - DOMAIN-KEYWORD,github,ProxyGroup
    - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  append: []
  remove: []
routing-templates:
  - id: tpl-1
    name: 自定义分流模板名
    apps: [com.example.app]      # 完整路径自动生成 PROCESS-PATH，纯名称/包名生成 PROCESS-NAME
    domains: [example.com]       # 可填域名或 URL，生成 DOMAIN-SUFFIX
    targets: [DIRECT]            # 1个直接指向；多个自动生成 url-test 切换组
dns: {}
tun: {}
general: {}
proxy-groups: []
proxy-groups-remove: []
custom: {}
```
规则格式：`TYPE,PAYLOAD,TARGET[,no-resolve]`
常用类型：`DOMAIN` / `DOMAIN-SUFFIX` / `DOMAIN-KEYWORD` / `DOMAIN-WILDCARD` / `DOMAIN-REGEX` / `GEOSITE` / `GEOIP` / `IP-CIDR` / `IP-CIDR6` / `DST-PORT` / `PROCESS-NAME` / `NETWORK` / `RULE-SET` / `AND` / `OR` / `NOT` / `MATCH`
目标 `TARGET`：`DIRECT`、`REJECT`、`PASS` 或 `nier_list_proxies` 返回的分组名。
保存前先用 `nier_validate_rules(rules, check_actions=true)` 校验；覆写需设 `global: true` 或指定 `profile_ids`（来自 `nier_list_profiles`）挂载到订阅才会生效，`apply=true` 会在运行中自动热重载。
''',
  'troubleshooting': '''
排障顺序：
1. `nier_get_status` 确认运行与模式。
2. `nier_test_delay` 确认节点非超时（65535=超时，0=未测速）。
3. `nier_get_connections(search="<域名>")` 查看命中的规则与代理链。
4. `nier_list_rules(search="<关键词>")` 核对当前生效规则。
5. `nier_get_recent_logs(level="warning", limit=40)` 查错误日志。
6. 调整规则用 `nier_save_override`，必要时 `nier_close_connections` 清旧连接。
''',
  'tools': '''
工具列表：
- 状态：`nier_help` `nier_get_status` `nier_set_running` `nier_set_mode`
- 订阅：`nier_list_profiles` `nier_switch_profile`
- 代理：`nier_list_proxies` `nier_select_proxy` `nier_test_delay`
- 规则/覆写：`nier_list_rules` `nier_validate_rules` `nier_list_overrides` `nier_save_override` `nier_delete_override`
- 调试：`nier_get_connections` `nier_close_connections` `nier_get_recent_logs`
''',
};

String buildMcpHelpText(String? topic) {
  final key = (topic ?? 'overview').trim().toLowerCase();
  if (key.isEmpty || key == 'overview') {
    return '${mcpServerInstructions.trim()}\n\n可用 topic：overview / quickstart / overrides / troubleshooting / tools';
  }
  return (mcpHelpTopics[key] ??
          '未知 topic "$topic"。可用：overview / quickstart / overrides / troubleshooting / tools\n\n${mcpHelpTopics['tools']!.trim()}')
      .trim();
}
