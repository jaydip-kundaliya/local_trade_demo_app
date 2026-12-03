import 'package:core_data/core_data.dart' show OrderFill, DemoMarketRules, OrderCashLedger;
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

  /// Indicative execution price using the engine's actual price rule.
  /// Trigger orders are valued at their trigger, not treated as immediate fills.
  double? get indicativeExecutionPrice {
    final quote = instrument.ltp;
    if (!DemoMarketRules.validQuotePrice(quote) ||
        !DemoMarketRules.validPrice(instrument.tickSize, instrument.tickSize)) return null;
    if (orderType.requiresLimitPrice) {
      return DemoMarketRules.validPrice(limitPrice, instrument.tickSize) ? limitPrice : null;
    }
    final reference = orderType.requiresTriggerPrice ? triggerPrice : quote;
    if (reference == null || !DemoMarketRules.validQuotePrice(reference)) return null;
    final unbounded = DemoMarketRules.marketPrice(reference, instrument.tickSize, side.name);
    final price = DemoMarketRules.boundExecutionPrice(instrument.instrumentType.name,
        unbounded, instrument.previousClose, instrument.tickSize);
    if (!DemoMarketRules.validPrice(price, instrument.tickSize) ||
        !DemoMarketRules.withinMarketProtection(reference, price)) return null;
    return price;
  }

  int? get indicativeGrossPaise {
    final price = indicativeExecutionPrice;
    if (price == null || quantity <= 0) return null;
    try {
      return OrderCashLedger.checkedPaise(BigInt.from(OrderCashLedger.paise(price)) * BigInt.from(quantity));
    } on ArgumentError { return null; }
      on RangeError { return null; }
      on StateError { return null; }
  }

  // Conservative ticket funding includes one adverse tick for market-style orders.
  // Actual pending reserves are determined from the committed order by the ledger.
  int get estimatedUnitPaise {
    final price = orderType.requiresLimitPrice ? limitPrice :
        (orderType.requiresTriggerPrice ? triggerPrice : instrument.ltp);
    if (price == null || !price.isFinite || price <= 0) return 0;
    final buffered = price + (orderType.requiresLimitPrice ? 0 : instrument.tickSize);
    return buffered.isFinite && buffered <= OrderCashLedger.maxExactPaise / 100 ? (buffered * 100).round() : 0;
  }
  int get reservedUnitPaise => estimatedUnitPaise + OrderFill.chargesFor(estimatedUnitPaise, product: product.name);
  double get requiredCash {
    if (side != OrderSide.buy || quantity <= 0 || estimatedUnitPaise <= 0) return 0;
    try {
      return OrderCashLedger.requiredForBuy(quantity, estimatedUnitPaise, product.name) / 100;
    } on ArgumentError { return double.infinity; }
      on StateError { return double.infinity; }
      on RangeError { return double.infinity; }
  }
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
