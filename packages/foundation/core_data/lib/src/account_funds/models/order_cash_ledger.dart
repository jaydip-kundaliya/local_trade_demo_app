import '../../orderbook/models/order_dto.dart';
import '../../positions/models/position_cost_basis.dart';
import '../../positions/models/position_inventory.dart';

/// Cash effects are derived in integer paise from the committed order book.
/// This avoids a second write when an order fills, cancels or rejects.
final class OrderCashLedger {
  OrderCashLedger(Iterable<OrderDto> orders) {
    final executions = <(OrderDto, OrderFill)>[];
    final reservationsByProduct = <String, int>{};
    for (final order in orders) {
      for (final fill in order.executionFills) { executions.add((order, fill)); }
      final isBuy = order.side == 'buy';
      final value = order.executionValuePaise;
      if (value > 0) {
        settledPaise += isBuy ? -value : value;
      }
      settledPaise -= order.executionFills.fold<int>(0, (total, fill) => total + fill.chargesPaise);
      if (isBuy && isActive(order.status)) {
        final hold = reservationFor(order);
        reservedPaise = checkedPaise(BigInt.from(reservedPaise) + BigInt.from(hold));
        if (hold > 0) {
          final product = order.productType.trim().toLowerCase();
          final key = const {'delivery', 'intraday', 'overnight'}.contains(product)
              ? product : 'legacy';
          reservationsByProduct[key] = checkedPaise(
              BigInt.from(reservationsByProduct[key] ?? 0) + BigInt.from(hold));
        }
      }
    }
    reservedByProductPaise = Map.unmodifiable(reservationsByProduct);
    // Preserve committed order/fill sequence for equal timestamps.
    final sequence = {for (var i = 0; i < executions.length; i++) executions[i]: i};
    executions.sort((a,b) {
      final time = a.$2.executedAt.compareTo(b.$2.executedAt);
      if (time != 0) return time;
      final creation = a.$1.createdAt.compareTo(b.$1.createdAt);
      if (creation != 0) return creation;
      final order = a.$1.id.compareTo(b.$1.id);
      return order != 0 ? order : sequence[a]!.compareTo(sequence[b]!);
    });
    final holdings = <String, (int, int)>{};
    for (final (order, fill) in executions) {
      final key = PositionIdentity.forOrder(order).encoded;
      final (quantity, cost) = holdings[key] ?? (0, 0);
      if (order.side == 'buy') {
        final next = PositionCostBasis(quantity: quantity, costPaise: cost)
            .applyFill(isBuy: true, units: fill.quantity, valuePaise: fill.valuePaise).position;
        holdings[key] = (next.quantity, next.costPaise);
      } else if (quantity > 0) {
        if (fill.quantity >= quantity) {
          // A single-order cash-delta calculation may not include its buys.
          holdings.remove(key);
        } else {
          final next = PositionCostBasis(quantity: quantity, costPaise: cost)
              .applyFill(isBuy: false, units: fill.quantity, valuePaise: fill.valuePaise).position;
          holdings[key] = (next.quantity, next.costPaise);
        }
      }
    }
    utilisedPaise = holdings.values.fold<int>(0, (sum, holding) => sum + holding.$2);
  }
  int settledPaise = 0;
  int reservedPaise = 0;
  late final Map<String, int> reservedByProductPaise;
  int utilisedPaise = 0;
  int availablePaise(int cashPaise) => cashPaise + settledPaise - reservedPaise;
  static const maxExactPaise = 9007199254740991;
  static int checkedPaise(BigInt value) {
    if (value.abs() > BigInt.from(maxExactPaise)) {
      throw RangeError('Cash amount exceeds the supported exact paise range.');
    }
    return value.toInt();
  }

  static int paise(double value) {
    if (!value.isFinite || value.abs() > maxExactPaise / 100) {
      throw ArgumentError('Invalid cash amount.');
    }
    return checkedPaise(BigInt.from((value * 100).round()));
  }

  /// Full-cash reserve, including the upper bound for per-fill fee rounding.
  static int reservationFor(OrderDto order) {
    if (order.side != 'buy' || !isActive(order.status)) return 0;
    final units = order.pendingQuantity;
    if (units < 0) throw StateError('Negative pending quantity.');
    if (units == 0) return 0;
    final price = paise(order.limitPrice ?? order.triggerPrice ?? order.ltp);
    if (price <= 0) throw StateError('Invalid reservation price.');
    return requiredForBuy(units, price, order.productType);
  }

  static int requiredForBuy(int units, int unitPaise, String product) {
    if (units < 0 || unitPaise < 0 || (units > 0 && unitPaise == 0)) {
      throw ArgumentError('Invalid buy funding inputs.');
    }
    final fee = OrderFill.chargesFor(unitPaise, product: product);
    return checkedPaise(BigInt.from(units) *
        (BigInt.from(unitPaise) + BigInt.from(fee)));
  }
  static bool isActive(String status) => const {'open','pending','triggerPending','partiallyFilled'}.contains(status);
}
