import 'dart:async';
import 'dart:convert';

import 'package:injectable/injectable.dart';

import '../api/orderbook_local_api.dart';
import '../models/order_dto.dart';
import '../../positions/models/position_inventory.dart';
import '../../notifications/trading_order_event.dart';
import 'order_book_change.dart';

typedef OrderMutation = FutureOr<List<OrderDto>> Function(List<OrderDto> current);

/// The single in-process view of the persisted order book.
///
/// All writes are serialized here so placement, cancellation, and execution
/// cannot overwrite one another with stale read/modify/write snapshots.
@lazySingleton
class OrderStore {
  OrderStore(this._localApi);

  final OrderBookLocalApi _localApi;
  final StreamController<OrderBookChange> _changes =
      StreamController<OrderBookChange>.broadcast(sync: true);
  final StreamController<TradingOrderEvent> _events =
      StreamController<TradingOrderEvent>.broadcast(sync: true);
  Future<void> _operations = Future<void>.value();
  Future<void>? _initialization;
  bool _initialized = false;
  List<OrderDto> _orders = const [];

  Stream<OrderBookChange> get changes => _changes.stream;
  Stream<TradingOrderEvent> get events => _events.stream;
  List<OrderDto> get current => _orders;

  Future<List<OrderDto>> getOrders() async {
    await initialize();
    return _orders;
  }

  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _load();
      _initialized = true;
    } finally {
      _initialization = null;
    }
  }

  Future<void> _load() async {
    final loaded = List<OrderDto>.unmodifiable((await _localApi.getOrders()).map((o) => o.fills.isEmpty && o.executionFills.isNotEmpty ? o.copyWith(fills: List.unmodifiable(o.executionFills)) : o));
    _validate(loaded);
    PositionInventory.validateScopedOrders(loaded);
    _orders = loaded;
  }

  Future<List<OrderDto>> mutate(OrderMutation mutation) {
    final result = _operations.then((_) async {
      await initialize();
      final previous = _orders;
      final proposed = await mutation(_orders);
      if (identical(proposed, previous) || (proposed.length == previous.length && List.generate(previous.length, (i) => identical(previous[i], proposed[i])).every((same) => same))) return previous;
      final next = List<OrderDto>.unmodifiable(_recordHistory(previous, proposed));
      _validate(next);
      _validateTransitions(previous, next);
      PositionInventory.validateTransition(previous, next);
      await _localApi.saveOrders(next);
      _orders = next;
      final events = _deriveEvents(previous, next);
      _changes.add(OrderBookChange(next, events));
      for (final event in events) {
        _events.add(event);
      }
      return next;
    });
    _operations = result.then<void>((_) {}, onError: (_, stackTrace) {});
    return result;
  }

  DurableOrderMutationApi get _durableApi {
    final api = _localApi;
    if (api is! DurableOrderMutationApi) throw StateError('Durable order modifications are unavailable.');
    return api as DurableOrderMutationApi;
  }

  Future<OrderMutationReceipt?> readMutationReceipt({required String requestId,
      required String fingerprint}) => _durableApi.readOrderMutationReceipt(
          requestId: requestId, fingerprint: fingerprint);

  /// Uses the same queue as streaming fills and ordinary mutations. A retry
  /// returns the original committed receipt without replaying the mutation or
  /// replacing the current order book with the old snapshot.
  Future<OrderMutationReceipt> mutateWithRequest(OrderMutation mutation,
      {required String requestId, required String fingerprint}) {
    final result = _operations.then((_) async {
      await initialize();
      final api = _durableApi;
      final existing = await api.readOrderMutationReceipt(requestId: requestId, fingerprint: fingerprint);
      if (existing != null) {
        // A previous commit may have succeeded just before losing its
        // acknowledgement. Reload the latest snapshot, not the old receipt.
        final previous = _orders;
        try {
          await _load();
        } catch (_) {
          _initialized = false;
          rethrow;
        }
        if (jsonEncode(previous.map((o) => o.toJson()).toList()) ==
            jsonEncode(_orders.map((o) => o.toJson()).toList())) {
          _orders = previous; // Preserve reference identity for open tickets.
        } else {
          _changes.add(OrderBookChange(_orders, const []));
        }
        return existing;
      }
      final previous = _orders;
      final proposed = await mutation(previous);
      final next = List<OrderDto>.unmodifiable(_recordHistory(previous, proposed));
      if (next.length != previous.length) throw StateError('Order modifications cannot change order count.');
      _validate(next);
      _validateTransitions(previous, next);
      PositionInventory.validateTransition(previous, next);
      final OrderMutationReceipt receipt;
      try {
        receipt = await api.saveOrdersWithRequest(previous, next,
            requestId: requestId, fingerprint: fingerprint);
      } catch (_) {
        // The commit may be durable even if its acknowledgement was lost.
        // Force a committed reload before any subsequent queued mutation.
        _initialized = false;
        rethrow;
      }
      _orders = next;
      final events = _deriveEvents(previous, next);
      if (events.isNotEmpty || !List.generate(previous.length, (i) => identical(previous[i], next[i])).every((same) => same)) {
        _changes.add(OrderBookChange(next, events));
        for (final event in events) { _events.add(event); }
      }
      return receipt;
    });
    _operations = result.then<void>((_) {}, onError: (_, stackTrace) {});
    return result;
  }

  Future<void> append(OrderDto order) async {
    await mutate((orders) => <OrderDto>[...orders, order]);
  }

  Future<bool> replace(OrderDto order, {OrderDto? expected}) async {
    var replaced = false;
    await mutate((orders) {
      final next = orders
          .map((existing) {
            if (existing.id != order.id || !isActive(existing.status) || (expected != null && !identical(existing, expected))) return existing;
            replaced = true;
            return order;
          })
          .toList(growable: false);
      return replaced ? next : orders;
    });
    return replaced;
  }

  Future<bool> cancel(String orderId, {String? reason}) async {
    var cancelled = false;
    await mutate((orders) {
      return orders
          .map((order) {
            if (order.id != orderId ||
                !isActive(order.status)) {
              return order;
            }
            cancelled = true;
            return order.copyWith(
              status: 'cancelled',
              pendingQuantity: 0,
              history: reason == null ? order.history : [...order.history, OrderHistoryEntry(reason, DateTime.now())],
              updatedAt: DateTime.now(),
            );
          })
          .toList(growable: false);
    });
    return cancelled;
  }

  /// Re-evaluate cancellation eligibility against the serialized committed
  /// order book. All selected remainders are cancelled in one durable write.
  /// A null reason leaves the order unchanged.
  Future<int> cancelMatching(String? Function(OrderDto order, DateTime now) reasonFor,
      {DateTime? at}) async {
    var count = 0;
    await mutate((orders) {
      final now = at ?? DateTime.now();
      return orders.map((order) {
        if (!isActive(order.status)) return order;
        final reason = reasonFor(order, now);
        if (reason == null) return order;
        count++;
        return order.copyWith(
          status: 'cancelled',
          pendingQuantity: 0,
          history: [...order.history, OrderHistoryEntry(reason, now)],
          updatedAt: now,
        );
      }).toList(growable: false);
    });
    return count;
  }

  Future<int> cancelAll(Set<String> ids) async {
    var count = 0;
    await mutate((orders) => orders.map((order) {
      if (!ids.contains(order.id) || !isActive(order.status)) return order;
      count++;
      return order.copyWith(status: 'cancelled', pendingQuantity: 0, updatedAt: DateTime.now());
    }).toList());
    return count;
  }

  static List<OrderDto> _recordHistory(List<OrderDto> previous, List<OrderDto> proposed) {
    final old = {for (final order in previous) order.id: order};
    return proposed.map((order) {
      final before = old[order.id];
      if (identical(before, order)) return order;
      final entries = <OrderHistoryEntry>[...order.history];
      if (entries.isEmpty) {
        entries.add(OrderHistoryEntry('Submitted', order.createdAt));
        if (before != null) {
          entries.add(OrderHistoryEntry('Previous status: ${before.status}', before.updatedAt));
        }
      }
      if (before != null && (before.quantity != order.quantity || before.limitPrice != order.limitPrice || before.triggerPrice != order.triggerPrice)) {
        entries.add(OrderHistoryEntry('Order amended', order.updatedAt));
      }
      if (order.filledQuantity > (before?.filledQuantity ?? 0)) {
        entries.add(OrderHistoryEntry('Filled ${order.filledQuantity - (before?.filledQuantity ?? 0)} units', order.updatedAt));
      }
      if (before == null || before.status != order.status) {
        entries.add(OrderHistoryEntry(order.status == 'open' && before?.status == 'triggerPending' ? 'Triggered' : order.status, order.updatedAt));
      }
      return order.copyWith(history: List.unmodifiable(entries));
    }).toList();
  }

  static bool isActive(String status) => const {'open','pending','triggerPending','partiallyFilled'}.contains(status);

  static void _validateTransitions(List<OrderDto> previous, List<OrderDto> next) {
    final old = {for (final order in previous) order.id: order};
    if (!old.keys.every((id) => next.any((order) => order.id == id))) throw StateError('Order history cannot be deleted.');
    for (final order in next) {
      final before = old[order.id];
      if (before == null || identical(before, order)) continue;
      if (!isActive(before.status)) throw StateError('Terminal orders are immutable.');
      if (before.requestFingerprint != order.requestFingerprint || before.submittedFeeEstimatePaise != order.submittedFeeEstimatePaise || before.fundId != order.fundId || before.exchange != order.exchange || before.side != order.side || before.orderType != order.orderType || before.productType != order.productType || before.validity != order.validity || before.createdAt != order.createdAt) {
        throw StateError('Order identity is immutable.');
      }
      final oldFills = before.executionFills;
      final newFills = order.executionFills;
      if (newFills.length < oldFills.length) throw StateError('Completed fills cannot be removed.');
      for (var i = 0; i < oldFills.length; i++) {
        final a = oldFills[i]; final b = newFills[i];
        if (a.quantity != b.quantity || a.price != b.price || a.executedAt != b.executedAt || a.liquidityKey != b.liquidityKey || a.brokeragePaise != b.brokeragePaise || a.taxPaise != b.taxPaise || a.feePolicyVersion != b.feePolicyVersion) throw StateError('Completed fills are immutable.');
      }
      if (before.status == order.status) continue;
      if (before.status == 'partiallyFilled' && order.status == 'open') throw StateError('Cannot undo a partial fill.');
      if (!isActive(before.status) ||
          !const {'open','partiallyFilled','executed','cancelled','rejected'}.contains(order.status)) {
        throw StateError('Invalid order transition: ${before.status} -> ${order.status}');
      }
    }
  }

  static void _validate(List<OrderDto> orders) {
    final ids = orders.map((order) => order.id).toSet();
    if (ids.length != orders.length) {
      throw StateError('Order IDs must be unique.');
    }
    for (final order in orders) {
      final active = isActive(order.status);
      final fills = order.executionFills;
      if ((order.submittedFeeEstimatePaise != null && order.submittedFeeEstimatePaise! < 0) ||
          order.quantity <= 0 || order.filledQuantity < 0 || order.filledQuantity > order.quantity ||
          order.pendingQuantity != (active ? order.quantity - order.filledQuantity : 0) ||
          (active && order.pendingQuantity == 0) ||
          (order.status == 'executed' && order.filledQuantity != order.quantity) ||
          (order.status == 'partiallyFilled' && order.filledQuantity == 0) ||
          fills.any((fill) => fill.quantity <= 0 || fill.brokeragePaise < 0 || fill.taxPaise < 0 || !fill.price.isFinite || fill.price < 0 || (fill.price == 0 && order.orderType != 'expirySettlement')) ||
          fills.fold<int>(0, (sum, fill) => sum + fill.quantity) != order.filledQuantity) {
        throw StateError('Invalid quantities or execution history for ${order.id}.');
      }
    }
  }

  static List<TradingOrderEvent> _deriveEvents(
    List<OrderDto> previous,
    List<OrderDto> next,
  ) {
    final oldById = <String, OrderDto>{
      for (final order in previous) order.id: order,
    };
    final events = <TradingOrderEvent>[];
    for (final order in next) {
      final old = oldById[order.id];
      if (old == null) {
        events.add(
          TradingOrderEvent(
            type: order.status == 'executed'
                ? TradingOrderEventType.executed
                : order.status == 'rejected'
                ? TradingOrderEventType.rejected
                : order.status == 'cancelled'
                ? TradingOrderEventType.cancelled
                : TradingOrderEventType.placed,
            order: order,
          ),
        );
      } else if (old.status != order.status) {
        final type = switch (order.status) {
          'open' when old.status == 'triggerPending' =>
            TradingOrderEventType.triggered,
          'executed' => TradingOrderEventType.executed,
          'cancelled' => TradingOrderEventType.cancelled,
          'rejected' => TradingOrderEventType.rejected,
          _ => null,
        };
        if (type != null) {
          events.add(TradingOrderEvent(type: type, order: order));
        }
      }
    }
    return List.unmodifiable(events);
  }
}
