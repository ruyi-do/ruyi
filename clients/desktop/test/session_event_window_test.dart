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
import 'package:ruyi_desktop/features/workbench/presentation/widgets/timeline_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_window',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Window session',
);

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_event_window_');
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

  testWidgets(
    'long sessions load a recent window and fetch older events on demand',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final events = List<EventEntity>.generate(
        5,
        (index) => EventEntity(
          seq: index,
          time: 100 + index,
          type: 'user/message',
          data: {'text': 'message-$index'},
        ),
      );
      final repo = FakeWorkbenchRepo(
        sessions: const [_session],
        sessionEvents: events,
      );
      await sl.unregister<WorkbenchRepository>();
      sl.registerSingleton<WorkbenchRepository>(repo);
      final wb = WorkbenchBloc(repository: repo, transcriptPageSize: 3);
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
      await tester.runAsync(_settle);
      await tester.pump();

      expect(repo.sessionEventPageCalls.first, (
        sessionId: 'ses_window',
        beforeSeq: null,
        limit: 3,
      ));
      expect(wb.state.session.cards.map((card) => card.body), [
        'message-2',
        'message-3',
        'message-4',
      ]);
      expect(wb.state.session.hasOlderEvents, isTrue);
      expect(find.byKey(const ValueKey('load-earlier-events')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('load-earlier-events')));
      await tester.pump();
      await tester.runAsync(_settle);
      await tester.pump();

      expect(repo.sessionEventPageCalls.last, (
        sessionId: 'ses_window',
        beforeSeq: 2,
        limit: 3,
      ));
      expect(wb.state.session.cards.map((card) => card.body), [
        'message-0',
        'message-1',
        'message-2',
        'message-3',
        'message-4',
      ]);
      expect(wb.state.session.hasOlderEvents, isFalse);
      expect(find.byKey(const ValueKey('load-earlier-events')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await wb.close();
        await host.close();
      });
    },
  );

  testWidgets(
    'focusing an older search hit backfills its page and highlights it',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final events = List<EventEntity>.generate(
        5,
        (index) => EventEntity(
          seq: index,
          time: 100 + index,
          type: 'user/message',
          data: {'text': 'focus-message-$index'},
        ),
      );
      final repo = FakeWorkbenchRepo(
        sessions: const [_session],
        sessionEvents: events,
      );
      await sl.unregister<WorkbenchRepository>();
      sl.registerSingleton<WorkbenchRepository>(repo);
      final wb = WorkbenchBloc(repository: repo, transcriptPageSize: 3);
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
      await tester.runAsync(_settle);
      await tester.pump();
      expect(wb.state.session.cards.map((card) => card.body), [
        'focus-message-2',
        'focus-message-3',
        'focus-message-4',
      ]);

      wb.add(const WorkbenchSelectSessionRequested('ses_window', focusSeq: 0));
      await tester.pump();
      await tester.runAsync(_settle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      expect(wb.state.timelineFocusSeq, 0);
      expect(wb.state.session.cards.first.body, 'focus-message-0');
      expect(wb.state.session.hasOlderEvents, isFalse);
      expect(
        find.byKey(const ValueKey('timeline-focus-highlight')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await wb.close();
        await host.close();
      });
    },
  );

  testWidgets(
    'loading earlier events keeps the reading anchor in place',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final events = List<EventEntity>.generate(
        24,
        (index) => EventEntity(
          seq: index,
          time: 100 + index,
          type: 'user/message',
          data: {'text': 'anchor-$index ${'detail ' * 24}'},
        ),
      );
      final repo = FakeWorkbenchRepo(
        sessions: const [_session],
        sessionEvents: events,
      );
      await sl.unregister<WorkbenchRepository>();
      sl.registerSingleton<WorkbenchRepository>(repo);
      final wb = WorkbenchBloc(repository: repo, transcriptPageSize: 8);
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
      await tester.runAsync(_settle);
      await tester.pump();

      expect(wb.state.session.cards.first.body, startsWith('anchor-16'));
      final timelineList = find
          .descendant(
            of: find.byType(TimelinePane),
            matching: find.byType(ListView),
          )
          .first;
      final scrollable = find
          .descendant(of: timelineList, matching: find.byType(Scrollable))
          .first;
      final pos = tester.state<ScrollableState>(scrollable).position;
      pos.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(pos.pixels, 0);
      final anchorBefore =
          tester.getTopLeft(find.textContaining('anchor-16', findRichText: true).first).dy;

      await tester.tap(find.byKey(const ValueKey('load-earlier-events')));
      await tester.pump();
      await tester.runAsync(_settle);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(pos.pixels, greaterThan(0));
      final anchorAfter = tester
          .getTopLeft(find.textContaining('anchor-16', findRichText: true).first)
          .dy;
      expect(anchorAfter, closeTo(anchorBefore, 6.0));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await wb.close();
        await host.close();
      });
    },
  );
}
