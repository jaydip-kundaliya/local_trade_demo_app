import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import '../../../market/domain/entities/market_category.dart';
import '../../../market/domain/entities/market_instrument.dart';
import '../../../market/presentation/bloc/market_bloc.dart';
import '../../../market/presentation/bloc/market_state.dart';

String demoMarketSession(DateTime utc) => DemoMarketRules.sessionLabel(utc);
class DashboardSessionStatus extends StatefulWidget {
  const DashboardSessionStatus({super.key});
  @override State<DashboardSessionStatus> createState()=>_DashboardSessionStatusState();
}
class _DashboardSessionStatusState extends State<DashboardSessionStatus> {
  Timer? timer;
  String _label = demoMarketSession(DateTime.now());
  @override void initState(){super.initState();timer=Timer.periodic(const Duration(seconds:1),(_){
    final next = demoMarketSession(DateTime.now());
    if (mounted && next != _label) setState(() => _label = next);
  });}
  @override void dispose(){timer?.cancel();super.dispose();}
  @override Widget build(BuildContext context)=>Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[ValueListenableBuilder<DemoSessionMode>(valueListenable: DemoMarketRules.sessionMode, builder: (context, mode, _) => PopupMenuButton<DemoSessionMode>(onSelected: (value) async {
    try { await ObservedChartHistory.instance.setSessionMode(value); }
    catch (_) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Session changed but could not be saved.'))); }
  }, itemBuilder: (_) => [for (final value in DemoSessionMode.values) CheckedPopupMenuItem(value: value, checked: value == mode, child: Text(switch (value) { DemoSessionMode.automatic => 'Automatic (IST schedule)', DemoSessionMode.open => 'Open simulated market', DemoSessionMode.closed => 'Close simulated market' }))], child: Chip(label: Text('Session: ${demoMarketSession(DateTime.now())} ▾')))),const Text('Paper trading • Simulated feed')]);
}
class DashboardPortfolioPreview extends StatefulWidget {
  const DashboardPortfolioPreview({this.onPortfolio,super.key});
  final VoidCallback? onPortfolio;
  @override State<DashboardPortfolioPreview> createState()=>_DashboardPortfolioPreviewState();
}
class _DashboardPortfolioPreviewState extends State<DashboardPortfolioPreview> {
  late final PositionService service;
  StreamSubscription<List<DerivedPosition>>? subscription;
  List<DerivedPosition>? positions;
  bool failed=false;
  int revision=0;
  @override void initState(){super.initState();service=GetIt.instance<PositionService>();subscription=service.positionChanges.listen((p){revision++;if(mounted)setState((){positions=p;failed=false;});},onError:(Object e){if(mounted)setState(()=>failed=true);});_load();}
  Future<void> _load() async {final r=++revision;try{final p=await service.getPositions();if(mounted&&r==revision)setState((){positions=p;failed=false;});}catch(_){if(mounted&&r==revision)setState(()=>failed=true);}}
  @override void dispose(){subscription?.cancel();super.dispose();}
  @override Widget build(BuildContext context)=>AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Portfolio Summary'),if(failed)TextButton(onPressed:_load,child:const Text('Retry portfolio')) else if(positions==null)const LinearProgressIndicator() else BlocBuilder<MarketBloc,MarketState>(builder:(context,state){final p=positions!;final cost=p.fold<double>(0,(sum,l)=>sum+l.quantity*l.averageCost);final value=p.fold<double>(0,(sum,l)=>sum+l.quantity*(state.livePrices[l.marketKey]?.ltp??GetIt.instance<LivePriceStreamManager>().latestFor(l.marketKey)?.ltp??l.staticLtp));return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Current value'),SensitiveValueText('₹${value.toStringAsFixed(2)}',type:SensitiveValueType.currency,style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:12),Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Invested value'),SensitiveValueText('₹${cost.toStringAsFixed(2)}',type:SensitiveValueType.currency)])),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Unrealised P&L'),SensitiveValueText('₹${(value-cost).toStringAsFixed(2)}',type:SensitiveValueType.currency)]))])]);}),if(widget.onPortfolio!=null)TextButton(onPressed:widget.onPortfolio,child:const Text('Open Portfolio'))]));
}
class DashboardQuickActions extends StatelessWidget {
  const DashboardQuickActions({required this.onSearch,this.onOrders,this.onFunds,super.key});
  final VoidCallback? onOrders;
  final VoidCallback? onFunds;
  final VoidCallback onSearch;
  @override Widget build(BuildContext context)=>AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Quick actions'),Wrap(spacing:8,runSpacing:8,children:[ActionChip(avatar:const Icon(Icons.search),label:const Text('Search'),onPressed:onSearch),if(onOrders!=null)ActionChip(avatar:const Icon(Icons.receipt_long_outlined),label:const Text('Orders'),onPressed:onOrders),if(onFunds!=null)ActionChip(avatar:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Funds'),onPressed:onFunds),for(final label in [if(onFunds==null)'Funds',if(onOrders==null)'Orders','Positions','Alerts']) Tooltip(message:'$label module not installed',child:Chip(label:Text(label),avatar:const Icon(Icons.lock_outline,size:16)))]) ]));
}
List<MarketInstrument> equityQuotes(MarketState state)=>state.allFunds.where((f)=>f.category==MarketCategory.equity && f.exchange==TradeExchange.nse).map((f){final tick=state.livePrices[f.marketKey];return tick==null?f:f.withLivePrice(tick);}).toList();
class DashboardBreadth extends StatelessWidget {
  const DashboardBreadth({required this.state,super.key}); final MarketState state;
  @override Widget build(BuildContext context){final funds=equityQuotes(state);final up=funds.where((x)=>x.change>0).length;final down=funds.where((x)=>x.change<0).length;final flat=funds.length-up-down;return AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Market breadth',subtitle:'NSE demo equity universe'),if(funds.isEmpty) const Text('No quotes available') else ...[Row(children:[if(up>0)Expanded(flex:up,child:Container(height:8,color:context.appColors.positiveStrong)),if(flat>0)Expanded(flex:flat,child:Container(height:8,color:context.appColors.textTertiary)),if(down>0)Expanded(flex:down,child:Container(height:8,color:Theme.of(context).colorScheme.error))]),const SizedBox(height:12),Wrap(spacing:16,children:[Text('$up Advancing'),Text('$down Declining'),Text('$flat Unchanged')])]]));}
}
String sectorOf(String symbol)=>switch(symbol){'HDFCBANK'||'ICICIBANK'||'SBIN'||'AXISBANK'=>'Banking','TCS'||'INFY'=>'IT','RELIANCE'=>'Energy','ITC'=>'Consumer','LT'=>'Industrials','BHARTIARTL'=>'Telecom',_=>'Other'};
class DashboardSectors extends StatelessWidget {
  const DashboardSectors({required this.state,super.key}); final MarketState state;
  @override Widget build(BuildContext context){final groups=<String,List<double>>{};for(final f in equityQuotes(state)){groups.putIfAbsent(sectorOf(f.symbol),()=>[]).add(f.changePercent);}final rows=groups.entries.map((e)=>MapEntry(e.key,e.value.reduce((a,b)=>a+b)/e.value.length)).toList()..sort((a,b)=>b.value.compareTo(a.value));return AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Sector performance',subtitle:'Equal-weight return of sample stocks'),if(rows.isEmpty)const Text('No sector data'),for(final r in rows)Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Row(children:[Expanded(child:Text(r.key)),Text('${r.value>=0?'+':''}${r.value.toStringAsFixed(2)}%',style:TextStyle(color:r.value>=0?context.appColors.positiveStrong:Theme.of(context).colorScheme.error))]))]));}
}
class DashboardOverview extends StatefulWidget {
  const DashboardOverview({super.key}); @override State<DashboardOverview> createState()=>_DashboardOverviewState();
}
class _DashboardOverviewState extends State<DashboardOverview>{
  late Future<List<FundDto>> data;
  @override void initState(){super.initState();data=GetIt.instance<TradingLocalApi>().getFunds();}
  @override Widget build(BuildContext context)=>AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Market overview',subtitle:'Local historical sample'),FutureBuilder<List<FundDto>>(future:data,builder:(context,snapshot){if(snapshot.hasError)return TextButton(onPressed:()=>setState(()=>data=GetIt.instance<TradingLocalApi>().getFunds()),child:const Text('Retry market overview'));if(!snapshot.hasData)return const LinearProgressIndicator();final funds=snapshot.data!.where((f)=>f.category.toLowerCase()=='equity').toList();if(funds.isEmpty)return const Text('No equity data');return BlocBuilder<MarketBloc,MarketState>(builder:(context,state){final quotes={for(final f in equityQuotes(state)) f.id:f};final highs=<String>[],lows=<String>[];for(final f in funds){final candles=f.dailyCandles;if(candles.isEmpty)continue;final ltp=quotes[f.id]?.ltp??f.ltp;final high=candles.map((c)=>c.high).reduce((a,b)=>a>b?a:b);final low=candles.map((c)=>c.low).reduce((a,b)=>a<b?a:b);if(ltp>=high)highs.add(f.symbol);if(ltp<=low)lows.add(f.symbol);}final active=[...funds]..sort((a,b)=>b.volume.compareTo(a.volume));return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('3-month sample highs: ${highs.isEmpty?'None':highs.join(', ')}'),Text('3-month sample lows: ${lows.isEmpty?'None':lows.join(', ')}'),const SizedBox(height:8),const Text('Highest sample volume'),for(final f in active.take(3))ListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text(f.symbol),trailing:Text('${f.volume}')),const Text('52-week history and live volume breakouts are unavailable in the source dataset.')]);});})]));
}
class DashboardRecent extends StatelessWidget{
  const DashboardRecent({required this.keys,required this.state,required this.onTap,super.key});final List<String> keys;final MarketState state;final void Function(String,TradeExchange) onTap;
  @override Widget build(BuildContext context){final map={for(final f in state.allFunds)f.marketKey:f};return AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const AppSectionHeader(title:'Recently viewed'),if(keys.isEmpty)const Text('Viewed instruments will appear here.'),for(final key in keys)if(map[key]!=null)ListTile(contentPadding:EdgeInsets.zero,title:Text(map[key]!.symbol),subtitle:Text(map[key]!.exchange.code),trailing:const Icon(Icons.chevron_right),onTap:()=>onTap(map[key]!.id,map[key]!.exchange))]));}
}
class DashboardInstrumentPreview extends StatelessWidget{
  const DashboardInstrumentPreview({required this.marketKey,this.navigator,super.key});final String marketKey; final AppNavigator? navigator;
  @override Widget build(BuildContext context)=>SafeArea(child:Padding(padding:const EdgeInsets.all(24),child:BlocBuilder<MarketBloc,MarketState>(builder:(context,state){final matches=state.allFunds.where((f)=>f.marketKey==marketKey);if(matches.isEmpty)return const Text('Instrument unavailable');final f=matches.first;final tick=state.livePrices[f.marketKey];return Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(f.symbol,style:Theme.of(context).textTheme.headlineSmall),Text('${f.companyName} • ${f.exchange.code}'),const SizedBox(height:12),Text('₹${(tick?.ltp??f.ltp).toStringAsFixed(2)}',style:Theme.of(context).textTheme.headlineMedium),Text('${(tick?.changePercent??f.changePercent).toStringAsFixed(2)}%'),const SizedBox(height:12),Text('Previous close: ${f.previousClose.toStringAsFixed(2)}'),Text('Sample volume: ${f.volume}'),const SizedBox(height:12),Row(children:[for(final side in TradeSide.values) Expanded(child:TextButton(onPressed:navigator==null?null:(){Navigator.pop(context);navigator!.openOrders(fundId:f.id,exchange:f.exchange,side:side);},child:Text(side.name.toUpperCase())))]), TextButton.icon(onPressed:()=>_bookmark(context,f.id),icon:const Icon(Icons.bookmark_add_outlined),label:const Text('Add to watchlist')),TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Close'))]);})));
}

Future<void> _bookmark(BuildContext context, String fundId) async {
  final api=GetIt.instance<WatchlistLocalApi>();
  try {
    final lists=await api.getWatchlists();
    if(!context.mounted)return;
    final id=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('Select watchlist'),children:[for(final w in lists)SimpleDialogOption(onPressed:w.fundIds.contains(fundId)?null:()=>Navigator.pop(ctx,w.id),child:Text(w.fundIds.contains(fundId)?'${w.name} (added)':w.name))]));
    if(id==null||!context.mounted)return;
    final latest=await api.getWatchlists();
    if(!latest.any((w)=>w.id==id))throw StateError('Watchlist no longer exists');
    await api.saveWatchlists([for(final w in latest) if(w.id==id) WatchlistDto(id:w.id,name:w.name,fundIds:{...w.fundIds,fundId}.toList(),createdAt:w.createdAt,updatedAt:DateTime.now()) else w]);
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Added to watchlist')));
  }catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Unable to add instrument')));}
}
