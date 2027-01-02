import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/workbench_panel_layout.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/composer_bar.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/icon_rail.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/inspector_shell.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/sessions_sidebar.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_workbench_repo.dart';

void main() {
  group('WorkbenchPanelLayout.resolve', () {
    test('keeps both side panels when wide enough for minChatWidth', () {
      final layout = WorkbenchPanelLayout.resolve(
        bodyWidth: 1440 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
      );

      expect(layout.sidebarOpen, isTrue);
      expect(layout.sidebarWidth, 240);
      expect(layout.inspectorOpen, isTrue);
      expect(layout.inspectorWidth, 330);
    });

    test('collapses left sidebar first before shrinking center timeline below minChatWidth', () {
      final layout = WorkbenchPanelLayout.resolve(
        bodyWidth: 1150 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
      );

      expect(layout.sidebarOpen, isFalse);
      expect(layout.sidebarWidth, 0);
      expect(layout.inspectorOpen, isTrue);
      expect(layout.inspectorWidth, 330);
    });

    test('collapses right inspector too when window keeps shrinking', () {
      final layout = WorkbenchPanelLayout.resolve(
        bodyWidth: 980 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
      );

      expect(layout.sidebarOpen, isFalse);
      expect(layout.sidebarWidth, 0);
      expect(layout.inspectorOpen, isFalse);
      expect(layout.inspectorWidth, 0);
    });

    test('keeps left sidebar open at 980px when inspector is closed', () {
      final layout = WorkbenchPanelLayout.resolve(
        bodyWidth: 980 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: false,
        desiredInspectorWidth: 330,
      );

      expect(layout.sidebarOpen, isTrue);
      expect(layout.sidebarWidth, 240);
      expect(layout.inspectorOpen, isFalse);
    });

    test('applies hysteresis when reopening auto-collapsed panels to prevent drag flicker', () {
      // With minChatWidth=640, sidebar=240, handle=6, inspector=330, margin=8, rail=52:
      // Collapse below 1276px; stay collapsed until >= 1300px (+24px).
      final staySidebarCollapsed = WorkbenchPanelLayout.resolve(
        bodyWidth: 1285 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
        sidebarAutoCollapsed: true,
      );
      expect(staySidebarCollapsed.sidebarOpen, isFalse);
      expect(staySidebarCollapsed.inspectorOpen, isTrue);

      final reopenSidebar = WorkbenchPanelLayout.resolve(
        bodyWidth: 1300 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
        sidebarAutoCollapsed: true,
      );
      expect(reopenSidebar.sidebarOpen, isTrue);
      expect(reopenSidebar.inspectorOpen, isTrue);

      // Inspector collapses below 1030px; stays collapsed until >= 1054px (+24px).
      final stayInspectorCollapsed = WorkbenchPanelLayout.resolve(
        bodyWidth: 1040 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
        sidebarAutoCollapsed: true,
        inspectorAutoCollapsed: true,
      );
      expect(stayInspectorCollapsed.sidebarOpen, isFalse);
      expect(stayInspectorCollapsed.inspectorOpen, isFalse);

      final reopenInspector = WorkbenchPanelLayout.resolve(
        bodyWidth: 1054 - WorkbenchPanelLayout.iconRailWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: 240,
        wantInspectorOpen: true,
        desiredInspectorWidth: 330,
        sidebarAutoCollapsed: true,
        inspectorAutoCollapsed: true,
      );
      expect(reopenInspector.sidebarOpen, isFalse);
      expect(reopenInspector.inspectorOpen, isTrue);
    });
  });

  group('WorkbenchPage progressive collapse', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('ruyi_responsive_layout_test_');
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await configureDependencies(
        authFilePath: '${tmpDir.path}/auth.json',
        settingsFilePath: '${tmpDir.path}/desktop_settings.json',
      );
    });

    tearDown(() async {
      await sl.reset();
      if (tmpDir.existsSync()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
      'collapses left sidebar first, then right inspector, and restores on widen without losing state',
      (tester) async {
        final repo = FakeWorkbenchRepo(
          sessions: const [
            SessionEntity(
              sessionId: 'ses_1',
              workspaceRoots: <String>['/tmp/ws'],
              createdAt: 1,
              updatedAt: 1,
              title: 'Responsive Test Session',
            ),
          ],
        );
        sl.unregister<WorkbenchRepository>();
        sl.registerSingleton<WorkbenchRepository>(repo);

        final wbBloc = WorkbenchBloc(repository: repo);
        final hostBloc = sl<HostBloc>();

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<HostBloc>.value(value: hostBloc),
              BlocProvider<WorkbenchBloc>.value(value: wbBloc),
            ],
            child: MaterialApp(
              theme: buildRuyiLightTheme(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const WorkbenchPage(),
            ),
          ),
        );
        wbBloc.add(const WorkbenchHostConnected());
        await tester.pump();
        await tester.pump();
        wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.files));
        await tester.pumpAndSettle();

        // Wide window: both panels open.
        expect(find.byType(SessionsSidebar), findsOneWidget);
        expect(find.byType(InspectorPane), findsOneWidget);
        expect(find.byTooltip('Hide Sidebar'), findsOneWidget);

        // Shrink to medium width: left sidebar collapses first, inspector stays open.
        tester.view.physicalSize = const Size(1150, 900);
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsNothing);
        expect(find.byType(InspectorPane), findsOneWidget);
        expect(find.byTooltip('Show Sidebar'), findsOneWidget);
        final collapsedCardRect = tester.getRect(
          find.byKey(const ValueKey('workbench_canvas_card')),
        );
        final collapsedRailRect = tester.getRect(find.byType(IconRail));
        final collapsedComposerRect = tester.getRect(find.byType(ComposerBar));
        // Canvas background extends behind the rail with symmetric outer margins.
        expect(
          collapsedCardRect.left,
          WorkbenchPanelLayout.collapsedCanvasLeftMargin,
        );
        expect(
          1150 - collapsedCardRect.right,
          WorkbenchPanelLayout.canvasRightMargin,
        );
        expect(collapsedRailRect.left, collapsedCardRect.left);
        expect(
          collapsedRailRect.width,
          WorkbenchPanelLayout.collapsedIconRailWidth,
        );
        // Composer outer bar spans the full card width (seamless divider/bg).
        expect(collapsedComposerRect.left, collapsedCardRect.left);
        expect(collapsedComposerRect.right, lessThanOrEqualTo(collapsedCardRect.right));
        // Inner composer content still clears the floating rail at 1150px.
        final innerComposerPadding = tester.widget<Container>(
          find.byKey(const ValueKey('composer_inner_padding')),
        );
        final resolvedPadding = innerComposerPadding.padding!
            .resolve(TextDirection.ltr);
        expect(
          collapsedCardRect.left + resolvedPadding.left,
          greaterThanOrEqualTo(collapsedRailRect.right),
        );
        expect(
          collapsedCardRect.bottom,
          collapsedRailRect.bottom,
        );
        expect(
          tester.getSize(find.byType(ComposerBar)).width,
          greaterThanOrEqualTo(WorkbenchPanelLayout.minChatWidth),
        );

        // Shrink further: right inspector collapses too.
        tester.view.physicalSize = const Size(980, 640);
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsNothing);
        expect(find.byType(InspectorPane), findsNothing);
        expect(
          tester.getSize(find.byType(ComposerBar)).width,
          greaterThanOrEqualTo(WorkbenchPanelLayout.minChatWidth),
        );

        // Widen back to medium: inspector automatically restores first.
        tester.view.physicalSize = const Size(1150, 900);
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsNothing);
        expect(find.byType(InspectorPane), findsOneWidget);

        // Clicking Show Sidebar while auto-collapsed yields the inspector on first click.
        await tester.tap(find.byTooltip('Show Sidebar'));
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsOneWidget);
        expect(find.byType(InspectorPane), findsNothing);
        final openCardRect = tester.getRect(
          find.byKey(const ValueKey('workbench_canvas_card')),
        );
        final openRailRect = tester.getRect(find.byType(IconRail));
        expect(openRailRect.left, 0);
        expect(openRailRect.width, WorkbenchPanelLayout.iconRailWidth);
        expect(openCardRect.left, greaterThan(openRailRect.right));

        // Re-open inspector and widen past hysteresis threshold: both panels appear together again.
        wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.files));
        tester.view.physicalSize = const Size(1440, 900);
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsOneWidget);
        expect(find.byType(InspectorPane), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          await wbBloc.close();
          await hostBloc.close();
        });
      },
    );

    testWidgets(
      'keeps left sidebar visible and opens inspector as overlay drawer at 980px where it cannot dock',
      (tester) async {
        final repo = FakeWorkbenchRepo(
          sessions: const [
            SessionEntity(
              sessionId: 'ses_narrow',
              workspaceRoots: <String>['/tmp/ws'],
              createdAt: 1,
              updatedAt: 1,
              title: 'Narrow Window Session',
            ),
          ],
        );
        sl.unregister<WorkbenchRepository>();
        sl.registerSingleton<WorkbenchRepository>(repo);

        final wbBloc = WorkbenchBloc(repository: repo);
        final hostBloc = sl<HostBloc>();

        tester.view.physicalSize = const Size(980, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<HostBloc>.value(value: hostBloc),
              BlocProvider<WorkbenchBloc>.value(value: wbBloc),
            ],
            child: MaterialApp(
              theme: buildRuyiLightTheme(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const WorkbenchPage(),
            ),
          ),
        );
        wbBloc.add(const WorkbenchHostConnected());
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsOneWidget);
        expect(find.byType(InspectorPane), findsNothing);

        // Tapping the inspector toggle at 980px opens a dismissible overlay drawer without collapsing the sidebar.
        await tester.tap(find.byTooltip('Toggle Inspector'));
        await tester.pumpAndSettle();

        expect(find.byType(SessionsSidebar), findsOneWidget);
        expect(find.byKey(const ValueKey('inspector_overlay_drawer')), findsOneWidget);
        expect(find.byKey(const ValueKey('inspector_overlay_scrim')), findsOneWidget);
        expect(find.byType(InspectorPane), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Tapping the scrim dismisses the overlay drawer cleanly.
        await tester.tapAt(const Offset(40, 200));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('inspector_overlay_drawer')), findsNothing);
        expect(find.byType(InspectorPane), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          await wbBloc.close();
          await hostBloc.close();
        });
      },
    );
  });
}
