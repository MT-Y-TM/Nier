import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import '../services/app_paths.dart';
import '../services/kernel_settings.dart';
import '../services/windows_admin.dart';
import '../services/windows_apps.dart';
import 'package:yaml/yaml.dart';

import '../services/config_composer.dart';
import 'bridge.dart';
import 'models.dart';

/// Windows 平台通过外部 mihomo.exe + 本地 HTTP 控制器实现与 Android
/// 相同的能力：启动/停止、模式切换、代理组、节点延迟、连接与日志。
///
/// Windows 没有 VpnService，连接采用系统代理（HKCU Internet Settings）；
/// 关闭应用/断开时会恢复用户原有的系统代理设置。
class WindowsNierBridge implements NierBridge {
  WindowsNierBridge();

  Process? _process;
  Timer? _pollTimer;
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  final http.Client _http = http.Client();
  Directory? _supportDir;
  Directory? _coreHome;
  String? _coreVersion;
  String? _lastError;
  String? _lastCoreLogLine;
  CoreState _state = CoreState.stopped;
  ProxyMode _mode = ProxyMode.rule;
  DateTime? _startTime;
  int _mixedPort = 0;
  int _apiPort = 0;
  String _controllerHost = '127.0.0.1';
  String _apiSecret = '';

  static String _generateApiSecret() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Map<String, String> _authHeaders({bool json = false}) => {
    if (_apiSecret.isNotEmpty) 'Authorization': 'Bearer $_apiSecret',
    if (json) 'Content-Type': 'application/json',
  };
  int _lastUpTotal = 0;
  int _lastDownTotal = 0;
  DateTime? _lastSampleAt;
  TrafficInfo _traffic = const TrafficInfo();
  Map<String, int> _groupOrder = const {};
  Map<String, dynamic>? _proxyBackup;
  bool _disposed = false;
  bool _staleCleaned = false;

  static const String _defaultTestUrl =
      'https://www.gstatic.com/generate_204';

  String get _baseUrl => 'http://$_controllerHost:$_apiPort';

  // ---------------------------------------------------------------------------
  // 生命周期
  // ---------------------------------------------------------------------------

