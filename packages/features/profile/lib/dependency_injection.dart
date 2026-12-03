import 'package:core_data/core_data.dart';
import 'package:get_it/get_it.dart';
import 'src/data/profile_repository.dart';
import 'src/presentation/profile_cubit.dart';
import 'src/security/app_lock_controller.dart';
void registerProfileDependencies(GetIt getIt) {
  getIt.registerLazySingleton<ProfileRepository>(() => ProfileRepository(getIt<KeyValueStorage>()));
  getIt.registerLazySingleton<AppLockController>(() => AppLockController(getIt<KeyValueStorage>()), dispose: (value) => value.close());
  getIt.registerFactory<ProfileCubit>(() => ProfileCubit(getIt<ProfileRepository>(), getIt<AppPreferencesRepository>()));
}
