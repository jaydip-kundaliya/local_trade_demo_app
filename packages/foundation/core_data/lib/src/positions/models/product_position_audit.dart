import 'dart:convert';

import '../../market/market_instrument_key.dart';
import '../../market/trade_exchange.dart';
import '../../order_execution/demo_market_rules.dart';
import '../../orderbook/api/orderbook_local_api_impl.dart';
import '../../orderbook/models/order_dto.dart';
import '../../orderbook/store/order_store.dart';
import 'position_cost_basis.dart';
import 'position_inventory.dart';
import 'position_valuation.dart';

/// Read-only diagnostic identity. New scoped positions reconcile against
/// committed product keys; legacy positions remain candidate projections.
typedef ProductPositionKey = ({String fundId, TradeExchange exchange, String product});

final class ProductPositionCandidate {
  const ProductPositionCandidate(this.key, this.basis, this.openedAt);
  final ProductPositionKey key;
  final PositionCostBasis basis;
  final DateTime openedAt;

  /// Diagnostic only: a prior-day intraday balance also needs investigation,
  /// even when today is a weekend or a configured holiday.
  bool cutoffDue(DateTime now) {
    if (key.product != 'intraday' || now.isBefore(openedAt)) return false;
    final opened = DemoMarketRules.ist(openedAt);
    final current = DemoMarketRules.ist(now);
    final openedDay = DateTime.utc(opened.year, opened.month, opened.day);
    final currentDay = DateTime.utc(current.year, current.month, current.day);
    return openedDay.isBefore(currentDay) || DemoMarketRules.squareOffDue(now);
  }
}

final class ProductPositionAudit {
  ProductPositionAudit._(Map<ProductPositionKey, ProductPositionCandidate> positions,
      Set<String> conflicts, List<OrderDto> orders, Set<String> scopedMarkets)
      : _scopedMarkets = Set.unmodifiable(scopedMarkets),
        _activeOrders = List.unmodifiable(orders.where((o) =>
            OrderStore.isActive(o.status) && o.pendingQuantity > 0)),
        positions = Map.unmodifiable(positions),
        conflictingMarkets = Set.unmodifiable(conflicts);

  /// Candidates must reconcile quantity AND basis against their committed
  /// scope. This diagnostic remains read-only, not an authorization API.
  final Map<ProductPositionKey, ProductPositionCandidate> positions;
  final Set<String> conflictingMarkets;
  final List<OrderDto> _activeOrders;
  final Set<String> _scopedMarkets;

  List<ProductPositionCandidate> cutoffCandidates(DateTime now) =>
      List.unmodifiable(positions.values.where((p) => p.cutoffDue(now)));

  /// For legacy pools, outstanding orders anywhere in that market may
  /// interfere. For scoped inventory, only the same product can reserve it.
  /// No cancellation is performed.
  List<String> potentiallyConflictingOrderIds(DateTime now) {
    final candidates = cutoffCandidates(now);
    return List.unmodifiable(_activeOrders.where((o) {
      final id = PositionIdentity.forOrder(o);
      return candidates.any((p) => p.key.fundId == id.fundId &&
          p.key.exchange == id.exchange &&
          (!_scopedMarkets.contains(id.marketKey) || p.key.product == id.product));
    }).map((o) => o.id));
  }

  /// Existing committed order and projection read is atomic. No write, new
  /// timer, subscription, or hypothetical short is introduced.
  static Future<ProductPositionAudit> read(OrderBookLocalApiImpl ledger) async {
    final (orders, pooled) = await ledger.readLedgerPositionState();
    return reconcile(orders, pooled);
  }

