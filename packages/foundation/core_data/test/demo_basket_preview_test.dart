import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'order_engine_rules_test.dart' show sample;

DemoBasketLeg leg(String id) => DemoBasketLeg(id: id, fundId: 'F',
    exchange: TradeExchange.nse, product: 'delivery', side: 'buy',
    quantity: 10, pricePaise: 10000);

void main() {
  test('draft rejects duplicate leg IDs and empty baskets', () {
    expect(() => DemoBasketPlan(id: 'B', legs: [leg('A'), leg('A')]), throwsArgumentError);
    expect(() => DemoBasketPlan(id: 'B', legs: []), throwsArgumentError);
  });
  test('missing catalogue entry cannot yield a funding preview', () {
    final plan = DemoBasketPlan(id: 'B', legs: [leg('A')]);
    expect(() => plan.preview(catalogue: [], now: DateTime.utc(2026),
      availableCashPaise: 100000), throwsArgumentError);
  });
  test('status inspection preserves partial fills and missing legs', () {
    final plan = DemoBasketPlan(id: 'B', legs: [leg('A'), leg('B')]);
    final order = sample('O').fillAt(size: 4, price: 100, time: DateTime.utc(2026));
    final result = plan.inspectOrders(orderIdsByLeg: {'A': 'O', 'B': 'missing'}, orders: [order]);
    expect(result['A']!.filledQuantity, 4);
    expect(result['B'], isNull);
    expect(() => plan.inspectOrders(orderIdsByLeg: {'A':'O','B':'O'}, orders:[order]), throwsArgumentError);
    expect(() => plan.inspectOrders(orderIdsByLeg: {'A':'O'}, orders:[order.copyWith(quantity: 11)]), throwsStateError);
  });
}
