/// 覆写规则的搜索替换逻辑。
///
/// 按字面量替换（不解析正则），跳过 `#` 注释行；批量替换时逐行处理，
/// 保留原有行顺序与空行，避免破坏编辑器中的其它内容。
class RuleReplaceResult {
  const RuleReplaceResult({
    required this.lines,
    required this.lineCount,
    required this.occurrenceCount,
  });

  final List<String> lines;
  final int lineCount;
  final int occurrenceCount;

  bool get changed => lineCount > 0;
}

RuleReplaceResult replaceRuleLines(
  List<String> lines,
  String query,
  String replacement, {
  bool caseSensitive = false,
}) {
  if (query.isEmpty) {
    return RuleReplaceResult(
      lines: lines,
      lineCount: 0,
      occurrenceCount: 0,
    );
  }
  var changedLines = 0;
  var occurrences = 0;
  final output = <String>[];
  for (final original in lines) {
    final trimmed = original.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) {
      output.add(original);
      continue;
    }
    final matched = _countOccurrences(
      original,
      query,
      caseSensitive: caseSensitive,
    );
    if (matched == 0) {
      output.add(original);
      continue;
    }
    changedLines++;
    occurrences += matched;
    output.add(
      _replaceOccurrences(
        original,
        query,
        replacement,
        caseSensitive: caseSensitive,
      ),
    );
  }
  return RuleReplaceResult(
    lines: output,
    lineCount: changedLines,
    occurrenceCount: occurrences,
  );
}

int countRuleMatches(
  List<String> lines,
  String query, {
  bool caseSensitive = false,
}) {
  if (query.isEmpty) return 0;
  var total = 0;
  for (final original in lines) {
    final trimmed = original.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    total += _countOccurrences(original, query, caseSensitive: caseSensitive);
  }
  return total;
}

int _countOccurrences(
  String source,
  String query, {
  required bool caseSensitive,
}) {
  final haystack = caseSensitive ? source : source.toLowerCase();
  final needle = caseSensitive ? query : query.toLowerCase();
  var count = 0;
  var index = haystack.indexOf(needle);
  while (index >= 0) {
    count++;
    index = haystack.indexOf(needle, index + needle.length);
  }
  return count;
}

String _replaceOccurrences(
  String source,
  String query,
  String replacement, {
  required bool caseSensitive,
}) {
  final haystack = caseSensitive ? source : source.toLowerCase();
  final needle = caseSensitive ? query : query.toLowerCase();
  final buffer = StringBuffer();
  var cursor = 0;
  var index = haystack.indexOf(needle);
  while (index >= 0) {
    buffer.write(source.substring(cursor, index));
    buffer.write(replacement);
    cursor = index + needle.length;
    index = haystack.indexOf(needle, cursor);
  }
  buffer.write(source.substring(cursor));
  return buffer.toString();
}
