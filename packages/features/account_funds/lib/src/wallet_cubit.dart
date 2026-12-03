import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import 'wallet_repository.dart';
class WalletState {
  const WalletState({this.view, this.busy = false, this.error, this.pending,
      this.committedRevision, this.originalAvailableBalance});
  final int? committedRevision;
  final double? originalAvailableBalance;
  final WalletView? view;
  final bool busy;
  final String? error;
  final PendingWalletTransfer? pending;
}
class WalletCubit extends Cubit<WalletState> {
  WalletCubit(this.repository): super(const WalletState(busy:true)) {
    _subscription = repository.changes.listen((_) { if (!_mutating) load(); }, onError: (Object e) { if (!isClosed && !_mutating) emit(WalletState(view:state.view,pending:state.pending,error:'Wallet update unavailable.')); });
  }
  final WalletRepository repository;
  late final StreamSubscription<double> _subscription;
  int _generation = 0;
  bool _mutating = false;
  Future<void> load() async {
    if (isClosed || _mutating) return;
    final token = ++_generation;
    try {
      final data = await repository.read();
      final pending = await repository.pendingTransfer();
      ({AccountFundsStorageDto account, int revision, bool isOriginalRevision})? receipt = null;
      String? receiptError;
      if (pending != null) {
        try {
          receipt = await repository.committedSnapshot(pending);
        } on Object {
          // Keep the pending intent visible and keep new transfers blocked.
          receiptError = 'Unable to verify the saved transfer receipt. Review the pending request.';
        }
      }
      if (!isClosed && token == _generation) {
        emit(WalletState(view: data, pending: pending, error: receiptError,
          committedRevision: receipt?.revision,
          originalAvailableBalance: receipt != null && receipt.isOriginalRevision
              ? receipt.account.availableBalance : null));
      }
    }
    catch(e) { if (!isClosed && token == _generation) emit(WalletState(view:state.view,pending:state.pending,error:e.toString())); }
  }
  Future<bool> run(Future<void> Function() action) async {
    if (_mutating || isClosed) return false;
    _mutating = true; ++_generation;
    emit(WalletState(view:state.view,pending:state.pending,busy:true));
    try { await action(); return true; }
    catch(e) {
      PendingWalletTransfer? pending = state.pending;
      try { pending = await repository.pendingTransfer(); } catch (_) {}
      if (!isClosed) emit(WalletState(view:state.view,pending:pending,error:e.toString())); return false;
    }
    finally { _mutating=false; if (!isClosed && state.error == null) await load(); }
  }
  @override Future<void> close() async { await _subscription.cancel(); return super.close(); }
}
