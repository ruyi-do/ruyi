import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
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
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/session_error_view.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/top_toolbar.dart';

import 'support/fake_workbench_repo.dart';
import 'support/test_workbench_runtime.dart';

const _session = SessionEntity(
  sessionId: 'ses_demo',
  workspaceRoots: <String>['/tmp/ruyi-demo'],
  createdAt: 1,
  updatedAt: 1700000000000,
  mode: 'real',
  title: 'Demo',
);

Widget _pageFor(WorkbenchBloc wb, HostBloc host) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<HostBloc>.value(value: host),
      BlocProvider<WorkbenchBloc>.value(value: wb),
    ],
    child: testMaterialApp(
      const WorkbenchPage(),
      locale: const Locale('zh'),
    ),
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 5]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('SessionErrorView classifies timeout, host, and generic failures', () {
    expect(
      SessionErrorView.from(sseError: 'TimeoutException: late')!.kind,
      SessionErrorKind.timeout,
    );
    expect(
      SessionErrorView.from(hostError: 'host exited')!.kind,
      SessionErrorKind.host,
    );
    expect(
      SessionErrorView.from(sseError: 'socket closed')!.kind,
      SessionErrorKind.generic,
    );
    expect(SessionErrorView.from(), isNull);
  });

  testWidgets('timeout renders inline, hides raw details, and retry reconnects',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = FakeWorkbenchRepo(sessions: const <SessionEntity>[_session]);
    final events = RecordingSessionEvents();
    final wb = WorkbenchBloc(repository: repo, sessionEvents: events);
    final host = HostBloc(repository: FakeHostRepository());
    addTearDown(wb.close);
    addTearDown(host.close);

    await tester.pumpWidget(_pageFor(wb, host));
    host.add(const HostStartManagedRequested());
    wb.add(const WorkbenchHostConnected());
    await _pumpFrames(tester);
    expect(wb.state.activeSessionId, 'ses_demo');

    events.reconnectCalls.clear();
    wb.add(
      const WorkbenchStreamErrorOccurred(
        'ses_demo',
        'TimeoutException after 0:00:10.000000: Future not completed',
      ),
    );
    await _pumpFrames(tester);

    expect(find.byKey(const ValueKey('session_error_card')), findsOneWidget);
    expect(find.text('模型响应超时'), findsOneWidget);
    expect(find.textContaining('TimeoutException'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session_error_card')),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('status_connection_button')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TopToolbar),
        matching: find.textContaining('本地'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(TopToolbar),
        matching: find.textContaining('超时'),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('session_error_details_toggle')));
    await tester.pump();
    expect(find.textContaining('TimeoutException'), findsOneWidget);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async {
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final copy = find.byKey(const ValueKey('session_error_copy'));
    Focus.of(
      tester.element(
        find.descendant(of: copy, matching: find.byType(HugeIcon)),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final copyRing = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('session_error_copy_ring')),
    );
    final copyBorder =
        (copyRing.decoration! as BoxDecoration).border! as Border;
    expect(copyBorder.top.width, 2);
    expect(
      copyBorder.top.color,
      tester.element(copy).palette.accent,
    );
    HugeIcon copyIcon() => tester.widget<HugeIcon>(
      find.descendant(of: copy, matching: find.byType(HugeIcon)),
    );
    expect(copyIcon().icon, RuyiIcons.copy);
    await tester.tap(copy);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(copyIcon().icon, RuyiIcons.check);
    await tester.pump(const Duration(milliseconds: 1450));
    expect(copyIcon().icon, RuyiIcons.copy);

    events.reconnectCalls.clear();
    await tester.tap(find.byKey(const ValueKey('status_connection_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final retry = tester.widget<FilledButton>(
      find.byKey(const ValueKey('session_error_retry')),
    );
    expect(retry.focusNode?.hasFocus, isTrue);

    await tester.tap(find.byKey(const ValueKey('session_error_retry')));
    await _pumpFrames(tester);
    expect(events.reconnectCalls, <String>['ses_demo']);
    expect(find.byKey(const ValueKey('session_error_card')), findsNothing);
    expect(find.text('本地 · 已连接'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('host failure uses the error card and keeps only safe actions',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = FakeWorkbenchRepo(sessions: const <SessionEntity>[_session]);
    final events = RecordingSessionEvents();
    final wb = WorkbenchBloc(repository: repo, sessionEvents: events);
    final host = HostBloc(repository: FakeHostRepository(failStart: true));
    addTearDown(wb.close);
    addTearDown(host.close);

    await tester.pumpWidget(_pageFor(wb, host));
    host.add(const HostStartManagedRequested());
    wb.add(const WorkbenchHostConnected());
    await _pumpFrames(tester);

    expect(find.byKey(const ValueKey('session_error_card')), findsOneWidget);
    expect(find.text('宿主连接已断开'), findsOneWidget);
    expect(find.byKey(const ValueKey('session_error_open_host')), findsOneWidget);
    expect(find.byKey(const ValueKey('session_error_switch_model')), findsNothing);
    expect(find.text('本地 · 连接异常'), findsOneWidget);
    expect(find.textContaining('ruyi-host is not running'), findsNothing);

    final card = tester.widget<Container>(
      find.byKey(const ValueKey('session_error_card')),
    );
    final decoration = card.decoration! as BoxDecoration;
    final palette = tester
        .element(find.byKey(const ValueKey('session_error_card')))
        .palette;
    expect(decoration.color, palette.errorBg);
    expect(tester.takeException(), isNull);
  });
}
