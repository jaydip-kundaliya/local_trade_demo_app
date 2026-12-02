import 'package:core_data/core_data.dart';
import '../domain/portfolio_snapshot.dart';
class PortfolioRepository {
  PortfolioRepository(this.store,this.market,this.prices);
  final OrderStore store;
  final TradingLocalApi market;
  final LivePriceStreamManager prices;
  Future<List<FundDto>>? _catalogue;
  Future<PortfolioSnapshot> load() async {
    final funds=await (_catalogue ??= market.getFunds()).catchError((Object e){_catalogue=null;throw e;});
    return PortfolioSnapshot.build(await store.getOrders(),funds,DateTime.now());
  }
  Iterable<LiveInstrumentSeed> seeds(PortfolioSnapshot s) sync* {
    for(final l in s.lines.where((l)=>l.quantity>0)) {
      final f=s.funds[l.order.fundId]; final q=f?.listingFor(l.exchange);
      if(f==null||q==null||q.ltp<=0||q.previousClose<=0||q.tickSize<=0)continue;
      yield LiveInstrumentSeed.fromPrices(marketKey:l.key,fundId:f.id,exchange:l.exchange,symbol:f.symbol,ltp:q.ltp,previousClose:q.previousClose,tickSize:q.tickSize,assetType:l.isEquity?LiveMarketAssetType.equity:l.order.instrumentType.toUpperCase()=='FUTURE'?LiveMarketAssetType.future:LiveMarketAssetType.option);
    }
  }
}
