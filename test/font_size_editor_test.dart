import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nier/ui/font_size_editor.dart';

void main() {
  testWidgets('字体大小浮动按钮可进入编辑模式并打开文字调整', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final pageKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                SizedBox(
                  key: pageKey,
                  width: 800,
                  height: 600,
                  child: const Center(child: Text('示例文字')),
                ),
                FontSizeEditorLayer(
                  pageId: 'home',
                  pageKey: pageKey,
                  showControls: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.format_size));
    await tester.pumpAndSettle();
    expect(find.textContaining('点击文字单独调整'), findsOneWidget);

    await tester.tap(find.text('示例文字'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('调整文字大小'), findsOneWidget);
  });

  testWidgets('超级模式关闭时不显示浮动按钮', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final pageKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                SizedBox(key: pageKey, width: 800, height: 600),
                FontSizeEditorLayer(
                  pageId: 'home',
                  pageKey: pageKey,
                  showControls: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.format_size), findsNothing);
  });

  testWidgets('编辑提示五秒后自动消失', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final pageKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                SizedBox(key: pageKey, width: 800, height: 600),
                FontSizeEditorLayer(
                  pageId: 'home',
                  pageKey: pageKey,
                  showControls: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.format_size));
    await tester.pumpAndSettle();
    expect(find.textContaining('点击文字单独调整'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.textContaining('点击文字单独调整'), findsNothing);
  });
}
