import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../theme_system/theme_system.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';

/// 日志页：实时显示内核日志，支持级别过滤与关键字搜索。
class LogsPage extends ConsumerStatefulWidget {
  const LogsPage({super.key});

  @override
  ConsumerState<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsPage> {
  int _filter = 0; // 0=全部 1=info 2=warning 3=error
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final logs = ref.watch(coreControllerProvider.select((s) => s.logs));
    final query = _query.trim().toLowerCase();
    final filtered = logs.where((log) {
      if (query.isNotEmpty && !log.message.toLowerCase().contains(query)) {
        return false;
      }
      switch (_filter) {
        case 1:
          return !log.isError && !log.isWarning;
        case 2:
          return log.isWarning;
        case 3:
          return log.isError;
        default:
          return true;
      }
    }).toList();

    return Column(
      children: [
        FancyReveal(
          index: 0,
          child: Padding(
            padding: AppLayout.pagePadding(context, top: 16, bottom: 8),
            child: Row(
              children: [
                Text('日志', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                IconButton(
                  onPressed: () => ref.read(coreControllerProvider.notifier).clearLogs(),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  tooltip: '清空',
                ),
              ],
            ),
          ),
        ),
        FancyReveal(
          index: 1,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: AppLayout.horizontalInset(context)),
            child: GlassTextField(
              controller: _searchCtrl,
              onChanged: (value) => setState(() => _query = value),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索日志内容',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close, size: 18),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        FancyReveal(
          index: 2,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: AppLayout.horizontalInset(context)),
            child: Wrap(
              spacing: 8,
              children: [
                for (var i = 0; i < 4; i++)
                  ChoiceChip(
                    label: Text(const ['全部', '信息', '警告', '错误'][i]),
                    selected: _filter == i,
                    onSelected: (_) => setState(() => _filter = i),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: FancyReveal(
                    index: 3,
                    child: Text(
                      logs.isEmpty ? '暂无日志' : '没有匹配的日志',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  reverse: true,
                  padding: AppLayout.pagePadding(context, top: 4),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final log = filtered[filtered.length - 1 - index];
                    return _LogLine(log: log);
                  },
                ),
        ),
      ],
    );
  }
}

class _LogLine extends StatelessWidget {
  const _LogLine({required this.log});

  final LogEntry log;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = log.isError
        ? scheme.error
        : log.isWarning
            ? Colors.amber
            : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: Text(
              _time(log.time),
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          SizedBox(
            width: 46,
            child: Text(
              log.level.toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
          Expanded(
            child: SelectableText(
              log.message,
              style: theme.textTheme.bodySmall?.copyWith(
                
                color: log.isError || log.isWarning ? color : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _time(DateTime time) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }
}
