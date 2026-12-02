import 'package:search/search.dart';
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
