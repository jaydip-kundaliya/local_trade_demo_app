import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:local_trade_demo_app/app/app.dart';
import 'package:local_trade_demo_app/app/dependency_injection.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppTypography.initialize();
  configureDependencies();
  await getIt<LocalNotificationService>().initialize();
  await getIt<TradingNotificationCoordinator>().start();
  await getIt<OrderExecutionEngine>().start();
  runApp(TradingApp());
}
