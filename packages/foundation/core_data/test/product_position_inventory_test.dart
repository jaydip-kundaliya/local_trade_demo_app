import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'order_engine_rules_test.dart' show MemoryOrders;

final _start = DateTime.utc(2026, 12, 2, 5);

OrderDto trade(String id, String product, String side, int units, double price,
    int second, {bool scoped = true, String exchange = 'NSE', int pending = 0}) {
  final time = _start.add(Duration(seconds: second));
  return OrderDto(id: id, fundId: 'F', symbol: 'F', companyName: 'Demo',
      exchange: exchange, instrumentType: 'EQUITY', side: side,
      orderType: 'limit', productType: product, productScoped: scoped,
      status: pending == 0 ? 'executed' : units == 0 ? 'open' : 'partiallyFilled',
      quantity: units + pending, filledQuantity: units, pendingQuantity: pending,
      ltp: price, limitPrice: price, validity: 'DAY', createdAt: time,
      updatedAt: time, fills: units == 0 ? const [] : [OrderFill(quantity: units,
        price: price, executedAt: time)]);
}

PositionIdentity key(String product, {TradeExchange exchange = TradeExchange.nse}) =>
    PositionIdentity(fundId: 'F', exchange: exchange, product: product);

void main() {
  test('product key is stable and legacy JSON remains backward compatible', () {
    final old = trade('old', 'delivery', 'buy', 2, 100, 0, scoped: false);
    expect(old.toJson().containsKey('productScoped'), false);
    expect(PositionIdentity.forOrder(old).encoded, '["F","NSE"]');
    final order = trade('new', 'intraday', 'buy', 3, 100, 1);
    final restored = OrderDto.fromJson(order.toJson());
    expect(restored.productScoped, true);
    expect(restored.copyWith(status: 'cancelled').productScoped, true);
    expect(PositionIdentity.forOrder(restored), key('intraday'));
    expect(key('intraday').encoded, '["F","NSE","intraday"]');
    expect(key('intraday').marketKey, key('delivery').marketKey);
    expect(key('intraday'), isNot(key('delivery')));
    expect(PositionIdentity.fromEncoded(key('intraday').encoded), key('intraday'));
    expect(() => OrderDto.fromJson(order.toJson()..['productScoped'] = 'true'), throwsFormatException);
  });

  test('separate product basis, venue and reservations; cash remains conserved', () {
    final orders = [trade('a', 'delivery', 'buy', 5, 100, 0),
      trade('b', 'intraday', 'buy', 5, 200, 1),
      trade('c', 'intraday', 'sell', 2, 220, 2),
      trade('d', 'delivery', 'sell', 0, 100, 3, pending: 2),
      trade('e', 'intraday', 'buy', 4, 300, 4, exchange: 'BSE')];
    PositionInventory.validateScopedOrders(orders);
    final p = PositionInventory.replay(orders.reversed);
    expect(p.positions[key('delivery')]!.quantity, 5);
    expect(p.positions[key('delivery')]!.costPaise, 50000);
    expect(p.positions[key('intraday')]!.quantity, 3);
    expect(p.positions[key('intraday')]!.costPaise, 60000);
    expect(p.realisedGrossPaise[key('intraday')], 4000);
    expect(p.realisedGrossPaise[key('delivery')], 0);
    expect(p.available(orders, 'F', TradeExchange.nse, product: 'delivery'), 3);
    expect(p.available(orders, 'F', TradeExchange.nse, product: 'intraday'), 3);
    expect(p.available(orders, 'F', TradeExchange.nse, product: 'overnight'), 0);
    expect(p.available(orders, 'F', TradeExchange.nse), 6);
    expect(p.available(orders, 'F', TradeExchange.bse, product: 'intraday'), 4);
    final cash = OrderCashLedger(orders);
    expect(cash.utilisedPaise, 230000);
    expect(cash.settledPaise, -226000);
    expect(cash.reservedPaise, 0);
  });

  test('reject cross-product executions and excessive pending sell holds', () {
    final delivery = trade('a', 'delivery', 'buy', 10, 100, 0);
    final wrongFill = trade('b', 'intraday', 'sell', 1, 100, 1);
    final wrongHold = trade('b', 'intraday', 'sell', 0, 100, 1, pending: 1);
    expect(() => PositionInventory.validateTransition([delivery], [delivery, wrongFill]), throwsStateError);
    expect(() => PositionInventory.validateTransition([delivery], [delivery, wrongHold]), throwsStateError);
    final one = trade('s1', 'delivery', 'sell', 0, 100, 2, pending: 6);
    final two = trade('s2', 'delivery', 'sell', 0, 100, 3, pending: 5);
    expect(() => PositionInventory.validateScopedOrders([delivery, one, two]), throwsStateError);
  });

  test('legacy open pool keeps original cost; flat market transitions once', () {
    final oldBuy = trade('old-a', 'delivery', 'buy', 5, 100, 0, scoped: false);
    final oldSell = trade('old-b', 'intraday', 'sell', 5, 110, 1, scoped: false);
    final next = trade('new', 'intraday', 'buy', 2, 200, 2);
    expect(PositionInventory.scopeForNewOrder([], 'F', TradeExchange.nse), true);
    expect(PositionInventory.scopeForNewOrder([oldBuy], 'F', TradeExchange.nse), false);
    expect(PositionInventory.replay([oldBuy]).available([oldBuy], 'F', TradeExchange.nse,
        product: 'intraday'), 5);
    expect(() => PositionInventory.validateTransition([oldBuy], [oldBuy, next]), throwsStateError);
    final old = [oldBuy, oldSell];
    expect(PositionInventory.scopeForNewOrder(old, 'F', TradeExchange.nse), true);
    final scoped = [...old, next];
    PositionInventory.validateTransition(old, scoped);
    final projected = PositionInventory.replay(scoped);
    final legacyKey = PositionIdentity.forOrder(oldBuy);
    expect(projected.positions.keys, [key('intraday')]);
    expect(projected.realisedGrossPaise[legacyKey], 5000);
    expect(projected.positions[key('intraday')]!.costPaise, 40000);
    final restored = scoped.map((o) => OrderDto.fromJson(o.toJson())).toList();
    expect(PositionInventory.scopeForNewOrder(restored, 'F', TradeExchange.nse), true);
    final oldStyle = trade('bad', 'delivery', 'buy', 1, 100, 3, scoped: false);
    expect(() => PositionInventory.validateTransition(restored, [...restored, oldStyle]), throwsStateError);
    expect(() => PositionInventory.validateTransition(restored, [oldBuy, oldSell, next.copyWith(productScoped: false)]), throwsStateError);
  });

  test('unfilled legacy orders prevent scope transition until cancellation', () {
    final pending = trade('p', 'delivery', 'buy', 0, 100, 0, scoped: false, pending: 2);
    expect(PositionInventory.scopeForNewOrder([pending], 'F', TradeExchange.nse), false);
    final cancelled = pending.copyWith(status: 'cancelled', pendingQuantity: 0);
    expect(PositionInventory.scopeForNewOrder([cancelled], 'F', TradeExchange.nse), true);
    final scoped = trade('s', 'delivery', 'buy', 0, 100, 1, pending: 2);
    PositionInventory.validateTransition([cancelled], [cancelled, scoped]);
    expect(() => PositionInventory.validateTransition([cancelled, scoped], [cancelled]), throwsStateError);
  });

  test('serialized store rejects concurrent oversells and recovers scoped state', () async {
    final api = MemoryOrders();
    final store = OrderStore(api);
    final buy = trade('b', 'delivery', 'buy', 5, 100, 0);
    await store.append(buy);
    Future<bool> trySell(String id) async {
      try {
        await store.append(trade(id, 'delivery', 'sell', 0, 100, 1, pending: 4));
        return true;
      } on StateError {
        return false;
      }
    }
    final accepted = await Future.wait([trySell('s1'), trySell('s2')]);
    expect(accepted.where((v) => v).length, 1);
    final reloaded = OrderStore(api);
    final orders = await reloaded.getOrders();
    expect(orders.length, 2);
    expect(orders.every((o) => o.productScoped), true);
    expect(PositionInventory.replay(orders).available(orders, 'F', TradeExchange.nse, product: 'delivery'), 1);
    final pending = orders.singleWhere((o) => PositionInventory.active(o));
    await reloaded.cancel(pending.id);
    final after = await reloaded.getOrders();
    expect(PositionInventory.replay(after).available(after, 'F', TradeExchange.nse, product: 'delivery'), 5);
    await expectLater(reloaded.append(trade('bad', 'intraday', 'sell', 1, 100, 2)), throwsStateError);
    expect((await reloaded.getOrders()).length, 2);
  });

  test('partial fill keeps remaining same-product hold, rejected amendment rolls back', () async {
    final api = MemoryOrders();
    final store = OrderStore(api);
    await store.append(trade('buy', 'delivery', 'buy', 5, 100, 0));
    final sell = trade('sell', 'delivery', 'sell', 0, 100, 1, pending: 4);
    await store.append(sell);
    final open = (await store.getOrders()).singleWhere((o) => o.id == 'sell');
    await store.replace(open.fillAt(size: 2, price: 100, time: _start.add(const Duration(seconds: 2))));
    final orders = await store.getOrders();
    expect(PositionInventory.replay(orders).available(orders, 'F', TradeExchange.nse, product: 'delivery'), 1);
    final partial = orders.singleWhere((o) => o.id == 'sell');
    await expectLater(store.replace(partial.copyWith(quantity: 6, pendingQuantity: 4)), throwsStateError);
    expect((await store.getOrders()).singleWhere((o) => o.id == 'sell').pendingQuantity, 2);
  });

  test('signed calculation separates products and handles both reversal directions', () {
    final orders = [trade('a', 'intraday', 'sell', 5, 100, 0),
      trade('b', 'intraday', 'sell', 5, 120, 1),
      trade('c', 'intraday', 'buy', 4, 90, 2),
      trade('d', 'intraday', 'buy', 8, 130, 3),
      trade('e', 'overnight', 'buy', 5, 100, 0),
      trade('f', 'overnight', 'sell', 8, 120, 4)];
    expect(() => PositionInventory.replay(orders), throwsStateError);
    final signed = PositionInventory.replay(orders, allowShort: true);
    expect(signed.positions[key('intraday')]!.quantity, 2);
    expect(signed.positions[key('intraday')]!.costPaise, 26000);
    // 4 * (110-90) + 6 * (110-130) = -40 INR.
    expect(signed.realisedGrossPaise[key('intraday')], -4000);
    expect(signed.positions[key('overnight')]!.quantity, -3);
    expect(signed.positions[key('overnight')]!.costPaise, 36000);
    expect(signed.realisedGrossPaise[key('overnight')], 10000);
    expect(() => PositionInventory.replay([trade('x', 'delivery', 'sell', 1, 100, 0)], allowShort: true), throwsStateError);
    expect(() => PositionInventory.validateScopedOrders(orders), throwsStateError);
  });

  test('reversal allocation exposes closing and opening value without drift', () {
    final r = PositionCostBasis(quantity: 3, costPaise: 100).applyFill(
        isBuy: false, units: 5, valuePaise: 201, allowShort: true);
    expect(r.isReversal, true);
    expect(r.closedUnits, 3);
    expect(r.openedUnits, 2);
    expect(r.closingValuePaise, 121);
    expect(r.openedValuePaise, 80);
    expect(r.closedCostPaise, 100);
    expect(r.realisedGrossPaise, 21);
    expect(r.position.quantity, -2);
    expect(r.position.costPaise, 80);
    final cover = r.position.applyFill(isBuy: true, units: 2, valuePaise: 0, allowShort: true);
    expect(cover.position.quantity, 0);
    expect(cover.position.costPaise, 0);
    expect(cover.realisedGrossPaise, 80);
  });

  test('exact range rejects arithmetic overflow instead of wrapping', () {
    final basis = PositionCostBasis(quantity: 1, costPaise: PositionCostBasis.maxExact);
    expect(() => basis.applyFill(isBuy: true, units: 1, valuePaise: 1), throwsRangeError);
    final quantity = PositionCostBasis(quantity: PositionCostBasis.maxExact, costPaise: 0);
    expect(() => quantity.applyFill(isBuy: true, units: 1, valuePaise: 0), throwsRangeError);
  });

  test('audit compares scoped costs independently after legacy pool closes', () {
    final orders = [trade('a', 'delivery', 'buy', 5, 100, 0, scoped: false),
      trade('b', 'intraday', 'sell', 5, 110, 1, scoped: false),
      trade('c', 'delivery', 'buy', 5, 100, 2),
      trade('d', 'intraday', 'buy', 5, 200, 3),
      trade('e', 'intraday', 'sell', 2, 220, 4)];
    final audit = ProductPositionAudit.reconcile(orders, {
      key('delivery').encoded: (5, 50000), key('intraday').encoded: (3, 60000),
    });
    expect(audit.positions.length, 2);
    expect(audit.conflictingMarkets, isEmpty);
    // Same total basis, wrong product attribution is still an error.
    final wrong = ProductPositionAudit.reconcile(orders, {
      key('delivery').encoded: (5, 60000), key('intraday').encoded: (3, 50000),
    });
    expect(wrong.conflictingMarkets, {'F:NSE'});
    expect(wrong.positions, isEmpty);
  });
}
