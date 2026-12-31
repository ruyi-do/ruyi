import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

void main() {
  testWidgets('SettingsDialog switches Extensions and Schedules tabs',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmp = Directory.systemTemp.createTempSync('ruyi_settings_widget_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final ds = SettingsLocalDataSource(settingsFilePath: '${tmp.path}/s.json');
    final cubit = SettingsCubit(localDataSource: ds);
    addTearDown(cubit.close);

    await tester.pumpWidget(
      BlocProvider<SettingsCubit>.value(
        value: cubit,
        child: MaterialApp(
          theme: buildRuyiLightTheme(),
          darkTheme: buildRuyiDarkTheme(),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SettingsDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Extensions'));
    await tester.pumpAndSettle();
    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/extensions'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Schedules'));
    await tester.pumpAndSettle();
    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/schedules.json'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Hooks'));
    await tester.pumpAndSettle();
    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/hooks.json'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
