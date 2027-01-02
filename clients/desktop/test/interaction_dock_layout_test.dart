import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/interaction_dock.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _StubWorkbenchBloc extends Cubit<WorkbenchState> implements WorkbenchBloc {
  _StubWorkbenchBloc(super.initialState);

  @override
  void add(WorkbenchEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
      'pending InteractionDock inside Flexible shrink-wraps instead of taking half height',
      (tester) async {
    const approval = ApprovalEntity(
      approvalId: 'apr_1',
      toolName: 'bash',
      action: 'execute',
      resource: 'echo hi',
      reason: 'test',
      createdAt: 0,
    );
    final bloc = _StubWorkbenchBloc(
      const WorkbenchState(
        session: SessionViewState(pendingApprovals: [approval]),
      ),
    );
    addTearDown(bloc.close);

    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlocProvider<WorkbenchBloc>.value(
          value: bloc,
          child: const Scaffold(
            body: Column(
              children: [
                Expanded(child: SizedBox.expand(key: Key('timeline-stub'))),
                InteractionDock(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final timelineSize = tester.getSize(find.byKey(const Key('timeline-stub')));
    final dockSize = tester.getSize(find.byType(InteractionDock));

    expect(dockSize.height, lessThan(260));
    expect(timelineSize.height, greaterThan(740));
  });

  testWidgets('exit_plan approval card renders plan summary and allow-once only',
      (tester) async {
    const approval = ApprovalEntity(
      approvalId: 'apr_plan_exit',
      toolName: 'exit_plan',
      action: 'plan.exit',
      resource: 'plan',
      reason: 'Ship the scoped fix',
      suggestedRule: RuleEntity(action: 'plan.exit', resource: 'plan'),
      createdAt: 0,
    );
    final bloc = _StubWorkbenchBloc(
      const WorkbenchState(
        session: SessionViewState(pendingApprovals: [approval]),
      ),
    );
    addTearDown(bloc.close);

    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: buildRuyiLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlocProvider<WorkbenchBloc>.value(
          value: bloc,
          child: const Scaffold(body: InteractionDock()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Approve plan and start building'), findsOneWidget);
    expect(find.textContaining('Ship the scoped fix'), findsOneWidget);
    expect(find.text('plan'), findsNothing);
    expect(find.text('Allow Once'), findsOneWidget);
    expect(find.text('Allow Always'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approval card shows shortcut keycaps and copies resource',
      (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>;
        copiedText = args['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    const approval = ApprovalEntity(
      approvalId: 'apr_copy',
      toolName: 'bash',
      action: 'execute',
      resource: 'git status --short',
      reason: 'inspect workspace',
      createdAt: 0,
    );
    final bloc = _StubWorkbenchBloc(
      const WorkbenchState(
        session: SessionViewState(pendingApprovals: [approval]),
      ),
    );
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlocProvider<WorkbenchBloc>.value(
          value: bloc,
          child: const Scaffold(body: InteractionDock()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('⌥A'), findsOneWidget);
    expect(find.text('⌥⇧A'), findsOneWidget);
    expect(find.text('⌥D'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy resource'));
    await tester.pump();
    expect(copiedText, 'git status --short');
    expect(find.byTooltip('Copied'), findsOneWidget);

    // Advance past the confirmation flash timer so no pending timer remains.
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.byTooltip('Copy resource'), findsOneWidget);
  });

  testWidgets('multiple write and memory approvals stay inside compact dock',
      (tester) async {
    final approvals = <ApprovalEntity>[
      ApprovalEntity(
        approvalId: 'apr_write_1',
        toolName: 'write',
        action: 'write',
        resource: '/Users/example/project/${List.filled(8, 'long-segment').join('/')}/notes.txt',
        reason: 'write requires approval',
        suggestedRule: const RuleEntity(
          action: 'write',
          resource: '/Users/example/project/notes.txt',
        ),
        createdAt: 0,
      ),
      const ApprovalEntity(
        approvalId: 'apr_memory_1',
        toolName: 'memory',
        action: 'memory',
        resource: 'memory:project',
        reason: 'memory update requires approval',
        suggestedRule: RuleEntity(action: 'memory', resource: 'memory:project'),
        createdAt: 1,
      ),
      const ApprovalEntity(
        approvalId: 'apr_patch_1',
        toolName: 'patch',
        action: 'patch',
        resource: '/Users/example/project/src/main.dart',
        reason: 'write requires approval',
        suggestedRule: RuleEntity(
          action: 'patch',
          resource: '/Users/example/project/src/main.dart',
        ),
        createdAt: 2,
      ),
    ];
    final bloc = _StubWorkbenchBloc(
      WorkbenchState(
        session: SessionViewState(pendingApprovals: approvals),
      ),
    );
    addTearDown(bloc.close);

    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlocProvider<WorkbenchBloc>.value(
          value: bloc,
          child: const Scaffold(
            body: Column(
              children: [
                Expanded(child: SizedBox.expand(key: Key('timeline-stub'))),
                InteractionDock(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Risk: write'), findsNWidgets(3));
    expect(find.textContaining('Save rule: memory memory:project'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final dockSize = tester.getSize(find.byType(InteractionDock));
    expect(dockSize.height, lessThanOrEqualTo(290));
    final timelineSize = tester.getSize(find.byKey(const Key('timeline-stub')));
    expect(timelineSize.height, greaterThan(340));
  });
}
