import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/ruyi_theme.dart';
import '../features/host_connection/presentation/bloc/host_bloc.dart';
import '../features/host_connection/presentation/bloc/host_event.dart';
import '../features/host_connection/presentation/bloc/host_state.dart';
import '../features/workbench/presentation/bloc/workbench_bloc.dart';
import '../features/workbench/presentation/bloc/workbench_event.dart';
import '../features/workbench/presentation/pages/workbench_page.dart';
import 'di/injection.dart';

class RuyiDesktopApp extends StatelessWidget {
  const RuyiDesktopApp({super.key, this.autoConnect = true});

  final bool autoConnect;

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider<HostBloc>(
          create: (_) {
            final bloc = sl<HostBloc>();
            if (autoConnect) {
              bloc.add(const HostStartManagedRequested());
            }
            return bloc;
          },
        ),
        BlocProvider<WorkbenchBloc>(
          create: (_) => sl<WorkbenchBloc>(),
        ),
      ],
      child: BlocListener<HostBloc, HostState>(
        listenWhen: (prev, next) =>
            prev.status != next.status || prev.endpoint != next.endpoint,
        listener: (context, state) {
          final wb = context.read<WorkbenchBloc>();
          if (state.isConnected) {
            wb.add(const WorkbenchHostConnected());
          } else if (state.status == HostConnectionStatus.disconnected ||
              state.status == HostConnectionStatus.failure) {
            wb.add(const WorkbenchHostDisconnected());
          }
        },
        child: MaterialApp(
          title: 'ruyi',
          debugShowCheckedModeBanner: false,
          theme: buildRuyiLightTheme(),
          home: const WorkbenchPage(),
        ),
      ),
    );
  }
}
