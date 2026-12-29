import 'dart:convert';

/// 内核运行状态。
enum CoreState {
  stopped,
  starting,
  running,
  stopping,
  error;

  static CoreState parse(String? value) {
    switch (value) {
      case 'starting':
        return CoreState.starting;
      case 'running':
        return CoreState.running;
      case 'stopping':
        return CoreState.stopping;
      case 'error':
        return CoreState.error;
      default:
        return CoreState.stopped;
    }
  }

  bool get isBusy => this == CoreState.starting || this == CoreState.stopping;
  bool get isActive => this == CoreState.running || this == CoreState.starting;
}

/// 代理工作模式，与 mihomo 的 mode 字段一致。
enum ProxyMode {
  direct,
  rule,
  global;

  String get wire => name;

  String get label {
    switch (this) {
      case ProxyMode.direct:
        return '直连';
      case ProxyMode.rule:
        return '规则';
      case ProxyMode.global:
        return '全局';
    }
  }

  String get description {
    switch (this) {
      case ProxyMode.direct:
        return '所有流量直接连接目标地址';
      case ProxyMode.rule:
        return '根据配置规则决定流量走向';
      case ProxyMode.global:
        return '所有流量通过当前选中的节点';
    }
  }

  static ProxyMode parse(String? value) {
    switch (value?.toLowerCase()) {
      case 'direct':
        return ProxyMode.direct;
      case 'global':
        return ProxyMode.global;
      default:
        return ProxyMode.rule;
    }
  }
}

/// 内核 + 连接状态快照。
class CoreStatus {
  final CoreState state;
  final ProxyMode mode;
  final String? error;
  final DateTime? startTime;
  final String coreVersion;
  final bool coreAvailable;

  const CoreStatus({
    this.state = CoreState.stopped,
    this.mode = ProxyMode.rule,
    this.error,
    this.startTime,
    this.coreVersion = '',
    this.coreAvailable = false,
  });

  factory CoreStatus.fromMap(Map<String, dynamic> map) {
    final startMillis = (map['startTime'] as num?)?.toInt() ?? 0;
    return CoreStatus(
      state: CoreState.parse(map['state'] as String?),
      mode: ProxyMode.parse(map['mode'] as String?),
      error: map['error'] as String?,
      startTime: startMillis > 0 ? DateTime.fromMillisecondsSinceEpoch(startMillis) : null,
      coreVersion: map['coreVersion'] as String? ?? '',
      coreAvailable: map['coreAvailable'] as bool? ?? false,
    );
  }

  CoreStatus copyWith({
    CoreState? state,
    ProxyMode? mode,
    String? error,
    DateTime? startTime,
    String? coreVersion,
    bool? coreAvailable,
  }) {
    return CoreStatus(
      state: state ?? this.state,
      mode: mode ?? this.mode,
      error: error,
      startTime: startTime ?? this.startTime,
      coreVersion: coreVersion ?? this.coreVersion,
      coreAvailable: coreAvailable ?? this.coreAvailable,
    );
  }
}

/// 实时流量。
class TrafficInfo {
  final int up;
  final int down;
  final int upTotal;
  final int downTotal;

  const TrafficInfo({this.up = 0, this.down = 0, this.upTotal = 0, this.downTotal = 0});

  factory TrafficInfo.fromMap(Map<String, dynamic> map) {
    return TrafficInfo(
      up: (map['up'] as num?)?.toInt() ?? 0,
      down: (map['down'] as num?)?.toInt() ?? 0,
      upTotal: (map['upTotal'] as num?)?.toInt() ?? 0,
      downTotal: (map['downTotal'] as num?)?.toInt() ?? 0,
    );
  }

  static String formatBytes(int bytes, {int decimals = 1}) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = -1;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(decimals)} ${units[unit]}';
  }

  String get upSpeed => '${formatBytes(up)}/s';
  String get downSpeed => '${formatBytes(down)}/s';
  String get upTotalText => formatBytes(upTotal);
  String get downTotalText => formatBytes(downTotal);
}

