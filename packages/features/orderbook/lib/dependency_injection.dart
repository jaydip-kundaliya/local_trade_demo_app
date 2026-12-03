import 'package:core_data/core_data.dart';
import 'package:get_it/get_it.dart';
import 'src/data/order_book_repository.dart';
import 'src/presentation/order_book_cubit.dart';
void registerOrderBookDependencies(GetIt getIt) {
  getIt.registerLazySingleton<OrderBookRepository>(() => OrderBookRepository(getIt<OrderStore>(), getIt<AccountFundsLocalApi>(), getIt<PositionService>(), getIt<TradingLocalApi>(), getIt<LivePriceStreamManager>(), getIt<KeyValueStorage>()));
  getIt.registerFactory<OrderBookCubit>(() => OrderBookCubit(getIt<OrderBookRepository>()));
}
