import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'wallet_repository.dart';
class WalletState {
  const WalletState({this.view, this.busy = false, this.error});
  final WalletView? view;
  final bool busy;
  final String? error;
}
class WalletCubit extends Cubit<WalletState> {
  WalletCubit(this.repository): super(const WalletState(busy:true)) {
    _subscription = repository.changes.listen((_) { if (!_mutating) load(); }, onError: (Object e) { if (!isClosed && !_mutating) emit(WalletState(view:state.view,error:'Wallet update unavailable.')); });
  }
  final WalletRepository repository;
  late final StreamSubscription<double> _subscription;
  int _generation = 0;
  bool _mutating = false;
  Future<void> load() async {
    if (isClosed || _mutating) return;
    final token = ++_generation;
    try { final data = await repository.read(); if (!isClosed && token == _generation) emit(WalletState(view:data)); }
    catch(e) { if (!isClosed && token == _generation) emit(WalletState(view:state.view,error:e.toString())); }
  }
  Future<bool> run(Future<void> Function() action) async {
    if (_mutating || isClosed) return false;
    _mutating = true; ++_generation;
    emit(WalletState(view:state.view,busy:true));
    try { await action(); return true; }
    catch(e) { if (!isClosed) emit(WalletState(view:state.view,error:e.toString())); return false; }
    finally { _mutating=false; if (!isClosed && state.error == null) await load(); }
  }
  @override Future<void> close() async { await _subscription.cancel(); return super.close(); }
}
