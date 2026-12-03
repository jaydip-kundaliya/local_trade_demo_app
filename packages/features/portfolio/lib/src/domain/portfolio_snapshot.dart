import 'package:core_data/core_data.dart';

DateTime tradingDate(DateTime time) {
  final ist = time.toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime.utc(ist.year, ist.month, ist.day);
}

/// Mirrors the engine's long-only position identity, including product scope.
/// Fees are expensed separately, never included twice in cost basis.
class ClosedTradeCycle {
  const ClosedTradeCycle({required this.order, required this.openedAt,
    required this.closedAt, required this.units, required this.entryPaise,
    required this.realisedPaise, required this.feesPaise, required this.settlement});
  final OrderDto order;
  final DateTime openedAt, closedAt;
  final int units, entryPaise, realisedPaise, feesPaise;
  final bool settlement;
  int get netPaise => realisedPaise - feesPaise;
  String get productLabel => PositionIdentity.forOrder(order).product?.toUpperCase() ?? 'Legacy pooled';
}

class PortfolioLine {
  PortfolioLine(this.order);
  final OrderDto order;
  final closedCycles = <ClosedTradeCycle>[];
  DateTime? _cycleOpenedAt;
  int _cycleUnits = 0, _cycleEntry = 0, _cycleRealised = 0, _cycleFees = 0;
  final trades = <(OrderDto, OrderFill)>[];
  int quantity = 0, costPaise = 0, realisedPaise = 0, feesPaise = 0;
  int openingQuantity = 0, todayCashPaise = 0, todayFeesPaise = 0;
  int reserved = 0, boughtPaise = 0;
  bool tradedToday = false;
  PositionIdentity get identity => PositionIdentity.forOrder(order);
  String get key => identity.marketKey;
  String get positionKey => identity.encoded;
  String get productLabel => identity.product?.toUpperCase() ?? 'Legacy pooled';
  TradeExchange get exchange => TradeExchange.parse(order.exchange);
  int get available => (quantity - reserved).clamp(0, quantity);
  double get average => quantity == 0 ? 0 : costPaise / quantity / 100;
  bool get isHolding => isEquity && (identity.product == null || identity.product == 'delivery');
  bool get isEquity => order.instrumentType.toUpperCase() == 'EQUITY';
  void apply(OrderDto o, OrderFill f, DateTime day) {
    if (f.quantity <= 0 || !f.price.isFinite || f.price < 0) {
      throw StateError('Invalid execution in ${o.id}');
    }
    final buy = o.side.toLowerCase() == 'buy';
    if (!buy && o.side.toLowerCase() != 'sell') throw StateError('Unknown order side');
    final value = f.valuePaise;
    if (!buy && f.quantity > quantity) throw StateError('History oversells $key');
    final result = PositionCostBasis(quantity: quantity, costPaise: costPaise)
        .applyFill(isBuy: buy, units: f.quantity, valuePaise: value);
    if (quantity == 0 && buy) {
      _cycleOpenedAt = f.executedAt;
      _cycleUnits = _cycleEntry = _cycleRealised = _cycleFees = 0;
    }
    if (buy) { _cycleUnits += f.quantity; _cycleEntry += value; }
    _cycleRealised += result.realisedGrossPaise;
    _cycleFees += f.chargesPaise;
    quantity = result.position.quantity;
    if (quantity == 0 && _cycleOpenedAt != null) {
      closedCycles.add(ClosedTradeCycle(order: o, openedAt: _cycleOpenedAt!,
        closedAt: f.executedAt, units: _cycleUnits, entryPaise: _cycleEntry,
        realisedPaise: _cycleRealised, feesPaise: _cycleFees,
        settlement: o.orderType == 'expirySettlement'));
      _cycleOpenedAt = null;
    }
    costPaise = result.position.costPaise;
    realisedPaise += result.realisedGrossPaise;
    if (buy) boughtPaise += value;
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
  PortfolioSnapshot({required this.lines, required this.funds, required this.ticks, required this.day, required this.dailyRealised, DateTime? valuationTime}) : valuationTime = valuationTime ?? DateTime.now();
  final List<PortfolioLine> lines;
  final Map<String, FundDto> funds;
  final Map<String, LivePriceTick> ticks;
  final DateTime day;
  final DateTime valuationTime;
  final Map<DateTime, int> dailyRealised;
  double? price(PortfolioLine l) {
    final mark = PositionValuation.freshMark(ticks[l.key], l.key, valuationTime);
    return mark == null ? null : mark / 100;
  }
  double? close(PortfolioLine l) =>
      PositionValuation.freshMark(ticks[l.key], l.key, valuationTime) == null
          ? null : ticks[l.key]?.previousClose;
  int get unpricedOpenPositions => lines.where((l) => l.quantity != 0 && price(l) == null).length;
  int? value(PortfolioLine l) {
    if (l.quantity == 0) return 0;
    final mark = price(l);
    if (mark == null || !mark.isFinite || mark <= 0) return null;
    return PositionValuation.marketValue(l.quantity, (mark * 100).round());
  }
  int? unrealised(PortfolioLine l) {
    if (l.quantity == 0) return 0;
    final mark = price(l);
    if (mark == null || !mark.isFinite || mark <= 0) return null;
    return PositionValuation.unrealised(l.quantity, l.costPaise, (mark * 100).round());
  }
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
  List<ClosedTradeCycle> get closedCycles => List.unmodifiable(
    lines.expand((l) => l.closedCycles).toList()..sort((a,b) => b.closedAt.compareTo(a.closedAt)));
  int periodRealised(int days) {
    if (days <= 0) throw ArgumentError.value(days, 'days');
    final start = day.subtract(Duration(days: days - 1));
    return dailyRealised.entries.where((e) => !e.key.isBefore(start) && !e.key.isAfter(day))
        .fold<int>(0, (sum,e) => sum + e.value);
  }
  /// Allocation is unavailable if any open position lacks a valid mark.
  Map<String,int>? allocation(String Function(PortfolioLine) group) {
    if (marketValue == null) return null;
    final result = <String,int>{};
    for (final line in lines.where((l) => l.quantity != 0)) {
      final amount = value(line)!;
      result.update(group(line), (old) => old + amount, ifAbsent: () => amount);
    }
    return Map.unmodifiable(result);
  }
  int get invested => sum((l)=>l.costPaise);
  int get realised => sum((l)=>l.realisedPaise);
  int get fees => sum((l)=>l.feesPaise);
  int? get marketValue => sumKnown(value);
  int? get net => marketValue == null ? null : marketValue! - invested + realised - fees;
  PortfolioSnapshot withTicks(Map<String,LivePriceTick> next, {DateTime? now}) => PortfolioSnapshot(lines:lines,funds:funds,ticks:next,day:day,dailyRealised:dailyRealised,valuationTime:now);

  factory PortfolioSnapshot.build(List<OrderDto> orders, List<FundDto> catalogue, DateTime now) {
    PositionInventory.validateScopedOrders(orders);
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
      final key=PositionIdentity.forOrder(o).encoded;
      final l=map.putIfAbsent(key,()=>PortfolioLine(o));
      final before=l.realisedPaise;
      l.apply(o,f,day);
      final d=tradingDate(f.executedAt);
      daily.update(d,(v)=>v+l.realisedPaise-before-f.chargesPaise,ifAbsent:()=>l.realisedPaise-before-f.chargesPaise);
    }
    for(final o in orders) {
      if(o.side.toLowerCase()!='sell'||!OrderStore.isActive(o.status))continue;
      final key=PositionIdentity.forOrder(o).encoded;
      final line=map[key]; if(line!=null)line.reserved+=o.pendingQuantity;
    }
    return PortfolioSnapshot(lines:List.unmodifiable(map.values),funds:{for(final f in catalogue)f.id:f},ticks:const {},day:day,dailyRealised:Map.unmodifiable(daily),valuationTime:now);
  }
}
