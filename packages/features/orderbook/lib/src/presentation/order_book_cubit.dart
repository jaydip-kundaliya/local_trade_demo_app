import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../data/order_book_repository.dart';

class OrderBookState {
  const OrderBookState({this.orders = const [], this.loading = false, this.busy = false, this.error});
  final List<OrderDto> orders;
  final bool loading, busy;
  final String? error;
}
class OrderBookCubit extends Cubit<OrderBookState> {
  OrderBookCubit(this.repository): super(const OrderBookState(loading: true));
  final OrderBookRepository repository;
  StreamSubscription<OrderBookChange>? _subscription;
  Future<void> load() async {
    emit(OrderBookState(orders: state.orders, loading: true));
    try {
      _subscription ??= repository.changes.listen((change) {
        if (!isClosed) emit(OrderBookState(orders: change.orders, busy: state.busy));
      });
      final orders = await repository.load();
      if (!isClosed) emit(OrderBookState(orders: orders));
    } catch (e) { if (!isClosed) emit(OrderBookState(orders: state.orders,error: e.toString())); }
  }
  Future<bool> run(Future<void> Function() action) async {
    if (state.busy || isClosed) return false;
    emit(OrderBookState(orders: state.orders, busy: true));
    try { await action(); if (!isClosed) emit(OrderBookState(orders: state.orders)); return true; }
    catch (e) { if (!isClosed) emit(OrderBookState(orders: state.orders,error: e.toString())); return false; }
  }
  @override Future<void> close() async { await _subscription?.cancel(); await super.close(); }
}
