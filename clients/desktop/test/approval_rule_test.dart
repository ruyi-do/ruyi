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
import 'package:ruyi_desktop/features/workbench/presentation/widgets/composer_bar.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_safe',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Safety session',
);

const _approval = ApprovalEntity(
  approvalId: 'appr_1',
  toolName: 'shell',
  action: 'shell.exec',
  resource: 'echo hi',
  suggestedRule: RuleEntity(action: 'shell.exec', resource: 'echo hi'),
  createdAt: 1000,
);

const _rule = RuleEntity(ruleId: 'rule_1', action: 'fs.write', resource: 'notes.txt');

Future<void> _tapWithModifier(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(modifier);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump(const Duration(milliseconds: 30));
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_approval_rule_test_');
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

  testWidgets('Cmd+Backspace no longer denies approvals; Alt+A/Alt+Shift+A/Alt+D do',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = FakeWorkbenchRepo(
      sessions: const [_session],
      approvals: const [_approval],
      savedRules: const [_rule],
    );
    await sl.unregister<WorkbenchRepository>();
    sl.registerSingleton<WorkbenchRepository>(repo);
    final wbBloc = WorkbenchBloc(repository: repo);
    final hostBloc = sl<HostBloc>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: hostBloc),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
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
    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 150));
    expect(wbBloc.state.pendingApprovals, hasLength(1));

    final composer = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byType(TextField),
    ).first;
    await tester.tap(composer);
    await tester.pump();
    await tester.enterText(composer, 'draft text');
    await tester.pump();
    await _tapWithModifier(tester, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.backspace);
    expect(repo.approvalCalls, isEmpty, reason: 'Cmd+Backspace must not decide approvals');

    await _tapWithModifier(tester, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.keyA);
    expect(repo.approvalCalls, hasLength(1));
    expect(repo.approvalCalls.last.decision, 'allow');
    expect(repo.approvalCalls.last.savedRule, isNull);

    await _tapWithModifier(
      tester,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.keyA,
      shift: true,
    );
    expect(repo.approvalCalls, hasLength(2));
    expect(repo.approvalCalls.last.decision, 'allow');
    expect(repo.approvalCalls.last.savedRule, isNotNull);

    await _tapWithModifier(tester, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.keyD);
    expect(repo.approvalCalls, hasLength(3));
    expect(repo.approvalCalls.last.decision, 'deny');

    // Saved permission rules can be inspected and revoked from Overview.
    expect(wbBloc.state.savedRules, hasLength(1));
    await tester.tap(find.text('Saved permission rules (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('fs.write'), findsOneWidget);
    await tester.tap(find.byTooltip('Revoke rule'));
    await tester.pump();
    expect(repo.removedRules, hasLength(1));
    expect(repo.removedRules.first.ruleId, 'rule_1');
    // Removing a rule reports terminal feedback in state.
    expect(wbBloc.state.actionFeedback, contains('Saved rule removed'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  test('commit handler emits terminal success feedback', () async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final bloc = WorkbenchBloc(repository: repo);
    bloc.add(const WorkbenchHostConnected());
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    bloc.add(const WorkbenchCommitWorkspaceRequested(message: 'feat: commit'));
    for (var i = 0; i < 15; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(repo.commitCalls, hasLength(1));
    expect(bloc.state.actionFeedback, 'Committed abc1234 on main');
    expect(bloc.state.actionFeedbackIsError, isFalse);
    await bloc.close();
  });
}
