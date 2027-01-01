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
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/timeline_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_search_nav',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Search navigation session',
);

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_search_nav_test_');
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

  testWidgets('in-conversation search navigates hits with counter and scroll', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final events = List<EventEntity>.generate(120, (index) {
      final isMatch = index % 3 == 0;
      return EventEntity(
        seq: index,
        time: 100 + index,
        type: 'user/message',
        data: {'text': isMatch ? 'needle marker $index' : 'unrelated note $index'},
      );
    });
    final repo = FakeWorkbenchRepo(sessions: const [_session], sessionEvents: events);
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
    await tester.runAsync(_settle);
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pump();

    final searchField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Search in conversation…',
    );
    expect(searchField, findsOneWidget);

    await tester.enterText(searchField, 'needle');
    await tester.pumpAndSettle();
    expect(find.text('1 / 40'), findsOneWidget);

    // The last match starts below the viewport; navigation scrolls it into view.
    final timelineRect = tester.getRect(find.byType(TimelinePane));
    final lastHit = find.textContaining('needle marker 117');
    expect(lastHit, findsNothing);

    await tester.tap(find.byKey(const ValueKey('timeline-search-next')));
    await tester.pumpAndSettle();
    expect(find.text('2 / 40'), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-focus-highlight')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timeline-search-prev')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('timeline-search-prev')));
    await tester.pumpAndSettle();
    expect(find.text('40 / 40'), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-focus-highlight')), findsOneWidget);
    final highlightRect =
        tester.getRect(find.byKey(const ValueKey('timeline-focus-highlight')));
    expect(highlightRect.top, greaterThanOrEqualTo(timelineRect.top));
    expect(highlightRect.bottom, lessThanOrEqualTo(timelineRect.bottom));

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('1 / 40'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timeline-search-clear')));
    await tester.pump();
    expect(find.byKey(const ValueKey('timeline-search-position')), findsNothing);
    expect(find.textContaining('unrelated note'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wb.close();
      await host.close();
    });
  });
}
