import 'package:core_data/core_data.dart';
import 'package:get_it/get_it.dart';
import 'src/wallet_cubit.dart';
import 'src/wallet_repository.dart';
void registerWalletDependencies(GetIt getIt) {
  getIt.registerLazySingleton<WalletRepository>(() => WalletRepository(getIt<AccountFundsLocalApi>(), getIt<OrderStore>(), getIt<KeyValueStorage>()));
  getIt.registerFactory<WalletCubit>(() => WalletCubit(getIt<WalletRepository>()));
}
