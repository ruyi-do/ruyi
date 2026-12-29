import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/app.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';

void main() {
  setUp(() async {
    await configureDependencies();
  });

  tearDown(() async {
    await sl.reset();
  });

  testWidgets('RuyiDesktopApp renders Clean Architecture workbench with Bloc and GetIt',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
    await tester.pump();

    expect(find.text('ruyi'), findsOneWidget);
    expect(find.text('Select or create a session to begin'), findsOneWidget);

    expect(sl.isRegistered<WorkbenchBloc>(), true);
    const ev = EventEntity(seq: 0, time: 1, type: 'user/message', data: {'content': 'hi'});
    expect(ev.type, 'user/message');
    expect(const WorkbenchHostDisconnected(), isA<WorkbenchEvent>());

    // Unmount widget tree cleanly before tearDown resets GetIt.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
