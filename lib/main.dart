import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:local_trade_demo_app/app/app.dart';
import 'package:local_trade_demo_app/app/dependency_injection.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppTypography.initialize();
  configureDependencies();
  runApp(const _FinancialStartupGate());
}

/// Do not mount trading routes or start execution before financial recovery.
class _FinancialStartupGate extends StatefulWidget {
  const _FinancialStartupGate();

  @override
  State<_FinancialStartupGate> createState() => _FinancialStartupGateState();
}

class _FinancialStartupGateState extends State<_FinancialStartupGate> {
  late Future<void> _startup;

  @override
  void initState() {
    super.initState();
    _startup = _start();
  }

  Future<void> _start() async {
    final ledger = getIt<OrderBookLocalApi>() as OrderBookLocalApiImpl;
    await ledger.verifyStartupRecovery();
    await getIt<OrderStore>().initialize();
    await getIt<LocalNotificationService>().initialize();
    await getIt<TradingNotificationCoordinator>().start();
    await getIt<OrderExecutionEngine>().start();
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
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: AppSpacing.screenPadding,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: AppCard(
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
          ),
        ),
      );
    },
  );
}
