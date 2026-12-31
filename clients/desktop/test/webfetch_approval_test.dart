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
  testWidgets('webfetch approval shows network risk and wraps long URLs', (tester) async {
    final longUrl = 'https://example.com/${List.filled(30, 'very-long-path-segment').join('/')}';
    final approval = ApprovalEntity(
      approvalId: 'apr_web_1',
      toolName: 'webfetch',
      action: 'webfetch',
      resource: longUrl,
      reason: 'webfetch accesses an external site; returned content is untrusted',
      suggestedRule: const RuleEntity(action: 'webfetch', resource: 'https://example.com/*'),
      createdAt: 0,
    );
    final bloc = _StubWorkbenchBloc(
      WorkbenchState(
        session: SessionViewState(pendingApprovals: [approval]),
      ),
    );
    addTearDown(bloc.close);

    tester.view.physicalSize = const Size(760, 900);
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
          child: const Scaffold(body: InteractionDock()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Risk: network'), findsOneWidget);
    expect(find.text('Allow Once'), findsOneWidget);
    expect(find.text('Allow Always'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final dockSize = tester.getSize(find.byType(InteractionDock));
    expect(dockSize.height, lessThanOrEqualTo(280));
  });
}
