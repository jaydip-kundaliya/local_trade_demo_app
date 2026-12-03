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
  test('equity circuits share exact inward tick rounding and boundary protection', () {
    expect(DemoMarketRules.equityCircuitBand(100, .05), (9000, 11000));
    expect(DemoMarketRules.equityCircuitBand(100.01, .05), (9005, 11000));
    expect(DemoMarketRules.equityCircuitBand(100, 0), isNull);
    expect(DemoMarketRules.withinCircuit('EQUITY', 89.95, 100, .05), false);
    expect(DemoMarketRules.withinCircuit('EQUITY', 90, 100, .05), true);
    expect(DemoMarketRules.withinCircuit('EQUITY', 110, 100, .05), true);
    expect(DemoMarketRules.withinCircuit('EQUITY', 110.05, 100, .05), false);
    expect(DemoMarketRules.boundExecutionPrice('equity', 110.05, 100, .05), 110);
    expect(DemoMarketRules.boundExecutionPrice('equity', 89.95, 100, .05), 90);
    expect(DemoMarketRules.boundExecutionPrice('option', 110.05, 100, .05), 110.05);
    const seed = LiveInstrumentSeed(instrumentId: 'F', symbol: 'F',
        ltpMinor: 10000, previousCloseMinor: 10000, tickSizeMinor: 5,
        lowerCircuitMinor: 9000, upperCircuitMinor: 11000);
    expect(seed.toMessage()['lowerCircuitMinor'], 9000);
    expect(seed.acceptsCircuitPrice(11005), false);
    expect(seed.acceptsCircuitPrice(9000), true);
  });
  test('committed original fee estimate cannot be replaced', () async {
    final store = OrderStore(MemoryOrders());
    final original = OrderDto.fromJson(sample('fees').toJson()
      ..['submittedFeeEstimatePaise'] = 100);
    await store.append(original);
    final changed = OrderDto.fromJson(original.toJson()
      ..['submittedFeeEstimatePaise'] = 200);
    await expectLater(store.replace(changed), throwsStateError);
    expect((await store.getOrders()).single.submittedFeeEstimatePaise, 100);
  });
  test('accepted fee estimate survives serialization and partial fills', () {
    final json = sample('estimated').toJson()..['submittedFeeEstimatePaise'] = 100;
    final order = OrderDto.fromJson(json);
    expect(order.submittedFeeEstimatePaise, 100);
    expect(order.finalFeeDifferencePaise, isNull);
    final partial = order.fillAt(size: 3, price: 100, time: order.createdAt);
    expect(partial.actualChargesPaise, 30);
    expect(partial.finalFeeDifferencePaise, isNull);
    final terminal = partial.copyWith(status: 'cancelled', pendingQuantity: 0);
    final restored = OrderDto.fromJson(terminal.toJson());
    expect(restored.submittedFeeEstimatePaise, 100);
    expect(restored.finalFeeDifferencePaise, -70);
    expect(sample('legacy').toJson().containsKey('submittedFeeEstimatePaise'), false);
    expect(sample('legacy').finalFeeDifferencePaise, isNull);
    expect(() => OrderDto.fromJson(json..['submittedFeeEstimatePaise'] = -1), throwsFormatException);
  });
  test('v1 product schedules preserve existing rates and conservative holds', () {
    for (final product in ['delivery', 'intraday', 'overnight']) {
      expect(OrderFill.brokerageFor(2001, product: product), 2);
      expect(OrderFill.taxFor(2001, product: product), 2);
      for (var units = 1; units <= 50; units++) {
        expect(OrderFill.chargesFor(units * 2001, product: product),
          lessThanOrEqualTo(units * OrderFill.chargesFor(2001, product: product)));
      }
    }
  });
  test('new fills persist fee policy and historical fills remain unversioned', () {
    final time = DateTime.utc(2026,12,2,6);
    final old = OrderFill(quantity: 1, price: 100, executedAt: time,
      brokeragePaise: 17, taxPaise: 3);
    final restoredOld = OrderFill.fromJson(old.toJson());
    expect(restoredOld.feePolicyVersion, isNull);
    expect(restoredOld.toJson(), old.toJson());
    expect(restoredOld.chargesPaise, 20);
    final filled = sample('version').fillAt(size: 1, price: 100, time: time);
    final restored = OrderDto.fromJson(filled.toJson()).executionFills.single;
    expect(restored.feePolicyVersion, 'demo-fees-v1');
    expect(restored.chargesPaise, 10);
  });
  test('placement quote never falls back from a stale or invalid live quote', () {
    final now = DateTime.utc(2026, 12, 2, 5);
    double? quote(double? live, DateTime? at) => DemoMarketRules.placementQuote(
      cataloguePrice: 100, livePrice: live, liveTimestamp: at, now: now);
    expect(quote(null, null), 100);
    expect(quote(101.05, now), 101.05);
    expect(quote(101, now.subtract(const Duration(seconds: 11))), isNull);
    expect(quote(101, now.add(const Duration(seconds: 1))), isNull);
    expect(quote(double.nan, now), isNull);
    expect(quote(101, null), isNull);
  });
  test('market slippage and protection use exact paise and adverse ticks', () {
    expect(DemoMarketRules.marketPrice(100.05, .05, 'buy'), 100.10);
    expect(DemoMarketRules.marketPrice(100.05, .05, 'sell'), 100);
    expect(DemoMarketRules.marketPrice(.05, .05, 'sell'), .05);
    expect(DemoMarketRules.limitExecutionPrice(100.05, .05, 'buy'), 100.05);
    expect(DemoMarketRules.limitExecutionPrice(100.05, .05, 'sell'), 100.05);
    expect(DemoMarketRules.limitExecutionPrice(100.03, .05, 'buy'), 100);
    expect(DemoMarketRules.limitExecutionPrice(100.03, .05, 'sell'), 100.05);
    expect(DemoMarketRules.withinMarketProtection(100, 103), true);
    expect(DemoMarketRules.withinMarketProtection(100, 103.01), false);
    expect(DemoMarketRules.marketPrice(100, 0, 'buy').isNaN, true);
  });
  test('persisted budget is lot aligned and bounded by current execution pass', () {
    final at = DateTime.utc(2026, 12, 2, 5);
    final key = DemoMarketRules.liquidityKey('F:NSE', at);
    final filled = sample('A').fillAt(size: 4, price: 100, time: at, liquidityKey: key);
    expect(DemoMarketRules.executableQuantity([filled], key,
      pending: 20, capacity: 10, step: 3), 6);
    expect(DemoMarketRules.executableQuantity([filled], key,
      pending: 20, capacity: 10, step: 3, remainingInPass: 5), 3);
    expect(DemoMarketRules.executableQuantity([filled], key,
      pending: 20, capacity: 10, step: 0), 0);
  });
  test('pending orders use creation time then stable ID', () {
    final orders = [sample('B'), sample('A')];
    orders.sort(DemoMarketRules.compareExecutionPriority);
    expect(orders.map((o) => o.id), ['A', 'B']);
  });
  test('shared charge policy preserves rounding and avoids multiplication overflow', () {
    expect(OrderFill.chargesFor(0), 0);
    expect(OrderFill.chargesFor(1), 2);
    expect(OrderFill.chargesFor(2000), 2);
    expect(OrderFill.chargesFor(2001), 4);
    expect(OrderFill.brokerageFor(9000000000000000000), 4500000000000000);
    expect(() => OrderFill.chargesFor(-1), throwsArgumentError);
  });
  test('shared calendar and regular session boundaries', () {
    final open = DateTime.utc(2026, 12, 2, 3, 45);
    final close = DateTime.utc(2026, 12, 2, 10);
    expect(DemoMarketRules.regularOpen(close), open);
    expect(DemoMarketRules.regularClose(open), close);
    expect(DemoMarketRules.regularSession(open), true);
    expect(DemoMarketRules.regularSession(open.subtract(const Duration(microseconds: 1))), false);
    expect(DemoMarketRules.regularSession(close), false);
    expect(DemoMarketRules.regularSession(DateTime.utc(2026,12,5,5)), false);
    expect(DemoMarketRules.parseHolidays('2026-12-25, 2026-12-25'), {'2026-12-25'});
    expect(() => DemoMarketRules.parseHolidays('2026-02-30'), throwsFormatException);
    expect(() => DemoMarketRules.parseHolidays('2026-12-25').clear(), throwsUnsupportedError);
    expect(DemoMarketRules.canSubmit('unknown', open), false);
    expect(DemoMarketRules.canSubmit('GTT', close), true);
    if (!DemoMarketRules.alwaysOpen) {
      expect(DemoMarketRules.canSubmit('DAY', close), false);
      expect(DemoMarketRules.canSubmit('AMO', close), true);
      expect(DemoMarketRules.canSubmit('AMO', open), false);
      expect(DemoMarketRules.canSubmit('IOC', open), true);
    }
  });
  test('tick and lot validation rejects malformed numeric inputs', () {
    expect(DemoMarketRules.validPrice(100.05, .05), true);
    expect(DemoMarketRules.validPrice(.01, .01), true);
    expect(DemoMarketRules.validPrice(100.03, .05), false);
    expect(DemoMarketRules.validPrice(100.05001, .05), false);
    expect(DemoMarketRules.validPrice(double.infinity, .05), false);
    expect(DemoMarketRules.validPrice(100, 0), false);
    expect(DemoMarketRules.validPrice(100, .001), false);
    expect(DemoMarketRules.validQuantity(250, 250), true);
    expect(DemoMarketRules.validQuantity(251, 250), false);
    expect(DemoMarketRules.validQuantity(250, 0), false);
    expect(DemoMarketRules.validQuantity(0, 1), false);
  });
  test('expired GTT remainder cancellation preserves fills and releases holds', () async {
    final close = DateTime.utc(2027, 1, 28, 10);
    final expiry = DateTime(2027, 1, 28);
    final order = OrderDto.fromJson({...sample('derivative').toJson(),
      'instrumentType': 'OPTION', 'validity': 'GTT'}).fillAt(
      size: 4, price: 95, time: close.subtract(const Duration(minutes: 1)));
    final api = MemoryOrders();
    final store = OrderStore(api);
    await store.append(order);
    await store.append(sample('equity'));
    String? reason(OrderDto o, DateTime now) =>
        DemoMarketRules.pendingCancellationReason(o, o.id == 'derivative' ? expiry : null,
            now, enforceSession: false);
    expect(await store.cancelMatching(reason, at: close.subtract(const Duration(microseconds: 1))), 0);
    final before = OrderCashLedger(store.current);
    api.fail = true;
    await expectLater(store.cancelMatching(reason, at: close), throwsStateError);
    expect(store.current.first.status, 'partiallyFilled');
    api.fail = false;
    expect(await store.cancelMatching(reason, at: close), 1);
    final restored = OrderStore(api);
    final orders = await restored.getOrders();
    expect(orders.first.status, 'cancelled');
    expect(orders.first.pendingQuantity, 0);
    expect(orders.first.filledQuantity, 4);
    expect(orders.first.executionFills.single.price, 95);
    expect(orders.last.status, 'open');
    final after = OrderCashLedger(orders);
    expect(after.settledPaise, before.settledPaise);
    expect(after.reservedPaise, lessThan(before.reservedPaise));
    expect(await restored.cancelMatching(reason, at: close), 0);
  });
  test('missing derivative expiry cancels independently of session policy', () {
    final order = OrderDto.fromJson({...sample('missing').toJson(),
      'instrumentType': 'FUTURE', 'validity': 'GTT'});
    expect(DemoMarketRules.pendingCancellationReason(order, null,
        DateTime.utc(2027, 1, 28), enforceSession: false), isNotNull);
  });
  test('IST square-off cutoff boundary and custom configuration', () {
    final day = DateTime.utc(2026, 12, 2, 9, 45);
    expect(DemoMarketRules.squareOffCutoff(day, minute: 915), day);
    expect(DemoMarketRules.squareOffDue(day, minute: 915), true);
    expect(DemoMarketRules.squareOffDue(day.subtract(const Duration(seconds: 1)), minute: 915), false);
    expect(DemoMarketRules.squareOffDue(DateTime.utc(2026,12,5,10), minute: 915), false);
    expect(DemoMarketRules.squareOffCutoff(day, minute: 900), DateTime.utc(2026,12,2,9,30));
    expect(() => DemoMarketRules.squareOffCutoff(day, minute: 930), throwsArgumentError);
  });
  test('quote age boundary', () {
    final now = DateTime.utc(2026,12,2,5);
    expect(DemoMarketRules.freshQuote(now.subtract(const Duration(seconds:10)),now),true);
    expect(DemoMarketRules.freshQuote(now.subtract(const Duration(seconds:10,microseconds:1)),now),false);
  });
  test('persisted liquidity is shared across placement and engine', () async {
    final key = DemoMarketRules.liquidityKey('F:NSE', DateTime.utc(2026,12,2,5));
    final first = sample('A').fillAt(size: 7, price: 100, time: DateTime.utc(2026,12,2,5), liquidityKey: key);
    final api = MemoryOrders();
    await OrderStore(api).append(first);
    final restarted = OrderStore(api);
    expect(DemoMarketRules.remainingLiquidity(await restarted.getOrders(), key, 10), 3);
    expect(DemoMarketRules.remainingLiquidity(restarted.current, 'other', 10), 10);
  });
  test('shared liquidity includes partial and cancelled fills after reload', () async {
    final at = DateTime.utc(2026, 12, 2, 5);
    final key = DemoMarketRules.liquidityKey('F:NSE', at);
    final api = MemoryOrders();
    final store = OrderStore(api);
    await store.append(sample('placement').fillAt(size: 4, price: 100,
        time: at, liquidityKey: key, cancelRemainder: true));
    await store.append(sample('stream').fillAt(size: 6, price: 100,
        time: at, liquidityKey: key));
    final restored = await OrderStore(api).getOrders();
    expect(DemoMarketRules.remainingLiquidity(restored, key, 10), 0);
    expect(DemoMarketRules.remainingLiquidity(restored,
        DemoMarketRules.liquidityKey('F:NSE', at.add(const Duration(seconds: 1))), 10), 10);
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
