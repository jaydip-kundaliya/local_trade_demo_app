import 'package:core_ui/core_ui.dart';
import 'package:core_data/core_data.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'dart:convert';
import 'dart:async';
import '../../../market/domain/entities/market_category.dart';
import '../../../heat_map/presentation/bloc/market_heat_map_bloc.dart';
import '../../../heat_map/presentation/widgets/dashboard_heat_map.dart';
import '../../../market/presentation/bloc/market_bloc.dart';
import '../../../market/presentation/bloc/market_event.dart';
import '../../../market/presentation/bloc/market_state.dart';
import '../../../market/presentation/widgets/market_screener.dart';
import 'dashboard_market_indices.dart';
import 'dashboard_banner_carousel.dart';
import 'dashboard_market_news.dart';
import 'dashboard_skeleton.dart';
import 'dashboard_extras.dart';

class DashboardContent extends StatefulWidget {
  const DashboardContent({this.onToggleTheme, this.onOrders, this.onPortfolio, super.key});
  final VoidCallback? onToggleTheme, onOrders, onPortfolio;
  @override
  State<DashboardContent> createState() => _DashboardContentState();
}
class _DashboardContentState extends State<DashboardContent> {
  static const defaults = ['Indices','Portfolio','Quick actions','Featured','Market breadth','Sector performance','Market overview','Market heat map','Market screener','Recently viewed','News'];
  List<String> order = [...defaults];
  Set<String> hidden = {};
  List<String> recent = [];
  final storage = GetIt.instance<KeyValueStorage>();
  LivePriceLease? _breadthLease;
  StreamSubscription<LivePriceBatch>? _breadthSubscription;
  void _ensureBreadth(MarketState state) {
    if (_breadthLease != null || state.status != MarketStatus.loaded) return;
    final funds = state.allFunds.where((f)=>f.category==MarketCategory.equity && f.exchange==TradeExchange.nse);
    final bloc=context.read<MarketBloc>();
    final lease=GetIt.instance<LivePriceStreamManager>().acquire(instruments:funds.map((f)=>LiveInstrumentSeed.fromPrices(marketKey:f.marketKey,fundId:f.id,exchange:f.exchange,assetType:LiveMarketAssetType.equity,symbol:f.symbol,ltp:f.ltp,previousClose:f.previousClose,tickSize:f.tickSize)));
    _breadthLease=lease;
    _breadthSubscription=lease.stream.listen((batch){if(!bloc.isClosed)bloc.add(MarketLivePricesReceived(batch));},onError:(Object error){ /* keep static quotes */ });
  }
  @override void dispose(){unawaited(_breadthSubscription?.cancel());unawaited(_breadthLease?.dispose());super.dispose();}
  @override
  void initState() { super.initState(); _restore(); }
  Future<void> _restore() async {
    try {
      final raw = await storage.getString('dashboard.layout.v1');
      if (raw == null || !mounted) return;
      final json = jsonDecode(raw) as Map<String,dynamic>;
      final saved = (json['order'] as List).whereType<String>().where(defaults.contains).toSet().toList();
      setState(() { order = [...saved, ...defaults.where((x)=>!saved.contains(x))]; hidden = (json['hidden'] as List).whereType<String>().where(defaults.contains).toSet(); recent = (json['recent'] as List? ?? []).whereType<String>().take(8).toList(); });
    } catch (_) { /* Invalid local preferences fall back to defaults. */ }
  }
  Future<void> _save() async {
    try { await storage.setString('dashboard.layout.v1', jsonEncode({'order':order,'hidden':hidden.toList(),'recent':recent})); }
    catch (_) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not save dashboard preferences'))); }
  }
  void _openFund(String id, TradeExchange exchange) {
    final key = MarketInstrumentKey(fundId:id,exchange:exchange).value;
    setState(() { recent = [key,...recent.where((x)=>x!=key)].take(8).toList(); });
    _save();
    final bloc = context.read<MarketBloc>();
    showModalBottomSheet<void>(context:context, isScrollControlled:true, builder: (_) => BlocProvider.value(value:bloc,child: DashboardInstrumentPreview(marketKey:key)));
  }
  Future<void> _search() async {
    final bloc=context.read<MarketBloc>();
    final selected=await Navigator.of(context).push<(String, TradeExchange)>(MaterialPageRoute<(String, TradeExchange)>(builder:(routeContext)=>BlocProvider.value(value:bloc,child:DashboardSearch(onSelected:(id,exchange)=>Navigator.of(routeContext).pop((id,exchange))))));
    if(mounted && selected!=null) _openFund(selected.$1,selected.$2);
  }
  Future<void> _customize() async {
    final items=[...order]; final disabled={...hidden};
    final result=await showModalBottomSheet<bool>(context:context,isScrollControlled:true,builder:(sheet)=>StatefulBuilder(builder:(context,update)=>SafeArea(child:SizedBox(height:MediaQuery.sizeOf(context).height*.75,child:Column(children:[const ListTile(title:Text('Customize dashboard'),subtitle:Text('Drag to reorder; toggle visibility')),Expanded(child:ReorderableListView.builder(itemCount:items.length,onReorder:(a,b)=>update((){if(b>a)b--; items.insert(b,items.removeAt(a));}),itemBuilder:(context,i)=>CheckboxListTile(key:ValueKey(items[i]),title:Text(items[i]),value:!disabled.contains(items[i]),onChanged:(v)=>update((){if(v==true){disabled.remove(items[i]);}else{disabled.add(items[i]);}})))),TextButton(onPressed:()=>update((){items..clear()..addAll(defaults);disabled.clear();}),child:const Text('Reset layout')),FilledButton(onPressed:()=>Navigator.pop(sheet,true),child:const Text('Save'))])))));
    if(result==true && mounted){setState((){order=items;hidden=disabled;});await _save();}
  }
  @override
  Widget build(BuildContext context) => Scaffold(body:SafeArea(child:BlocConsumer<MarketBloc,MarketState>(listener:(context,state)=>_ensureBreadth(state),builder:(context,state)=>SingleChildScrollView(padding:const EdgeInsets.all(AppSpacing.lg),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    AppSectionHeader(title:'Dashboard',level:AppSectionHeaderLevel.page,trailing:Row(mainAxisSize:MainAxisSize.min,children:[if(widget.onToggleTheme!=null) IconButton(tooltip:'Toggle light/dark theme',onPressed:widget.onToggleTheme,icon:Icon(Theme.of(context).brightness==Brightness.dark?Icons.light_mode:Icons.dark_mode)),IconButton(tooltip:'Customize dashboard',onPressed:_customize,icon:const Icon(Icons.tune)),IconButton(tooltip:'Search funds',onPressed:_search,icon:const Icon(Icons.search))])),
    const DashboardSessionStatus(), const SizedBox(height:AppSpacing.lg),
    if(state.status==MarketStatus.initial || state.status==MarketStatus.loading) const DashboardSkeleton() else ...[
      if(state.status==MarketStatus.error) _MarketError(onRetry:()=>context.read<MarketBloc>().add(const MarketRetryRequested())),
      if(state.status==MarketStatus.empty) const _MarketEmpty(),
      for(final section in order.where((s)=>!hidden.contains(s))) ...[KeyedSubtree(key:ValueKey(section),child:_section(section,state)),const SizedBox(height:AppSpacing.lg)],
      if(order.every(hidden.contains)) TextButton(onPressed:_customize,child:const Text('Show dashboard sections')),
    ]
  ])))));
  Widget _section(String section, MarketState state) => switch(section){
    'Indices'=>const DashboardMarketIndices(),
    'Portfolio'=>DashboardPortfolioPreview(onPortfolio:widget.onPortfolio),
    'Quick actions'=>DashboardQuickActions(onSearch:_search,onOrders:widget.onOrders),
    'Featured'=>const DashboardBannerCarousel(),
    'Market breadth'=>DashboardBreadth(state:state),
    'Sector performance'=>DashboardSectors(state:state),
    'Market overview'=>const DashboardOverview(),
    'Market heat map'=>Column(children:[Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:(){final bloc=context.read<MarketHeatMapBloc>();Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>BlocProvider.value(value:bloc,child:Scaffold(appBar:AppBar(title:const Text('Market heat map')),body:SingleChildScrollView(padding:const EdgeInsets.all(16),child:DashboardHeatMap(onFundTap:_openFund))))));},icon:const Icon(Icons.open_in_full),label:const Text('Expand heat map'))),DashboardHeatMap(onFundTap:_openFund)]),
    'Market screener'=>state.status!=MarketStatus.loaded?const SizedBox.shrink():MarketScreener(key:const Key('market-screener'),selectedCategory:state.selectedCategory,selectedSubcategory:state.selectedSubcategory,selectedExchange:state.selectedExchange,instruments:state.visibleFunds,onCategorySelected:(v)=>context.read<MarketBloc>().add(MarketCategoryChanged(v)),onSubcategorySelected:(v)=>context.read<MarketBloc>().add(MarketSubcategoryChanged(v)),onExchangeSelected:(v)=>context.read<MarketBloc>().add(MarketExchangeChanged(v)),onItemTap:(v)=>_openFund(v.id,v.exchange)),
    'Recently viewed'=>DashboardRecent(keys:recent,state:state,onTap:_openFund),
    'News'=>const DashboardMarketNews(),
    _=>const SizedBox.shrink(),
  };
}

class _MarketEmpty extends StatelessWidget {
  const _MarketEmpty();

  @override
  Widget build(BuildContext context) => const AppCard(
    child: AppEmptyState(
      title: 'No market data available',
      description: 'Market instruments will appear here when available.',
    ),
  );
}

class _MarketError extends StatelessWidget {
  const _MarketError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => AppCard(
    child: AppErrorState(
      title: 'Unable to load market data',
      description: 'Please try loading market data again.',
      onRetry: onRetry,
    ),
  );
}
