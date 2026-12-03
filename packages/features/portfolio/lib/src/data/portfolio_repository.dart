import 'package:core_data/core_data.dart';
import '../domain/portfolio_snapshot.dart';
import '../domain/bulk_exit.dart';
class PortfolioRepository {
  PortfolioRepository(this.store,this.market,this.prices, {this.ledger});
  final OrderBookLocalApiImpl? ledger;
  Future<List<Map<String,Object?>>> closeHistory() async => await ledger?.readPortfolioCloseHistory() ?? const [];
  Future<bool> captureClose(PortfolioSnapshot snapshot) async => await ledger?.capturePortfolioClose(snapshot.ticks) ?? false;
  Future<List<BulkExitResult>> bulkExit(List<BulkExitSelection> selections) async {
    final funds = {for(final fund in await market.getFunds()) fund.id:fund};
    var results = <BulkExitResult>[];
    await store.mutate((orders) {
      final quotes = <String,LivePriceTick>{};
      for(final item in selections) {
        final key = item.identity.marketKey;
        final tick = prices.latestFor(key);
        if(tick != null) quotes[key] = tick;
      }
      final (next, outcome) = BulkExit.plan(orders, selections, funds, quotes, DateTime.now());
      results = outcome;
      return next;
    });
    return results;
  }
  final OrderStore store;
  final TradingLocalApi market;
  final LivePriceStreamManager prices;
  Future<List<FundDto>>? _catalogue;
  Future<PortfolioSnapshot> load() async {
    final funds=await (_catalogue ??= market.getFunds()).catchError((Object e){_catalogue=null;throw e;});
    return PortfolioSnapshot.build(await store.getOrders(),funds,DateTime.now());
  }
  Iterable<LiveInstrumentSeed> seeds(PortfolioSnapshot s) sync* {
    final seen = <String>{};
    for(final l in s.lines.where((l)=>l.quantity>0)) {
      if (!seen.add(l.key)) continue;
      final f=s.funds[l.order.fundId]; final q=f?.listingFor(l.exchange);
      if(f==null||q==null||q.ltp<=0||q.previousClose<=0||q.tickSize<=0)continue;
      yield LiveInstrumentSeed.fromPrices(marketKey:l.key,fundId:f.id,exchange:l.exchange,symbol:f.symbol,ltp:q.ltp,previousClose:q.previousClose,tickSize:q.tickSize,assetType:l.isEquity?LiveMarketAssetType.equity:l.order.instrumentType.toUpperCase()=='FUTURE'?LiveMarketAssetType.future:LiveMarketAssetType.option);
    }
  }
}
