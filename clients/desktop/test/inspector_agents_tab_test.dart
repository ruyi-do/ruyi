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
import 'package:ruyi_desktop/features/workbench/presentation/widgets/inspector_terminal_tab.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_agents',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1,
  updatedAt: 2,
  title: 'Agents tab test',
);

class _SubagentsRepo extends FakeWorkbenchRepo {
  _SubagentsRepo({super.sessions, required this.runs});

  final List<SubagentRunEntity> runs;

  @override
  Future<List<SubagentRunEntity>> listSessionSubagents(String sessionId) async => runs;
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_agents_tab_');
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

  testWidgets('Agents sub-tab renders projected subagent runs', (tester) async {
    final repo = _SubagentsRepo(
      sessions: const [_session],
      runs: const [
        SubagentRunEntity(
          id: 'r1',
          agent: 'reviewer',
          mode: 'read',
          status: 'completed',
          ok: true,
          steps: 3,
          durationMs: 1400,
          summary: 'Checked auth flow',
        ),
      ],
    );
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
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 600,
              child: InspectorTerminalTab(
                jobsBuilder: (_) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );

    wb.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Agents'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('subagent_run_r1')), findsOneWidget);
    expect(find.text('reviewer'), findsOneWidget);
    expect(find.text('completed'), findsOneWidget);
    expect(find.text('Checked auth flow'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wb.close();
      await host.close();
    });
  });
}
