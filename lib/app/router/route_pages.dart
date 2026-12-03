import 'package:reports/reports.dart';
import 'package:account_funds/account_funds.dart';
import 'package:fund/fund.dart';
import 'package:portfolio/portfolio.dart';
import 'package:orderbook/orderbook.dart';
import 'package:auto_route/auto_route.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import 'package:dashboard/dashboard.dart';
import 'package:watchlist/watchlist.dart';
import 'package:profile/profile.dart';
import 'package:search/search.dart';
import 'package:orders/orders.dart';
import 'package:navigation_contract/navigation_contract.dart';
import '../navigation/app_navigation_scope.dart';
import '../preferences/app_preferences_bloc.dart';

@RoutePage(name: 'DashboardRoute')
class DashboardRoutePage extends StatelessWidget {
  const DashboardRoutePage({super.key});
  @override Widget build(BuildContext context) => DashboardPage(
    navigator: AppNavigationScope.of(context),
    onToggleTheme: () => context.read<AppPreferencesBloc>().add(
      AppThemeModeChanged(Theme.of(context).brightness == Brightness.dark
          ? AppThemeMode.light : AppThemeMode.dark)),
  );
}
@RoutePage(name: 'WatchlistRoute')
class WatchlistRoutePage extends StatelessWidget {
  const WatchlistRoutePage({super.key});
  @override Widget build(BuildContext context) => WatchlistPage(navigator: AppNavigationScope.of(context));
}
@RoutePage(name: 'OrderBookRoute')
class OrderBookRoutePage extends StatelessWidget {
  const OrderBookRoutePage({super.key});
  @override Widget build(BuildContext context) => OrderBookPage(navigator: AppNavigationScope.of(context));
}
@RoutePage(name: 'PortfolioRoute')
class PortfolioRoutePage extends StatelessWidget {
  const PortfolioRoutePage({super.key});
  @override Widget build(BuildContext context) => PortfolioPage(navigator: AppNavigationScope.of(context));
}
@RoutePage(name: 'ProfileRoute')
class ProfileRoutePage extends StatelessWidget {
  const ProfileRoutePage({super.key});
  @override Widget build(BuildContext context) {
    final state = context.watch<AppPreferencesBloc>().state;
    return ProfilePage(
      navigator: AppNavigationScope.of(context),
      onNotificationsChanged: (v) => context.read<AppPreferencesBloc>().add(AppNotificationsChanged(v)),
      notificationPermissionBlocked: state.notificationPermission != NotificationPermissionStatus.authorized,
    );
  }
}
@RoutePage(name: 'SearchRoute')
class SearchRoutePage extends StatelessWidget {
  const SearchRoutePage({this.request = const SearchRequest()});
  final SearchRequest request;
  @override Widget build(BuildContext context) => SearchScreen(request: request, navigator: AppNavigationScope.of(context));
}

@RoutePage(name: 'LicenceRoute')
class LicenceRoutePage extends StatelessWidget {
  const LicenceRoutePage({super.key});
  @override Widget build(BuildContext context) => const LicenceScreen();
}

@RoutePage(name: 'OrderEntryRoute')
class OrderEntryRoutePage extends StatelessWidget {
  const OrderEntryRoutePage({required this.fundId, required this.exchange, this.side, this.previousOrder, this.initialProduct, super.key});
  final String fundId;
  final TradeExchange exchange;
  final TradeSide? side;
  final OrderDto? previousOrder;
  final String? initialProduct;
  @override Widget build(BuildContext context) => OrdersScreen(fundId: fundId, exchange: exchange, side: side, previousOrder: previousOrder, initialProduct: initialProduct, navigator: AppNavigationScope.of(context));
}

@RoutePage(name: 'FundDetailsRoute')
class FundDetailsRoutePage extends StatelessWidget {
  const FundDetailsRoutePage({required this.fundId, required this.exchange, super.key});
  final String fundId;
  final TradeExchange exchange;
  @override Widget build(BuildContext context) => FundPage(fundId: fundId, exchange: exchange, navigator: AppNavigationScope.of(context));
}

@RoutePage(name: 'RelatedInstrumentsRoute')
class RelatedInstrumentsRoutePage extends StatelessWidget {
  const RelatedInstrumentsRoutePage({required this.fundId, required this.exchange, super.key});
  final String fundId;
  final TradeExchange exchange;
  @override Widget build(BuildContext context) => RelatedInstrumentsScreen(fundId: fundId, exchange: exchange, navigator: AppNavigationScope.of(context));
}

@RoutePage(name: 'AccountFundsRoute')
class AccountFundsRoutePage extends StatelessWidget {
  const AccountFundsRoutePage({super.key});
  @override Widget build(BuildContext context) => WalletPage(navigator: AppNavigationScope.of(context));
}

@RoutePage(name: 'ReportsRoute')
class ReportsRoutePage extends StatelessWidget {
  const ReportsRoutePage({super.key});
  @override Widget build(BuildContext context) => ReportsPage(navigator: AppNavigationScope.of(context));
}
