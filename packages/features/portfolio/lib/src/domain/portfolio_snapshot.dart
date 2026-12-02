import 'package:core_data/core_data.dart';

DateTime tradingDate(DateTime time) {
  final ist = time.toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime.utc(ist.year, ist.month, ist.day);
}

/// Mirrors the engine's long-only, exchange-specific ownership model.
/// Fees are expensed separately, never included twice in cost basis.
class PortfolioLine {
  PortfolioLine(this.order);
  final OrderDto order;
  final trades = <(OrderDto, OrderFill)>[];
  int quantity = 0, costPaise = 0, realisedPaise = 0, feesPaise = 0;
  int openingQuantity = 0, todayCashPaise = 0, todayFeesPaise = 0;
  int reserved = 0, boughtPaise = 0;
  bool tradedToday = false;
  String get key => MarketInstrumentKey(fundId: order.fundId, exchange: exchange).value;
  TradeExchange get exchange => TradeExchange.parse(order.exchange);
  int get available => (quantity - reserved).clamp(0, quantity);
  double get average => quantity == 0 ? 0 : costPaise / quantity / 100;
  bool get isEquity => order.instrumentType.toUpperCase() == 'EQUITY';
  void apply(OrderDto o, OrderFill f, DateTime day) {
    if (f.quantity <= 0 || !f.price.isFinite || f.price < 0) {
      throw StateError('Invalid execution in ${o.id}');
    }
    final buy = o.side.toLowerCase() == 'buy';
    if (!buy && o.side.toLowerCase() != 'sell') throw StateError('Unknown order side');
    final value = f.valuePaise;
    if (buy) {
      quantity += f.quantity;
      costPaise += value;
      boughtPaise += value;
    } else {
      if (f.quantity > quantity) throw StateError('History oversells $key');
      final remaining = quantity - f.quantity;
      final remainingCost = remaining == 0 ? 0 : (costPaise * remaining / quantity).round();
      realisedPaise += value - (costPaise - remainingCost);
      costPaise = remainingCost;
      quantity = remaining;
    }
    feesPaise += f.chargesPaise;
    if (tradingDate(f.executedAt).isBefore(day)) {
      openingQuantity += buy ? f.quantity : -f.quantity;
    } else if (tradingDate(f.executedAt) == day) {
      tradedToday = true;
      todayCashPaise += buy ? -value : value;
      todayFeesPaise += f.chargesPaise;
    }
    trades.add((o, f));
  }
}

class PortfolioSnapshot {
  PortfolioSnapshot({required this.lines, required this.funds, required this.ticks, required this.day, required this.dailyRealised});
  final List<PortfolioLine> lines;
  final Map<String, FundDto> funds;
  final Map<String, LivePriceTick> ticks;
  final DateTime day;
  final Map<DateTime, int> dailyRealised;
  double? price(PortfolioLine l) {
    final fund = funds[l.order.fundId];
    return ticks[l.key]?.ltp ?? fund?.listingFor(l.exchange)?.ltp;
  }
  double? close(PortfolioLine l) => ticks[l.key]?.previousClose ?? funds[l.order.fundId]?.listingFor(l.exchange)?.previousClose;
  int? value(PortfolioLine l) => l.quantity == 0 ? 0 : price(l) == null ? null : l.quantity * (price(l)! * 100).round();
  int? unrealised(PortfolioLine l) => value(l) == null ? null : value(l)! - l.costPaise;
  int? today(PortfolioLine l) {
    final v = value(l), c = close(l);
    if (v == null || (l.openingQuantity != 0 && c == null)) return null;
    return v - l.openingQuantity * ((c ?? 0) * 100).round() + l.todayCashPaise - l.todayFeesPaise;
  }
  int sum(int Function(PortfolioLine) f) => lines.fold(0, (a,l) => a+f(l));
  int? sumKnown(int? Function(PortfolioLine) f) {
    var total = 0;
    for (final l in lines) { final n = f(l); if (n == null) return null; total += n; }
    return total;
  }
  int get invested => sum((l)=>l.costPaise);
  int get realised => sum((l)=>l.realisedPaise);
  int get fees => sum((l)=>l.feesPaise);
  int? get marketValue => sumKnown(value);
  int? get net => marketValue == null ? null : marketValue! - invested + realised - fees;
  PortfolioSnapshot withTicks(Map<String,LivePriceTick> next) => PortfolioSnapshot(lines:lines,funds:funds,ticks:next,day:day,dailyRealised:dailyRealised);

  factory PortfolioSnapshot.build(List<OrderDto> orders, List<FundDto> catalogue, DateTime now) {
    final day = tradingDate(now);
    final map = <String,PortfolioLine>{};
    final daily = <DateTime,int>{};
    final fills = <(OrderDto,OrderFill,int)>[];
    for (final o in orders) {
      final f = o.executionFills;
      for (var i=0;i<f.length;i++) { fills.add((o,f[i],i)); }
    }
    fills.sort((a,b) { var c=a.$2.executedAt.compareTo(b.$2.executedAt); if(c!=0)return c; c=a.$1.createdAt.compareTo(b.$1.createdAt); if(c!=0)return c; c=a.$1.id.compareTo(b.$1.id); return c!=0?c:a.$3.compareTo(b.$3); });
    for (final (o,f,_) in fills) {
      final key=MarketInstrumentKey(fundId:o.fundId,exchange:TradeExchange.parse(o.exchange)).value;
      final l=map.putIfAbsent(key,()=>PortfolioLine(o));
      final before=l.realisedPaise;
      l.apply(o,f,day);
      final d=tradingDate(f.executedAt);
      daily.update(d,(v)=>v+l.realisedPaise-before-f.chargesPaise,ifAbsent:()=>l.realisedPaise-before-f.chargesPaise);
    }
    for(final o in orders) {
      if(o.side.toLowerCase()!='sell'||!OrderStore.isActive(o.status))continue;
      final key=MarketInstrumentKey(fundId:o.fundId,exchange:TradeExchange.parse(o.exchange)).value;
      final line=map[key]; if(line!=null)line.reserved+=o.pendingQuantity;
    }
    return PortfolioSnapshot(lines:List.unmodifiable(map.values),funds:{for(final f in catalogue)f.id:f},ticks:const {},day:day,dailyRealised:Map.unmodifiable(daily));
  }
}
