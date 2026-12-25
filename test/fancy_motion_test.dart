import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nier/services/ui_motion_settings.dart';
import 'package:nier/ui/fancy_motion.dart';

void main() {
  group('SpringCurve', () {
    test('starts at 0, ends at 1, and overshoots for underdamped spring', () {
      const curve = JellyMotion.bouncyCurve;
      expect(curve.transform(0), 0);
      expect(curve.transform(1), 1);

      var sawOvershoot = false;
      for (var i = 1; i < 40; i++) {
        if (curve.transform(i / 40) > 1.0) {
          sawOvershoot = true;
          break;
        }
      }
      expect(sawOvershoot, isTrue);
    });
  });

  group('Jelly widgets', () {
    testWidgets('JellyTap renders child and handles press/release',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            fancyAnimationsProvider.overrideWith(
              (ref) => _FixedMotionController(true),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: JellyTap(
                  pressedScale: 0.92,
                  child: TextButton(
                    onPressed: () => tapped = true,
                    child: const Text('Press me'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Press me'));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });

    testWidgets('showJellyDialog opens and closes cleanly', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            fancyAnimationsProvider.overrideWith(
              (ref) => _FixedMotionController(true),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showJellyDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(title: Text('Jelly')),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Jelly'), findsOneWidget);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Jelly'), findsNothing);
    });
  });
}

class _FixedMotionController extends UiMotionSettingsController {
  _FixedMotionController(bool initial) {
    state = initial;
  }
}
