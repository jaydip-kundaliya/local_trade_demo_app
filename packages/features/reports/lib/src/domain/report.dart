import 'package:core_data/core_data.dart';

DateTime reportDay(DateTime t) {
  final d = t.toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime.utc(d.year, d.month, d.day);
}
String dateLabel(DateTime d) => d.toIso8601String().substring(0, 10);
String rupees(int n) => (n / 100).toStringAsFixed(2);

class ReportFill {
  const ReportFill(this.order, this.fill, this.index, this.cost, this.entryFees);
  final OrderDto order;
  final OrderFill fill;
  final int index, cost, entryFees;
  String get id => '${order.id}:$index';
  bool get buy => order.side.toLowerCase() == 'buy';
  int get gross => buy ? 0 : fill.valuePaise - cost;
  int get exitNet => gross - entryFees - fill.chargesPaise;
  int get periodNet => gross - fill.chargesPaise;
  DateTime get day => reportDay(fill.executedAt);
}
class _Inventory {
  int qty = 0, cost = 0, fees = 0;
}

/// Replay ALL earlier executions before applying report dates. Inventory identity
/// and weighted-average rounding mirror the current long-only engine.
/// Legacy fills retain the pooled cost and fee history.
List<ReportFill> replayReports(List<OrderDto> orders) {
  PositionInventory.validateScopedOrders(orders);
  final input = <(OrderDto, OrderFill, int)>[];
  for (final o in orders) {
    for (final (i, f) in o.executionFills.indexed) { input.add((o, f, i)); }
  }
  input.sort((a,b) {
    var c = a.$2.executedAt.compareTo(b.$2.executedAt);
    if (c != 0) return c;
    c = a.$1.createdAt.compareTo(b.$1.createdAt);
    if (c != 0) return c;
    c = a.$1.id.compareTo(b.$1.id);
    return c != 0 ? c : a.$3.compareTo(b.$3);
  });
  final inventory = <String, _Inventory>{};
  final output = <ReportFill>[];
  for (final (o, f, i) in input) {
    if (f.quantity <= 0 || !f.price.isFinite || f.price < 0 || f.brokeragePaise < 0 || f.taxPaise < 0) {
      throw StateError('Invalid fill: ${o.id}');
    }
    final key = PositionIdentity.forOrder(o).encoded;
    final position = inventory.putIfAbsent(key, _Inventory.new);
    final side = o.side.toLowerCase();
    if (side != 'buy' && side != 'sell') throw StateError('Unknown execution side: $side');
    final buy = side == 'buy';
    if (!buy && f.quantity > position.qty) throw StateError('Unsupported oversold history: $key');
    final result = PositionCostBasis(quantity: position.qty, costPaise: position.cost)
        .applyFill(isBuy: buy, units: f.quantity, valuePaise: f.valuePaise);
    if (buy) {
      position.fees += f.chargesPaise;
      output.add(ReportFill(o, f, i, 0, 0));
    } else {
      // Allocate entry fees separately, with the same exact half-up rounding
      // convention as remaining cost. Exit fees are recorded on the fill.
      final feesLeft = ((BigInt.from(position.fees) * BigInt.from(result.position.quantity) +
          BigInt.from(position.qty ~/ 2)) ~/ BigInt.from(position.qty)).toInt();
      output.add(ReportFill(o, f, i, position.cost - result.position.costPaise,
          position.fees - feesLeft));
      position.fees = feesLeft;
    }
    position.qty = result.position.quantity;
    position.cost = result.position.costPaise;
  }
  return List.unmodifiable(output);
}

