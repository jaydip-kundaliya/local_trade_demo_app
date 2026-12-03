import 'package:core_data/core_data.dart';

enum TradeSide { buy, sell }

enum SearchMode { browse, selectInstruments }

class SearchRequest {
  const SearchRequest({this.mode = SearchMode.browse, this.watchlists = const [], this.watchlistId});
  final SearchMode mode;
  final List<WatchlistDto> watchlists;
  final String? watchlistId;
}

sealed class SearchResult {
  const SearchResult();
}
final class SearchInstrumentResult extends SearchResult {
  const SearchInstrumentResult({required this.fundId, required this.exchange});
  final String fundId;
  final TradeExchange exchange;
}
final class SearchSelectionResult extends SearchResult {
  SearchSelectionResult({required this.watchlistId, required List<String> fundIds})
      : fundIds = List.unmodifiable(fundIds);
  final String watchlistId;
  final List<String> fundIds;
}

abstract interface class AppNavigator {
  void goToDashboard();
  void goToWatchlist();
  void goToOrders();
  void goToPortfolio();
  void goToProfile();
  Future<SearchResult?> openSearch({SearchRequest request = const SearchRequest()});
  Future<void> openOrders({required String fundId, required TradeExchange exchange, TradeSide? side, OrderDto? previousOrder, String? initialProduct});
  Future<void> openFund({required String fundId, required TradeExchange exchange, bool fullScreen = false});
  Future<void> openRelatedInstruments({required String fundId, required TradeExchange exchange});
  Future<void> openOrderBook();
  Future<void> openAccountFunds();
  Future<void> openReports();
  Future<void> openLicenceInformation();
  Future<void> pop([SearchResult? result]);
}
