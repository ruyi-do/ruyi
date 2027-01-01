import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/inspector_shell.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_review_mvp',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Review MVP session',
);

const _sampleDiff = SnapshotDiffEntity(
  fromSnapshotId: 'snap_a',
  toSnapshotId: 'snap_b',
  paths: ['lib/a.dart'],
  diff: '''diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,3 +1,3 @@
 final keep = 1;
-final oldVal = 2;
+final newVal = 3;
''',
  truncated: false,
);

class _SampleDiffRepo extends FakeWorkbenchRepo {
  _SampleDiffRepo({super.sessions});

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async => _sampleDiff;
}

Future<({WorkbenchBloc wb, HostBloc host})> _pumpReview(
  WidgetTester tester, {
  required double width,
}) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final repo = _SampleDiffRepo(sessions: const [_session]);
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
            width: width,
            height: 720,
            child: InspectorPane(
              selectedTab: InspectorTabKind.review,
              onSelectTab: (_) {},
              width: width,
            ),
          ),
        ),
      ),
    ),
  );

  wb.add(const WorkbenchHostConnected());
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  wb.add(
    const WorkbenchSnapshotDiffRequested(
      fromSnapshotId: 'snap_a',
      toSnapshotId: 'snap_b',
    ),
  );
  await tester.pumpAndSettle();
  return (wb: wb, host: host);
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_review_mvp_');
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

  testWidgets('narrow review pane disables Split mode and keeps Unified rows',
      (tester) async {
    final h = await _pumpReview(tester, width: 360);

    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('review-diff-row:lib/a.dart:s:0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('review-diff-row:lib/a.dart:u:0')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await h.wb.close();
      await h.host.close();
    });
  });

  testWidgets('hovering a code line reveals comment button', (tester) async {
    final h = await _pumpReview(tester, width: 420);

    final addedRow = find.byKey(const ValueKey('review-diff-row:lib/a.dart:u:3'));
    expect(addedRow, findsOneWidget);
    expect(
      find.descendant(of: addedRow, matching: find.byType(Tooltip)),
      findsNothing,
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(addedRow));
    await tester.pump();

    expect(
      find.descendant(of: addedRow, matching: find.byType(Tooltip)),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await h.wb.close();
      await h.host.close();
    });
  });
}
