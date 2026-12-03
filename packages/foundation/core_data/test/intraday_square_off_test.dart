import 'dart:convert';
import 'dart:io';

import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'product_position_inventory_test.dart' show trade, key;
import 'order_engine_rules_test.dart' show MemoryOrders;

FundDto fixtureFund() {
  final data = jsonDecode(File('assets/mock/trading_mock_dataset.json').readAsStringSync()) as Map<String, dynamic>;
  final raw = Map<String, dynamic>.from((data['funds'] as List).first as Map);
  final fund = FundDto.fromJson(raw..['id'] = 'F');
  return fund.withListings([FundExchangeListingDto(fundId: fund.id,
    exchange: TradeExchange.nse, ltp: fund.ltp, previousClose: fund.previousClose,
    open: fund.open, high: fund.high, low: fund.low, volume: fund.volume, tickSize: fund.tickSize)]);
}

LivePriceTick quote(FundDto fund, DateTime at) => LivePriceTick(
  instrumentId: key('intraday').marketKey, symbol: fund.symbol,
  ltpMinor: (fund.ltp * 100).round(), previousLtpMinor: (fund.ltp * 100).round(),
  previousCloseMinor: (fund.previousClose * 100).round(), changeMinor: 0,
  changePercent: 0, direction: LivePriceDirection.flat, timestamp: at, sequence: 1);


void main() {
  final cutoff = DateTime.utc(2026, 12, 2, 9, 45);
  test('cutoff selects only authoritative scoped intraday holdings', () {
    final orders = [trade('a', 'delivery', 'buy', 10, 100, 0),
      trade('b', 'intraday', 'buy', 5, 100, 1)];
    expect(IntradaySquareOff.due(orders, cutoff.subtract(const Duration(minutes: 1))), isEmpty);
    final due = IntradaySquareOff.due(orders, cutoff);
    expect(due.length, 1);
    expect(due.single.basis.quantity, 5);
    expect(IntradaySquareOff.identity(due.single), key('intraday'));
  });
  test('legacy inventory never becomes an automatic exit candidate', () {
    expect(IntradaySquareOff.due([trade('a', 'intraday', 'buy', 5, 100, 0,
        scoped: false)], cutoff), isEmpty);
  });
  test('cancel conflicts preserves fills, delivery orders and is idempotent', () {
    final orders = [trade('a', 'intraday', 'buy', 5, 100, 0, pending: 2),
      trade('b', 'intraday', 'sell', 0, 100, 1, pending: 2),
      trade('c', 'delivery', 'buy', 0, 100, 2, pending: 2)];
    final next = IntradaySquareOff.cancelConflicts(orders, cutoff);
    expect(next[0].filledQuantity, 5);
    expect(next[0].pendingQuantity, 0);
    expect(next[1].status, 'cancelled');
    expect(identical(next[2], orders[2]), true);
    expect(IntradaySquareOff.cancelConflicts(next, cutoff), next);
    PositionInventory.validateTransition(orders, next);
    expect(OrderCashLedger(next).reservedPaise, lessThan(OrderCashLedger(orders).reservedPaise));
  });
  test('missed cutoff survives restart and blocks new entries', () {
    final orders = [trade('a', 'intraday', 'buy', 5, 100, 0)];
    final restored = orders.map((o) => OrderDto.fromJson(o.toJson())).toList();
    final tomorrow = DateTime.utc(2026, 12, 3, 4, 30);
    expect(IntradaySquareOff.due(restored, tomorrow).single.basis.quantity, 5);
    expect(IntradaySquareOff.entryAllowed(restored, trade('b', 'intraday', 'buy', 0, 100, 1, pending: 1), tomorrow), false);
  });
  test('exit IDs stable within quote bucket and distinct across products', () {
    expect(IntradaySquareOff.exitId(key('intraday'), cutoff),
        IntradaySquareOff.exitId(key('intraday'), cutoff.add(const Duration(milliseconds: 500))));
    expect(IntradaySquareOff.exitId(key('intraday'), cutoff),
        isNot(IntradaySquareOff.exitId(key('intraday'), cutoff.add(const Duration(seconds: 1)))));
    expect(IntradaySquareOff.exitId(key('intraday'), cutoff),
        isNot(IntradaySquareOff.exitId(key('delivery'), cutoff)));
  });
  test('real square-off mutation respects liquidity, persistence and restart', () async {
    final fund = fixtureFund();
    final api = MemoryOrders();
    final store = OrderStore(api);
    await store.append(trade('delivery', 'delivery', 'buy', 100, 100, 0));
    await store.append(trade('intraday', 'intraday', 'buy', 250, 100, 1));
    await store.append(trade('pending-sell', 'intraday', 'sell', 0, 100, 2, pending: 10));
    List<OrderDto> plan(List<OrderDto> orders, DateTime at) {
      final tick = quote(fund, at);
      return IntradaySquareOff.planExits(orders, {tick.instrumentId: tick}, {'F': fund}, at);
    }
    final first = await store.mutate((orders) => plan(orders, cutoff));
    expect(first.singleWhere((o) => o.id == 'pending-sell').status, 'cancelled');
    expect(PositionInventory.replay(first).positions[key('intraday')]!.quantity, 150);
    expect(PositionInventory.replay(first).positions[key('delivery')]!.quantity, 100);
    final exit = first.singleWhere((o) => o.id.startsWith('squareoff_'));
    expect(exit.filledQuantity, 100);
    expect(exit.executionFills.single.liquidityKey, isNotNull);
    expect(exit.actualChargesPaise, greaterThan(0));
    final restarted = OrderStore(api);
    final again = await restarted.mutate((orders) => plan(orders, cutoff));
    expect(again.length, first.length);
    final second = cutoff.add(const Duration(seconds: 1));
    api.fail = true;
    await expectLater(restarted.mutate((orders) => plan(orders, second)), throwsStateError);
    expect(PositionInventory.replay(await restarted.getOrders()).positions[key('intraday')]!.quantity, 150);
    api.fail = false;
    await restarted.mutate((orders) => plan(orders, second));
    final last = await restarted.mutate((orders) => plan(orders, second.add(const Duration(seconds: 1))));
    expect(PositionInventory.replay(last).positions.containsKey(key('intraday')), false);
    expect(PositionInventory.replay(last).positions[key('delivery')]!.quantity, 100);
    expect(last.where((o) => o.id.startsWith('squareoff_')).fold<int>(0, (n,o) => n + o.filledQuantity), 250);
  });
  test('no quote or stale quote never fabricates an automatic fill', () {
    final fund = fixtureFund();
    final orders = [trade('intraday', 'intraday', 'buy', 5, 100, 0)];
    expect(IntradaySquareOff.planExits(orders, {}, {'F': fund}, cutoff), orders);
    final stale = quote(fund, cutoff.subtract(const Duration(minutes: 1)));
    expect(IntradaySquareOff.planExits(orders, {stale.instrumentId: stale}, {'F': fund}, cutoff), orders);
    final closed = cutoff.add(const Duration(hours: 1));
    final tick = quote(fund, closed);
    expect(IntradaySquareOff.planExits(orders, {tick.instrumentId: tick}, {'F': fund}, closed), orders);
  });

}
