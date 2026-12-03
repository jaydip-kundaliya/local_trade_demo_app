import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/entities/fund_details.dart';
import 'related_instruments_page.dart';
import 'fund_disclosures.dart';

/// Historical returns use the last stored observation, never a live quote
/// against a stale date. No synthetic financial statement values are invented.
class FundPerformance {
  static double? returnFor(List<FundHistoryPoint> history, int days) {
    final points = history.where((p) => p.value.isFinite && p.value > 0).toList()..sort((a,b)=>a.date.compareTo(b.date));
    if (points.length < 2) return null;
    final last = points.last;
    final cutoff = last.date.subtract(Duration(days: days));
    final base = points.where((p)=>!p.date.isAfter(cutoff)).lastOrNull;
    if (base == null || cutoff.difference(base.date).inDays > 7) return null;
    return (last.value/base.value-1)*100;
  }
}

class FundInsights extends StatefulWidget {
  const FundInsights({required this.fund, required this.onOpenFund, required this.onViewRelated, super.key});
  final FundDetails fund;
  final VoidCallback onViewRelated;
  final void Function(String, TradeExchange) onOpenFund;
  @override State<FundInsights> createState()=>_FundInsightsState();
}
class _FundInsightsState extends State<FundInsights> {
  final _store=GetIt.instance<OrderStore>();
  final _positions=GetIt.instance<PositionService>();
  late final Future<List<FundDto>> _catalogue;
  StreamSubscription<OrderBookChange>? _sub;
  List<OrderDto>? _orders;
  bool _error=false;
  @override void initState(){super.initState();_catalogue=GetIt.instance<TradingLocalApi>().getFunds();_sub=_store.changes.listen((event){if(mounted)setState(()=>_orders=event.orders);});_load();}
  Future<void> _load() async {try{final orders=await _store.getOrders();if(mounted)setState((){_orders=orders;_error=false;});}catch(_){if(mounted)setState(()=>_error=true);}}
  @override void dispose(){unawaited(_sub?.cancel());super.dispose();}
  Widget _line(String key,String value)=>Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[Expanded(child:Text(key)),Text(value)]));
  Widget _card(String title,List<Widget> children)=>AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[AppSectionHeader(title:title),const SizedBox(height:8),...children]));
  @override Widget build(BuildContext context){
    final f=widget.fund;
    final orders=_orders;
    final matching=orders?.where((o)=>o.fundId==f.id&&o.exchange.toUpperCase()==f.exchange.code).toList()??const <OrderDto>[];
    final owned=orders==null?null:_positions.ownedQuantityFromOrders(orders,fundId:f.id,exchange:f.exchange);
    final available=orders==null?null:_positions.availableSellQuantityFromOrders(orders,fundId:f.id,exchange:f.exchange);
    final active=matching.where((o)=>OrderStore.isActive(o.status)).toList();
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      _card('Your holdings & open orders',[
        if(_error)TextButton(onPressed:_load,child:const Text('Retry loading orders'))else if(orders==null)const LinearProgressIndicator()else ...[
          if(PrivacyModeScope.of(context))const Text('Trading quantities hidden')else ...[_line('Owned quantity','$owned'),_line('Total available across products','$available')],
          _line('Open orders','${active.length}'),
          for(final o in active) ListTile(contentPadding:EdgeInsets.zero,title:Text('${o.side.toUpperCase()} · ${o.orderType}'),subtitle:Text(o.status),trailing:SensitiveValueText('${o.pendingQuantity} pending',type:SensitiveValueType.quantity)),
          const Text('Full-cash ownership. Product-specific holdings cannot be sold from another product; legacy pooled holdings retain their original scope.'),
        ],
      ]),const SizedBox(height:16),
      if(f.instrumentType == FundInstrumentType.equity) ...[
        FundDisclosures(key: ValueKey(f.marketKey),fund:f,onOpenFund:widget.onOpenFund),
        const SizedBox(height:AppSpacing.lg),
      ],
      _card('Related instruments',[
        FutureBuilder<List<FundDto>>(future:_catalogue,builder:(context,snapshot){
          if(snapshot.hasError)return const Text('Related instruments unavailable');
          if(!snapshot.hasData)return const LinearProgressIndicator();
          final related = relatedContracts(f, snapshot.data!, DateTime.now());
          final preview = related.where((x) => x.id != f.id).take(5).toList();
          if (related.isEmpty) return const Text('No related active instruments in the catalogue');
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (preview.isEmpty) const Text('No other active contracts') else RelatedContractList(key: ValueKey(preview.map((x)=>x.id).join(',')), contracts: preview, onOpenFund: widget.onOpenFund),
            TextButton(onPressed: widget.onViewRelated, child: const Text('View all')),
          ]);
        }),
      ]),
    ]);
  }
}
