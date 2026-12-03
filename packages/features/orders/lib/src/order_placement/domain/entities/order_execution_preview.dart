import 'package:core_data/core_data.dart';
import 'order_draft.dart';
import '../enums/order_enums.dart';

/// Indicative immediate execution using the same capacity and pricing rules as
/// the engine. Displayed depth is informational and is not consumed by fills.
final class OrderExecutionPreview {
  const OrderExecutionPreview({required this.price, required this.executableUnits,
    required this.displayedDepthUnits, required this.chargesPaise});
  final double price;
  final int executableUnits, chargesPaise;
  final int? displayedDepthUnits;

  static OrderExecutionPreview? calculate(OrderDraft draft, {
    required DateTime now, required LivePriceTick? tick,
    required InstrumentMarketSnapshot? depth, required Iterable<OrderDto> orders,
  }) {
    final instrument = draft.instrument;
    if (!DemoMarketRules.validQuantity(draft.quantity, instrument.quantityStep) ||
        (tick != null && (tick.instrumentId != instrument.marketKey ||
          !DemoMarketRules.freshQuote(tick.timestamp, now)))) return null;
    final quote = DemoMarketRules.placementQuote(cataloguePrice: instrument.ltp,
      livePrice: tick?.ltp, liveTimestamp: tick?.timestamp, now: now);
    if (quote == null || !DemoMarketRules.withinCircuit(instrument.instrumentType.name,
      quote, instrument.previousClose, instrument.tickSize)) return null;
    final market = draft.orderType == TradeOrderType.market;
    final limit = draft.limitPrice;
    final immediate = DemoMarketRules.isOpen(now) &&
      (draft.validity == OrderValidity.day || draft.validity == OrderValidity.ioc) &&
      (market || (draft.orderType == TradeOrderType.limit && draft.validity == OrderValidity.ioc));
    final unbounded = market ? DemoMarketRules.marketPrice(quote, instrument.tickSize, draft.side.name)
      : DemoMarketRules.limitExecutionPrice(quote, instrument.tickSize, draft.side.name);
    final price = DemoMarketRules.boundExecutionPrice(instrument.instrumentType.name,
      unbounded, instrument.previousClose, instrument.tickSize);
    if (!DemoMarketRules.validPrice(price, instrument.tickSize) ||
        (market && !DemoMarketRules.withinMarketProtection(quote, price))) return null;
    final reachesLimit = market || (limit != null && DemoMarketRules.validPrice(limit, instrument.tickSize) &&
      (draft.side == OrderSide.buy ? quote <= limit && price <= limit : quote >= limit && price >= limit));
    final capacity = DemoMarketRules.capacity(lotSize: instrument.lotSize, derivative: instrument.isDerivative);
    final units = immediate && reachesLimit ? DemoMarketRules.executableQuantity(orders,
      DemoMarketRules.liquidityKey(instrument.marketKey, tick?.timestamp ?? now),
      pending: draft.quantity, capacity: capacity, step: instrument.quantityStep) : 0;
    final depthUnits = depth != null && tick != null && depth.sequence == tick.sequence &&
        DemoMarketRules.freshQuote(depth.timestamp, now) ?
      (draft.side == OrderSide.buy ? depth.totalAskQuantity : depth.totalBidQuantity) : null;
    try {
      final gross = OrderCashLedger.checkedPaise(BigInt.from(OrderCashLedger.paise(price)) * BigInt.from(units));
      return OrderExecutionPreview(price: price, executableUnits: units,
        displayedDepthUnits: depthUnits, chargesPaise: OrderFill.chargesFor(gross, product: draft.product.name));
    } on Object { return null; }
  }
}