  Future<void> _ensurePaths() async {
    if (_supportDir != null) return;
    _supportDir = await appSupportDirectory();
    _coreHome = Directory(p.join(_supportDir!.path, 'core-win'));
    await _coreHome!.create(recursive: true);
    if (!_staleCleaned) {
      _staleCleaned = true;
      await _cleanupStaleCoreProcess();
      for (final name in ['mihomo.pid', 'mixed_port']) {
        try {
          final file = File(p.join(_coreHome!.path, name));
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
  }

  /// 在清理旧 `mihomo.pid` 前，先核验该 PID 是否仍为本应用启动的 mihomo.exe，
  /// 若是（强制终止/崩溃/异常关机遗留）则精确结束，避免误伤其它代理软件的内核。
  Future<void> _cleanupStaleCoreProcess() async {
    try {
      final pidFile = File(p.join(_coreHome!.path, 'mihomo.pid'));
      if (!await pidFile.exists()) return;
      final pid = int.tryParse((await pidFile.readAsString()).trim());
      if (pid == null || pid <= 0) return;

      final expectedExe = (await _coreExePath()).replaceAll("'", "''");
      final script = '''
\$proc = Get-CimInstance Win32_Process -Filter "ProcessId=$pid" -ErrorAction SilentlyContinue
if (\$proc -and \$proc.Name -ieq 'mihomo.exe' -and \$proc.ExecutablePath -and (\$proc.ExecutablePath -ieq '$expectedExe')) {
  Stop-Process -Id $pid -Force -ErrorAction SilentlyContinue
}
''';
      await Process.run(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script],
        runInShell: false,
      ).timeout(const Duration(seconds: 6));
    } catch (_) {
      // 忽略校验或清理失败，不阻塞正常启动。
    }
  }

  /// 把 Geo 数据复制到 mihomo 工作目录。
  ///
  /// 优先使用「外部资源」页面更新到 data/resources 的文件，其次才回退到
  /// 随包携带的 core 目录。此前只复制随包文件，导致用户更新后的最新
  /// GeoSite.dat 一直不会进入 mihomo 的 data/core-win 工作目录。
  Future<void> _ensureGeoData() async {
    final externalDir = Directory(p.join(_supportDir!.path, 'resources'));
    final bundledDir = p.dirname(await _coreExePath());
    const names = [
      'geoip.metadb',
      'GeoSite.dat',
      'GeoIP.dat',
      'country.mmdb',
      'ASN.mmdb',
    ];
    for (final name in names) {
      try {
        File? source;
        final external = File(p.join(externalDir.path, name));
        if (await external.exists()) {
          source = external;
        } else {
          final bundled = File(p.join(bundledDir, name));
          if (await bundled.exists()) source = bundled;
        }
        if (source == null) continue;

        // 始终让选中的来源覆盖工作目录，这样「更新」和「恢复内置」
        // 都能在下次连接/重启时真正生效，而不是被旧文件挡住。
        final target = File(p.join(_coreHome!.path, name));
        await source.copy(target.path);
      } catch (_) {
        // Geo 文件复制失败不阻塞启动；内核会给出更具体的错误。
      }
    }
  }
  Future<String> _coreExePath() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = [
      p.join(exeDir, 'core', 'mihomo.exe'),
      p.join(exeDir, 'mihomo.exe'),
      p.join(Directory.current.path, 'windows', 'runner', 'resources', 'core',
          'mihomo.exe'),
      p.join(Directory.current.path, 'core', 'mihomo.exe'),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    return candidates.first;
  }

  bool get _isRunning => _state == CoreState.running && _process != null;

  @override
  Stream<Map<String, dynamic>> events() => _events.stream;

  @override
  Future<CoreStatus> status() async {
    await _ensurePaths();
    _checkProcessAlive();
    return CoreStatus(
      state: _state,
      mode: _mode,
      error: _lastError,
      startTime: _startTime,
      coreVersion: _coreVersion ?? '',
      coreAvailable: await File(await _coreExePath()).exists(),
    );
  }

  @override
  Future<int> proxyPort() async => _isRunning ? _mixedPort : 0;

  @override
  Future<String> coreVersion() async {
    if (_coreVersion?.isNotEmpty == true) return _coreVersion!;
    await _ensurePaths();
    final exe = await _coreExePath();
    if (!await File(exe).exists()) return '';
    try {
      final result = await Process.run(exe, ['-v']).timeout(
        const Duration(seconds: 8),
      );
      final text = '${result.stdout}\n${result.stderr}';
      final match = RegExp(r'v?\d+\.\d+\.\d+[\w.\-+]*').firstMatch(text);
      if (match != null) {
        _coreVersion = match.group(0)?.replaceFirst(RegExp(r'^v'), '');
        return _coreVersion ?? '';
      }
    } catch (_) {
      // 忽略版本探测失败
    }
    return '';
  }

  @override
  Future<bool> prepareVpn() async {
    await _ensurePaths();
    return File(await _coreExePath()).exists();
  }

  @override
  Future<Map<String, dynamic>> startVpn({
    required String configPath,
    String stack = 'mixed',
    bool ipv6 = false,
    String routingMode = 'off',
    List<String> routingPackages = const [],
  }) async {
    await _ensurePaths();
    if (_isRunning) return {'ok': true};
    if (_state == CoreState.starting) return {'ok': false, 'error': '内核正在启动'};

    final exe = await _coreExePath();
    if (!await File(exe).exists()) {
      return {'ok': false, 'error': '未找到 mihomo.exe：$exe'};
    }
    if (!await File(configPath).exists()) {
      return {'ok': false, 'error': '配置文件不存在：$configPath'};
    }

    _setState(CoreState.starting, clearError: true);
    try {
      // 上次异常退出可能遗留系统代理，启动前先恢复用户原设置。
      await _restoreSystemProxyIfNeeded();

      final kernelSettings = await kernelSettingsFromPrefs();
      if (kernelSettings.tunEnabled && !await WindowsAdmin.isAdmin()) {
        const msg = '启用 TUN 模式需要管理员权限，请先在「内核设置」中点击「以管理员身份重启」';
        _setState(CoreState.error, error: msg);
        return {'ok': false, 'error': msg};
      }
      _mixedPort = kernelSettings.mixedEnabled ? kernelSettings.mixedPort : 0;
      _controllerHost = '127.0.0.1';
      // 动态分配空闲控制端口，避免与 Clash Party / Clash Verge 等其它 mihomo 实例冲突
      // （此前固定 7893 会误连到另一实例并显示对方的代理组）。
      // 每次启动生成全新的随机秘钥，防止本机其他进程/网页未授权控制 mihomo 内核。
      _apiSecret = _generateApiSecret();
      _apiPort = await _allocateFreeControllerPort(
        preferred: kernelSettings.controllerPort,
      );
      await File(p.join(_coreHome!.path, 'mixed_port'))
          .writeAsString('$_mixedPort');
      await _ensureGeoData();
      final activeConfig = File(p.join(_coreHome!.path, 'config.yaml'));
      final runtimeYaml = await _prepareConfig(
        configPath,
        mixedPort: _mixedPort,
        apiPort: _apiPort,
        kernelSettings: kernelSettings,
        routingMode: routingMode,
        routingPackages: routingPackages,
      );
      await activeConfig.writeAsString(runtimeYaml);
      _groupOrder = _readGroupOrder(runtimeYaml);

      final process = await Process.start(
        exe,
        ['-d', _coreHome!.path, '-f', activeConfig.path],
        workingDirectory: _coreHome!.path,
        runInShell: false,
      );
      _process = process;
      await File(p.join(_coreHome!.path, 'mihomo.pid'))
          .writeAsString('${process.pid}');
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_handleCoreLog, onError: (_) {});
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _handleCoreLog(line, isError: true),
              onError: (_) {});
      unawaited(process.exitCode.then(_handleProcessExit));

      _lastCoreLogLine = null;
      final ready = await _waitForApi();
      if (!ready) {
        // 进程已经退出时，给 exitCode 回调一个执行机会，再返回真实原因，
        // 而不是用“启动超时”覆盖内核最后的报错。
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (_process == null) {
          final reason = _lastError ??
              'mihomo 已退出${_lastCoreLogLine == null ? '' : '：$_lastCoreLogLine'}';
          _setState(CoreState.error, error: reason);
          return {'ok': false, 'error': reason};
        }
        await _killProcess();
        const timeoutMessage = 'mihomo 启动超时，请检查配置与端口';
        _setState(CoreState.error, error: timeoutMessage);
        return {'ok': false, 'error': timeoutMessage};
      }
      _coreVersion = await _fetchVersion();
      _startTime = DateTime.now();
      _lastUpTotal = 0;
      _lastDownTotal = 0;
      _traffic = const TrafficInfo();
      if (!kernelSettings.tunEnabled || !kernelSettings.tunSkipSystemProxy) {
        await _enableSystemProxy();
      }
      _startPolling();
      _setState(CoreState.running);
      return {'ok': true};
    } catch (error) {
      await _killProcess();
      _setState(CoreState.error, error: '$error');
      return {'ok': false, 'error': '$error'};
    }
  }