/// 代理节点。
class ProxyNode {
  final String name;
  final String type;
  final int delay;
  final bool alive;
  final bool isGroup;

  const ProxyNode({
    required this.name,
    required this.type,
    this.delay = 0,
    this.alive = true,
    this.isGroup = false,
  });

  factory ProxyNode.fromMap(Map<String, dynamic> map) {
    return ProxyNode(
      name: map['name'] as String? ?? '',
      type: map['type'] as String? ?? '',
      delay: (map['delay'] as num?)?.toInt() ?? 0,
      alive: map['alive'] as bool? ?? true,
      isGroup: map['isGroup'] as bool? ?? false,
    );
  }
}

/// 代理组（Selector / URLTest / Fallback / LoadBalance 等）。
class ProxyGroup {
  final String name;
  final String type;
  final String now;
  final String icon;
  final bool hidden;

  /// 订阅中 proxy-groups 的原始顺序；-1 表示未知（例如 GLOBAL）。
  final int order;
  final List<ProxyNode> proxies;

  const ProxyGroup({
    required this.name,
    required this.type,
    this.now = '',
    this.icon = '',
    this.hidden = false,
    this.order = -1,
    this.proxies = const [],
  });

  factory ProxyGroup.fromMap(Map<String, dynamic> map) {
    final rawProxies = (map['proxies'] as List?) ?? const [];
    return ProxyGroup(
      name: map['name'] as String? ?? '',
      type: map['type'] as String? ?? '',
      now: map['now'] as String? ?? '',
      icon: map['icon'] as String? ?? '',
      hidden: map['hidden'] as bool? ?? false,
      order: (map['order'] as num?)?.toInt() ?? -1,
      proxies: rawProxies
          .whereType<Map>()
          .map((e) => ProxyNode.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  static List<ProxyGroup> parseList(String? json) {
    if (json == null || json.isEmpty) return const [];
    final decoded = jsonDecode(json);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((e) => ProxyGroup.fromMap(Map<String, dynamic>.from(e)))
        .toList();
  }
}

/// 单条活动连接。
class ConnectionInfo {
  final String id;
  final String network;
  final String type;
  final String host;
  final String destination;
  final String source;
  final String chains;
  final String rule;
  final String rulePayload;
  final String process;
  final String processPath;
  final int upload;
  final int download;
  final DateTime? start;

  const ConnectionInfo({
    required this.id,
    this.network = '',
    this.type = '',
    this.host = '',
    this.destination = '',
    this.source = '',
    this.chains = '',
    this.rule = '',
    this.rulePayload = '',
    this.process = '',
    this.processPath = '',
    this.upload = 0,
    this.download = 0,
    this.start,
  });

  factory ConnectionInfo.fromMap(Map<String, dynamic> map) {
    final metadata = (map['metadata'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final chainsRaw = (map['chains'] as List?) ?? const [];
    final startRaw = map['start'] as String?;
    return ConnectionInfo(
      id: map['id'] as String? ?? '',
      network: metadata['network'] as String? ?? '',
      type: metadata['type'] as String? ?? '',
      host: metadata['host'] as String? ?? '',
      destination: _dest(metadata),
      source: _src(metadata),
      chains: chainsRaw.join(' → '),
      rule: map['rule'] as String? ?? '',
      rulePayload: map['rulePayload'] as String? ?? '',
      process: metadata['process'] as String? ?? '',
      processPath: metadata['processPath'] as String? ?? '',
      upload: _int(map['upload']),
      download: _int(map['download']),
      start: startRaw == null ? null : DateTime.tryParse(startRaw)?.toLocal(),
    );
  }

  static int _int(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  static String _dest(Map<String, dynamic> metadata) {
    final ip = metadata['destinationIP'] as String? ?? '';
    final port = metadata['destinationPort'] as String? ?? '';
    if (ip.isEmpty) return '';
    return port.isEmpty ? ip : '$ip:$port';
  }

  static String _src(Map<String, dynamic> metadata) {
    final ip = metadata['sourceIP'] as String? ?? '';
    final port = metadata['sourcePort'] as String? ?? '';
    if (ip.isEmpty) return '';
    return port.isEmpty ? ip : '$ip:$port';
  }

  String get title {
    if (host.isNotEmpty) return host;
    return destination.isEmpty ? '(unknown)' : destination;
  }

  /// 判断该连接是否属于指定应用（兼容 Android 包名与 Windows 路径/进程名）。
  bool matchesApp(String target) {
    final needle = target.trim().toLowerCase();
    if (needle.isEmpty) return false;
    final proc = process.trim().toLowerCase();
    final path = processPath.trim().toLowerCase();
    if (proc.isEmpty && path.isEmpty) return false;
    if (path == needle || proc == needle) return true;
    String baseName(String value) {
      final idx = value.lastIndexOf(RegExp(r'[\\/]'));
      return idx >= 0 ? value.substring(idx + 1) : value;
    }
    final needleBase = baseName(needle);
    if (needleBase.isNotEmpty) {
      if (proc == needleBase || baseName(path) == needleBase) return true;
    }
    return false;
  }

  /// 连接页搜索：匹配域名、目标地址、来源、链路、规则、进程与网络类型。
  bool matchesSearch(String query) {
    final keyword = query.trim().toLowerCase();
    if (keyword.isEmpty) return true;
    return [
      host,
      destination,
      source,
      chains,
      rule,
      rulePayload,
      process,
      processPath,
      network,
      type,
    ].any((value) => value.toLowerCase().contains(keyword));
  }
}

/// 连接列表快照。
class ConnectionsSnapshot {
  final int uploadTotal;
  final int downloadTotal;
  final int memory;
  final List<ConnectionInfo> connections;

  const ConnectionsSnapshot({
    this.uploadTotal = 0,
    this.downloadTotal = 0,
    this.memory = 0,
    this.connections = const [],
  });

  factory ConnectionsSnapshot.fromJson(String? json) {
    if (json == null || json.isEmpty) return const ConnectionsSnapshot();
    final decoded = jsonDecode(json);
    if (decoded is! Map) return const ConnectionsSnapshot();
    final map = Map<String, dynamic>.from(decoded);
    final rawConnections = (map['connections'] as List?) ?? const [];
    return ConnectionsSnapshot(
      uploadTotal: ConnectionInfo._int(map['uploadTotal']),
      downloadTotal: ConnectionInfo._int(map['downloadTotal']),
      memory: ConnectionInfo._int(map['memory']),
      connections: rawConnections
          .whereType<Map>()
          .map((e) => ConnectionInfo.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

/// 内核日志条目。
class LogEntry {
  final String level;
  final String message;
  final DateTime time;

  const LogEntry({required this.level, required this.message, required this.time});

  factory LogEntry.fromMap(Map<String, dynamic> map) {
    return LogEntry(
      level: map['level'] as String? ?? 'info',
      message: map['message'] as String? ?? '',
      time: DateTime.fromMillisecondsSinceEpoch(
        (map['time'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  bool get isError => level.toLowerCase() == 'error';
  bool get isWarning => level.toLowerCase() == 'warning' || level.toLowerCase() == 'warn';
}

/// 当前生效的一条分流规则（来自运行中的内核）。
class ProxyRule {
  final String type;
  final String payload;
  final String adapter;

  const ProxyRule({required this.type, required this.payload, required this.adapter});

  factory ProxyRule.fromMap(Map<String, dynamic> map) {
    return ProxyRule(
      type: map['type'] as String? ?? '',
      payload: map['payload'] as String? ?? '',
      adapter: map['adapter'] as String? ?? '',
    );
  }

  bool get isMatch => type.toLowerCase() == 'match';

  static List<ProxyRule> parseList(String? json) {
    if (json == null || json.isEmpty) return const [];
    final decoded = jsonDecode(json);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((e) => ProxyRule.fromMap(Map<String, dynamic>.from(e)))
        .toList();
  }
}
