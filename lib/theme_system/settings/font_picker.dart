import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/system_fonts.dart';
import '../glass_input.dart';

class FontPickResult {
  const FontPickResult(this.family);

  /// null 表示使用系统默认字体。
  final String? family;
}

Future<FontPickResult?> showFontPicker(
  BuildContext context, {
  String? currentFamily,
}) {
  return showModalBottomSheet<FontPickResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.82,
      child: _FontPickerSheet(currentFamily: currentFamily),
    ),
  );
}

class _FontPickerSheet extends StatefulWidget {
  const _FontPickerSheet({this.currentFamily});

  final String? currentFamily;

  @override
  State<_FontPickerSheet> createState() => _FontPickerSheetState();
}

class _FontPickerSheetState extends State<_FontPickerSheet> {
  final _searchCtrl = TextEditingController();
  late Future<List<String>> _fontsFuture;
  bool _pickingFile = false;

  @override
  void initState() {
    super.initState();
    _fontsFuture = SystemFontService.listFamilies();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    if (_pickingFile) return;
    setState(() => _pickingFile = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf', 'ttc'],
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      final family = await UserFontService.applyFontFile(path);
      if (mounted) Navigator.pop(context, FontPickResult(family));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: Text('加载字体文件失败：$error'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pickingFile = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _searchCtrl.text.trim();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              Text('选择字体', style: theme.textTheme.titleMedium),
              const Spacer(),
              TextButton(
                onPressed: _pickingFile ? null : _pickFile,
                child: _pickingFile
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('选择字体文件'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassTextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              isDense: true,
              hintText: '输入字体名称快速匹配，例如 微软雅黑 / Segoe UI',
              prefixIcon: Icon(Icons.search, size: 20),
              border: OutlineInputBorder(),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<String>>(
            future: _fontsFuture,
            builder: (context, snapshot) {
              final fonts = snapshot.data ?? const <String>[];
              final filtered = query.isEmpty
                  ? fonts
                  : fonts
                      .where((font) =>
                          font.toLowerCase().contains(query.toLowerCase()))
                      .toList();
              final items = <Widget>[
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.text_fields),
                  title: const Text('系统默认'),
                  trailing: widget.currentFamily == null
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(context, const FontPickResult(null)),
                ),
                if (query.isNotEmpty && !fonts.contains(query))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.keyboard),
                    title: Text('使用输入的名称：$query'),
                    subtitle: const Text('必须是系统中已安装的字体名称'),
                    onTap: () => Navigator.pop(context, FontPickResult(query)),
                  ),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (filtered.isEmpty)
                  const ListTile(
                    title: Text('没有匹配的系统字体'),
                    subtitle: Text('可以输入名称直接使用，或选择字体文件。'),
                  ),
                for (final font in filtered)
                  ListTile(
                    dense: true,
                    title: Text(
                      font,
                      style: TextStyle(
                        fontFamily: font,
                        fontSize: 16,
                      ),
                    ),
                    subtitle: Text(
                      'Aa 你好 123',
                      style: TextStyle(fontFamily: font, fontSize: 12),
                    ),
                    trailing: widget.currentFamily == font
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.pop(context, FontPickResult(font)),
                  ),
                if (widget.currentFamily == UserFontService.family)
                  const ListTile(
                    dense: true,
                    leading: Icon(Icons.insert_drive_file_outlined),
                    title: Text('当前使用自定义字体文件'),
                  ),
              ];
              return ListView(
                children: items,
              );
            },
          ),
        ),
      ],
    );
  }
}
