import 'package:core_data/core_data.dart' show DemoMarketRules;
import 'dart:convert';
import 'package:core_ui/core_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import '../domain/portfolio_snapshot.dart';
import '../domain/bulk_exit.dart';
import '../data/portfolio_repository.dart';
import 'portfolio_cubit.dart';

String _money(int? paise) => paise == null ? 'Unavailable' : '${paise < 0 ? '-' : ''}₹${(paise.abs()/100).toStringAsFixed(2)}';
class PortfolioPage extends StatelessWidget {
  const PortfolioPage({required this.navigator,super.key});
  final AppNavigator navigator;
  @override Widget build(BuildContext context)=>BlocProvider(create:(_)=>GetIt.instance<PortfolioCubit>()..load(),child:_PortfolioContent(navigator:navigator));
}
class _PortfolioContent extends StatefulWidget {
  const _PortfolioContent({required this.navigator});
  final AppNavigator navigator;
  @override State<_PortfolioContent> createState()=>_PortfolioContentState();
}
class _PortfolioContentState extends State<_PortfolioContent> {
  String tab='Holdings', segment='All', sort='Name', query='', product='All', allocationGroup='Segment';
  @override Widget build(BuildContext context)=>Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(children:[
    AppSectionHeader(title:'Portfolio',subtitle:'Paper trading • Full-cash model',level:AppSectionHeaderLevel.page,trailing:IconButton(tooltip:'Refresh',onPressed:()=>context.read<PortfolioCubit>().load(),icon:const Icon(Icons.refresh,size:20))),
    const SizedBox(height:12),
    Expanded(child:BlocBuilder<PortfolioCubit,PortfolioState>(builder:(context,state){
      final s=state.snapshot;
      if(s==null)return Center(child:state.loading?const CircularProgressIndicator():Column(mainAxisSize:MainAxisSize.min,children:[Text(state.error??'Portfolio unavailable'),TextButton(onPressed:()=>context.read<PortfolioCubit>().load(),child:const Text('Retry'))]));
      final rows=s.lines.where((l){
        final segmentMatch=segment=='All'||(segment=='Equity'&&l.isEquity)||(segment=='Futures'&&l.order.instrumentType.toUpperCase()=='FUTURE')||(segment=='Options'&&!l.isEquity&&l.order.instrumentType.toUpperCase()!='FUTURE');
        final tabMatch=switch(tab){'Holdings'=>l.quantity>0&&l.isHolding,'Positions'=>l.quantity>0&&!l.isHolding,'Closed'=>l.quantity==0,_=>true};
        return segmentMatch&&tabMatch&&(product=='All'||l.productLabel==product)&&'${l.order.symbol} ${l.order.companyName}'.toLowerCase().contains(query.toLowerCase());
      }).toList()..sort((a,b)=>switch(sort){'Value'=>(s.value(b)??-1).compareTo(s.value(a)??-1),'P&L'=>(s.unrealised(b)??-1).compareTo(s.unrealised(a)??-1),_=>a.order.symbol.compareTo(b.order.symbol)});
      return RefreshIndicator(onRefresh:()=>context.read<PortfolioCubit>().load(),child:ListView(physics:const AlwaysScrollableScrollPhysics(),children:[
        if(state.error!=null)Text(state.error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(state.quoteWarning || s.unpricedOpenPositions>0)
          AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Market valuation warning',style:context.appTextStyles.cardTitle),
            const Text('Live prices are missing, stale or unavailable. Affected market values and P&L are unavailable until fresh quotes arrive. Trading remains in the full-cash simulation.'),
          ])),
        _summary(s),const SizedBox(height:12),
        Wrap(spacing:6,children:[for(final t in ['Holdings','Positions','Closed','Analytics'])ChoiceChip(label:Text(t),selected:tab==t,onSelected:(_)=>setState(()=>tab=t))]),
        const SizedBox(height:8),
        if(tab=='Closed')..._closed(s) else if(tab=='Analytics')...[TextButton.icon(onPressed:widget.navigator.openReports,icon:const Icon(Icons.bar_chart),label:const Text('Reports & trading analytics')),..._analytics(s),_NavHistory(repository:context.read<PortfolioCubit>().repository)] else ...[
          TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search instruments')),
          Wrap(spacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[DropdownButton<String>(value:segment,items:[for(final t in ['All','Equity','Futures','Options'])DropdownMenuItem(value:t,child:Text(t))],onChanged:(v)=>setState(()=>segment=v??'All')),DropdownButton<String>(value:sort,items:[for(final t in ['Name','Value','P&L'])DropdownMenuItem(value:t,child:Text('Sort: $t'))],onChanged:(v)=>setState(()=>sort=v??'Name'))]),
          DropdownButton<String>(value:product,items:[for(final t in ['All','DELIVERY','INTRADAY','OVERNIGHT','Legacy pooled'])DropdownMenuItem(value:t,child:Text('Product: $t'))],onChanged:(v)=>setState(()=>product=v??'All')),
          if(!PrivacyModeScope.of(context)) TextButton.icon(onPressed:rows.any((l)=>l.identity.productScoped&&l.available==l.quantity&&l.quantity>0)?()=>_bulk(rows):null,icon:const Icon(Icons.playlist_remove),label:const Text('Bulk exit')),
          Text(tab=='Holdings'?'Delivery equity and legacy pooled equity.':'Intraday and derivative positions; excludes Holdings.'),
          const SizedBox(height:8),
          if(rows.isEmpty)AppCard(child:Column(children:[const Text('No matching positions'),TextButton(onPressed:()=>widget.navigator.goToOrders(),child:const Text('View orders'))])),
          for(final l in rows)Padding(padding:const EdgeInsets.only(bottom:8),child:_position(s,l)),
        ],
      ]));
    })),
  ]))));
  // Public per-unit quote; never use a personal holding valuation here.
  Widget _publicLtp(PortfolioSnapshot snapshot, PortfolioLine line) {
    final tick = snapshot.ticks[line.key];
    final fresh = tick != null &&
        DemoMarketRules.freshQuote(tick.timestamp, DateTime.now());
    return Text(
      '${fresh ? 'LTP' : 'Last known LTP'}: '
      '${tick == null ? 'Unavailable' : FinancialFormatter.price(tick.ltp)}',
      style: context.appTextStyles.bodySecondary,
    );
  }
  Widget _metric(String label,int? value)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,style:context.appTextStyles.bodySecondary),SensitiveValueText(_money(value),type:SensitiveValueType.currency)]);
  Widget _pair(String a,int? av,String b,int? bv)=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[Expanded(child:_metric(a,av)),Expanded(child:_metric(b,bv))]));
  Widget _summary(PortfolioSnapshot s)=>AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Current value'),SensitiveValueText(_money(s.marketValue),type:SensitiveValueType.currency,style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:8),_pair('Invested',s.invested,'Unrealised P&L',s.sumKnown(s.unrealised)),_pair('Realised P&L (gross)',s.realised,'Total charges',s.fees),_pair('Net lifetime P&L',s.net,'Day P&L (indicative)',s.sumKnown(s.today)),const Text('Day P&L uses simulated previous close and IST trading date.') ]));
  Widget _position(PortfolioSnapshot s,PortfolioLine l)=>AppCard(onTap:()=>_details(l.positionKey),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Expanded(child:Text(l.order.symbol,style:context.appTextStyles.cardTitle)),Text(l.exchange.code)]),Text('${l.productLabel} · ${l.quantity == 0 ? 'Closed' : 'Long'}',style:context.appTextStyles.bodySecondary),Text('${l.order.instrumentType} • ${l.order.companyName}',style:context.appTextStyles.bodySecondary),const SizedBox(height:8),Row(children:[Expanded(child:SensitiveValueText('Qty ${l.quantity} • Available ${l.available}',type:SensitiveValueType.quantity)),SensitiveValueText('Avg ₹${l.average.toStringAsFixed(2)}',type:SensitiveValueType.currency)]),_publicLtp(s,l),_pair('Market value',s.value(l),'Unrealised',s.unrealised(l)),_pair('Lifetime realised',l.realisedPaise,'Charges',l.feesPaise),if(l.quantity>0&&!PrivacyModeScope.of(context))Row(children:[TextButton(onPressed:l.available>0?()=>_trade(l,TradeSide.sell):null,child:const Text('Exit / Sell')),TextButton(onPressed:()=>_trade(l,TradeSide.buy),child:const Text('Buy more'))]) ]));
  Future<void> _bulk(List<PortfolioLine> rows) async {
    final cubit = context.read<PortfolioCubit>();
    final candidates = rows.where((l)=>l.identity.productScoped && l.quantity>0 && l.available==l.quantity).toList();
    final chosen = <String>{};
    final confirmed = await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      title:const Text('Review bulk exits'),
      content:SizedBox(width:400,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Immediate simulated sells only. Fresh quotes, unchanged inventory and available liquidity are required. Partial exits may leave positions open. No pending remainder is placed.'),
        for(final line in candidates) CheckboxListTile(value:chosen.contains(line.positionKey),title:Text('${line.order.symbol} · ${line.exchange.code} · ${line.productLabel}'),subtitle:SensitiveValueText('${line.available} units',type:SensitiveValueType.quantity),onChanged:(v)=>update((){if(v==true){chosen.add(line.positionKey);}else{chosen.remove(line.positionKey);}})),
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('Cancel')),FilledButton(onPressed:chosen.isEmpty?null:()=>Navigator.pop(dialogContext,true),child:Text('Exit ${chosen.length} positions'))])));
    if(confirmed!=true || !mounted || PrivacyModeScope.of(context))return;
    try {
      final result=await cubit.repository.bulkExit([for(final l in candidates)if(chosen.contains(l.positionKey))BulkExitSelection(l)]);
      if(!mounted)return;
      await cubit.load();
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Committed bulk exit results'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[for(final r in result)ListTile(title:Text('${r.identity.fundId} · ${r.identity.product}'),subtitle:Text(r.message),trailing:SensitiveValueText('${r.executed}/${r.requested}',type:SensitiveValueType.quantity))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Done'))]));
    }catch(_){if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Exit not acknowledged. Check Orders and refresh inventory before retrying.')));}}
  }
  void _trade(PortfolioLine l,TradeSide side){widget.navigator.openOrders(fundId:l.order.fundId,exchange:l.exchange,side:side,initialProduct:l.identity.product);}
  void _details(String key){
    final cubit=context.read<PortfolioCubit>();
    showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(ctx)=>BlocProvider.value(value:cubit,child:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:BlocBuilder<PortfolioCubit,PortfolioState>(builder:(context,state){
      final s=state.snapshot;final l=s?.lines.where((x)=>x.positionKey==key).firstOrNull;
      if(s==null||l==null)return const SizedBox(height:120,child:Center(child:Text('Position unavailable')));
      return SizedBox(height:MediaQuery.of(context).size.height*.72,child:ListView(children:[AppSectionHeader(title:l.order.symbol,subtitle:'${l.exchange.code} · ${l.productLabel}',level:AppSectionHeaderLevel.page,trailing:IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close,size:20))),_publicLtp(s,l),_pair('Cost basis',l.costPaise,'Current value',s.value(l)),_pair('Day P&L',s.today(l),'Net lifetime P&L',s.unrealised(l)==null?null:s.unrealised(l)!+l.realisedPaise-l.feesPaise),SensitiveValueText('Available ${l.available} • Reserved ${l.reserved}',type:SensitiveValueType.quantity),if(!PrivacyModeScope.of(context))... [const SizedBox(height:8),FilledButton(onPressed:l.available>0?(){Navigator.pop(ctx);_trade(l,TradeSide.sell);}:null,child:const Text('Review exit order'))],const SizedBox(height:12),TextButton(onPressed:(){Navigator.pop(ctx);widget.navigator.openFund(fundId:l.order.fundId,exchange:l.exchange,fullScreen:true);},child:const Text('Instrument details')),const AppSectionHeader(title:'Execution history'),for(final (o,f) in l.trades.reversed)ListTile(contentPadding:EdgeInsets.zero,title:Text('${o.orderType == 'expirySettlement' ? 'Expiry settlement' : o.side.toUpperCase()} • ${o.productType}'),subtitle:Text(f.executedAt.toLocal().toString()),trailing:SensitiveValueText('${f.quantity} × ₹${f.price.toStringAsFixed(2)}',type:SensitiveValueType.currency))]));
    })))));
  }
  List<Widget> _closed(PortfolioSnapshot s) {
    final cycles = s.closedCycles;
    return [const Text('Completed flat-to-flat trade cycles. Partial exits stay in the open cycle until inventory reaches zero.'),
      if(cycles.isEmpty) const Padding(padding:EdgeInsets.all(12),child:Text('No completed trade cycles')),
      for(final cycle in cycles) Padding(padding:const EdgeInsets.only(bottom:8),child:AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${cycle.order.symbol} · ${cycle.order.exchange}',style:context.appTextStyles.cardTitle),
        Text('${cycle.productLabel} · ${cycle.settlement ? 'Expiry settlement' : 'Closed cycle'}'),
        Text('${tradingDate(cycle.openedAt).toIso8601String().substring(0,10)} – ${tradingDate(cycle.closedAt).toIso8601String().substring(0,10)}'),
        SensitiveValueText('Qty ${cycle.units}',type:SensitiveValueType.quantity),
        _pair('Entry value',cycle.entryPaise,'Gross realised',cycle.realisedPaise),
        _pair('Charges',cycle.feesPaise,'Net realised',cycle.netPaise),
      ])))];
  }
  List<Widget> _analytics(PortfolioSnapshot s){
    final private=PrivacyModeScope.of(context);
    final values=s.allocation((l)=>switch(allocationGroup){'Product'=>l.productLabel,'Instrument'=> '${l.order.symbol} · ${l.exchange.code}',_=>l.order.instrumentType.toUpperCase()})??const <String,int>{};
    final total=s.marketValue;
    final history=s.dailyRealised.entries.toList()..sort((a,b)=>a.key.compareTo(b.key));
    final open=s.lines.where((l)=>l.quantity>0).toList();
    final marketValues=<String,int>{};
    for(final l in open){final v=s.value(l);if(v!=null)marketValues.update(l.key,(n)=>n+v,ifAbsent:()=>v);}
    final maxDay=history.fold<int>(1,(n,e)=>e.value.abs()>n?e.value.abs():n);
    return [AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Allocation & concentration'),DropdownButton<String>(value:allocationGroup,items:[for(final g in ['Segment','Product','Instrument'])DropdownMenuItem(value:g,child:Text(g))],onChanged:(v)=>setState(()=>allocationGroup=v??'Segment')),if(private)const Text('Hidden in privacy mode')else if(total==null||total<=0)const Text('No complete current valuation')else ...[for(final e in values.entries) ...[Text('${e.key} • ${(100*e.value/total).toStringAsFixed(1)}%'),LinearProgressIndicator(value:e.value/total),const SizedBox(height:8)],if(open.isNotEmpty)Text('Largest instrument weight: ${(100*marketValues.values.reduce((a,b)=>a>b?a:b)/total).toStringAsFixed(1)}%')],_pair('Gross exposure',total,'Net exposure',total),const Text('Current marked long inventory only; excludes cash. No short or leveraged exposure. Sector data is not available.') ])),const SizedBox(height:8),AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Daily realised P&L less fees',subtitle:'From committed fills; not historical NAV'),_pair('7-day realised less fees',s.periodRealised(7),'30-day realised less fees',s.periodRealised(30)),if(private)const Text('Hidden in privacy mode')else if(history.isEmpty)const Text('No trades yet')else for(final e in history.reversed.take(30))Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Column(children:[Row(children:[Expanded(child:Text(e.key.toIso8601String().substring(0,10))),SensitiveValueText(_money(e.value),type:SensitiveValueType.currency)]),const SizedBox(height:4),LinearProgressIndicator(value:e.value.abs()/maxDay,color:e.value>=0?context.appColors.positiveStrong:Theme.of(context).colorScheme.error)]))])),const SizedBox(height:8),AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Cost-based return'),SensitiveValueText(s.invested>0&&s.marketValue!=null?'${((s.marketValue!-s.invested)/s.invested*100).toStringAsFixed(2)}%':'Unavailable',type:SensitiveValueType.percentage),const Text('Open inventory return before charges; not a time-weighted return.')]))];
  }
}

