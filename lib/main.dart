import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:local_trade_demo_app/app/startup/financial_startup_gate.dart';
import 'package:local_trade_demo_app/app/dependency_injection.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    if (kDebugMode) FlutterError.presentError(details);
    AppErrorReporter.report('flutter.framework', details.exception,
        details.stack ?? StackTrace.current);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    AppErrorReporter.report('platform.unhandled', error, stack);
    return true;
  };
  Bloc.observer = _TradeBlocObserver();
  try {
    await AppTypography.initialize();
    configureDependencies();
    runApp(const FinancialStartupGate());
  } catch (error, stack) {
    AppErrorReporter.report('app.bootstrap', error, stack);
    runApp(const _BootstrapFailure());
  }
}

class _TradeBlocObserver extends BlocObserver {
  @override
  void onError(BlocBase<dynamic> bloc, Object error, StackTrace stackTrace) {
    AppErrorReporter.report('bloc.${bloc.runtimeType}', error, stackTrace);
    super.onError(bloc, error, stackTrace);
  }
}

class _BootstrapFailure extends StatelessWidget {
  const _BootstrapFailure();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Text('Unable to initialize the app. Restart to try again.'),
        ),
      ),
    ),
  );
}
