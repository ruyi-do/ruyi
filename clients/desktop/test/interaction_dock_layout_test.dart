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
}
