import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import '../data/reports_repository.dart';
import '../domain/report.dart';

typedef ReportData = ({List<ReportFill> fills, AccountFundsStorageDto wallet, Map<String,String> notes, List<Map<String,Object?>> history});
class ReportsState {
  const ReportsState({this.data, this.loading = false, this.error, this.saving = false});
  final ReportData? data;
  final bool loading, saving;
  final String? error;
}
class ReportsCubit extends Cubit<ReportsState> {
  ReportsCubit(this.repository):super(const ReportsState()) {
    _orders = repository.store.changes.listen((_) => _schedule());
    _wallet = repository.wallet.balanceChanges.listen((_) => _schedule());
  }
  final ReportsRepository repository;
  late final StreamSubscription<OrderBookChange> _orders;
  late final StreamSubscription<double> _wallet;
  Timer? _timer;
  bool _reload = false;
  void _schedule() { _timer?.cancel(); _timer = Timer(const Duration(milliseconds:250), load); }
  Future<void> load() async {
    if (isClosed) return;
    if (state.loading || state.saving) { _reload = true; return; }
    emit(ReportsState(data:state.data,loading:true));
    try {
      final data = await repository.load();
      if (!isClosed) emit(ReportsState(data:data));
    } catch (_) { if (!isClosed) emit(ReportsState(data:state.data,error:'Unable to load or reconcile trading records.')); }
    if (_reload && !isClosed) { _reload=false; unawaited(load()); }
  }
  Future<void> note(String id,String text) async {
    final data=state.data;
    if (data==null || state.saving || state.loading) return;
    final notes = Map<String,String>.of(data.notes);
    if(text.trim().isEmpty) { notes.remove(id); } else { notes[id]=text.trim(); }
    emit(ReportsState(data:data,saving:true));
    try {
      await repository.saveNotes(notes);
      if(!isClosed)emit(ReportsState(data:(fills:data.fills,wallet:data.wallet,notes:notes,history:data.history)));
    } catch (_) { if(!isClosed)emit(ReportsState(data:data,error:'Unable to save journal entry.')); }
    if(_reload&&!isClosed){_reload=false;unawaited(load());}
  }
  @override Future<void> close() async { _timer?.cancel(); await _orders.cancel(); await _wallet.cancel(); return super.close(); }
}
