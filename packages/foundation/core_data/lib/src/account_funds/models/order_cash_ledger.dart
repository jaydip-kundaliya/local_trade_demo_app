import '../../orderbook/models/order_dto.dart';

/// Cash effects are derived in integer paise from the committed order book.
/// This avoids a second write when an order fills, cancels or rejects.
final class OrderCashLedger {
  OrderCashLedger(Iterable<OrderDto> orders) {
    final executions = <(OrderDto, OrderFill)>[];
    for (final order in orders) {
      for (final fill in order.executionFills) { executions.add((order, fill)); }
      final isBuy = order.side == 'buy';
      final value = order.executionValuePaise;
      if (value > 0) {
        settledPaise += isBuy ? -value : value;
      }
      settledPaise -= order.executionFills.fold<int>(0, (total, fill) => total + fill.chargesPaise);
      if (isBuy && isActive(order.status)) {
        final gross = order.pendingQuantity * paise(order.limitPrice ?? order.triggerPrice ?? order.ltp);
        // Reserve a per-unit upper bound for separately rounded partial-fill fees.
        reservedPaise += gross + order.pendingQuantity * OrderFill.chargesFor(paise(order.limitPrice ?? order.triggerPrice ?? order.ltp));
      }
    }
    executions.sort((a,b) => a.$2.executedAt.compareTo(b.$2.executedAt));
    final holdings = <String, (int, int)>{};
    for (final (order, fill) in executions) {
      final key = '${order.fundId}:${order.exchange.toUpperCase()}';
      final (quantity, cost) = holdings[key] ?? (0, 0);
      if (order.side == 'buy') {
        holdings[key] = (quantity + fill.quantity, cost + fill.valuePaise);
      } else if (quantity > 0) {
        final remaining = quantity - fill.quantity;
        holdings[key] = remaining <= 0 ? (0,0) : (remaining, (cost * remaining / quantity).round());
      }
    }
    utilisedPaise = holdings.values.fold<int>(0, (sum, holding) => sum + holding.$2);
  }
  int settledPaise = 0;
  int reservedPaise = 0;
  int utilisedPaise = 0;
  int availablePaise(int cashPaise) => cashPaise + settledPaise - reservedPaise;
  static int paise(double value) => (value * 100).round();
  static bool isActive(String status) => const {'open','pending','triggerPending','partiallyFilled'}.contains(status);
}