  static ProductPositionAudit reconcile(List<OrderDto> orders,
      Map<String, (int, int)> pooled) {
    final fills = <({OrderDto order, OrderFill fill, int index})>[];
    final conflicts = <String>{};
    final seenOrders = <String>{};
    String market(OrderDto o) => MarketInstrumentKey(fundId: o.fundId,
        exchange: TradeExchange.parse(o.exchange)).value;
    final scopedMarkets = orders.where((o) => o.productScoped).map(market).toSet();
    PositionInventory.validateScopedOrders(orders);
    final seenMarkets = <String, String>{};
    for (final o in orders) {
      final key = market(o);
      seenMarkets[key] = jsonEncode([o.fundId, TradeExchange.parse(o.exchange).code]);
      if (!seenOrders.add(o.id)) {
        // Duplicate IDs make the entire snapshot unreliable, not merely the
        // second market. The committed database should never contain these.
        throw StateError('Duplicate order identity in product audit.');
      }
      if (scopedMarkets.contains(key) && !o.productScoped) continue;
      final execution = o.executionFills;
      for (var i = 0; i < execution.length; i++) {
        fills.add((order: o, fill: execution[i], index: i));
      }
    }
    fills.sort((a, b) {
      final time = a.fill.executedAt.compareTo(b.fill.executedAt);
      if (time != 0) return time;
      final created = a.order.createdAt.compareTo(b.order.createdAt);
      if (created != 0) return created;
      final id = a.order.id.compareTo(b.order.id);
      return id != 0 ? id : a.index.compareTo(b.index);
    });
    final positions = <ProductPositionKey, ProductPositionCandidate>{};
    for (final row in fills) {
      final o = row.order;
      final m = market(o);
      if (conflicts.contains(m)) continue;
      final product = o.productType.trim().toLowerCase();
      final side = o.side.toLowerCase();
      if (!const {'delivery', 'intraday', 'overnight'}.contains(product) ||
          !const {'buy', 'sell'}.contains(side)) {
        conflicts.add(m);
        continue;
      }
      final key = (fundId: o.fundId, exchange: TradeExchange.parse(o.exchange), product: product);
      final previous = positions[key];
      final basis = previous?.basis ?? const PositionCostBasis.flat();
      final f = row.fill;
      if (f.quantity <= 0 || !f.price.isFinite || f.price < 0 || f.price > 90071992547409.91 ||
          (side == 'sell' && f.quantity > basis.quantity)) {
        conflicts.add(m);
        continue;
      }
      try {
        final price = PositionValuation.checked(BigInt.from((f.price * 100).round()));
        final value = PositionValuation.checked(BigInt.from(price) * BigInt.from(f.quantity));
        // Check addition before calling the existing cost-basis implementation.
        if (side == 'buy') {
          PositionValuation.checked(BigInt.from(basis.quantity) + BigInt.from(f.quantity));
          PositionValuation.checked(BigInt.from(basis.costPaise) + BigInt.from(value));
        }
        final next = basis.applyFill(isBuy: side == 'buy', units: f.quantity, valuePaise: value).position;
        if (next.quantity == 0) {
          positions.remove(key);
        } else {
          positions[key] = ProductPositionCandidate(key, next, previous?.openedAt ?? f.executedAt);
        }
      } on ArgumentError {
        conflicts.add(m);
      } on StateError {
        conflicts.add(m);
      } on UnsupportedError {
        conflicts.add(m);
      }
    }
    // Reconcile product-scoped candidates independently; never aggregate
    // different product bases in a way that could hide a misattribution.
    final matchedLedgerKeys = <String>{};
    for (final entry in seenMarkets.entries) {
      var units = BigInt.zero;
      var cost = BigInt.zero;
      for (final p in positions.values) {
        final id = PositionIdentity(fundId: p.key.fundId, exchange: p.key.exchange,
            product: p.key.product);
        if (id.marketKey != entry.key) continue;
        if (scopedMarkets.contains(entry.key)) {
          final expected = pooled[id.encoded];
          if (expected != (p.basis.quantity, p.basis.costPaise)) conflicts.add(entry.key);
          matchedLedgerKeys.add(id.encoded);
        } else {
          units += BigInt.from(p.basis.quantity);
          cost += BigInt.from(p.basis.costPaise);
        }
      }
      if (!scopedMarkets.contains(entry.key)) {
        final expected = pooled[entry.value] ?? (0, 0);
        if (units != BigInt.from(expected.$1) || cost != BigInt.from(expected.$2)) {
          conflicts.add(entry.key);
        }
        matchedLedgerKeys.add(entry.value);
      }
    }
    for (final key in pooled.keys) {
      if (!matchedLedgerKeys.contains(key)) {
        conflicts.add(PositionIdentity.fromEncoded(key).marketKey);
      }
    }
    positions.removeWhere((key, _) => conflicts.contains(MarketInstrumentKey(
        fundId: key.fundId, exchange: key.exchange).value));
    return ProductPositionAudit._(positions, conflicts, orders, scopedMarkets);
  }
}
