import 'package:material_ui/material_ui.dart';

import '../../services/rule_validator.dart';

/// 带实时语法高亮的规则输入控制器：
/// 非法的行会显示为红色并带波浪下划线，类似 IDE 的语法提示。
class RuleEditingController extends TextEditingController {
  RuleEditingController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // 输入法组合期间交给默认实现，避免破坏候选词高亮。
    if (withComposing && value.composing.isValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    final baseStyle = style ?? DefaultTextStyle.of(context).style;
    final errorColor = Theme.of(context).colorScheme.error;
    final lines = text.split('\n');
    final children = <TextSpan>[];

    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final trimmed = line.trim();
      final hasError = trimmed.isNotEmpty && RuleValidator.errorFor(line) != null;
      children.add(
        TextSpan(
          text: index == lines.length - 1 ? line : '$line\n',
          style: hasError
              ? baseStyle.copyWith(
                  color: errorColor,
                  decoration: TextDecoration.underline,
                  decorationColor: errorColor,
                  decorationStyle: TextDecorationStyle.wavy,
                )
              : baseStyle,
        ),
      );
    }

    return TextSpan(style: baseStyle, children: children);
  }
}
