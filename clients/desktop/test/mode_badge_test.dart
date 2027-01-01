import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_event.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';

import 'support/fake_workbench_repo.dart';
import 'support/test_workbench_runtime.dart';

const _dryRunSession = SessionEntity(
  sessionId: 'ses_dry',
  workspaceRoots: <String>['/tmp/ruyi-demo'],
  createdAt: 1,
  updatedAt: 1700000000000,
  mode: 'dry-run',
  title: 'Preview work',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('dry-run badges are neutral and use 预演 across banner, topbar, and sidebar',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = FakeWorkbenchRepo(
      sessions: const <SessionEntity>[_dryRunSession],
    );
    final events = RecordingSessionEvents();
    final wb = WorkbenchBloc(repository: repo, sessionEvents: events);
    final host = HostBloc(repository: FakeHostRepository());
    addTearDown(wb.close);
    addTearDown(host.close);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: host),
          BlocProvider<WorkbenchBloc>.value(value: wb),
        ],
        child: testMaterialApp(
          const WorkbenchPage(),
          locale: const Locale('zh'),
        ),
      ),
    );
    host.add(const HostStartManagedRequested());
    wb.add(const WorkbenchHostConnected());
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    const keys = <String>[
      'mode_banner_badge',
      'topbar_mode_badge',
      'sidebar_mode_badge_ses_dry',
    ];
    final palette = tester
        .element(find.byKey(const ValueKey('mode_banner_badge')))
        .palette;
    for (final key in keys) {
      final badge = find.byKey(ValueKey(key));
      expect(badge, findsOneWidget, reason: key);
      expect(
        find.descendant(of: badge, matching: find.text('预演')),
        findsOneWidget,
        reason: key,
      );
      final decoration =
          tester.widget<Container>(badge).decoration! as BoxDecoration;
      expect(decoration.color, palette.bgSubtle, reason: key);
      expect(decoration.color, isNot(palette.warningBg), reason: key);
      final border = decoration.border! as Border;
      expect(border.top.color, palette.borderHairline, reason: key);
    }

    expect(find.text('DRY-RUN'), findsNothing);
    expect(find.text('预演模式'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
