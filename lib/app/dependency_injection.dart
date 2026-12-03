import 'package:reports/reports.dart';
import 'package:fund/dependency_injection.dart';
import 'package:account_funds/account_funds.dart';
import 'package:portfolio/portfolio.dart';
import 'package:orderbook/orderbook.dart';
import 'package:search/search.dart';
import 'package:orders/dependency_injection.dart';
import 'package:profile/profile.dart';
import 'package:watchlist/watchlist.dart';
import 'package:dashboard/dashboard.dart';
import 'package:core_data/core_data.dart';
import 'package:core_data/dependency_injection.dart';
import 'package:get_it/get_it.dart';
import 'package:local_trade_demo_app/app/theme/theme_bloc.dart';
import 'package:local_trade_demo_app/app/preferences/app_preferences_bloc.dart';
import 'package:local_trade_demo_app/app/connectivity/connectivity_bloc.dart';

final getIt = GetIt.instance;

void configureDependencies() {
  if (getIt.isRegistered<TradingLocalApi>()) return;
  registerCoreDataDependencies(getIt);
  if (!getIt.isRegistered<OrderBookLocalApi>()) getIt.registerLazySingleton<OrderBookLocalApi>(() => OrderBookLocalApiImpl(getIt<KeyValueStorage>()));
  if (!getIt.isRegistered<OrderStore>()) getIt.registerLazySingleton<OrderStore>(() => OrderStore(getIt<OrderBookLocalApi>()));
  if (!getIt.isRegistered<AccountFundsLocalApi>()) getIt.registerLazySingleton<AccountFundsLocalApi>(() => AccountFundsLocalApiImpl(getIt<KeyValueStorage>(), orders: getIt<OrderStore>(), database: getIt<OrderBookLocalApi>() as OrderBookLocalApiImpl));
  if (!getIt.isRegistered<PositionService>()) getIt.registerLazySingleton<PositionService>(() => PositionServiceImpl(getIt<OrderStore>(), getIt<TradingLocalApi>(), ledger: getIt<OrderBookLocalApi>() as OrderBookLocalApiImpl));
  if (!getIt.isRegistered<OrderExecutionEngine>()) getIt.registerLazySingleton<OrderExecutionEngine>(() => OrderExecutionEngine(getIt<OrderStore>(), getIt<LivePriceStreamManager>(), getIt<TradingLocalApi>(), getIt<PositionService>(), accountFunds: getIt<AccountFundsLocalApi>()));
  if (!getIt.isRegistered<TradingNotificationCoordinator>()) getIt.registerLazySingleton<TradingNotificationCoordinator>(() => TradingNotificationCoordinator(getIt<LocalNotificationService>(), getIt<AppPreferencesRepository>(), getIt<OrderStore>()));
  registerOrdersDependencies(getIt);
  registerOrderBookDependencies(getIt);
  registerPortfolioDependencies(getIt);
  registerReportsDependencies(getIt);
  registerWalletDependencies(getIt);
  registerFundDependencies(getIt);
  registerDashboardDependencies(getIt);
  registerWatchlistDependencies(getIt);
  registerProfileDependencies(getIt);
  registerSearchDependencies(getIt);
  getIt.registerFactory<ThemeBloc>(
    () => ThemeBloc(getIt<AppPreferencesRepository>()),
  );
  getIt.registerFactory<AppPreferencesBloc>(
    () => AppPreferencesBloc(
      getIt<AppPreferencesRepository>(),
      getIt<LocalNotificationService>(),
    ),
  );
  getIt.registerFactory<ConnectivityBloc>(
    () => ConnectivityBloc(getIt<ConnectivityService>()),
  );
}
