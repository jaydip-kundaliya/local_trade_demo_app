import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../app.dart';
import '../dependency_injection.dart';

/// Do not mount trading routes or start execution before financial recovery.
class FinancialStartupGate extends StatefulWidget {
  const FinancialStartupGate();

  @override
  State<FinancialStartupGate> createState() => FinancialStartupGateState();
}

class FinancialStartupGateState extends State<FinancialStartupGate> {
  late Future<void> _startup;
  ThemeMode _themeMode = ThemeMode.dark;

  @override
  void initState() {
    super.initState();
    _startup = _start();
  }

  Future<void> _start() async {
    try {
    final preferences = await getIt<AppPreferencesRepository>().getPreferences();
    if (mounted) setState(() => _themeMode = switch (preferences.themeMode) {
      AppThemeMode.dark => ThemeMode.dark,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.system => ThemeMode.system,
    });
    await getIt<LivePriceStreamManager>().restoreQuotes();
    final ledger = getIt<OrderBookLocalApi>() as OrderBookLocalApiImpl;
    await ledger.verifyStartupRecovery();
    await getIt<OrderStore>().initialize();
    await getIt<LocalNotificationService>().initialize();
    await getIt<TradingNotificationCoordinator>().start();
    await getIt<OrderExecutionEngine>().start();
    } catch (error, stack) {
      AppErrorReporter.report('app.financialStartup', error, stack);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _startup,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done && !snapshot.hasError) {
        return TradingApp();
      }
      final failed = snapshot.connectionState == ConnectionState.done && snapshot.hasError;
      return MaterialApp(
        title: 'local_trade_demo_app',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: _themeMode,
        home: Builder(builder: (context) => Scaffold(
          backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF000000) : null,
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: AppSpacing.screenPadding,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(failed ? 'Startup recovery required' : 'Checking trading records',
                          style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: AppSpacing.md),
                        Text(failed
                          ? 'The app could not safely initialize trading. Trading is blocked. Existing records have not been reset. Retry, or contact support if the problem persists.'
                          : 'Verifying committed orders and account balances before trading starts.'),
                        const SizedBox(height: AppSpacing.lg),
                        if (failed)
                          AppButton(label: 'Retry verification', expand: true,
                            onPressed: () => setState(() { _startup = _start(); }))
                        else
                          const Center(child: CircularProgressIndicator()),
                      ],
                    ),
                ),
              ),
            ),
          ),
        )),
      );
    },
  );
}
