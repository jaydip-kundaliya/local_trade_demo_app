import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'order_engine_rules_test.dart' show sample;

OrderDto execution(String id, String product, String side, int units,
    double price, DateTime at) {
  final order = OrderDto.fromJson(sample(id).toJson()
    ..['productType'] = product
    ..['side'] = side
    ..['quantity'] = units
    ..['pendingQuantity'] = units);
  return order.fillAt(size: units, price: price, time: at);
}

void main() {
  final at = DateTime.utc(2026, 12, 2, 5);
  test('separates compatible long inventory and preserves shared cash basis', () {
    final a = execution('a', 'delivery', 'buy', 5, 100, at);
    final b = execution('b', 'intraday', 'buy', 2, 110, at);
    final result = ProductPositionAudit.reconcile([b, a], {'["F","NSE"]': (7, 72000)});
    expect(result.conflictingMarkets, isEmpty);
    expect(result.positions.length, 2);
    expect(result.positions.values.map((p) => p.basis.quantity).toSet(), {5, 2});
    expect(result.cutoffCandidates(DateTime.utc(2026, 12, 2, 9, 44)), isEmpty);
    expect(result.cutoffCandidates(DateTime.utc(2026, 12, 2, 9, 45)).single.key.product, 'intraday');
    expect(result.cutoffCandidates(DateTime.utc(2026, 12, 5)).length, 1);
  });
  test('cross-product sell is not silently reclassified as a short', () {
    final a = execution('a', 'delivery', 'buy', 5, 100, at);
    final b = execution('b', 'intraday', 'sell', 2, 110, at.add(const Duration(seconds: 1)));
    final result = ProductPositionAudit.reconcile([a,b], {'["F","NSE"]': (3, 30000)});
    expect(result.positions, isEmpty);
    expect(result.conflictingMarkets, {'F:NSE'});
  });
  test('same quantity but incompatible pooled cost is flagged', () {
    final a = execution('a', 'delivery', 'buy', 5, 100, at);
    final b = execution('b', 'intraday', 'buy', 5, 200, at);
    final c = execution('c', 'intraday', 'sell', 2, 200, at.add(const Duration(seconds: 1)));
    final result = ProductPositionAudit.reconcile([a,b,c], {'["F","NSE"]': (8, 120000)});
    expect(result.conflictingMarkets, {'F:NSE'});
    expect(result.positions, isEmpty);
  });
  test('full close clears candidate and does not generate cutoff action', () {
    final a = execution('a', 'intraday', 'buy', 2, 100, at);
    final b = execution('b', 'intraday', 'sell', 2, 110, at.add(const Duration(seconds: 1)));
    final result = ProductPositionAudit.reconcile([b,a], {});
    expect(result.conflictingMarkets, isEmpty);
    expect(result.positions, isEmpty);
  });
  test('pending orders are identified conservatively without mutation', () {
    final a = execution('a', 'intraday', 'buy', 2, 100, at);
    final pending = sample('pending');
    final result = ProductPositionAudit.reconcile([a, pending], {'["F","NSE"]': (2, 20000)});
    expect(result.potentiallyConflictingOrderIds(DateTime.utc(2026,12,2,9,45)), ['pending']);
    expect(pending.status, 'open');
    expect(result.potentiallyConflictingOrderIds(at), isEmpty);
  });
  test('unattributed committed position is flagged', () {
    final result = ProductPositionAudit.reconcile([], {'["F","NSE"]': (2, 20000)});
    expect(result.conflictingMarkets, {'F:NSE'});
  });
}
