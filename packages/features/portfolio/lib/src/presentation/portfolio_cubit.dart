import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../data/portfolio_repository.dart';
import '../domain/portfolio_snapshot.dart';
class PortfolioState {
  const PortfolioState({this.snapshot,this.loading=false,this.error,this.quoteWarning=false});
  final PortfolioSnapshot? snapshot;
  final bool loading,quoteWarning;
  final String? error;
}
class PortfolioCubit extends Cubit<PortfolioState> {
  PortfolioCubit(this.repository):super(const PortfolioState(loading:true));
  final PortfolioRepository repository;
  StreamSubscription<OrderBookChange>? _orders;
  StreamSubscription<LivePriceBatch>? _ticks;
  LivePriceLease? _lease;
  Timer? _clock;
  bool _closing=false;
  int _revision=0;
  Future<void> load() async {
    if(_closing)return;
    final revision=++_revision;
    _orders??=repository.store.changes.listen((_)=>unawaited(load()),onError:(Object e){if(!_closing)emit(PortfolioState(snapshot:state.snapshot,error:'Order history unavailable.'));});
    _clock??=Timer.periodic(const Duration(minutes:1),(_){if(state.snapshot?.day!=tradingDate(DateTime.now()))unawaited(load());});
    if(state.snapshot==null)emit(const PortfolioState(loading:true));
    try {
      final s=await repository.load();
      if(_closing||revision!=_revision)return;
      final seeds=repository.seeds(s).toList();
      final latest=<String,LivePriceTick>{for(final seed in seeds)if(repository.prices.latestFor(seed.marketKey)!=null)seed.marketKey:repository.prices.latestFor(seed.marketKey)!};
      emit(PortfolioState(snapshot:s.withTicks(latest)));
      if(_lease==null){
        _lease=repository.prices.acquire(instruments:seeds);
        _ticks=_lease!.stream.listen((batch){final current=state.snapshot;if(_closing||current==null)return;emit(PortfolioState(snapshot:current.withTicks(LivePriceTick.merge(current.ticks,batch.updates)),error:state.error));},onError:(Object e){if(!_closing)emit(PortfolioState(snapshot:state.snapshot,quoteWarning:true));});
      }else{await _lease!.update(seeds);}
    }catch(e){if(!_closing&&revision==_revision)emit(PortfolioState(snapshot:state.snapshot,error:e.toString()));}
  }
  @override Future<void> close() async { _closing=true;_clock?.cancel();await _orders?.cancel();await _ticks?.cancel();await _lease?.dispose();await super.close(); }
}
