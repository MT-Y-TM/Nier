import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'app_routing_settings.dart';

/// Windows 应用枚举、快捷方式（.lnk）目标解析与图标提取工具。
class WindowsApps {
  WindowsApps._();

  static String _psSingleQuote(String value) => value.replaceAll("'", "''");

  /// 扫描系统已安装应用（开始菜单快捷方式 + 注册表卸载项），
  /// 返回与 Android `listInstalledApps()` 相同结构的 JSON 数组字符串。
  static Future<String> listInstalledApps() async {
    if (!Platform.isWindows) return '[]';
    const script = r'''
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$shell = New-Object -ComObject WScript.Shell
$seen = @{}
$results = New-Object System.Collections.Generic.List[object]

function Add-AppEntry([string]$exePath, [string]$label, [bool]$isSystem) {
  if ([string]::IsNullOrWhiteSpace($exePath)) { return }
  $clean = $exePath.Trim().Trim('"')
  if ($clean -match '^([^,]+?\.exe)(?:,.*)?$') { $clean = $matches[1].Trim().Trim('"') }
  if (-not $clean.ToLowerInvariant().EndsWith('.exe')) { return }
  if (-not (Test-Path -LiteralPath $clean -PathType Leaf)) { return }
  $base = [System.IO.Path]::GetFileNameWithoutExtension($clean).ToLowerInvariant()
  if ($base -match '^(unins|uninstall|setup|update|updater|crash|helper|vc_redist|dxsetup)') { return }
  $key = $clean.ToLowerInvariant()
  $name = if ([string]::IsNullOrWhiteSpace($label)) { [System.IO.Path]::GetFileNameWithoutExtension($clean) } else { $label.Trim() }
  if ($seen.ContainsKey($key)) { return }
  $seen[$key] = $true
  $results.Add([pscustomobject]@{
    package = $clean
    label   = $name
    system  = $isSystem
  }) | Out-Null
}

function Is-SystemPath([string]$path) {
  $lower = $path.ToLowerInvariant()
  $winDir = $env:SystemRoot.ToLowerInvariant()
  return $lower.StartsWith("$winDir\system32\") -or $lower.StartsWith("$winDir\syswow64\") -or $lower.StartsWith("$winDir\")
}

$menuDirs = @(
  "$env:APPDATA\Microsoft\Windows\Start Menu\Programs",
  "$env:ProgramData\Microsoft\Windows\Start Menu\Programs"
)
foreach ($dir in $menuDirs) {
  if (-not (Test-Path -LiteralPath $dir)) { continue }
  Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.lnk' -File | ForEach-Object {
    try {
      $lnk = $shell.CreateShortcut($_.FullName)
      $target = $lnk.TargetPath
      if ($target -and $target.ToLowerInvariant().EndsWith('.exe')) {
        $sys = Is-SystemPath $target
        Add-AppEntry $target $_.BaseName $sys
      }
    } catch {}
  }
}

$regPaths = @(
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
foreach ($rp in $regPaths) {
  Get-ItemProperty -Path $rp | ForEach-Object {
    $display = $_.DisplayName
    if ([string]::IsNullOrWhiteSpace($display)) { return }
    $icon = $_.DisplayIcon
    if ($icon -and $icon.ToLowerInvariant().Contains('.exe')) {
      $clean = $icon.Trim().Trim('"')
      if ($clean -match '^([^,]+?\.exe)(?:,.*)?$') { $clean = $matches[1].Trim().Trim('"') }
      $sys = Is-SystemPath $clean
      Add-AppEntry $clean $display $sys
    }
  }
}

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
ConvertTo-Json -InputObject $results.ToArray() -Compress -Depth 3
''';

    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-WindowStyle',
          'Hidden',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          script,
        ],
        runInShell: false,
        stdoutEncoding: utf8,
      ).timeout(const Duration(seconds: 25));
      if (result.exitCode != 0) {
        debugPrint(
          '[WindowsApps] listInstalledApps failed (${result.exitCode}): ${result.stderr}',
        );
        return '[]';
      }
      final out = result.stdout.toString().trim();
      if (out.isEmpty || (!out.startsWith('[') && !out.startsWith('{'))) {
        return '[]';
      }
      if (out.startsWith('{')) return '[$out]';
      return out;
    } catch (e) {
      debugPrint('[WindowsApps] listInstalledApps error: $e');
      return '[]';
    }
  }

  /// 解析一组拖入或选取的路径（支持 `.lnk` 快捷方式、`.exe` 可执行文件）。
  /// 返回解析后的 `InstalledApp` 列表。
  static Future<List<InstalledApp>> resolvePaths(List<String> rawPaths) async {
    if (!Platform.isWindows || rawPaths.isEmpty) return const [];
    final lnkPaths = <String>[];
    final results = <InstalledApp>[];
    final seen = <String>{};

    void addResult(String exePath, {String? label}) {
      final cleaned = exePath.trim().replaceAll('"', '');
      if (cleaned.isEmpty) return;
      final normalized = p.normalize(cleaned);
      final key = normalized.toLowerCase();
      if (!seen.add(key)) return;
      final display = (label != null && label.trim().isNotEmpty)
          ? label.trim()
          : p.basenameWithoutExtension(normalized);
      results.add(
        InstalledApp(
          packageName: normalized,
          label: display.isEmpty ? normalized : display,
          isSystem: false,
        ),
      );
    }

    for (final raw in rawPaths) {
      final trimmed = raw.trim().replaceAll('"', '');
      if (trimmed.isEmpty) continue;
      final ext = p.extension(trimmed).toLowerCase();
      if (ext == '.lnk') {
        lnkPaths.add(trimmed);
      } else if (ext == '.exe') {
        addResult(trimmed);
      }
    }

    if (lnkPaths.isNotEmpty) {
      final resolved = await _resolveLnkBatch(lnkPaths);
      for (final entry in resolved.entries) {
        addResult(
          entry.value,
          label: p.basenameWithoutExtension(entry.key),
        );
      }
    }
    return results;
  }

  /// 批量解析 `.lnk` 快捷方式的目标 `.exe` 路径。
  static Future<Map<String, String>> _resolveLnkBatch(
    List<String> lnkPaths,
  ) async {
    final arrayExpr = lnkPaths
        .map((path) => "'${_psSingleQuote(path)}'")
        .join(', ');
    final script = '''
\$ErrorActionPreference = 'SilentlyContinue'
\$shell = New-Object -ComObject WScript.Shell
\$items = @()
foreach (\$p in @($arrayExpr)) {
  if (-not (Test-Path -LiteralPath \$p -PathType Leaf)) { continue }
  try {
    \$t = \$shell.CreateShortcut(\$p).TargetPath
    if (\$t) {
      \$items += [pscustomobject]@{ lnk = \$p; target = \$t }
    }
  } catch {}
}
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
ConvertTo-Json -InputObject \$items -Compress -Depth 2
''';
    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-WindowStyle',
          'Hidden',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          script,
        ],
        runInShell: false,
        stdoutEncoding: utf8,
      ).timeout(const Duration(seconds: 12));
      if (result.exitCode != 0) return const {};
      final raw = result.stdout.toString().trim();
      if (raw.isEmpty) return const {};
      final decoded = jsonDecode(raw.startsWith('{') ? '[$raw]' : raw);
      if (decoded is! List) return const {};
      final map = <String, String>{};
      for (final item in decoded) {
        if (item is Map) {
          final lnk = item['lnk']?.toString() ?? '';
          final target = item['target']?.toString() ?? '';
          if (lnk.isNotEmpty && target.toLowerCase().endsWith('.exe')) {
            map[lnk] = target;
          }
        }
      }
      return map;
    } catch (e) {
      debugPrint('[WindowsApps] _resolveLnkBatch error: $e');
      return const {};
    }
  }

  /// 提取 `.exe` 文件关联图标并转为 PNG 字节。
  static Future<Uint8List?> extractIcon(String exePath) async {
    if (!Platform.isWindows) return null;
    if (!exePath.toLowerCase().endsWith('.exe')) return null;
    if (!await File(exePath).exists()) return null;
    final escaped = _psSingleQuote(exePath);
    final script = '''
\$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing
\$ico = [System.Drawing.Icon]::ExtractAssociatedIcon('$escaped')
if (\$ico -eq \$null) { exit 0 }
\$bmp = \$ico.ToBitmap()
\$ms = New-Object System.IO.MemoryStream
\$bmp.Save(\$ms, [System.Drawing.Imaging.ImageFormat]::Png)
[Convert]::ToBase64String(\$ms.ToArray())
\$ms.Dispose()
\$bmp.Dispose()
\$ico.Dispose()
''';
    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-WindowStyle',
          'Hidden',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          script,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 6));
      if (result.exitCode != 0) return null;
      final b64 = result.stdout.toString().trim();
      if (b64.isEmpty) return null;
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }
}
