import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/ruyi_theme.dart';
import '../features/host_connection/presentation/bloc/host_bloc.dart';
import '../features/host_connection/presentation/bloc/host_event.dart';
import '../features/host_connection/presentation/bloc/host_state.dart';
import '../features/settings/presentation/cubit/settings_cubit.dart';
import '../features/settings/presentation/cubit/settings_state.dart';
import '../features/updater/presentation/cubit/update_cubit.dart';
import '../features/workbench/presentation/bloc/workbench_bloc.dart';
import '../features/workbench/presentation/bloc/workbench_event.dart';
import '../features/workbench/presentation/pages/workbench_page.dart';
import '../l10n/app_localizations.dart';
import 'di/injection.dart';

class RuyiDesktopApp extends StatelessWidget {
  const RuyiDesktopApp({super.key, this.autoConnect = true});

  final bool autoConnect;

  UpdateCubit _resolveUpdateCubit() {
    final cubit = sl<UpdateCubit>();
    if (autoConnect) {
      cubit.checkForUpdates(silent: true);
    }
    return cubit;
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider<SettingsCubit>.value(
          value: sl<SettingsCubit>(),
        ),
        BlocProvider<UpdateCubit>.value(
          value: _resolveUpdateCubit(),
        ),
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
          create: (context) {
            final wb = sl<WorkbenchBloc>();
            if (context.read<HostBloc>().state.isConnected) {
              wb.add(const WorkbenchHostConnected());
            }
            return wb;
          },
        ),
      ],
      child: BlocListener<HostBloc, HostState>(
        listenWhen: (prev, next) =>
            prev.status != next.status || prev.endpoint != next.endpoint,
        listener: (context, state) {
          final wb = context.read<WorkbenchBloc>();
          if (state.isConnected) {
            wb.add(const WorkbenchHostConnected());
          } else {
            wb.add(const WorkbenchHostDisconnected());
          }
        },
        child: BlocBuilder<SettingsCubit, SettingsState>(
          builder: (context, settings) {
            return MaterialApp(
              title: 'Ruyi',
              debugShowCheckedModeBanner: false,
              theme: buildRuyiLightTheme(config: settings.themeConfig),
              darkTheme: buildRuyiDarkTheme(config: settings.themeConfig),
              themeMode: settings.themeMode,
              locale: settings.locale,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: const WorkbenchPage(),
            );
          },
        ),
      ),
    );
  }
}
