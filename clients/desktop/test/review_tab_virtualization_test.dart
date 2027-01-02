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
import 'package:ruyi_desktop/features/workbench/domain/usecases/diff_parser.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/inspector_shell.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_review_virt',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Review virtualization session',
);

class _LargeDiffRepo extends FakeWorkbenchRepo {
  _LargeDiffRepo({super.sessions, required this.diff});

  final SnapshotDiffEntity diff;

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async => diff;
}

SnapshotDiffEntity _buildLargeDiff({int fileCount = 12, int hunkBlocksPerFile = 32}) {
  final buf = StringBuffer();
  final paths = <String>[];
  for (var f = 0; f < fileCount; f++) {
    final path = 'lib/file_$f.dart';
    paths.add(path);
    buf.writeln('diff --git a/$path b/$path');
    buf.writeln('--- a/$path');
    buf.writeln('+++ b/$path');
    buf.writeln('@@ -1,${hunkBlocksPerFile * 3} +1,${hunkBlocksPerFile * 3} @@');
    for (var i = 0; i < hunkBlocksPerFile; i++) {
      buf.writeln(' final context_${f}_$i = "unchanged_line_padding_for_virtualization_test_$i";');
      buf.writeln('-final removed_${f}_$i = computeLegacyValue($f, $i, "old_payload_segment");');
      buf.writeln('+final added_${f}_$i = computeOptimizedValue($f, $i, "new_payload_segment");');
      buf.writeln(' // trailing context line $i in $path');
    }
  }
  return SnapshotDiffEntity(
    fromSnapshotId: 'snap_from_123456',
    toSnapshotId: 'snap_to_789012',
    paths: paths,
    diff: buf.toString(),
    truncated: false,
  );
}

Finder _diffRowsFinder({String prefix = 'review-diff-row:'}) {
  return find.byWidgetPredicate(
    (widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith(prefix),
  );
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_review_virt_');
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
    'virtualizes large 1,500+ line diff and supports collapse and Unified/Split toggle',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final largeDiff = _buildLargeDiff(fileCount: 12, hunkBlocksPerFile: 32);
      // 12 files * (1 hunk + 32 * 4 lines) = 1,548 diff lines, > 64 KiB.
      expect(
        largeDiff.diff.length,
        greaterThanOrEqualTo(UnifiedDiffParser.asyncIsolateThreshold),
      );
      final totalLines = const UnifiedDiffParser()
          .parseSections(largeDiff.diff)
          .fold<int>(0, (sum, s) => sum + s.numberedLines.length);
      expect(totalLines, greaterThan(1500));

      final repo = _LargeDiffRepo(sessions: const [_session], diff: largeDiff);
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
                width: 600,
                height: 720,
                child: InspectorPane(
                  selectedTab: InspectorTabKind.review,
                  onSelectTab: (_) {},
                  width: 600,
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
          fromSnapshotId: 'snap_from_123456',
          toSnapshotId: 'snap_to_789012',
        ),
      );
      await tester.pump();

      // Wait for Isolate.run async diff parsing to settle.
      final firstHeader = find.byKey(const ValueKey('review-file-header:lib/file_0.dart'));
      for (var attempt = 0; attempt < 20; attempt++) {
        if (firstHeader.evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      expect(tester.takeException(), isNull);
      expect(firstHeader, findsOneWidget);

      // Ensure diff rows below the file header are scrolled into view.
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -320));
      await tester.pump();

      // Virtualization check: mounted diff rows must be a small viewport slice.
      final mountedUnifiedCount = _diffRowsFinder().evaluate().length;
      expect(mountedUnifiedCount, greaterThan(0));
      expect(mountedUnifiedCount, lessThan(120));

      // No nested SingleChildScrollView inside diff rows.
      expect(
        find.descendant(
          of: _diffRowsFinder(),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNothing,
      );

      // Collapse file_0 -> its diff rows disappear and file_1 header enters viewport.
      final toggleFile0 = find.byKey(const ValueKey('review-file-toggle:lib/file_0.dart'));
      final toggleSemFinder = find
          .ancestor(
            of: toggleFile0,
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.expanded != null,
            ),
          )
          .first;
      expect(tester.widget<Semantics>(toggleSemFinder).properties.expanded, isTrue);
      expect(
        tester.widget<Semantics>(toggleSemFinder).properties.label,
        'lib/file_0.dart',
      );
      await tester.tap(toggleFile0);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Semantics>(toggleSemFinder).properties.expanded, isFalse);
      expect(_diffRowsFinder(prefix: 'review-diff-row:lib/file_0.dart:'), findsNothing);
      expect(
        find.byKey(const ValueKey('review-file-header:lib/file_1.dart')),
        findsOneWidget,
      );

      // Expand file_0 again -> its unified rows reappear.
      await tester.tap(toggleFile0);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        _diffRowsFinder(prefix: 'review-diff-row:lib/file_0.dart:u:').evaluate().length,
        greaterThan(0),
      );

      // Scroll back up so the Unified/Split toggle is visible and hittable.
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 320));
      await tester.pump();

      // Switch to Split mode -> still virtualized, zero overflow/exceptions.
      await tester.tap(find.text('Split'));
      await tester.pump();
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -320));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final mountedSplitCount =
          _diffRowsFinder(prefix: 'review-diff-row:lib/file_0.dart:s:').evaluate().length;
      expect(mountedSplitCount, greaterThan(0));
      expect(_diffRowsFinder().evaluate().length, lessThan(120));

      // Switch back to Unified mode.
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 320));
      await tester.pump();
      await tester.tap(find.text('Unified'));
      await tester.pump();
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -320));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        _diffRowsFinder(prefix: 'review-diff-row:lib/file_0.dart:u:').evaluate().length,
        greaterThan(0),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await wb.close();
        await host.close();
      });
    },
  );
}
