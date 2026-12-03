import 'dart:convert';

import '../../market/market_instrument_key.dart';
import '../../market/trade_exchange.dart';
import '../../orderbook/models/order_dto.dart';
import 'position_cost_basis.dart';

/// Stable accounting identity, deliberately separate from the live quote key.
/// Legacy orders retain their original two-part pooled key. New orders may
/// use a three-part product key after the old pool is flat and has no holds.
final class PositionIdentity {
  PositionIdentity({required this.fundId, required this.exchange, String? product})
      : product = product == null ? null : normalizeProduct(product) {
    if (fundId.trim().isEmpty) throw ArgumentError('Missing fund identity.');
  }

  factory PositionIdentity.forOrder(OrderDto order) => PositionIdentity(
      fundId: order.fundId, exchange: TradeExchange.parse(order.exchange),
      product: order.productScoped ? order.productType : null);

  factory PositionIdentity.fromEncoded(String encoded) {
    final data = jsonDecode(encoded);
    if (data is! List || (data.length != 2 && data.length != 3) ||
        data[0] is! String || data[1] is! String ||
        (data.length == 3 && data[2] is! String)) {
      throw const FormatException('Invalid position identity.');
    }
    return PositionIdentity(fundId: data[0] as String,
        exchange: TradeExchange.parse(data[1] as String),
        product: data.length == 3 ? data[2] as String : null);
  }

  final String fundId;
  final TradeExchange exchange;
  final String? product;
  String get encoded => jsonEncode([fundId, exchange.code, if (product != null) product]);
  String get marketKey => MarketInstrumentKey(fundId: fundId, exchange: exchange).value;
  PositionIdentity get pooled => PositionIdentity(fundId: fundId, exchange: exchange);
  bool get productScoped => product != null;

  static String normalizeProduct(String value) {
    final product = value.trim().toLowerCase();
    if (!const {'delivery', 'intraday', 'overnight'}.contains(product)) {
      throw ArgumentError('Unsupported position product: $value.');
    }
    return product;
  }

  /// Product is optional only for aggregate/read-only callers. A legacy open
  /// pool remains sellable through the existing product choices until flat.
  bool matches(String fund, TradeExchange venue, String? selectedProduct) =>
      fundId == fund && exchange == venue &&
      (product == null || selectedProduct == null || product == normalizeProduct(selectedProduct));

  @override
  bool operator ==(Object other) => other is PositionIdentity &&
      other.fundId == fundId && other.exchange == exchange && other.product == product;
  @override
  int get hashCode => Object.hash(fundId, exchange, product);
  @override
  String toString() => encoded;
}

/// Pure position projection, with exact cost allocation and independently
/// tracked realised gross P&L. Signed replay is a calculation capability only;
/// callers at the financial mutation boundary must use long-only replay.
final class PositionInventory {
  PositionInventory._(Map<PositionIdentity, PositionCostBasis> positions,
      Map<PositionIdentity, int> realised)
      : positions = Map.unmodifiable(positions), realisedGrossPaise = Map.unmodifiable(realised);

  final Map<PositionIdentity, PositionCostBasis> positions;
  final Map<PositionIdentity, int> realisedGrossPaise;

  static bool active(OrderDto order) => const {
    'open', 'pending', 'triggerpending', 'partiallyfilled',
  }.contains(order.status.replaceAll('_', '').toLowerCase());

  static PositionInventory replay(Iterable<OrderDto> orders, {bool allowShort = false}) {
    final fills = <({OrderDto order, OrderFill fill, int index})>[];
    final ids = <String>{};
    for (final order in orders) {
      if (!ids.add(order.id)) throw StateError('Duplicate order identity.');
      for (final (index, fill) in order.executionFills.indexed) {
        fills.add((order: order, fill: fill, index: index));
      }
    }
    fills.sort((a, b) {
      var c = a.fill.executedAt.compareTo(b.fill.executedAt);
      if (c != 0) return c;
      c = a.order.createdAt.compareTo(b.order.createdAt);
      if (c != 0) return c;
      c = a.order.id.compareTo(b.order.id);
      return c != 0 ? c : a.index.compareTo(b.index);
    });
    final positions = <PositionIdentity, PositionCostBasis>{};
    final realised = <PositionIdentity, int>{};
    for (final row in fills) {
      final o = row.order, f = row.fill;
      final key = PositionIdentity.forOrder(o);
      final side = o.side.toLowerCase();
      if (!const {'buy', 'sell'}.contains(side) || f.quantity <= 0 ||
          !f.price.isFinite || f.price < 0 || f.price > PositionCostBasis.maxExact / 100) {
        throw StateError('Invalid execution in ${o.id}.');
      }
      final value = PositionCostBasis.checked(BigInt.from((f.price * 100).round()) *
          BigInt.from(f.quantity));
      final basis = positions[key] ?? const PositionCostBasis.flat();
      final result = basis.applyFill(isBuy: side == 'buy', units: f.quantity,
          valuePaise: value, allowShort: allowShort && key.productScoped && key.product != 'delivery');
      if (result.position.quantity == 0) {
        positions.remove(key);
      } else {
        positions[key] = result.position;
      }
      realised[key] = PositionCostBasis.checked(BigInt.from(realised[key] ?? 0) +
          BigInt.from(result.realisedGrossPaise));
    }
    return PositionInventory._(positions, realised);
  }

