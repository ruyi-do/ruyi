import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/file_preview_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

void main() {
  testWidgets(
      'showRuyiFilePreview toggles Markdown Preview/Source and confirms copy',
      (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('ruyi_file_preview_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));
    final mdFile = File('${tmpDir.path}/NOTES.md');
    mdFile.writeAsStringSync('# Heading One\n\nParagraph text.\n');

    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>;
        copied = args['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showRuyiFilePreview(
                context,
                workspaceRoot: tmpDir.path,
                relativePath: 'NOTES.md',
              ),
              child: const Text('Open preview'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open preview'));
    await tester.pumpAndSettle();

    expect(find.text('Heading One'), findsOneWidget);
    expect(find.text('Paragraph text.'), findsOneWidget);

    await tester.tap(find.text('Source'));
    await tester.pumpAndSettle();
    expect(find.textContaining('# Heading One', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(copied, contains('# Heading One'));
    expect(find.byTooltip('Copied to clipboard'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.byTooltip('Copy'), findsOneWidget);
  });
}
