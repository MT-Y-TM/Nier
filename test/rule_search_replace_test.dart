import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/rule_search_replace.dart';

void main() {
  test('批量替换跳过注释行并统计行数/处数', () {
    final result = replaceRuleLines(
      [
        'DOMAIN,a.com,DIRECT',
        '# DOMAIN,a.com,REJECT',
        'DOMAIN-SUFFIX,a.com,REJECT',
        '',
      ],
      'a.com',
      'b.com',
    );
    expect(result.lineCount, 2);
    expect(result.occurrenceCount, 2);
    expect(result.lines, [
      'DOMAIN,b.com,DIRECT',
      '# DOMAIN,a.com,REJECT',
      'DOMAIN-SUFFIX,b.com,REJECT',
      '',
    ]);
  });

  test('同一行出现多次时全部替换且不重复处理替换文本', () {
    final result = replaceRuleLines(
      ['DOMAIN,a.com,a.com,DIRECT'],
      'a.com',
      'x',
    );
    expect(result.occurrenceCount, 2);
    expect(result.lines.single, 'DOMAIN,x,x,DIRECT');
  });

  test('区分大小写与特殊字符按字面量处理', () {
    final insensitive = replaceRuleLines(
      ['DOMAIN,Example.COM,DIRECT'],
      'example.com',
      r'$1\路径',
    );
    expect(insensitive.lines.single, r'DOMAIN,$1\路径,DIRECT');

    final sensitive = replaceRuleLines(
      ['DOMAIN,Example.COM,DIRECT'],
      'example.com',
      'x',
      caseSensitive: true,
    );
    expect(sensitive.changed, isFalse);
  });

  test('空关键字不修改任何内容', () {
    final result = replaceRuleLines(['DOMAIN,a.com,DIRECT'], '', 'x');
    expect(result.changed, isFalse);
    expect(result.lines.single, 'DOMAIN,a.com,DIRECT');
  });
}
