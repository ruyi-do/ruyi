import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/sessions_sidebar.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _sessions = <SessionEntity>[
  SessionEntity(
    sessionId: 'ses_alpha',
    workspaceRoots: ['/tmp/alpha'],
    createdAt: 1000,
    updatedAt: 2000,
    title: 'Alpha session',
  ),
  SessionEntity(
    sessionId: 'ses_beta',
    workspaceRoots: ['/tmp/beta'],
    createdAt: 1000,
    updatedAt: 1500,
    title: 'Beta session',
  ),
];

Future<({WorkbenchBloc wb, HostBloc host})> _pump(
  WidgetTester tester,
  FakeWorkbenchRepo repo,
) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await sl.unregister<WorkbenchRepository>();
  sl.registerSingleton<WorkbenchRepository>(repo);
  final wb = WorkbenchBloc(repository: repo);
  final host = sl<HostBloc>();
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<HostBloc>.value(value: host),
        BlocProvider<WorkbenchBloc>.value(value: wb),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: buildRuyiLightTheme(),
        home: const WorkbenchPage(),
      ),
    ),
  );
  wb.add(const WorkbenchHostConnected());
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 120));
  return (wb: wb, host: host);
}

Future<void> _close(
  WidgetTester tester,
  ({WorkbenchBloc wb, HostBloc host}) h,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.runAsync(() async {
    await h.wb.close();
    await h.host.close();
  });
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_sidebar_projects_');
    await configureDependencies(
      authFilePath: '${tmpDir.path}/auth.json',
      settingsFilePath: '${tmpDir.path}/desktop_settings.json',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    await sl.reset();
    if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
  });

  testWidgets('workspace collapse persists and session counts stay visible',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: _sessions);
    var h = await _pump(tester, repo);

    expect(find.text('Alpha session'), findsNWidgets(2));
    expect(find.text('Beta session'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SessionsSidebar),
        matching: find.text('alpha'),
      ),
      findsOneWidget,
    );
    expect(find.text('beta'), findsOneWidget);

    final alphaGroup = find.descendant(
      of: find.byType(SessionsSidebar),
      matching: find.text('alpha'),
    );
    await tester.tap(alphaGroup);
    await tester.pump();
    expect(find.text('Alpha session'), findsOneWidget);
    expect(find.text('Beta session'), findsOneWidget);
    expect(find.text('1'), findsAtLeastNWidgets(2));
    await _close(tester, h);

    // A fresh widget tree restores the collapsed workspace from preferences.
    h = await _pump(tester, repo);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('Alpha session'), findsOneWidget);
    expect(find.text('Beta session'), findsOneWidget);
    expect(find.text('1'), findsAtLeastNWidgets(2));

    await tester.tap(
      find.descendant(
        of: find.byType(SessionsSidebar),
        matching: find.text('alpha'),
      ),
    );
    await tester.pump();
    expect(find.text('Alpha session'), findsNWidgets(2));
    await _close(tester, h);
  });
}
