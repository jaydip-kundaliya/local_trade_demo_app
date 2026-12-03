import 'package:flutter_test/flutter_test.dart';
import '../lib/src/order_placement/domain/entities/order_draft.dart';
import '../lib/src/order_placement/domain/entities/order_instrument.dart';
import '../lib/src/order_placement/domain/enums/order_enums.dart';

OrderDraft draft({OrderSide side = OrderSide.buy, int lot = 1, double price = 100}) => OrderDraft(
  instrument: OrderInstrument(id: 'demo', symbol: 'DEMO', companyName: 'Demo',
    instrumentType: lot == 1 ? OrderInstrumentType.equity : OrderInstrumentType.future,
    availableExchanges: const [TradeExchange.nse], defaultExchange: TradeExchange.nse,
    ltp: 100, change: 0, changePercent: 0, lotSize: lot, tickSize: .05,
    allowedOrderTypes: TradeOrderType.values, allowedProducts: const [TradeProduct.delivery]),
  side: side, exchange: TradeExchange.nse, quantity: 10, orderType: TradeOrderType.limit,
  product: TradeProduct.delivery, validity: OrderValidity.day, limitPrice: price,
);
void main() {
  test('conservative fee rounding matches per-unit reservation', () {
    final value = draft();
    expect(value.requiredCash, 1001);
    expect(value.maximumQuantity(1000, 0), 9);
    expect(value.maximumQuantity(1001, 0), 10);
  });
  test('max quantity rounds down to complete lots', () {
    expect(draft(lot: 5).maximumQuantity(999, 0), 5);
    expect(draft(lot: 5, side: OrderSide.sell).maximumQuantity(0, 13), 10);
  });
  test('limit preview preserves tick-aligned limit and exact gross', () {
    expect(draft().indicativeExecutionPrice, 100);
    expect(draft().indicativeGrossPaise, 100000);
    expect(draft(price: 100.03).indicativeGrossPaise, isNull);
  });
  test('invalid limit produces no affordable quantity', () {
    expect(draft(price: double.nan).maximumQuantity(1000, 0), 0);
  });
}
