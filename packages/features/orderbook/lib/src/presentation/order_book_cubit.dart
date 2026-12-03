import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../data/order_book_repository.dart';

class OrderBookState {
  const OrderBookState({this.orders = const [], this.loading = false,
    this.busy = false, this.error, this.pending, this.pendingCommitted = false});
  final List<OrderDto> orders;
  final bool loading, busy, pendingCommitted;
  final String? error;
  final PendingOrderModification? pending;
}

class OrderBookCubit extends Cubit<OrderBookState> {
  OrderBookCubit(this.repository): super(const OrderBookState(loading: true));
  final OrderBookRepository repository;
  StreamSubscription<OrderBookChange>? _subscription;

  Future<void> _refresh({String? error}) async {
    final pending = await repository.pendingModification();
    final committed = pending != null && await repository.isCommitted(pending);
    final orders = await repository.load();
    if (!isClosed) emit(OrderBookState(orders: orders, error: error,
      pending: pending, pendingCommitted: committed));
  }

  Future<void> load() async {
    if (state.busy || isClosed) return;
    emit(OrderBookState(orders: state.orders, loading: true,
      pending: state.pending, pendingCommitted: state.pendingCommitted));
    try {
      _subscription ??= repository.changes.listen((change) {
        if (!isClosed) emit(OrderBookState(orders: change.orders,
          loading: state.loading, busy: state.busy, error: state.error,
          pending: state.pending, pendingCommitted: state.pendingCommitted));
      });
      await _refresh();
    } catch (e) {
      if (!isClosed) emit(OrderBookState(orders: state.orders, error: e.toString(),
        pending: state.pending, pendingCommitted: state.pendingCommitted));
    }
  }

  Future<bool> run(Future<void> Function() action) async {
    if (state.busy || state.loading || isClosed) return false;
    emit(OrderBookState(orders: state.orders, busy: true,
      pending: state.pending, pendingCommitted: state.pendingCommitted));
    String? error;
    try { await action(); } catch (e) { error = e.toString(); }
    try {
      await _refresh(error: error);
    } catch (_) {
      if (!isClosed) emit(OrderBookState(orders: state.orders,
        error: error ?? 'Unable to verify order modification recovery. Reload orders.',
        pending: state.pending, pendingCommitted: state.pendingCommitted));
      return false;
    }
    return error == null;
  }

  @override Future<void> close() async { await _subscription?.cancel(); await super.close(); }
}
