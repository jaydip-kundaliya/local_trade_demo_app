import 'dart:io';
import 'dart:typed_data';

import 'package:core_data/core_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:core_data/src/trading/parsing/trading_dataset_parser.dart';

import 'order_engine_rules_test.dart' show MemoryOrders;

class _FixtureBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final file = File(key.replaceFirst('packages/core_data/', ''));
    return ByteData.sublistView(await file.readAsBytes());
  }
}

void main() {
  final catalogue = TradingDatasetParser.parse(
      File('assets/mock/trading_mock_dataset.json').readAsStringSync()).funds;
  final funds = {for (final f in catalogue) f.id: f};
  final bundle = _FixtureBundle();
  final close = DateTime.utc(2026, 8, 25, 10);
  final at = close.add(const Duration(seconds: 1));
  OrderDto buy(FundDto f, {bool scoped = true}) {
    final time = close.subtract(const Duration(hours: 1));
    return OrderDto(id: 'buy-${f.id}', fundId: f.id, symbol: f.symbol,
        companyName: f.companyName, exchange: 'NSE',
        instrumentType: f.instrumentType.toLowerCase(), side: 'buy',
        orderType: 'market', productType: 'overnight', productScoped: scoped,
        status: 'executed', quantity: f.lotSize, filledQuantity: f.lotSize,
        pendingQuantity: 0, ltp: 100, averagePrice: 100, validity: 'DAY',
        createdAt: time, updatedAt: time,
        fills: [OrderFill(quantity: f.lotSize, price: 100, executedAt: time)]);
  }
  Future<List<OrderDto>> plan(List<OrderDto> orders, DateTime now) =>
      ExpirySettlement.plan(orders, funds, now, bundle: bundle);

  test('historical futures, calls and puts settle at exact closing reference', () async {
    final contracts = catalogue.where((f) => f.id.endsWith('20260825')).toList();
    expect(contracts, isNotEmpty);
    final initial = contracts.map(buy).toList();
    final result = await plan(initial, at);
    final exits = result.where((o) => o.orderType == 'expirySettlement').toList();
    expect(exits.length, contracts.length);
    expect(PositionInventory.replay(result).positions, isEmpty);
    for (final exit in exits) {
      final f = funds[exit.fundId]!;
      final ref = (await DemoExpiryHistory.resolve(contract: f, catalogue: catalogue,
          exchange: TradeExchange.nse, now: at, bundle: bundle))!;
      final strike = ((f.strikePrice ?? 0) * 100).round();
      final raw = f.instrumentType == 'FUTURE' ? ref.pricePaise :
          f.optionType == 'CE' ? ref.pricePaise - strike : strike - ref.pricePaise;
      final expected = raw > 0 ? raw : 0;
      expect(exit.executionValuePaise, expected * f.lotSize);
      expect(exit.filledQuantity, f.lotSize);
      expect(exit.executionFills.single.liquidityKey, isNull);
      if (expected == 0) expect(exit.actualChargesPaise, 0);
    }
    expect(exits.any((o) => o.executionValuePaise == 0), isTrue);
    expect(await plan(result, at.add(const Duration(seconds: 30))), result);
  });

  test('no early settlement, no legacy reassignment, no future-close fallback', () async {
    final f = funds['RELIANCE_FUT_20260825']!;
    final old = [buy(f, scoped: false)];
    final scoped = [buy(f)];
    expect(await plan(old, at), old);
    expect(await plan(scoped, close.subtract(const Duration(seconds: 1))), scoped);
    final future = [buy(funds['RELIANCE_FUT_20270128']!)];
    expect(await plan(future, DateTime.utc(2027, 1, 29)), future);
  });

  test('settlement is retriable after failed write and idempotent after reload', () async {
    final api = MemoryOrders();
    final store = OrderStore(api);
    final original = buy(funds['RELIANCE_FUT_20260825']!);
    await store.append(original);
    api.fail = true;
    await expectLater(store.mutate((orders) => plan(orders, at)), throwsStateError);
    expect((await store.getOrders()).length, 1);
    api.fail = false;
    final settled = await store.mutate((orders) => plan(orders, at));
    expect(settled.length, 2);
    final restarted = OrderStore(api);
    final replay = await restarted.mutate((orders) => plan(orders, at));
    expect(replay.length, 2);
    expect(PositionInventory.replay(replay).positions, isEmpty);
  });
}
