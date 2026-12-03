import 'package:auto_route/auto_route.dart';
import 'package:core_data/core_data.dart';
import 'package:navigation_contract/navigation_contract.dart';
import '../shell/main_shell_page.dart';
import 'route_pages.dart';
part 'app_router.gr.dart';

@AutoRouterConfig()
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: MainShellRoute.page, path: '/', initial: true, children: [
      AutoRoute(page: DashboardRoute.page, path: 'dashboard', initial: true),
      AutoRoute(page: WatchlistRoute.page, path: 'watchlist'),
      AutoRoute(page: OrderBookRoute.page, path: 'orders'),
      AutoRoute(page: PortfolioRoute.page, path: 'portfolio'),
      AutoRoute(page: ProfileRoute.page, path: 'profile'),
    ]),
    AutoRoute(page: OrderEntryRoute.page, path: '/order-entry'),
    AutoRoute(page: SearchRoute.page, path: '/search'),
    AutoRoute(page: FundDetailsRoute.page, path: '/fund-details'),
    AutoRoute(page: RelatedInstrumentsRoute.page, path: '/related-instruments'),
    AutoRoute(page: AccountFundsRoute.page, path: '/account-funds'),
    AutoRoute(page: ReportsRoute.page, path: '/reports'),
    AutoRoute(page: LicenceRoute.page, path: '/licence'),
  ];
}
