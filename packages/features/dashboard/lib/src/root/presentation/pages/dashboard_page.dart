import 'package:navigation_contract/navigation_contract.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:core_data/core_data.dart';

import '../../../heat_map/presentation/bloc/market_heat_map_bloc.dart';
import '../../../heat_map/presentation/bloc/market_heat_map_event.dart';
import '../../../market/presentation/bloc/market_bloc.dart';
import '../../../market/presentation/bloc/market_event.dart';
import '../widgets/dashboard_content.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({this.onToggleTheme, this.navigator, super.key});
  final VoidCallback? onToggleTheme;
  final AppNavigator? navigator;


  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) =>
              GetIt.instance<MarketBloc>()..add(const MarketStarted()),
        ),
        BlocProvider(
          create: (_) =>
              GetIt.instance<MarketHeatMapBloc>()
                ..add(const MarketHeatMapStarted(TradeExchange.nse)),
        ),
      ],
      child: DashboardContent(onToggleTheme: onToggleTheme, navigator: navigator),
    );
  }
}
