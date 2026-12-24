import 'package:material_ui/material_ui.dart';

import '../app_theme_settings.dart';
import '../glass_input.dart';
import '../liquid_glass_settings.dart';

/// 液态玻璃参数调节面板，含实时预览。
class LiquidGlassControls extends StatefulWidget {
  const LiquidGlassControls({
    required this.settings,
    required this.enabled,
    required this.onSave,
    required this.onReset,
    super.key,
  });
  final AppThemeSettings settings;
  final bool enabled;
  final Future<void> Function(LiquidGlassParameter, double) onSave;
  final Future<void> Function() onReset;

  @override
  State<LiquidGlassControls> createState() => _LiquidGlassControlsState();
}

class _LiquidGlassControlsState extends State<LiquidGlassControls> {
  LiquidGlassSettings? _draft;
  bool _saving = false;
  bool get enabled => widget.enabled && !_saving;

  Future<void> _save(LiquidGlassParameter parameter, double value) async {
    if (!enabled) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(parameter, value);
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _draft = null;
        });
      }
    }
  }

  Future<void> _reset() async {
    if (!enabled) return;
    setState(() {
      _saving = true;
      _draft = const LiquidGlassSettings();
    });
    try {
      await widget.onReset();
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _draft = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parameters = _draft ?? widget.settings.liquidGlassSettings;
    final glassTheme = InputGlassTheme(
      enabled: true,
      radius: widget.settings.cornerRadius,
      parameters: parameters,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Theme(
          data: theme.copyWith(
            extensions: [
              ...theme.extensions.values.where(
                (extension) => extension is! InputGlassTheme,
              ),
              glassTheme,
            ],
          ),
          child: LiquidGlassInput(
            key: const ValueKey('theme-glass-preview'),
            child: TextField(
              readOnly: true,
              canRequestFocus: false,
              enableInteractiveSelection: false,
              decoration: const InputDecoration(
                labelText: '实时预览',
                hintText: '液态玻璃输入框',
                floatingLabelBehavior: FloatingLabelBehavior.always,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final parameter in LiquidGlassParameter.values) ...[
          Row(
            children: [
              Expanded(child: Text(_label(parameter))),
              const SizedBox(width: 12),
              Text(
                _format(
                  parameter,
                  parameters.valueFor(
                    parameter,
                    dark: theme.brightness == Brightness.dark,
                  ),
                ),
              ),
            ],
          ),
          Slider(
            key: ValueKey('theme-glass-${parameter.name}'),
            value: parameters.valueFor(
              parameter,
              dark: theme.brightness == Brightness.dark,
            ),
            min: parameter.min,
            max: parameter.max,
            divisions: parameter.divisions,
            label: _format(
              parameter,
              parameters.valueFor(
                parameter,
                dark: theme.brightness == Brightness.dark,
              ),
            ),
            semanticFormatterCallback: (value) =>
                '${_label(parameter)}: ${_format(parameter, value)}',
            onChanged: enabled
                ? (value) => setState(
                    () => _draft = parameters.withValue(parameter, value),
                  )
                : null,
            onChangeEnd: enabled ? (value) => _save(parameter, value) : null,
          ),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('theme-glass-reset'),
            onPressed: enabled ? _reset : null,
            icon: const Icon(Icons.restart_alt),
            label: const Text('恢复默认参数'),
          ),
        ),
        const Divider(),
      ],
    );
  }

  String _format(LiquidGlassParameter parameter, double value) =>
      parameter.isPercent
      ? '${(value * 100).round()}%'
      : value.toStringAsFixed(1);

  String _label(LiquidGlassParameter parameter) => switch (parameter) {
    LiquidGlassParameter.blur => '模糊强度',
    LiquidGlassParameter.refractionHeight => '折射厚度',
    LiquidGlassParameter.refractionAmount => '折射强度',
    LiquidGlassParameter.dispersion => '色散强度',
    LiquidGlassParameter.tintOpacity => '不透明度',
    LiquidGlassParameter.highlight => '高光强度',
  };
}
