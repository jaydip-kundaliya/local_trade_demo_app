import 'package:auto_route/auto_route.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fund/fund.dart';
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
  Future<void> openOrders({required String fundId, required TradeExchange exchange, TradeSide? side, OrderDto? previousOrder, String? initialProduct}) async {
    await _router.push<void>(OrderEntryRoute(fundId: fundId, exchange: exchange, side: side, previousOrder: previousOrder, initialProduct: initialProduct));
  }
  @override
  Future<void> openFund({required String fundId, required TradeExchange exchange, bool fullScreen = false}) async {
    if (fullScreen) {
      await _router.push<void>(FundDetailsRoute(fundId: fundId, exchange: exchange));
      return;
    }
    final context = _router.navigatorKey.currentContext;
    if (context == null) return;
    final action = await showModalBottomSheet<String>(
      context: context, useSafeArea: true, isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      isDismissible: true,
      showDragHandle: false,
      enableDrag: false,
      builder: (sheetContext) => Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(sheetContext).pop(),
            child: const SizedBox.expand(),
          ),
          FundSheet(
            fundId: fundId, exchange: exchange, navigator: this,
            onAction: (action) => Navigator.of(sheetContext).pop(action),
          ),
        ],
      ),
    );
    if (action == 'full') {
      await openFund(fundId: fundId, exchange: exchange, fullScreen: true);
    } else if (action == 'related') {
      await openRelatedInstruments(fundId: fundId, exchange: exchange);
    } else if (action == 'buy' || action == 'sell') {
      await openOrders(fundId: fundId, exchange: exchange, side: action == 'buy' ? TradeSide.buy : TradeSide.sell);
    }
  }
  @override
  Future<void> openRelatedInstruments({required String fundId, required TradeExchange exchange}) async {
    await _router.push<void>(RelatedInstrumentsRoute(fundId: fundId, exchange: exchange));
  }
  @override
  Future<void> openAccountFunds() async { await _router.push<void>(const AccountFundsRoute()); }

  @override
  Future<void> openReports() async { await _router.push<void>(const ReportsRoute()); }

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
