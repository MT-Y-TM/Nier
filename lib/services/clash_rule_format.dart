/// 兼容 Clash Verge / Clash Party（mihomo-party）的规则文本导入与导出。
///
/// 导入：既支持带 `rules:` 头的完整块，也支持只粘贴规则行；
/// 每行允许带 `- ` 前缀与单/双引号，解析后得到 Nier 内部使用的纯规则行。
///
/// 导出：严格按各软件的标准样式输出：
/// - Clash Party：`rules:` 下缩进 2 空格，每条规则用单引号包裹；
/// - Clash Verge：`rules:` 下缩进 3 空格，规则不加引号。
enum ClashRuleFormat {
  party('Clash Party'),
  verge('Clash Verge');

  const ClashRuleFormat(this.label);
  final String label;
}

class ClashRuleFormatter {
  ClashRuleFormatter._();

  static final RegExp _rulesHeader = RegExp(r'^rules\s*:\s*(#.*)?$');
  static final RegExp _topLevelKey = RegExp(r'^[^\s#-][^:]*:');

  /// 解析粘贴的文本，返回规则行（保留 `#` 注释行）。
  static List<String> parse(String text) {
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    // 如果文本里有 `rules:` 头，只取它下面的块，忽略其他顶层字段。
    var headerIndex = -1;
    for (var i = 0; i < lines.length; i++) {
      if (_rulesHeader.hasMatch(lines[i].trimRight())) {
        headerIndex = i;
        break;
      }
    }

    Iterable<String> body;
    if (headerIndex >= 0) {
      final collected = <String>[];
      for (var i = headerIndex + 1; i < lines.length; i++) {
        final line = lines[i];
        // 遇到下一个顶层键（无缩进且不是列表项/注释）时结束 rules 块。
        if (line.isNotEmpty && _topLevelKey.hasMatch(line)) break;
        collected.add(line);
      }
      body = collected;
    } else {
      body = lines;
    }

    final result = <String>[];
    for (final raw in body) {
      final rule = _parseLine(raw);
      if (rule != null) result.add(rule);
    }
    return result;
  }

  static String? _parseLine(String raw) {
    var line = raw.trim();
    if (line.isEmpty) return null;
    if (line == 'rules:' || _rulesHeader.hasMatch(line)) return null;
    if (line.startsWith('#')) return line;

    if (line.startsWith('-')) {
      line = line.substring(1).trim();
      if (line.isEmpty) return null;
    }
    return _unquote(_stripTrailingComment(line)).trim();
  }

  /// 去掉引号之外的行尾 ` # 注释`（YAML 语义）。
  static String _stripTrailingComment(String line) {
    String? quote;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (quote != null) {
        if (ch == quote) quote = null;
      } else if (ch == '"' || ch == "'") {
        if (i == 0) quote = ch;
      } else if (ch == '#' && i > 0 && line[i - 1] == ' ') {
        return line.substring(0, i).trimRight();
      }
    }
    return line;
  }

  static String _unquote(String value) {
    if (value.length >= 2 && value.startsWith("'") && value.endsWith("'")) {
      return value.substring(1, value.length - 1).replaceAll("''", "'");
    }
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      return value
          .substring(1, value.length - 1)
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\');
    }
    return value;
  }

  /// 按目标软件的标准样式输出 `rules:` 块。
  static String format(Iterable<String> rules, ClashRuleFormat format) {
    final indent = format == ClashRuleFormat.party ? '  ' : '   ';
    final buffer = StringBuffer('rules:\n');
    for (final raw in rules) {
      final rule = raw.trim();
      if (rule.isEmpty) continue;
      if (rule.startsWith('#')) {
        buffer.writeln('$indent$rule');
        continue;
      }
      switch (format) {
        case ClashRuleFormat.party:
          buffer.writeln("$indent- '${rule.replaceAll("'", "''")}'");
        case ClashRuleFormat.verge:
          buffer.writeln('$indent- ${_plainScalar(rule)}');
      }
    }
    return buffer.toString();
  }

  /// Verge 不加引号；只有在不加引号会破坏 YAML 的少数情况下才退回单引号。
  static String _plainScalar(String rule) {
    final needsQuote = rule.contains(': ') ||
        rule.contains(' #') ||
        rule.startsWith("'") ||
        rule.startsWith('"') ||
        RegExp(r'^[\[\]{}&*!|>%@`]').hasMatch(rule);
    return needsQuote ? "'${rule.replaceAll("'", "''")}'" : rule;
  }
}