class _NavHistory extends StatefulWidget {
  const _NavHistory({required this.repository});
  final PortfolioRepository repository;
  @override State<_NavHistory> createState()=>_NavHistoryState();
}
class _NavHistoryState extends State<_NavHistory> {
  late Future<List<Map<String,Object?>>> _history;
  @override void initState(){super.initState();_history=widget.repository.closeHistory();}
  @override Widget build(BuildContext context)=>AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const AppSectionHeader(title:'Recorded account equity',subtitle:'Observed at session close; no backfilled marks'),
    TextButton(onPressed:()=>setState(()=>_history=widget.repository.closeHistory()),child:const Text('Refresh history')),
    if(PrivacyModeScope.of(context))const Text('Hidden in privacy mode') else FutureBuilder<List<Map<String,Object?>>>(future:_history,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done)return const LinearProgressIndicator();
      if(snapshot.hasError)return const Text('History unavailable.');
      final rows=snapshot.data??const <Map<String,Object?>>[];
      if(rows.isEmpty)return const Text('No session-close observations. Keep Portfolio open at the regular market close.');
      return Column(children:[for(var i=0;i<rows.length && i<30;i++) _row(rows[i],i+1<rows.length?rows[i+1]:null)]);
    }),const Text('Missing sessions are not interpolated. Changes are adjusted for recorded transfers; resets invalidate comparisons.')
  ]));
  Widget _row(Map<String,Object?> current,Map<String,Object?>? previous){
    final equity=current['equity_paise'] as int?;
    int? change;
    if(equity!=null && previous!=null && previous['equity_paise'] is int){
      final a=jsonDecode(current['payload'] as String) as Map<String,dynamic>;
      final b=jsonDecode(previous['payload'] as String) as Map<String,dynamic>;
      if(a['resetCount'] is int && a['resetCount']==b['resetCount'] && a['resetAdjustments']==b['resetAdjustments']) change=equity-(previous['equity_paise'] as int)-(a['externalFlows'] as int)+(b['externalFlows'] as int);
    }
    return ListTile(contentPadding:EdgeInsets.zero,title:Text(current['session_date'] as String),subtitle:Text(equity==null?'Incomplete valuation':change==null?'No comparable previous observation':'Change less recorded external transfers: ${_money(change)}'),trailing:SensitiveValueText(_money(equity),type:SensitiveValueType.currency));
  }
}
