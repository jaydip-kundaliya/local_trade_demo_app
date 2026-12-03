import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'order_engine_rules_test.dart' show sample;

/// Models a durable commit followed by loss of its acknowledgement. SQLite
/// constraints and interrupted writes are covered by the separate SQL tests.
class _DurableMemoryApi implements OrderBookLocalApi, DurableOrderMutationApi {
  List<OrderDto> orders = [];
  final receipts = <String, (String, OrderMutationReceipt)>{};
  bool failAfterCommit = false;
  int revision = 0;

  @override
  Future<List<OrderDto>> getOrders() async => _clone(orders);

  static List<OrderDto> _clone(List<OrderDto> source) => source
      .map((o) => OrderDto.fromJson(o.toJson())).toList();

  @override
  Future<void> saveOrders(List<OrderDto> next) async {
    orders = _clone(next);
    revision++;
  }

  @override
  Future<OrderMutationReceipt?> readOrderMutationReceipt({
    required String requestId, required String fingerprint,
  }) async {
    final found = receipts[requestId];
    if (found == null) return null;
    if (found.$1 != fingerprint) throw StateError('Conflicting fingerprint');
    return found.$2;
  }

  @override
  Future<OrderMutationReceipt> saveOrdersWithRequest(
    List<OrderDto> previous, List<OrderDto> next, {
    required String requestId, required String fingerprint,
  }) async {
    final existing = await readOrderMutationReceipt(
        requestId: requestId, fingerprint: fingerprint);
    if (existing != null) return existing;
    await saveOrders(next);
    final receipt = OrderMutationReceipt(requestId: requestId,
      revision: revision, changedCount: 1, orders: _clone(orders));
    receipts[requestId] = (fingerprint, receipt);
    if (failAfterCommit) throw StateError('Lost acknowledgement');
    return receipt;
  }
}

void main() {
  test('lost amendment acknowledgement recovers original receipt, not old state', () async {
    final api = _DurableMemoryApi();
    final first = OrderStore(api);
    await first.append(sample('a'));
    api.failAfterCommit = true;
    await expectLater(first.mutateWithRequest((orders) => [
      orders.single.copyWith(quantity: 8, pendingQuantity: 8),
    ], requestId: 'amend-1', fingerprint: 'quantity=8'), throwsStateError);
    api.failAfterCommit = false;
    final recovered = OrderStore(api);
    expect((await recovered.getOrders()).single.quantity, 8);
    await recovered.mutate((orders) => [orders.single.fillAt(
      size: 2, price: 100, time: orders.single.createdAt.add(const Duration(seconds: 1)),
    )]);
    final receipt = await recovered.mutateWithRequest(
      (_) => throw StateError('Do not execute duplicate'),
      requestId: 'amend-1', fingerprint: 'quantity=8');
    expect(receipt.orders.single.filledQuantity, 0);
    expect((await recovered.getOrders()).single.filledQuantity, 2);
    await expectLater(recovered.mutateWithRequest((orders) => orders,
        requestId: 'amend-1', fingerprint: 'quantity=7'), throwsStateError);
  });

  test('lost cancellation acknowledgement does not release the same hold twice', () async {
    final api = _DurableMemoryApi();
    final first = OrderStore(api);
    await first.append(sample('a'));
    final before = OrderCashLedger(await first.getOrders()).reservedPaise;
    expect(before, greaterThan(0));
    api.failAfterCommit = true;
    await expectLater(first.mutateWithRequest((orders) => [
      orders.single.copyWith(status: 'cancelled', pendingQuantity: 0),
    ], requestId: 'cancel-1', fingerprint: 'cancel:a'), throwsStateError);
    api.failAfterCommit = false;
    final recovered = OrderStore(api);
    final revision = api.revision;
    final results = await Future.wait(List.generate(3, (_) =>
      recovered.mutateWithRequest((_) => throw StateError('Duplicate cancellation'),
        requestId: 'cancel-1', fingerprint: 'cancel:a')));
    expect(results.map((r) => r.revision).toSet(), {revision});
    expect(api.revision, revision);
    expect(OrderCashLedger(await recovered.getOrders()).reservedPaise, 0);
  });
}
