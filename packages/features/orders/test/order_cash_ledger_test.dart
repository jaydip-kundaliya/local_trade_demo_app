import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

OrderDto order(String side, String id) => OrderDto(id: id, fundId: 'F', symbol: 'F', companyName: 'Demo', exchange: 'NSE', instrumentType: 'equity', side: side, orderType: 'limit', productType: 'delivery', status: 'open', quantity: 10, filledQuantity: 0, pendingQuantity: 10, ltp: 100, limitPrice: 100, validity: 'DAY', createdAt: DateTime.utc(2026, 12, 2), updatedAt: DateTime.utc(2026, 12, 2));
void main() {
  test('partial fill cancellation releases only the unused reservation', () {
    final pending = order('buy', '1');
    final partial = pending.fillAt(size: 4, price: 95, time: DateTime.utc(2026, 12, 2));
    expect(OrderCashLedger([partial]).reservedPaise, 60000);
    final cancelled = partial.copyWith(status: 'cancelled', pendingQuantity: 0);
    final ledger = OrderCashLedger([cancelled]);
    expect(ledger.reservedPaise, 0);
    expect(ledger.settledPaise, -38000);
  });
  test('sale credits proceeds without another wallet write', () {
    final buy = order('buy', '1').fillAt(size: 10, price: 100, time: DateTime.utc(2026, 12, 2, 9));
    final sell = order('sell', '2').fillAt(size: 10, price: 110, time: DateTime.utc(2026, 12, 2, 10));
    expect(OrderCashLedger([buy, sell]).settledPaise, 10000);
  });
}
