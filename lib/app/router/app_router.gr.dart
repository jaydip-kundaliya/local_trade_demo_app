// dart format width=80
// GENERATED CODE - DO NOT MODIFY BY HAND

// **************************************************************************
// AutoRouterGenerator
// **************************************************************************

// ignore_for_file: type=lint
// coverage:ignore-file

part of 'app_router.dart';


/// generated route for [MainShellPage]
class MainShellRoute extends PageRouteInfo<void> {
  const MainShellRoute({List<PageRouteInfo>? children})
    : super(MainShellRoute.name, initialChildren: children);
  static const String name = 'MainShellRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const MainShellPage());
}

/// generated route for [DashboardRoutePage]
class DashboardRoute extends PageRouteInfo<void> {
  const DashboardRoute({List<PageRouteInfo>? children})
    : super(DashboardRoute.name, initialChildren: children);
  static const String name = 'DashboardRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const DashboardRoutePage());
}

/// generated route for [WatchlistRoutePage]
class WatchlistRoute extends PageRouteInfo<void> {
  const WatchlistRoute({List<PageRouteInfo>? children})
    : super(WatchlistRoute.name, initialChildren: children);
  static const String name = 'WatchlistRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const WatchlistRoutePage());
}

/// generated route for [OrderBookRoutePage]
class OrderBookRoute extends PageRouteInfo<void> {
  const OrderBookRoute({List<PageRouteInfo>? children})
    : super(OrderBookRoute.name, initialChildren: children);
  static const String name = 'OrderBookRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const OrderBookRoutePage());
}

/// generated route for [PortfolioRoutePage]
class PortfolioRoute extends PageRouteInfo<void> {
  const PortfolioRoute({List<PageRouteInfo>? children})
    : super(PortfolioRoute.name, initialChildren: children);
  static const String name = 'PortfolioRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const PortfolioRoutePage());
}

/// generated route for [ProfileRoutePage]
class ProfileRoute extends PageRouteInfo<void> {
  const ProfileRoute({List<PageRouteInfo>? children})
    : super(ProfileRoute.name, initialChildren: children);
  static const String name = 'ProfileRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const ProfileRoutePage());
}

/// generated route for [SearchRoutePage]
class SearchRoute extends PageRouteInfo<SearchRouteArgs> {
  SearchRoute({SearchRequest request = const SearchRequest(), List<PageRouteInfo>? children})
      : super(SearchRoute.name, args: SearchRouteArgs(request: request), initialChildren: children);
  static const String name = 'SearchRoute';
  static PageInfo page = PageInfo(name, builder: (data) {
    final args = data.argsAs<SearchRouteArgs>(orElse: () => const SearchRouteArgs());
    return SearchRoutePage(request: args.request);
  });
}
class SearchRouteArgs {
  const SearchRouteArgs({this.request = const SearchRequest()});
  final SearchRequest request;
}

/// generated route for [LicenceRoutePage]
class LicenceRoute extends PageRouteInfo<void> {
  const LicenceRoute({List<PageRouteInfo>? children})
    : super(LicenceRoute.name, initialChildren: children);
  static const String name = 'LicenceRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const LicenceRoutePage());
}

class OrderEntryRoute extends PageRouteInfo<OrderEntryRouteArgs> {
  OrderEntryRoute({required String fundId, required TradeExchange exchange, TradeSide? side, OrderDto? previousOrder, String? initialProduct, List<PageRouteInfo>? children}) : super(OrderEntryRoute.name, args: OrderEntryRouteArgs(fundId: fundId, exchange: exchange, side: side, previousOrder: previousOrder, initialProduct: initialProduct), initialChildren: children);
  static const String name = 'OrderEntryRoute';
  static PageInfo page = PageInfo(name, builder: (data) {
    final args = data.argsAs<OrderEntryRouteArgs>();
    return OrderEntryRoutePage(fundId: args.fundId, exchange: args.exchange, side: args.side, previousOrder: args.previousOrder, initialProduct: args.initialProduct);
  });
}
class OrderEntryRouteArgs {
  const OrderEntryRouteArgs({required this.fundId, required this.exchange, this.side, this.previousOrder, this.initialProduct});
  final String fundId;
  final TradeExchange exchange;
  final TradeSide? side;
  final OrderDto? previousOrder;
  final String? initialProduct;
}

class FundDetailsRoute extends PageRouteInfo<FundDetailsRouteArgs> {
  FundDetailsRoute({required String fundId, required TradeExchange exchange, List<PageRouteInfo>? children}) : super(FundDetailsRoute.name, args: FundDetailsRouteArgs(fundId: fundId, exchange: exchange), initialChildren: children);
  static const String name = 'FundDetailsRoute';
  static PageInfo page = PageInfo(name, builder: (data) {
    final args = data.argsAs<FundDetailsRouteArgs>();
    return FundDetailsRoutePage(fundId: args.fundId, exchange: args.exchange);
  });
}
class FundDetailsRouteArgs {
  const FundDetailsRouteArgs({required this.fundId, required this.exchange});
  final String fundId;
  final TradeExchange exchange;
}

class RelatedInstrumentsRoute extends PageRouteInfo<RelatedInstrumentsRouteArgs> {
  RelatedInstrumentsRoute({required String fundId, required TradeExchange exchange, List<PageRouteInfo>? children}) : super(RelatedInstrumentsRoute.name, args: RelatedInstrumentsRouteArgs(fundId: fundId, exchange: exchange), initialChildren: children);
  static const String name = 'RelatedInstrumentsRoute';
  static PageInfo page = PageInfo(name, builder: (data) {
    final args = data.argsAs<RelatedInstrumentsRouteArgs>();
    return RelatedInstrumentsRoutePage(fundId: args.fundId, exchange: args.exchange);
  });
}
class RelatedInstrumentsRouteArgs {
  const RelatedInstrumentsRouteArgs({required this.fundId, required this.exchange});
  final String fundId;
  final TradeExchange exchange;
}

class AccountFundsRoute extends PageRouteInfo<void> {
  const AccountFundsRoute({List<PageRouteInfo>? children}) : super(AccountFundsRoute.name, initialChildren: children);
  static const String name = 'AccountFundsRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const AccountFundsRoutePage());
}

class ReportsRoute extends PageRouteInfo<void> {
  const ReportsRoute({List<PageRouteInfo>? children}) : super(ReportsRoute.name, initialChildren: children);
  static const String name = 'ReportsRoute';
  static PageInfo page = PageInfo(name, builder: (data) => const ReportsRoutePage());
}
