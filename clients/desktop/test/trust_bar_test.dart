import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/trust_bar.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

void main() {
  testWidgets('TurnTrustBar copy button flashes inline confirmation and resets',
      (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>;
        copiedText = args['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    const stats = TurnTrustStats(
      turnIndex: 1,
      model: 'claude-sonnet',
      inputTokens: 1200,
      outputTokens: 300,
      cacheReadTokens: 900,
      durationMs: 1800,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: TurnTrustBar(
            stats: stats,
            messageText: 'All checks passed.',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Copy response'));
    await tester.pump();

    expect(copiedText, 'All checks passed.');
    expect(find.byTooltip('Copied'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.byTooltip('Copy response'), findsOneWidget);
  });

  testWidgets('TurnTrustBar footer actions meet 28px hit target and focus ring',
      (tester) async {
    const stats = TurnTrustStats(
      turnIndex: 1,
      model: 'claude-sonnet',
      inputTokens: 1200,
      outputTokens: 300,
      cacheReadTokens: 900,
      durationMs: 1800,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: TurnTrustBar(
            stats: stats,
            messageText: 'All checks passed.',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final copy = find.byTooltip('Copy response');
    expect(tester.getSize(copy), const Size(28, 28));

    BoxDecoration surfaceDecoration() => tester
        .widgetList<AnimatedContainer>(
          find.descendant(of: copy, matching: find.byType(AnimatedContainer)),
        )
        .firstWhere((widget) => widget.decoration != null)
        .decoration! as BoxDecoration;
    expect(surfaceDecoration().border, isNull);

    final target = find.descendant(of: copy, matching: find.byType(Center));
    Focus.of(tester.element(target.first)).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final palette = tester.element(copy).palette;
    final border = surfaceDecoration().border! as Border;
    expect(border.top.width, 2);
    expect(border.top.color, palette.accent);
  });
}