  int owned(String fundId, TradeExchange exchange, {String? product}) =>
      PositionCostBasis.checked(positions.entries.where((e) => e.key.matches(fundId, exchange, product))
          .fold<BigInt>(BigInt.zero, (sum, e) => sum + BigInt.from(e.value.quantity)));

  static Map<PositionIdentity, int> reservedSells(Iterable<OrderDto> orders) {
    final holds = <PositionIdentity, int>{};
    for (final order in orders.where((o) => active(o) && o.side.toLowerCase() == 'sell')) {
      if (order.pendingQuantity < 0) throw StateError('Negative sell reservation.');
      final key = PositionIdentity.forOrder(order);
      holds[key] = PositionCostBasis.checked(BigInt.from(holds[key] ?? 0) +
          BigInt.from(order.pendingQuantity));
    }
    return holds;
  }

  static int availableFromProjection(Map<PositionIdentity, int> quantities,
      Iterable<OrderDto> orders, String fundId, TradeExchange exchange, {String? product}) {
    final holds = reservedSells(orders);
    var total = BigInt.zero;
    for (final row in quantities.entries) {
      if (!row.key.matches(fundId, exchange, product)) continue;
      final available = BigInt.from(row.value) - BigInt.from(holds[row.key] ?? 0);
      if (available > BigInt.zero) total += available;
    }
    return PositionCostBasis.checked(total);
  }

  int available(Iterable<OrderDto> orders, String fundId, TradeExchange exchange,
      {String? product}) => availableFromProjection(
          {for (final p in positions.entries) p.key: p.value.quantity},
          orders, fundId, exchange, product: product);

  /// Choose the immutable scope inside the serialized order mutation. An old
  /// market can transition naturally once all legacy orders are terminal and
  /// its pooled inventory is flat. No old order is rewritten or reattributed.
  static bool scopeForNewOrder(Iterable<OrderDto> orders, String fundId, TradeExchange exchange) {
    final market = orders.where((o) => o.fundId == fundId &&
        TradeExchange.parse(o.exchange) == exchange).toList();
    if (market.any((o) => o.productScoped)) return true;
    if (market.any(active)) return false;
    return replay(market).positions.isEmpty;
  }

  /// A scoped market cannot have any open legacy inventory or legacy orders.
  /// Pending sells must be backed by inventory in their own product, not by
  /// another product. Legacy-only markets keep their old behavior.
  static void validateScopedOrders(List<OrderDto> orders) {
    final scopedMarkets = orders.where((o) => o.productScoped)
        .map((o) => PositionIdentity.forOrder(o).pooled).toSet();
    if (scopedMarkets.isEmpty) return;
    final relevant = orders.where((o) => scopedMarkets.contains(PositionIdentity.forOrder(o).pooled)).toList();
    if (relevant.any((o) => !o.productScoped && active(o))) {
      throw StateError('Scoped market has an unfinished legacy order.');
    }
    final projected = replay(relevant);
    if (projected.positions.keys.any((k) => !k.productScoped)) {
      throw StateError('Scoped market has open legacy inventory.');
    }
    for (final row in reservedSells(relevant).entries) {
      if (row.value > (projected.positions[row.key]?.quantity ?? 0)) {
        throw StateError('Sell reservation exceeds product inventory.');
      }
    }
  }

  /// Enforce the scope marker at both OrderStore and the SQLite boundary,
  /// even for callers that bypass the normal order ticket.
  static void validateTransition(List<OrderDto> before, List<OrderDto> after) {
    final old = {for (final o in before) o.id: o};
    final nextIds = after.map((o) => o.id).toSet();
    if (nextIds.length != after.length || !old.keys.every(nextIds.contains)) {
      throw StateError('Committed order identities cannot be removed or duplicated.');
    }
    final knownScoped = before.where((o) => o.productScoped)
        .map((o) => PositionIdentity.forOrder(o).pooled).toSet();
    final nextScoped = after.where((o) => o.productScoped)
        .map((o) => PositionIdentity.forOrder(o).pooled).toSet();
    for (final o in after) {
      final previous = old[o.id];
      if (previous != null) {
        if (previous.productScoped != o.productScoped || previous.fundId != o.fundId ||
            previous.exchange != o.exchange || previous.productType != o.productType ||
            previous.side != o.side || previous.createdAt != o.createdAt) {
          throw StateError('Position identity is immutable.');
        }
        continue;
      }
      final key = PositionIdentity.forOrder(o);
      if (!o.productScoped && (knownScoped.contains(key.pooled) || nextScoped.contains(key.pooled))) {
        throw StateError('Cannot create legacy order in a scoped market.');
      }
      if (o.productScoped && !scopeForNewOrder(before, key.fundId, key.exchange)) {
        throw StateError('Close the legacy position and pending orders before using product scope.');
      }
    }
    validateScopedOrders(after);
  }
}