class TradingReport {
  TradingReport(this.fills, this.wallet, this.start, this.end, {this.segment = 'All', this.product = 'All'});
  final List<ReportFill> fills;
  final AccountFundsStorageDto wallet;
  final DateTime start, end;
  final String segment, product;
  bool includes(DateTime d) => !d.isBefore(start) && !d.isAfter(end);
  bool matches(OrderDto o) {
    if (product != 'All' && o.productType.toLowerCase() != product.toLowerCase()) return false;
    final t = o.instrumentType.toUpperCase();
    return segment == 'All' || (segment == 'Equity' && t == 'EQUITY') || (segment == 'Futures' && (t == 'FUTURE' || t == 'FUTURES')) || (segment == 'Options' && t != 'EQUITY' && t != 'FUTURE' && t != 'FUTURES');
  }
  List<ReportFill> get rows => fills.where((f) => includes(f.day) && matches(f.order)).toList();
  List<ReportFill> get exits => rows.where((f) => !f.buy).toList();
  int sum(int Function(ReportFill) fn) => rows.fold(0, (a,f) => a + fn(f));
  int get gross => sum((f) => f.gross);
  int get brokerage => sum((f) => f.fill.brokeragePaise);
  int get tax => sum((f) => f.fill.taxPaise);
  int get net => gross - brokerage - tax;
  int get turnover => sum((f) => f.fill.valuePaise);
  int get buys => sum((f) => f.buy ? f.fill.valuePaise : 0);
  int get sells => sum((f) => f.buy ? 0 : f.fill.valuePaise);
  int get wins => exits.where((f) => f.exitNet > 0).length;
  int get losses => exits.where((f) => f.exitNet < 0).length;
  int get flat => exits.length - wins - losses;
  double? get winRate => exits.isEmpty ? null : wins / exits.length * 100;
  int? average(bool win) {
    final selected = exits.where((f) => win ? f.exitNet > 0 : f.exitNet < 0).toList();
    return selected.isEmpty ? null : (selected.fold<int>(0,(a,f)=>a+f.exitNet)/selected.length).round();
  }
  ReportFill? extreme(bool best) {
    if (exits.isEmpty) return null;
    return exits.reduce((a,b) => (best ? a.exitNet >= b.exitNet : a.exitNet <= b.exitNet) ? a : b);
  }
  Map<DateTime,int> get daily {
    final result = <DateTime,int>{};
    for(final f in rows) { result.update(f.day,(v)=>v+f.periodNet,ifAbsent:()=>f.periodNet); }
    return result;
  }
  int get deposits => wallet.deposits.where((d)=>includes(reportDay(d.createdAt))).fold(0,(a,d)=>a+(d.amount*100).round());
  int get withdrawals => wallet.withdrawals.where((d)=>includes(reportDay(d.createdAt))).fold(0,(a,d)=>a+(d.amount*100).round());
  String csv({Map<String,String> notes = const {}}) {
    // Quote all fields and neutralize spreadsheet formula injection in text.
    String cell(Object v) {
      var s = v.toString();
      if (v is String && RegExp(r'^(?:[\s\u0000-\u001f]*[=+@-]|[\t\r\n])').hasMatch(s)) s = "'$s";
      return '"${s.replaceAll('"','""')}"';
    }
    final lines = <List<Object>>[
      ['Demo only','Order','Fill','Date IST','Symbol','Exchange','Segment','Side','Quantity','Price INR','Value INR','Gross realised INR','Brokerage INR','Demo tax INR','Period net INR','Journal','Product','Inventory scope'],
      for(final f in rows) ['Paper trading',f.order.id,f.index+1,dateLabel(f.day),f.order.symbol,f.order.exchange,f.order.instrumentType,f.order.side,f.fill.quantity,f.fill.price,f.fill.valuePaise/100,f.gross/100,f.fill.brokeragePaise/100,f.fill.taxPaise/100,f.periodNet/100,notes[f.id]??'',f.order.productType,f.order.productScoped?'Product':'Legacy pooled'],
    ];
    return lines.map((r)=>r.map(cell).join(',')).join('\r\n');
  }
}

/// A round trip is one inventory identity from zero to positive and back to zero.
class ReportCycle {
  const ReportCycle(this.order, this.opened, this.closed, this.net);
  final OrderDto order;
  final DateTime opened, closed;
  final int net;
}
List<ReportCycle> reportCycles(List<ReportFill> fills) {
  final active = <String, ({DateTime opened, int qty, int net})>{};
  final cycles = <ReportCycle>[];
  for (final f in fills) {
    final key = PositionIdentity.forOrder(f.order).encoded;
    final previous = active[key];
    final qty = (previous?.qty ?? 0) + (f.buy ? f.fill.quantity : -f.fill.quantity);
    final opened = previous?.opened ?? f.fill.executedAt;
    final net = (previous?.net ?? 0) + f.periodNet;
    if (qty < 0) throw StateError('Unsupported signed cycle');
    if (qty == 0) {
      cycles.add(ReportCycle(f.order, opened, f.fill.executedAt, net));
      active.remove(key);
    } else {
      active[key] = (opened: opened, qty: qty, net: net);
    }
  }
  return cycles;
}
class CycleMetrics {
  CycleMetrics(TradingReport r): cycles = reportCycles(r.fills).where((c) => r.includes(reportDay(c.closed)) && r.matches(c.order)).toList();
  final List<ReportCycle> cycles;
  int get wins => cycles.where((c)=>c.net>0).length;
  int get losses => cycles.where((c)=>c.net<0).length;
  int get gains => cycles.where((c)=>c.net>0).fold(0,(n,c)=>n+c.net);
  int get loss => cycles.where((c)=>c.net<0).fold(0,(n,c)=>n-c.net);
  double? get winRate => cycles.isEmpty ? null : wins*100/cycles.length;
  double? get profitFactor => loss==0 ? null : gains/loss;
  int? get expectancy => cycles.isEmpty ? null : ((gains-loss)/cycles.length).round();
  double? get meanHours => cycles.isEmpty ? null : cycles.fold<int>(0,(n,c)=>n+c.closed.difference(c.opened).inSeconds)/3600/cycles.length;
}
