import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryOrders implements OrderBookLocalApi {
  List<OrderDto> items = [];
  bool fail = false;
  @override
  Future<List<OrderDto>> getOrders() async => items;
  @override
  Future<void> saveOrders(List<OrderDto> orders) async {
    if (fail) throw StateError('simulated write failure');
    items = orders.map((o) => OrderDto.fromJson(o.toJson())).toList();
  }
}
OrderDto sample(String id) => OrderDto(id:id, fundId:'F', symbol:'F', companyName:'Demo', exchange:'NSE', instrumentType:'equity', side:'buy', orderType:'limit', productType:'delivery', status:'open', quantity:10, filledQuantity:0, pendingQuantity:10, ltp:100, limitPrice:100, validity:'DAY', createdAt:DateTime.utc(2026,12,2,5), updatedAt:DateTime.utc(2026,12,2,5));
void main() {
  test('persisted liquidity is shared across placement and engine', () async {
    final key = DemoMarketRules.liquidityKey('F:NSE', DateTime.utc(2026,12,2,5));
    final first = sample('A').fillAt(size: 7, price: 100, time: DateTime.utc(2026,12,2,5), liquidityKey: key);
    final api = MemoryOrders();
    await OrderStore(api).append(first);
    final restarted = OrderStore(api);
    expect(DemoMarketRules.remainingLiquidity(await restarted.getOrders(), key, 10), 3);
    expect(DemoMarketRules.remainingLiquidity(restarted.current, 'other', 10), 10);
  });
  test('contract expiry and option intrinsic settlement', () {
    final expiry = DateTime(2026,8,25);
    expect(DemoMarketRules.contractExpired(expiry, DateTime.utc(2026,8,25,9,59)), false);
    expect(DemoMarketRules.contractExpired(expiry, DateTime.utc(2026,8,25,10)), true);
    expect(DemoMarketRules.optionSettlement(110,100,'CE'),10);
    expect(DemoMarketRules.optionSettlement(110,100,'PE'),0);
  });
  test('future-dated quotes are not fresh', () {
    final now = DateTime.utc(2026,12,2,5);
    expect(DemoMarketRules.freshQuote(now.add(const Duration(seconds: 1)), now), false);
    expect(DemoMarketRules.freshQuote(now.subtract(const Duration(seconds: 11)), now), false);
    expect(DemoMarketRules.freshQuote(now, now), true);
  });
  test('AMO Friday evening waits until Monday', () {
    final friday = DateTime.utc(2026,12,4,12);
    expect(DemoMarketRules.nextSessionOpen(friday), DateTime.utc(2026,12,7,3,45));
    expect(DemoMarketRules.eligible('AMO',friday,DateTime.utc(2026,12,7,3,44)), false);
    expect(DemoMarketRules.eligible('AMO',friday,DateTime.utc(2026,12,7,3,45)), true);
  });
  test('DAY expiry is IST session close', () {
    final created = DateTime.utc(2026,12,2,4);
    expect(DemoMarketRules.expired('DAY',created,DateTime.utc(2026,12,2,10)), true);
    expect(DemoMarketRules.expired('GTT',created,DateTime.utc(2026,12,3)), false);
  });
  test('failed persistence leaves committed state intact', () async {
    final api = MemoryOrders(); final store = OrderStore(api);
    await store.append(sample('A')); api.fail = true;
    await expectLater(store.cancel('A'), throwsStateError);
    expect(store.current.single.status, 'open');
    api.fail = false; expect(await store.cancel('A'), true);
  });
  test('completed fill cannot be edited', () async {
    final store = OrderStore(MemoryOrders());
    await store.append(sample('A').fillAt(size:4,price:95,time:DateTime.utc(2026,12,2,6)));
    final current = store.current.single;
    await expectLater(store.replace(current.copyWith(fills:[OrderFill(quantity:4,price:90,executedAt:current.updatedAt)])),throwsStateError);
  });
  test('duplicate ID and invalid quantity rejected', () async {
    final store = OrderStore(MemoryOrders());
    await store.append(sample('A'));
    await expectLater(store.append(sample('A')), throwsStateError);
    await expectLater(store.append(sample('B').copyWith(pendingQuantity:9)), throwsStateError);
  });
  test('demo fees persist on each fill', () {
    final o = sample('fee').fillAt(size: 4, price: 95, time: DateTime.utc(2026,12,2,6));
    final restored = OrderDto.fromJson(o.toJson());
    expect(restored.executionFills.single.brokeragePaise, 19);
    expect(restored.executionFills.single.taxPaise, 19);
    expect(restored.executionFills.single.chargesPaise, 38);
  });
  test('IOC partial cancellation preserves execution and cash', () {
    final o = sample('A').fillAt(size:4,price:95,time:DateTime.utc(2026,12,2,6),cancelRemainder:true);
    expect(o.status,'cancelled'); expect(o.pendingQuantity,0);
    expect(OrderCashLedger([o]).settledPaise,-38038);
    expect(OrderCashLedger([o]).reservedPaise,0);
  });
}
