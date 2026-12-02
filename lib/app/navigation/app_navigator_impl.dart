import 'package:auto_route/auto_route.dart';
import 'package:core_data/core_data.dart';
import 'package:navigation_contract/navigation_contract.dart';
import '../router/app_router.dart';

final class AppNavigatorImpl implements AppNavigator {
  AppNavigatorImpl(this._router);
  final StackRouter _router;

  @override void goToDashboard() => _openTab(const DashboardRoute());
  @override void goToWatchlist() => _openTab(const WatchlistRoute());
  @override void goToOrders() => _openTab(const OrderBookRoute());
  @override void goToPortfolio() => _openTab(const PortfolioRoute());
  @override void goToProfile() => _openTab(const ProfileRoute());

  @override
  Future<SearchResult?> openSearch({SearchRequest request = const SearchRequest()}) =>
      _router.push<SearchResult>(SearchRoute(request: request));

  @override
  Future<void> openOrders({required String fundId, required TradeExchange exchange, TradeSide? side, OrderDto? previousOrder}) async {
    await _router.push<void>(OrderEntryRoute(fundId: fundId, exchange: exchange, side: side, previousOrder: previousOrder));
  }
  @override
  Future<void> openOrderBook() async => goToOrders();

  @override
  Future<void> openLicenceInformation() async {
    await _router.push<void>(const LicenceRoute());
  }

  @override
  Future<void> pop([SearchResult? result]) async {
    await _router.maybePop<SearchResult>(result);
  }

  void _openTab(PageRouteInfo route) {
    _router.navigate(MainShellRoute(children: [route]));
  }
}
