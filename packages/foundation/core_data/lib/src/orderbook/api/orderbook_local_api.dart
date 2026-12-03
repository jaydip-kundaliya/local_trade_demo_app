import '../models/order_dto.dart';

abstract interface class OrderBookLocalApi {
  Future<List<OrderDto>> getOrders();

  Future<void> saveOrders(List<OrderDto> orders);
}

/// Committed order modification result from its original journal revision.
final class OrderMutationReceipt {
  OrderMutationReceipt({required this.requestId, required this.revision,
      required this.changedCount, required List<OrderDto> orders})
      : orders = List.unmodifiable(orders);
  final String requestId;
  final int revision, changedCount;
  final List<OrderDto> orders;
}

/// Optional durable mutation capability. In-memory test APIs need not implement it.
abstract interface class DurableOrderMutationApi {
  Future<OrderMutationReceipt?> readOrderMutationReceipt({required String requestId,
      required String fingerprint});
  Future<OrderMutationReceipt> saveOrdersWithRequest(List<OrderDto> previous,
      List<OrderDto> orders, {required String requestId, required String fingerprint});
}
