import 'package:core_data/core_data.dart';
import 'package:get_it/get_it.dart';
import 'src/data/reports_repository.dart';
import 'src/presentation/reports_cubit.dart';
void registerReportsDependencies(GetIt getIt) {
  getIt.registerLazySingleton<ReportsRepository>(() => ReportsRepository(getIt<OrderStore>(),getIt<AccountFundsLocalApi>(),getIt<KeyValueStorage>(),ledger:getIt<OrderBookLocalApi>() as OrderBookLocalApiImpl));
  getIt.registerFactory<ReportsCubit>(()=>ReportsCubit(getIt<ReportsRepository>()));
}
