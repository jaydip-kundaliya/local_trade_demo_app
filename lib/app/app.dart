import 'package:core_ui/core_ui.dart';
import 'package:core_data/core_data.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:local_trade_demo_app/app/navigation/app_navigation_scope.dart';
import 'package:local_trade_demo_app/app/navigation/app_navigator_impl.dart';
import 'package:local_trade_demo_app/app/router/app_router.dart';
import 'package:local_trade_demo_app/app/dependency_injection.dart';
import 'package:local_trade_demo_app/app/preferences/app_preferences_bloc.dart';
import 'package:local_trade_demo_app/app/connectivity/app_connectivity_lifecycle.dart';
import 'package:local_trade_demo_app/app/connectivity/connectivity_bloc.dart';
import 'package:local_trade_demo_app/app/connectivity/connectivity_event.dart';

class TradingApp extends StatelessWidget {
  factory TradingApp({Key? key, AppRouter? router}) {
    configureDependencies();
    final appRouter = router ?? AppRouter();
    return TradingApp._(
      key: key,
      router: appRouter,
      navigator: AppNavigatorImpl(appRouter),
    );
  }

  const TradingApp._({
    super.key,
    required this.router,
    required this.navigator,
  });

  final AppRouter router;
  final AppNavigatorImpl navigator;

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) =>
              getIt<AppPreferencesBloc>()..add(const AppPreferencesStarted()),
        ),
        BlocProvider(
          create: (_) =>
              getIt<ConnectivityBloc>()..add(const ConnectivityStarted()),
        ),
      ],
      child: AppConnectivityLifecycle(
        child: BlocBuilder<AppPreferencesBloc, AppPreferencesState>(
          buildWhen: (previous, current) =>
              previous.preferences.privacyMode != current.preferences.privacyMode ||
              previous.preferences.themeMode != current.preferences.themeMode ||
              previous.preferences.priceDisplayMode !=
                  current.preferences.priceDisplayMode,
          builder: (context, state) => MarketPriceDisplayScope(
            mode: _marketPriceDisplayMode(state.preferences.priceDisplayMode),
            child: AppNavigationScope(
              navigator: navigator,
              child: MaterialApp.router(
                title: 'local_trade_demo_app',
                theme: AppTheme.light,
                darkTheme: AppTheme.dark,
                themeMode: _flutterThemeMode(state.preferences.themeMode),
                themeAnimationDuration: AppMotion.medium,
                routerConfig: router.config(),
                builder: (context, child) =>
                    BlocListener<AppPreferencesBloc, AppPreferencesState>(
                      listenWhen: (previous, current) =>
                          previous.errorMessage != current.errorMessage &&
                          current.errorMessage != null,
                      listener: (context, state) {
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          SnackBar(content: Text(state.errorMessage!)),
                        );
                      },
                      child: PrivacyModeScope(enabled: state.preferences.privacyMode, child: child ?? const SizedBox.shrink()),
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

ThemeMode _flutterThemeMode(AppThemeMode mode) => switch (mode) {
  AppThemeMode.system => ThemeMode.system,
  AppThemeMode.light => ThemeMode.light,
  AppThemeMode.dark => ThemeMode.dark,
};

MarketPriceDisplayMode _marketPriceDisplayMode(PriceDisplayMode mode) =>
    switch (mode) {
      PriceDisplayMode.absoluteAndPercent =>
        MarketPriceDisplayMode.absoluteAndPercent,
      PriceDisplayMode.percentOnly => MarketPriceDisplayMode.percentOnly,
      PriceDisplayMode.absoluteOnly => MarketPriceDisplayMode.absoluteOnly,
    };
