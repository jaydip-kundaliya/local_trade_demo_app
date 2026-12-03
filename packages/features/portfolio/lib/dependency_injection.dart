import 'package:core_data/core_data.dart';
import 'package:get_it/get_it.dart';
import 'src/data/portfolio_repository.dart';
import 'src/presentation/portfolio_cubit.dart';
void registerPortfolioDependencies(GetIt getIt) {
  getIt.registerLazySingleton<PortfolioRepository>(()=>PortfolioRepository(getIt<OrderStore>(),getIt<TradingLocalApi>(),getIt<LivePriceStreamManager>(),ledger:getIt<OrderBookLocalApi>() as OrderBookLocalApiImpl));
  getIt.registerFactory<PortfolioCubit>(()=>PortfolioCubit(getIt<PortfolioRepository>()));
}
