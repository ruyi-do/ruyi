import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

/// Baseline desktop integration smoke suite.
///
/// Run on macOS with:
///   cd clients/desktop && flutter test integration_test/app_smoke_test.dart -d macos
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AppLocalizations resolves en and zh locales cleanly', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        darkTheme: buildRuyiDarkTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Text(context.l10n.appTitle),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ruyi'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiDarkTheme(),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Text(context.l10n.menuFile),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('文件'), findsOneWidget);
  });
}
