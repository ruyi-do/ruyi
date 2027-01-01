import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/markdown_preview.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_secret_identifier',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1700000000000,
  updatedAt: 1700000000000,
  title: 'Visible title',
);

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
  await tester.pump(const Duration(milliseconds: 100));
  return (wb: wb, host: host);
}

Future<void> _openPalette(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  expect(find.byType(Dialog), findsOneWidget);
}

Future<void> _dispose(
  WidgetTester tester,
  ({WorkbenchBloc wb, HostBloc host}) h,
) async {
  h.wb.add(const WorkbenchHostDisconnected());
  await tester.pump();
  await tester.pump();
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
    tmpDir = await Directory.systemTemp.createTemp('ruyi_command_palette_');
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

  test('stripMarkdownForPreview removes fences and inline markers', () {
    expect(
      stripMarkdownForPreview('```go\nfunc main() {}\n```'),
      'func main() {}',
    );
    expect(
      stripMarkdownForPreview('## Title\n> **bold** `code`\n> more'),
      'Title bold code more',
    );
  });

  testWidgets('palette hides session ids and duplicates, and has a fixed footer',
      (tester) async {
    final repo = FakeWorkbenchRepo(
      sessions: const [_session],
      workspaceFiles: const [
        WorkspaceFileEntity(path: 'lib/store.go', name: 'store.go'),
      ],
      sessionSearchHits: const [
        SessionSearchHitEntity(
          sessionId: 'ses_secret_identifier',
          sessionTitle: 'Visible title',
          seq: 2,
          type: 'assistant/message',
          snippet: '```go\nfunc store() {}\n```',
        ),
      ],
    );
    final h = await _pump(tester, repo);
    await _openPalette(tester);

    final dialog = find.byType(Dialog);
    expect(
      find.descendant(of: dialog, matching: find.textContaining('ses_')),
      findsNothing,
    );

    final footer = find.byKey(const ValueKey('command_palette_footer'));
    expect(footer, findsOneWidget);
    expect(
      find.descendant(
        of: footer,
        matching: find.text('↑↓ Select · ⏎ Open · esc Close'),
      ),
      findsOneWidget,
    );
    expect(find.text('↑↓ · ⏎ · esc'), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'Visible');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();
    expect(
      find.descendant(of: dialog, matching: find.text('Visible title')),
      findsWidgets,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('ws · ')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('ses_')),
      findsNothing,
    );

    await tester.enterText(find.byType(TextField).last, 'store');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();

    expect(find.text('lib/store.go'), findsOneWidget);
    expect(find.text('go'), findsOneWidget);
    expect(find.text('store.go'), findsNothing);
    expect(find.text('func store() {}'), findsOneWidget);
    expect(find.textContaining('```'), findsNothing);
    expect(
      find.descendant(
        of: dialog,
        matching: find.textContaining('ses_'),
      ),
      findsNothing,
    );

    final listRect = tester.getRect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ListView &&
            widget.padding == const EdgeInsets.only(top: 4, bottom: 8),
      ),
    );
    final lastResultRect = tester.getRect(find.text('func store() {}'));
    expect(lastResultRect.bottom, lessThanOrEqualTo(listRect.bottom));
    await _dispose(tester, h);
  });
}
