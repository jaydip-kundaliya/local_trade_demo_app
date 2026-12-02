import 'package:profile/profile.dart';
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
              previous.preferences.priceDisplayMode != current.preferences.priceDisplayMode ||
              previous.preferences.accent != current.preferences.accent ||
              previous.preferences.highContrast != current.preferences.highContrast ||
              previous.preferences.compactDensity != current.preferences.compactDensity ||
              previous.preferences.textScale != current.preferences.textScale,
          builder: (context, state) => MarketPriceDisplayScope(
            mode: _marketPriceDisplayMode(state.preferences.priceDisplayMode),
            child: AppNavigationScope(
              navigator: navigator,
              child: MaterialApp.router(
                title: 'local_trade_demo_app',
                theme: _theme(Brightness.light, state.preferences),
                darkTheme: _theme(Brightness.dark, state.preferences),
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
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(textScaler: _ScaledTextScaler(MediaQuery.textScalerOf(context), state.preferences.textScale)),
                        child: PrivacyModeScope(enabled: state.preferences.privacyMode,
                          child: Listener(onPointerDown: (_) => getIt<AppLockController>().activity(),
                            onPointerMove: (_) => getIt<AppLockController>().activity(),
                            onPointerSignal: (_) => getIt<AppLockController>().activity(),
                            child: AppLockGate(controller: getIt<AppLockController>(), child: child ?? const SizedBox.shrink())))),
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

ThemeData _theme(Brightness brightness, AppPreferences prefs) => AppTheme.customized(brightness: brightness, accent: switch(prefs.accent) { AppAccent.pulse => null, AppAccent.violet => const Color(0xFF7957D5), AppAccent.amber => const Color(0xFFAD720D) }, highContrast:prefs.highContrast, compact:prefs.compactDensity);

class _ScaledTextScaler extends TextScaler {
  const _ScaledTextScaler(this.base, this.factor);
  final TextScaler base; final double factor;
  @override double scale(double fontSize) => base.scale(fontSize)*factor;
  @override double get textScaleFactor => base.textScaleFactor*factor;
  @override bool operator ==(Object other)=>other is _ScaledTextScaler && base==other.base && factor==other.factor;
  @override int get hashCode=>Object.hash(base,factor);
}
