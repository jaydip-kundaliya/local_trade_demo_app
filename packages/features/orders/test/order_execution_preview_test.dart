import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/src/order_placement/domain/entities/order_draft.dart';
import '../lib/src/order_placement/domain/entities/order_execution_preview.dart';
import '../lib/src/order_placement/domain/entities/order_instrument.dart';
import '../lib/src/order_placement/domain/enums/order_enums.dart';

void main() {
  final now = DateTime.utc(2026, 12, 3, 5);
  const instrument = OrderInstrument(id: 'demo', symbol: 'DEMO', companyName: 'Demo',
    instrumentType: OrderInstrumentType.equity, availableExchanges: [TradeExchange.nse],
    defaultExchange: TradeExchange.nse, ltp: 100, previousClose: 100,
    change: 0, changePercent: 0, lotSize: 1, tickSize: .05,
    allowedOrderTypes: TradeOrderType.values, allowedProducts: [TradeProduct.delivery]);
  const draft = OrderDraft(instrument: instrument, side: OrderSide.buy,
    exchange: TradeExchange.nse, quantity: 250, orderType: TradeOrderType.market,
    product: TradeProduct.delivery, validity: OrderValidity.day);
  LivePriceTick tick(DateTime time) => LivePriceTick(instrumentId: instrument.marketKey,
    symbol: 'DEMO', ltpMinor: 10000, previousLtpMinor: 10000, previousCloseMinor: 10000,
    changeMinor: 0, changePercent: 0, direction: LivePriceDirection.flat,
    timestamp: time, sequence: 1);
  test('market preview shares execution capacity and fees', () {
    final result = OrderExecutionPreview.calculate(draft, now: now,
      tick: tick(now), depth: null, orders: []);
    expect(result, isNotNull);
    expect(result!.executableUnits, 100);
    expect(result.price, 100.05);
    expect(result.chargesPaise, OrderFill.chargesFor(1000500));
    expect(result.displayedDepthUnits, isNull);
  });
  test('stale quote does not become a catalogue fallback', () {
    expect(OrderExecutionPreview.calculate(draft, now: now,
      tick: tick(now.subtract(const Duration(seconds: 11))), depth: null, orders: []), isNull);
  });
}
