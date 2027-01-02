import 'dart:ui';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_event.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/sessions_sidebar.dart';

import 'support/fake_workbench_repo.dart';
import 'support/test_workbench_runtime.dart';

class _SidebarHarness {
  _SidebarHarness({required this.wb, required this.host});

  final WorkbenchBloc wb;
  final HostBloc host;
}

Widget _sidebarTree(_SidebarHarness h, {Locale locale = const Locale('zh')}) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<HostBloc>.value(value: h.host),
      BlocProvider<WorkbenchBloc>.value(value: h.wb),
    ],
    child: testMaterialApp(
      const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SessionsSidebar(width: 240),
        ),
      ),
      locale: locale,
    ),
  );
}

Future<_SidebarHarness> _pumpSidebar(
  WidgetTester tester, {
  required List<SessionEntity> sessions,
  Locale locale = const Locale('zh'),
}) async {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final repo = FakeWorkbenchRepo(sessions: sessions);
  final events = RecordingSessionEvents();
  final wb = WorkbenchBloc(repository: repo, sessionEvents: events);
  final host = HostBloc(repository: FakeHostRepository());
  addTearDown(() async {
    await wb.close();
    await host.close();
  });
  final harness = _SidebarHarness(wb: wb, host: host);
  host.add(const HostStartManagedRequested());
  wb.add(const WorkbenchHostConnected());
  await tester.pumpWidget(_sidebarTree(harness, locale: locale));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  return harness;
}

SessionEntity _recentSession({
  String id = 'ses_active',
  String title = 'Demo session',
}) {
  return SessionEntity(
    sessionId: id,
    workspaceRoots: const <String>['/tmp/ruyi-demo'],
    createdAt: 1,
    updatedAt: DateTime.now().millisecondsSinceEpoch - 5 * 60 * 1000,
    title: title,
  );
}

void main() {
  testWidgets(
    'new session row shows shortcut and dropdown together in Chinese',
    (tester) async {
      await _pumpSidebar(tester, sessions: <SessionEntity>[_recentSession()]);
      expect(find.text('新建会话'), findsOneWidget);
      expect(find.text('⌘N'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SessionsSidebar),
          matching: find.byType(PopupMenuButton<String>),
        ),
        findsOneWidget,
      );
      final newSessionMenu = find.byKey(
        const ValueKey('new_session_menu_button'),
      );
      expect(newSessionMenu, findsOneWidget);
      expect(tester.getSize(newSessionMenu), const Size(28, 28));
      expect(find.text('⌘O'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'active session row shows timestamp, swaps to menu on hover, and stays stable while open',
    (tester) async {
      await _pumpSidebar(
        tester,
        sessions: <SessionEntity>[_recentSession()],
        locale: const Locale('en'),
      );
      expect(find.text('5m'), findsOneWidget);
      expect(find.byTooltip('Session actions'), findsNothing);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(2, 2));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('Demo session')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.byTooltip('Session actions'), findsOneWidget);
      expect(find.text('5m'), findsNothing);

      final menuButton = find.descendant(
        of: find.byKey(const ValueKey('session_row_menu')),
        matching: find.byType(PopupMenuButton<String>),
      );
      expect(tester.getSize(menuButton).width, greaterThanOrEqualTo(28));
      expect(tester.getSize(menuButton).height, greaterThanOrEqualTo(28));
      await tester.tap(menuButton);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Rename'), findsOneWidget);

      await gesture.moveTo(const Offset(2, 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.text('Rename'), findsOneWidget);
      expect(find.byTooltip('Session actions'), findsOneWidget);

      await tester.tapAt(const Offset(800, 650));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Rename'), findsNothing);
      expect(find.text('5m'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('archive toggle has an icon and accent active state', (
    tester,
  ) async {
    await _pumpSidebar(tester, sessions: <SessionEntity>[_recentSession()]);
    final toggle = find.byKey(const ValueKey('sidebar_archived_toggle'));
    expect(toggle, findsOneWidget);
    final toggleHit = find.byKey(const ValueKey('sidebar_archived_toggle_hit'));
    expect(toggleHit, findsOneWidget);
    expect(tester.getSize(toggleHit).height, greaterThanOrEqualTo(28));
    expect(find.byKey(const ValueKey('sidebar_archived_icon')), findsOneWidget);
    expect(find.text('已归档'), findsOneWidget);
    final palette = tester.element(toggle).palette;

    BoxDecoration decorationOf() =>
        tester.widget<AnimatedContainer>(toggle).decoration! as BoxDecoration;
    expect(decorationOf().color, isNot(palette.accentSoft));

    await tester.tap(toggle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(decorationOf().color, palette.accentSoft);
    final label = tester.widget<Text>(find.text('已归档'));
    expect(label.style?.color, palette.accent);
    final icon = tester.widget<HugeIcon>(
      find.byKey(const ValueKey('sidebar_archived_icon')),
    );
    expect(icon.color, palette.accent);
    expect(icon.size, 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sidebar filter row uses Filter sessions copy and never shows a fake shortcut',
    (tester) async {
      final h = await _pumpSidebar(
        tester,
        sessions: <SessionEntity>[_recentSession()],
        locale: const Locale('en'),
      );
      expect(find.text('Filter sessions'), findsOneWidget);
      expect(find.text('⌘F'), findsNothing);
      expect(
        find.byTooltip(
          'Filters the session list only; press ⌘K for global search',
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(_sidebarTree(h, locale: const Locale('zh')));
      await tester.pump();
      expect(find.text('筛选会话'), findsOneWidget);
      expect(find.text('⌘F'), findsNothing);
      expect(find.byTooltip('仅筛选左侧会话列表；全局搜索用 ⌘K'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
  testWidgets(
    'session row exposes selected semantics and workspace exposes expanded',
    (tester) async {
      final sessions = [
        _recentSession(id: 'ses_1', title: 'Alpha session'),
        _recentSession(id: 'ses_2', title: 'Beta session'),
      ];
      final h = await _pumpSidebar(
        tester,
        sessions: sessions,
        locale: const Locale('en'),
      );
      h.wb.add(const WorkbenchSelectSessionRequested('ses_2'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final betaRowSemantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.text('Beta session'),
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.selected != null,
              ),
            )
            .first,
      );
      final alphaRowSemantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.text('Alpha session'),
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.selected != null,
              ),
            )
            .first,
      );
      expect(betaRowSemantics.properties.selected, isTrue);
      expect(alphaRowSemantics.properties.selected, isFalse);
      final headerFinder = find
          .ancestor(
            of: find.text('ruyi-demo'),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.expanded != null,
            ),
          )
          .first;
      expect(tester.widget<Semantics>(headerFinder).properties.expanded, isTrue);
      await tester.tap(find.text('ruyi-demo'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Semantics>(headerFinder).properties.expanded,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
