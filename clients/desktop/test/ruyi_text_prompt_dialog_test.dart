import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/core/widgets/ruyi_dialog_controls.dart';

void main() {
  testWidgets(
      'showRuyiTextPromptDialog disposes controller safely across exit animation',
      (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showRuyiTextPromptDialog(
                  context: context,
                  title: 'Rename',
                  initialValue: 'initial',
                  subtitle: 'file.dart:12',
                  cancelLabel: 'Cancel',
                  confirmLabel: 'Save',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  updated title  ');
    await tester.tap(find.text('Save'));
    // Step mid-transition frames where the route is still fading out.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(result, 'updated title');
    expect(tester.takeException(), isNull);
  });
}
