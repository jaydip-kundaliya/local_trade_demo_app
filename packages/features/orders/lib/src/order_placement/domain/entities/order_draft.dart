import 'package:core_data/core_data.dart' show OrderFill;
import 'order_instrument.dart';
import '../enums/order_enums.dart';

class OrderDraft {
  const OrderDraft({
    required this.instrument,
    required this.side,
    required this.exchange,
    required this.quantity,
    required this.orderType,
    required this.product,
    required this.validity,
    this.clientRequestId,
    this.limitPrice,
    this.triggerPrice,
  });

  final String? clientRequestId;
  final OrderInstrument instrument;
  final OrderSide side;
  final TradeExchange exchange;
  final int quantity;
  final TradeOrderType orderType;
  final TradeProduct product;
  final OrderValidity validity;
  final double? limitPrice;
  final double? triggerPrice;

  // The same conservative per-unit fee rounding used by the cash ledger.
  int get estimatedUnitPaise {
    final price = orderType.requiresLimitPrice ? limitPrice :
        (orderType.requiresTriggerPrice ? triggerPrice : instrument.ltp);
    if (price == null || !price.isFinite || price <= 0) return 0;
    final buffered = price + (orderType.requiresLimitPrice ? 0 : instrument.tickSize);
    return buffered.isFinite ? (buffered * 100).round() : 0;
  }
  int get reservedUnitPaise => estimatedUnitPaise + OrderFill.chargesFor(estimatedUnitPaise);
  double get requiredCash => side == OrderSide.buy && quantity > 0 ? quantity * reservedUnitPaise / 100 : 0;
  int maximumQuantity(double cash, int availableSell) {
    final step = instrument.quantityStep;
    if (step <= 0 || !cash.isFinite) return 0;
    final units = side == OrderSide.sell ? availableSell :
        reservedUnitPaise > 0 ? (cash * 100).floor() ~/ reservedUnitPaise : 0;
    return units <= 0 ? 0 : (units ~/ step) * step;
  }

  double get estimatedOrderValue =>
      quantity *
      (orderType.requiresLimitPrice ? (limitPrice ?? 0) : (orderType.requiresTriggerPrice ? (triggerPrice ?? 0) : instrument.ltp));
}