  @override
  Future<void> stopVpn() async {
    await _killProcess();
    await _restoreSystemProxyIfNeeded();
    _pollTimer?.cancel();
    _pollTimer = null;
    _startTime = null;
    _setState(CoreState.stopped, clearError: true);
  }

  @override
  Future<bool> setMode(ProxyMode mode) async {
    if (!_isRunning) {
      _mode = mode;
      _notifyState();
      return true;
    }
    try {
      final response = await _http
          .patch(
            Uri.parse('$_baseUrl/configs'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'mode': mode.wire}),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      _mode = mode;
      _notifyState();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 配置
  // ---------------------------------------------------------------------------

  Future<int> _allocateFreeControllerPort({required int preferred}) async {
    try {
      final probe = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        preferred,
      );
      await probe.close();
      return preferred;
    } catch (_) {
      final ephemeral = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final port = ephemeral.port;
      await ephemeral.close();
      return port;
    }
  }

  Future<String> _prepareConfig(
    String sourcePath, {
    required int mixedPort,
    required int apiPort,
    KernelSettings? kernelSettings,
    String routingMode = 'off',
    List<String> routingPackages = const [],
  }) async {
    final loaded = loadYaml(await File(sourcePath).readAsString());
    final raw = <String, dynamic>{};
    if (loaded is Map) {
      for (final entry in loaded.entries) {
        raw['${entry.key}'] = _plain(entry.value);
      }
    }
    final settings = kernelSettings ?? const KernelSettings();
    settings.applyToMap(raw);
    raw['mixed-port'] = mixedPort;
    // Windows 系统代理使用 mixed-port；旧式 redir/tproxy 端口保持关闭。
    raw['redir-port'] = 0;
    raw['tproxy-port'] = 0;
    raw['allow-lan'] = false;
    raw['external-controller'] = '$_controllerHost:$apiPort';
    raw['secret'] = _apiSecret;
    raw['mode'] = _mode.wire;
    raw['profile'] = {
      ..._asMap(raw['profile']),
      'store-selected': true,
    };
    if (settings.tunEnabled) {
      // 对齐 Clash Verge Rev / Clash Party 的 Windows TUN 标准配置。
      raw['tun'] = {
        ..._asMap(raw['tun']),
        'enable': true,
        'stack': settings.tunStack,
        'auto-route': settings.tunAutoRoute,
        'auto-detect-interface': settings.tunAutoDetectInterface,
        'strict-route': settings.tunStrictRoute,
        'dns-hijack': const ['any:53'],
        'mtu': settings.tunMtu,
      };
      // Windows TUN 必须开启 DNS（fake-ip 防止 DNS 泄漏与域名解析失败）。
      final dns = _asMap(raw['dns']);
      dns['enable'] = true;
      dns.putIfAbsent('enhanced-mode', () => 'fake-ip');
      dns.putIfAbsent('fake-ip-range', () => '198.18.0.1/16');
      dns.putIfAbsent('default-nameserver', () => const ['223.5.5.5', '119.29.29.29']);
      dns.putIfAbsent('nameserver', () => const ['223.5.5.5', '119.29.29.29']);
      raw['dns'] = dns;
    } else {
      raw['tun'] = {
        ..._asMap(raw['tun']),
        'enable': false,
      };
      final dns = _asMap(raw['dns']);
      dns.remove('listen');
      dns.remove('bind-address');
      // 系统代理模式不使用 fallback-filter 的 geosite 分流；部分 GeoSite.dat
      // 缺少 gfw 列表会导致整个配置解析失败，因此 Windows 端移除该项。
      final fallbackFilter = _asMap(dns['fallback-filter']);
      if (fallbackFilter.isNotEmpty) {
        fallbackFilter.remove('geosite');
        dns['fallback-filter'] = fallbackFilter;
      }
      raw['dns'] = dns;
    }
    _applyAppRoutingRules(
      raw,
      mode: routingMode,
      packages: routingPackages,
    );
    _ensureFindProcessModeIfNeeded(raw);
    return YamlWriter.write(raw);
  }

  /// 当规则中包含任意 PROCESS-* 匹配（来自应用分流、覆写或自定义分流模板）时，
  /// 确保启用 `find-process-mode: always`，否则 Windows 内核无法可靠识别进程路径/名称。
  void _ensureFindProcessModeIfNeeded(Map<String, dynamic> raw) {
    final current = raw['find-process-mode']?.toString().trim().toLowerCase();
    if (current != null && current.isNotEmpty && current != 'off') return;
    final rules = raw['rules'];
    if (rules is! Iterable) return;
    final hasProcessRule = rules.any((entry) {
      final upper = '$entry'.toUpperCase();
      return upper.contains('PROCESS-NAME') || upper.contains('PROCESS-PATH');
    });
    if (hasProcessRule) {
      raw['find-process-mode'] = 'always';
    }
  }

  /// 将 Windows 应用分流规则注入到 mihomo 配置的 `rules` 顶部。
  /// - `block`（所选应用直连）：前置 `PROCESS-PATH` / `PROCESS-NAME` → `DIRECT`。
  /// - `allow`（仅代理所选）：前置 `NOT,(OR,(...)),DIRECT`，使未选应用直连，
  ///   已选应用继续按原订阅规则分流。
  void _applyAppRoutingRules(
    Map<String, dynamic> raw, {
    required String mode,
    required List<String> packages,
  }) {
    final cleaned = packages
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (mode == 'off' || cleaned.isEmpty) return;

    raw['find-process-mode'] = 'always';
    final existingRules = <String>[
      if (raw['rules'] is Iterable)
        ...(raw['rules'] as Iterable).map((e) => '$e'),
    ];

    String matcherFor(String entry) {
      final isPath = entry.contains(r'\') || entry.contains('/');
      return isPath ? 'PROCESS-PATH,$entry' : 'PROCESS-NAME,$entry';
    }

    if (mode == 'block') {
      final blockRules = cleaned
          .map((entry) => '${matcherFor(entry)},DIRECT')
          .toList(growable: false);
      raw['rules'] = <String>[...blockRules, ...existingRules];
      return;
    }

    if (mode == 'allow') {
      final matchers = cleaned.map(matcherFor).toList(growable: false);
      final allowGuard = matchers.length == 1
          ? 'NOT,((${matchers.first})),DIRECT'
          : 'NOT,((OR,(${matchers.map((m) => '($m)').join(',')}) )),DIRECT'
              .replaceAll(' )),', ')),');
      raw['rules'] = <String>[allowGuard, ...existingRules];
    }
  }

  Object? _plain(Object? value) {
    if (value is Map) {
      return {for (final entry in value.entries) '${entry.key}': _plain(entry.value)};
    }
    if (value is Iterable) return value.map(_plain).toList();
    return value;
  }

  Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) {
      return {for (final entry in value.entries) '${entry.key}': entry.value};
    }
    return <String, dynamic>{};
  }

