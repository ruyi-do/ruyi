import 'package:get_it/get_it.dart';

import '../../core/host/daemon_manager.dart';
import '../../core/network/ruyi_api_client_manager.dart';
import '../../features/auth/data/datasources/auth_local_datasource.dart';
import '../../features/auth/data/repositories/auth_repository_impl.dart';
import '../../features/auth/domain/repositories/auth_repository.dart';
import '../../features/auth/presentation/cubit/auth_cubit.dart';
import '../../features/host_connection/data/repositories/host_repository_impl.dart';
import '../../features/host_connection/domain/repositories/host_repository.dart';
import '../../features/host_connection/presentation/bloc/host_bloc.dart';
import '../../features/settings/data/datasources/settings_local_datasource.dart';
import '../../features/settings/presentation/cubit/settings_cubit.dart';
import '../../features/updater/data/services/app_update_service.dart';
import '../../features/updater/presentation/cubit/update_cubit.dart';
import '../../features/workbench/data/repositories/workbench_repository_impl.dart';
import '../../features/workbench/domain/repositories/workbench_repository.dart';
import '../../features/workbench/domain/usecases/event_projector.dart';
import '../../features/workbench/presentation/bloc/workbench_bloc.dart';

final GetIt sl = GetIt.instance;

Future<void> configureDependencies({
  String? authFilePath,
  String? settingsFilePath,
  String? initialWorkspaceRoot,
}) async {
  await sl.reset();

  // Core
  sl.registerLazySingleton<RuyiApiClientManager>(RuyiApiClientManager.new);
  sl.registerLazySingleton<HostDaemonManager>(HostDaemonManager.new);
  sl.registerLazySingleton<AuthLocalDataSource>(
    () => AuthLocalDataSource(authFilePath: authFilePath),
  );
  sl.registerLazySingleton<SettingsLocalDataSource>(
    () => SettingsLocalDataSource(settingsFilePath: settingsFilePath),
  );

  // Repositories
  sl.registerLazySingleton<HostRepository>(
    () => HostRepositoryImpl(
      daemonManager: sl<HostDaemonManager>(),
      apiManager: sl<RuyiApiClientManager>(),
    ),
  );
  sl.registerLazySingleton<AuthRepository>(
    () => AuthRepositoryImpl(
      localDataSource: sl<AuthLocalDataSource>(),
      apiManager: sl<RuyiApiClientManager>(),
    ),
  );
  sl.registerLazySingleton<WorkbenchRepository>(
    () => WorkbenchRepositoryImpl(apiManager: sl<RuyiApiClientManager>()),
  );

  // Domain
  sl.registerLazySingleton<EventProjector>(EventProjector.new);

  // Presentation (Blocs / Cubits)
  sl.registerFactory<HostBloc>(
    () => HostBloc(
      repository: sl<HostRepository>(),
      initialWorkspaceRoot: initialWorkspaceRoot,
    ),
  );
  sl.registerFactory<AuthCubit>(
    () => AuthCubit(repository: sl<AuthRepository>()),
  );
  sl.registerFactory<WorkbenchBloc>(
    () => WorkbenchBloc(
      repository: sl<WorkbenchRepository>(),
      projector: sl<EventProjector>(),
    ),
  );
  final settingsCubit = SettingsCubit(
    localDataSource: sl<SettingsLocalDataSource>(),
  );
  await settingsCubit.load();
  sl.registerSingleton<SettingsCubit>(settingsCubit);

  sl.registerLazySingleton<AppUpdateService>(AppUpdateService.new);
  final updateCubit = UpdateCubit(service: sl<AppUpdateService>());
  await updateCubit.loadCurrentVersion();
  sl.registerSingleton<UpdateCubit>(updateCubit);
}