  Map<String, int> _readGroupOrder(String yamlText) {
    try {
      final loaded = loadYaml(yamlText);
      if (loaded is! Map) return const {};
      final groups = loaded['proxy-groups'];
      if (groups is! List) return const {};
      return {
        for (var i = 0; i < groups.length; i++)
          if (groups[i] is Map && groups[i]['name'] is String)
            groups[i]['name'] as String: i,
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<String?> validateConfig(String path) async {
    // 仅做 YAML 结构校验，避免真实订阅中的 geo/rule-provider 下载
    // 让 Windows 端的 mihomo -t 超时；运行期配置错误由启动流程返回。
    try {
      final text = await File(path).readAsString();
      final loaded = loadYaml(text);
      if (loaded is! Map) return '配置根节点必须是 YAML 对象';
      final proxies = loaded['proxies'];
      if (proxies != null && proxies is! List) return 'proxies 必须是列表';
      final groups = loaded['proxy-groups'];
      if (groups != null && groups is! List) return 'proxy-groups 必须是列表';
      final rules = loaded['rules'];
      if (rules != null && rules is! List) return 'rules 必须是列表';
      return null;
    } catch (error) {
      return '配置解析失败：$error';
    }
  }

  @override
  Future<String?> loadConfig(String path) async {
    if (!_isRunning) return null;
    try {
      await _ensureGeoData();
      final activeConfig = File(p.join(_coreHome!.path, 'config.yaml'));
      final kernelSettings = await kernelSettingsFromPrefs();
      final runtime = await _prepareConfig(
        path,
        mixedPort: _mixedPort,
        apiPort: _apiPort,
        kernelSettings: kernelSettings,
      );
      await activeConfig.writeAsString(runtime);
      final response = await _http
          .put(
            Uri.parse('$_baseUrl/configs?force=true'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'path': activeConfig.path}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return '内核拒绝加载配置（HTTP ${response.statusCode}）';
      }
      _groupOrder = _readGroupOrder(runtime);
      await setMode(_mode);
      return null;
    } catch (error) {
      return '$error';
    }
  }

  // ---------------------------------------------------------------------------
  // 查询与操作
  // ---------------------------------------------------------------------------

  Map<String, dynamic>? _proxyMap(Object? decoded) {
    if (decoded is Map && decoded['proxies'] is Map) {
      return Map<String, dynamic>.from(decoded['proxies'] as Map);
    }
    return null;
  }

  @override
  Future<List<ProxyGroup>> queryProxies() async {
    if (!_isRunning) return const [];
    try {
      final decoded = await _apiGet('/proxies');
      final proxies = _proxyMap(decoded) ?? const {};
      final groups = <ProxyGroup>[];
      for (final entry in proxies.entries) {
        final info = entry.value;
        if (info is! Map || info['all'] is! List) continue;
        final all = (info['all'] as List).whereType<String>().toList();
        final nodes = <ProxyNode>[];
        for (final name in all) {
          final nodeInfo = proxies[name];
          final map = nodeInfo is Map ? nodeInfo : const {};
          nodes.add(ProxyNode(
            name: name,
            type: map['type'] as String? ?? '',
            delay: _latestDelay(map),
            alive: map['alive'] as bool? ?? true,
            isGroup: map['all'] is List,
          ));
        }
        groups.add(ProxyGroup(
          name: entry.key,
          type: info['type'] as String? ?? 'Selector',
          now: info['now'] as String? ?? '',
          icon: info['icon'] as String? ?? '',
          hidden: info['hidden'] as bool? ?? false,
          order: _groupOrder[entry.key] ?? -1,
          proxies: nodes,
        ));
      }
      groups.sort((a, b) {
        if (a.name.toUpperCase() == 'GLOBAL') return 1;
        if (b.name.toUpperCase() == 'GLOBAL') return -1;
        return a.order.compareTo(b.order);
      });
      return groups;
    } catch (_) {
      return const [];
    }
  }

  int _latestDelay(Map<dynamic, dynamic> info) {
    final history = info['history'];
    if (history is List && history.isNotEmpty) {
      final last = history.last;
      if (last is Map) return (last['delay'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  @override
  Future<List<ProxyRule>> queryRules() async {
    if (!_isRunning) return const [];
    try {
      final decoded = await _apiGet('/rules');
      final raw = decoded['rules'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((rule) => ProxyRule(
                type: rule['type'] as String? ?? '',
                payload: rule['payload'] as String? ?? '',
                adapter: rule['proxy'] as String? ?? '',
              ))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String> queryConnectionsJson() async {
    if (!_isRunning) return '';
    try {
      final response = await _http
          .get(Uri.parse('$_baseUrl/connections'), headers: _authHeaders())
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) return response.body;
    } catch (_) {}
    return '';
  }

  @override
  Future<ConnectionsSnapshot> queryConnections() async {
    final json = await queryConnectionsJson();
    return ConnectionsSnapshot.fromJson(json);
  }

  @override
  Future<TrafficInfo> queryTraffic() async {
    if (!_isRunning) return const TrafficInfo();
    await _sampleTraffic();
    return _traffic;
  }

  @override
  Future<bool> selectProxy(String group, String name) async {
    if (!_isRunning) return false;
    try {
      final response = await _http
          .put(
            Uri.parse('$_baseUrl/proxies/${Uri.encodeComponent(group)}'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'name': name}),
          )
          .timeout(const Duration(seconds: 8));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<ProxyGroup>> healthCheck({
    String group = '',
    int concurrency = 20,
  }) async {
    if (!_isRunning) return const [];
    try {
      if (group.isNotEmpty) {
        await _testGroupDelay(group);
      } else {
        final proxies = _proxyMap(await _apiGet('/proxies')) ?? const {};
        final names = proxies.entries
            .where((entry) => entry.value is Map && entry.value['all'] is! List)
            .map((entry) => entry.key)
            .where((name) => !{
                  'DIRECT',
                  'REJECT',
                  'REJECT-DROP',
                  'PASS',
                  'COMPATIBLE',
                }.contains(name.toUpperCase()))
            .toList();
        final workers = concurrency <= 0
            ? names.length
            : math.min(concurrency, names.length);
        if (workers > 0) {
          var next = 0;
          await Future.wait(List.generate(workers, (_) async {
            while (next < names.length) {
              final name = names[next++];
              await _testProxyDelay(name);
            }
          }));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
      return await queryProxies();
    } catch (_) {
      return await queryProxies();
    }
  }

  Future<void> _testGroupDelay(String group) async {
    try {
      await _http
          .get(Uri.parse(
            '$_baseUrl/group/${Uri.encodeComponent(group)}/delay'
            '?url=${Uri.encodeQueryComponent(_defaultTestUrl)}&timeout=5000',
          ), headers: _authHeaders())
          .timeout(const Duration(seconds: 12));
    } catch (_) {}
  }

  @override
  Future<int> testNodeDelay(String name) async {
    try {
      final response = await _http
          .get(Uri.parse(
            '$_baseUrl/proxies/${Uri.encodeComponent(name)}/delay'
            '?url=${Uri.encodeQueryComponent(_defaultTestUrl)}&timeout=5000',
          ), headers: _authHeaders())
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['delay'] is num) {
          final delay = (decoded['delay'] as num).toInt();
          return delay > 0 ? delay : 65535;
        }
      }
      return 65535;
    } catch (_) {
      return 65535;
    }
  }

  Future<void> _testProxyDelay(String name) async {
    try {
      await _http
          .get(Uri.parse(
            '$_baseUrl/proxies/${Uri.encodeComponent(name)}/delay'
            '?url=${Uri.encodeQueryComponent(_defaultTestUrl)}&timeout=5000',
          ), headers: _authHeaders())
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  @override
  Future<bool> closeConnection(String id) async {
    try {
      final response = await _http
          .delete(
            Uri.parse('$_baseUrl/connections/${Uri.encodeComponent(id)}'),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 8));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> closeAllConnections() async {
    try {
      await _http
          .delete(Uri.parse('$_baseUrl/connections'), headers: _authHeaders())
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  @override
  Future<bool> updateProvider(String type, String name) async {
    try {
      final response = await _http
          .put(
            Uri.parse('$_baseUrl/providers/${Uri.encodeComponent(type)}/${Uri.encodeComponent(name)}'),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 20));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 应用列表：Windows 端通过开始菜单 + 注册表枚举，并支持图标提取
  // ---------------------------------------------------------------------------

  @override
  Future<String> listInstalledApps() => WindowsApps.listInstalledApps();

  @override
  Future<Uint8List?> appIcon(String packageName) =>
      WindowsApps.extractIcon(packageName);

  // ---------------------------------------------------------------------------
  // HTTP / 轮询 / 日志
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> _apiGet(String path) async {
    final response = await _http
        .get(Uri.parse('$_baseUrl$path'), headers: _authHeaders())
        .timeout(const Duration(seconds: 8));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
  }

  Future<bool> _waitForApi() async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      if (_process == null) return false;
      try {
        final response = await _http
            .get(Uri.parse('$_baseUrl/version'), headers: _authHeaders())
            .timeout(const Duration(milliseconds: 800));
        if (response.statusCode == 200) return true;
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  Future<String> _fetchVersion() async {
    try {
      final decoded = await _apiGet('/version');
      final version = decoded['version'] as String? ?? '';
      if (version.isNotEmpty) return version;
    } catch (_) {}
    return await coreVersion();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_isRunning) return;
      _sampleTraffic();
    });
  }

  Future<void> _sampleTraffic() async {
    if (!_isRunning) return;
    try {
      final response = await _http
          .get(Uri.parse('$_baseUrl/connections'), headers: _authHeaders())
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return;
      final upTotal = (decoded['uploadTotal'] as num?)?.toInt() ?? 0;
      final downTotal = (decoded['downloadTotal'] as num?)?.toInt() ?? 0;
      final now = DateTime.now();
      final elapsed = _lastSampleAt == null
          ? 1.0
          : now.difference(_lastSampleAt!).inMilliseconds / 1000.0;
      final up = upTotal >= _lastUpTotal && elapsed > 0
          ? ((upTotal - _lastUpTotal) / elapsed).round()
          : 0;
      final down = downTotal >= _lastDownTotal && elapsed > 0
          ? ((downTotal - _lastDownTotal) / elapsed).round()
          : 0;
      _lastUpTotal = upTotal;
      _lastDownTotal = downTotal;
      _lastSampleAt = now;
      _traffic = TrafficInfo(
        up: up,
        down: down,
        upTotal: upTotal,
        downTotal: downTotal,
      );
      _events.add({
        'type': 'traffic',
        'up': up,
        'down': down,
        'upTotal': upTotal,
        'downTotal': downTotal,
      });
    } catch (_) {}
  }

  void _handleCoreLog(String line, {bool isError = false}) {
    if (line.trim().isEmpty) return;
    var level = isError ? 'error' : 'info';
    final levelMatch =
        RegExp(r'level=(?:"?)(debug|info|warning|warn|error)(?:"?)')
            .firstMatch(line);
    if (levelMatch != null) level = levelMatch.group(1)!;
    var message = line;
    final msgMatch = RegExp(r'msg="?([^"]*)"?$').firstMatch(line);
    if (msgMatch != null && msgMatch.group(1)!.trim().isNotEmpty) {
      message = msgMatch.group(1)!;
    }
    _lastCoreLogLine = message;
    _events.add({
      'type': 'log',
      'level': level,
      'message': message,
      'time': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void _handleProcessExit(int code) {
    if (_disposed) return;
    _process = null;
    _pollTimer?.cancel();
    unawaited(_restoreSystemProxyIfNeeded());
    if (_state == CoreState.stopping || _state == CoreState.stopped) {
      _setState(CoreState.stopped);
    } else {
      final detail = _lastCoreLogLine == null ? '' : '：$_lastCoreLogLine';
      _setState(CoreState.error, error: 'mihomo 已退出（exit $code）$detail');
    }
  }

  void _checkProcessAlive() {
    if (_state == CoreState.running && _process == null) {
      _state = CoreState.stopped;
    }
  }

  void _setState(CoreState state, {String? error, bool clearError = false}) {
    _state = state;
    if (clearError) _lastError = null;
    if (error != null) _lastError = error;
    _notifyState();
  }

  void _notifyState() {
    _events.add({
      'type': 'state',
      'state': _state.name,
      'mode': _mode.wire,
      'startTime': _startTime?.millisecondsSinceEpoch ?? 0,
      'coreVersion': _coreVersion ?? '',
      'coreAvailable': _state != CoreState.stopped,
      if (_lastError != null) 'error': _lastError,
    });
  }

  Future<void> _killProcess() async {
    final process = _process;
    _process = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (process != null) {
      try {
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 4),
          onTimeout: () => -1,
        );
      } catch (_) {}
    }
    try {
      final pidFile = File(p.join(_coreHome!.path, 'mihomo.pid'));
      if (await pidFile.exists()) await pidFile.delete();
      final portFile = File(p.join(_coreHome!.path, 'mixed_port'));
      if (await portFile.exists()) await portFile.delete();
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // 系统代理
  // ---------------------------------------------------------------------------

  Future<void> _writeProxyRestoreFile(Map<String, dynamic>? backup) async {
    final enabled = backup?['enabled'] as bool? ?? false;
    final server = backup?['server'] as String? ?? '';
    final override = backup?['override'] as String? ?? '';
    String esc(String value) =>
        value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    final buffer = StringBuffer()
      ..writeln('Windows Registry Editor Version 5.00')
      ..writeln()
      ..writeln('[HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings]')
      ..writeln('"ProxyEnable"=dword:${enabled ? '00000001' : '00000000'}');
    if (server.isNotEmpty) buffer.writeln('"ProxyServer"="${esc(server)}"');
    if (override.isNotEmpty) buffer.writeln('"ProxyOverride"="${esc(override)}"');
    try {
      await File(p.join(_coreHome!.path, 'restore_proxy.reg'))
          .writeAsString(buffer.toString(), flush: true);
    } catch (_) {}
  }
  Future<void> _enableSystemProxy() async {
    await _ensurePaths();
    _proxyBackup = await _readProxySettings();
    await File(p.join(_coreHome!.path, 'system_proxy_backup.json'))
        .writeAsString(jsonEncode(_proxyBackup));
    await _writeProxyRestoreFile(_proxyBackup);
    await _reg(['add', _regPath, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '1', '/f']);
    await _reg([
      'add', _regPath, '/v', 'ProxyServer', '/t', 'REG_SZ', '/d',
      '127.0.0.1:$_mixedPort', '/f',
    ]);
    await _reg([
      'add', _regPath, '/v', 'ProxyOverride', '/t', 'REG_SZ', '/d',
      '<local>', '/f',
    ]);
    await _notifyProxyChanged();
  }

  Future<void> _restoreSystemProxyIfNeeded() async {
    await _ensurePaths();
    final backupFile = File(p.join(_coreHome!.path, 'system_proxy_backup.json'));
    Map<String, dynamic>? backup = _proxyBackup;
    if (backup == null && await backupFile.exists()) {
      try {
        final decoded = jsonDecode(await backupFile.readAsString());
        if (decoded is Map) backup = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    if (backup == null) return;
    try {
      final enabled = backup['enabled'] as bool? ?? false;
      await _reg([
        'add', _regPath, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d',
        enabled ? '1' : '0', '/f',
      ]);
      final server = backup['server'] as String? ?? '';
      if (server.isNotEmpty) {
        await _reg([
          'add', _regPath, '/v', 'ProxyServer', '/t', 'REG_SZ', '/d',
          server, '/f',
        ]);
      }
      final override = backup['override'] as String? ?? '';
      if (override.isNotEmpty) {
        await _reg([
          'add', _regPath, '/v', 'ProxyOverride', '/t', 'REG_SZ', '/d',
          override, '/f',
        ]);
      }
      await _notifyProxyChanged();
    } finally {
      _proxyBackup = null;
      try {
        if (await backupFile.exists()) await backupFile.delete();
        final restore = File(p.join(_coreHome!.path, 'restore_proxy.reg'));
        if (await restore.exists()) await restore.delete();
      } catch (_) {}
    }
  }

  static const String _regPath =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  Future<Map<String, dynamic>> _readProxySettings() async {
    final enabledResult = await _reg(['query', _regPath, '/v', 'ProxyEnable']);
    final serverResult = await _reg(['query', _regPath, '/v', 'ProxyServer']);
    final overrideResult = await _reg(['query', _regPath, '/v', 'ProxyOverride']);
    final enabledText = '${enabledResult.stdout}';
    final enabled = RegExp(r'0x0*1\b', caseSensitive: false).hasMatch(enabledText);
    return {
      'enabled': enabled,
      'server': _regValue(serverResult.stdout),
      'override': _regValue(overrideResult.stdout),
    };
  }

  String _regValue(Object? output) {
    final lines = '$output'.split('\n');
    for (final line in lines) {
      final match = RegExp(r'REG_\w+\s+(.+)$').firstMatch(line.trim());
      if (match != null) return match.group(1)!.trim();
    }
    return '';
  }

  Future<ProcessResult> _reg(List<String> args) async {
    try {
      return await Process.run('reg', args).timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      return ProcessResult(0, 1, '', '');
    }
  }

  Future<void> _notifyProxyChanged() async {
    const script = r'''
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class WinInet {
  [DllImport("wininet.dll", SetLastError = true)]
  public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
}
"@
[WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
[WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
''';
    try {
      await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', script],
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // 退出清理
  // ---------------------------------------------------------------------------

  Future<void> disposeBridge() async {
    if (_disposed) return;
    _disposed = true;
    await _killProcess();
    await _restoreSystemProxyIfNeeded();
    await _events.close();
    _http.close();
  }
}
