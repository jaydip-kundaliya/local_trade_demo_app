import 'dart:convert';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import '../../../watchlist/domain/entities/watchlist_fund.dart';
import '../../../watchlist/presentation/bloc/watchlist_bloc.dart';
import '../../../watchlist/presentation/bloc/watchlist_event.dart';
import '../../../watchlist/presentation/bloc/watchlist_state.dart';
import '../../../watchlist/presentation/widgets/create_watchlist_sheet.dart';
import '../../../watchlist/presentation/widgets/watchlist_management_sheet.dart';
import '../../../watchlist/presentation/widgets/watchlist_settings_sheet.dart';
import '../../../watchlist/presentation/widgets/watchlist_tabs.dart';
import 'watchlist_market_indices.dart';
import 'watchlist_skeleton.dart';

class WatchlistContent extends StatefulWidget {
  const WatchlistContent({super.key});
  @override State<WatchlistContent> createState() => _WatchlistContentState();
}
class _WatchlistContentState extends State<WatchlistContent> {
  final storage = GetIt.instance<KeyValueStorage>();
  String sort = 'Manual';
  bool ascending = true, compact = false, charts = false, liveSort = false, selecting = false, grouped = false;
  final selected = <String>{};
  final groups = <String,String>{};
  final alerts = <String,double>{};
  final history = <String,List<double>>{};
  List<String> frozen = [];
  String? frozenList;
  bool ready = false;
  String? lastMessage;
  WatchlistBloc get bloc => context.read<WatchlistBloc>();
  @override void initState() { super.initState(); restore(); }
  Future<void> restore() async {
    try {
      final raw = await storage.getString('watchlist.presentation.v1');
      if(raw != null && mounted) {
        final data = jsonDecode(raw) as Map<String,dynamic>;
        setState(() {
          sort = ['Manual','Name','LTP','Change %','Volume'].contains(data['sort']) ? data['sort'] as String : 'Manual';
          ascending = data['ascending'] != false; compact = data['compact'] == true;
          charts = data['charts'] == true; liveSort = data['liveSort'] == true; grouped = data['grouped'] == true;
          groups.addAll(Map<String,String>.from(data['groups'] as Map? ?? {}));
          for(final e in (data['alerts'] as Map? ?? {}).entries) { if(e.key is String && e.value is num) alerts[e.key as String] = (e.value as num).toDouble(); }
        });
      }
    } catch (_) { /* invalid preferences use defaults */ }
    if(mounted) setState(() => ready = true);
  }
  Future<void> save() async {
    try { await storage.setString('watchlist.presentation.v1', jsonEncode({'sort':sort,'ascending':ascending,'compact':compact,'charts':charts,'liveSort':liveSort,'grouped':grouped,'groups':groups,'alerts':alerts})); }
    catch (_) { message('Could not save watchlist preferences'); }
  }
  void message(String text) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(text))); }
  String groupKey(WatchlistState s, WatchlistFund f) => '${s.selectedWatchlistId}:${f.id}';
  double price(WatchlistState s, WatchlistFund f) => s.livePrices[f.marketKey]?.ltp ?? f.ltp;
  double change(WatchlistState s, WatchlistFund f) => s.livePrices[f.marketKey]?.changePercent ?? f.changePercent;
  List<WatchlistFund> ordered(WatchlistState s) {
    final items = [...s.visibleFunds];
    if(sort != 'Manual') {
      if(!liveSort && frozenList == s.selectedWatchlistId && frozen.length == items.length && items.every((f)=>frozen.contains(f.id))) {
        items.sort((a,b)=>frozen.indexOf(a.id).compareTo(frozen.indexOf(b.id)));
      } else {
        items.sort((a,b) { final cmp = switch(sort) {'Name'=>a.symbol.compareTo(b.symbol),'LTP'=>price(s,a).compareTo(price(s,b)),'Change %'=>change(s,a).compareTo(change(s,b)),'Volume'=>a.volume.compareTo(b.volume),_=>0}; return cmp == 0 ? a.id.compareTo(b.id) : ascending ? cmp : -cmp; });
        frozen = items.map((f)=>f.id).toList(); frozenList=s.selectedWatchlistId;
      }
    }
    if(grouped) { final positions = {for(var i=0;i<items.length;i++) items[i].id:i}; items.sort((a,b){final c=(groups[groupKey(s,a)]??'Ungrouped').compareTo(groups[groupKey(s,b)]??'Ungrouped');return c==0?positions[a.id]!.compareTo(positions[b.id]!):c;}); }
    return items;
  }
  void update(VoidCallback fn) {setState(fn); save();}
  Future<void> search() async {
    final state = bloc.state;
    if(state.watchlists.isEmpty || state.isSaving) return;
    final result = await Navigator.of(context).push<(String,List<String>)>(MaterialPageRoute(builder:(_)=>_InstrumentPicker(state:state)));
    if(mounted && result!=null) {
      final current = bloc.state.watchlists.where((w)=>w.id==result.$1);
      if(current.isNotEmpty) bloc.add(WatchlistReplaceFunds(result.$1,[...current.first.fundIds,...result.$2]));
    }
  }
  Future<String?> prompt(String title, String hint, {bool number=false}) async {
    final controller=TextEditingController();
    final result=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:TextField(controller:controller,autofocus:true,keyboardType:number?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(hintText:hint)),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Save'))]));
    controller.dispose(); return result;
  }
  Future<void> setAlert(WatchlistFund f) async {
    final value=await prompt('Price alert for ${f.symbol}','Target price',number:true);
    if(!mounted || value==null)return;
    final target=double.tryParse(value);
    if(target==null || !target.isFinite || target<=0){message('Enter a positive target price');return;}
    final current=price(bloc.state,f);
    if(target==current){message('Choose a target different from the current price');return;}
    update(()=>alerts[f.marketKey]=target>current?target:-target);
    message('One-time alert set for ₹${target.toStringAsFixed(2)}');
  }
  Future<void> notify(WatchlistFund f,double target) async {
    try {
      final preferences = GetIt.instance<AppPreferencesRepository>();
      final settings = await preferences.getPreferences();
      if (!settings.notificationsEnabled || !settings.priceAlertNotifications) return;
      final service=GetIt.instance<LocalNotificationService>();
      if(await service.getPermissionStatus()==NotificationPermissionStatus.authorized) {
        await service.showLocalNotification(LocalNotification(id:f.marketKey.hashCode & 0x7fffffff,title:'Demo price alert',body:settings.privacyMode ? 'A demo price alert was triggered.' : '${f.symbol} reached ₹${target.abs().toStringAsFixed(2)}'));
      }
    } catch (_) { /* in-app alert remains visible */ }
  }
  void ticks(WatchlistState state) {
    if(!ready)return;
    var changed=false;
    for(final f in state.visibleFunds) {
      final tick=state.livePrices[f.marketKey]; if(tick==null)continue;
      final values=history.putIfAbsent(f.marketKey,()=>[]);
      if(values.isEmpty || values.last!=tick.ltp){values.add(tick.ltp);if(values.length>24)values.removeAt(0);}
      final target=alerts[f.marketKey];
      if(target!=null && (target>0?tick.ltp>=target:tick.ltp<=-target)) {
        alerts.remove(f.marketKey);changed=true;message('${f.symbol} reached ₹${target.abs().toStringAsFixed(2)}');notify(f,target);
      }
    }
    if(changed)save();
  }
  Future<void> backup(bool importing) async {
    final state=bloc.state; final w=state.selectedWatchlist; if(w==null || state.isSaving)return;
    if(!importing){await Clipboard.setData(ClipboardData(text:jsonEncode({'version':1,'name':w.name,'fundIds':w.fundIds})));message('Watchlist JSON copied');return;}
    try {
      final raw=(await Clipboard.getData(Clipboard.kTextPlain))?.text;
      final data=jsonDecode(raw??'') as Map<String,dynamic>;
      if(data['version']!=1)throw const FormatException();
      final ids=(data['fundIds'] as List).cast<String>();
      if(ids.any((id)=>!state.allFunds.any((f)=>f.id==id)))throw const FormatException();
      if(!mounted)return;
      final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Restore watchlist?'),content:Text('Replace instruments in ${w.name} with ${ids.toSet().length} imported instruments?'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Restore'))]));
      if(mounted && confirm==true)bloc.add(WatchlistReplaceFunds(w.id,ids));
    }catch(_){message('Invalid watchlist JSON or unknown instruments');}
  }
  void details(WatchlistFund f) {
    final b=bloc;
    showModalBottomSheet<void>(context:context,showDragHandle:true,builder:(ctx)=>BlocProvider.value(value:b,child:BlocBuilder<WatchlistBloc,WatchlistState>(builder:(context,s)=>SafeArea(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[Text(f.symbol,style:Theme.of(context).textTheme.headlineSmall),Text('${f.companyName} • ${f.exchange}'),const SizedBox(height:16),MarketQuote(ltp:price(s,f),change:s.livePrices[f.marketKey]?.change??f.change,changePercent:change(s,f)),const SizedBox(height:12),const Text('Demo instrument preview. Trading module not installed.'),Row(children:[Expanded(child:OutlinedButton(onPressed:null,child:const Text('Buy'))),const SizedBox(width:8),Expanded(child:OutlinedButton(onPressed:null,child:const Text('Sell')))]),TextButton.icon(onPressed:(){Navigator.pop(ctx);setAlert(f);},icon:const Icon(Icons.notifications_outlined),label:const Text('Set price alert'))]))))));
  }
  Future<void> rowActions(WatchlistState s,WatchlistFund f) async {
    final action=await showModalBottomSheet<String>(context:context,showDragHandle:true,builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[ListTile(title:Text(f.symbol)),ListTile(leading:const Icon(Icons.notifications_outlined),title:const Text('Set price alert'),onTap:()=>Navigator.pop(ctx,'alert')),if(alerts.containsKey(f.marketKey))ListTile(title:const Text('Remove alert'),onTap:()=>Navigator.pop(ctx,'clear')),ListTile(leading:const Icon(Icons.folder_outlined),title:const Text('Assign group'),onTap:()=>Navigator.pop(ctx,'group')),ListTile(leading:const Icon(Icons.delete_outline),title:const Text('Remove instrument'),onTap:()=>Navigator.pop(ctx,'remove')),const ListTile(title:Text('Buy / Sell'),subtitle:Text('Available when trading module is added'),enabled:false)])));
    if(!mounted)return;
    if(action=='alert')await setAlert(f);
    if(action=='clear')update(()=>alerts.remove(f.marketKey));
    if(action=='group'){final value=await prompt('Instrument group','e.g. Long term');if(mounted && value!=null)update((){if(value.isEmpty){groups.remove(groupKey(s,f));}else{groups[groupKey(s,f)]=value;grouped=true;}});}
    if(action=='remove' && s.selectedWatchlistId!=null)bloc.add(WatchlistFundRemoveRequested(watchlistId:s.selectedWatchlistId!,fundId:f.id));
  }
  void settings() async {
    await showModalBottomSheet<void>(context:context,showDragHandle:true,builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[ListTile(title:const Text('Manage watchlists'),onTap:(){Navigator.pop(ctx);showWatchlistSettingsSheet(context,bloc);}),ListTile(title:Text(compact?'Comfortable density':'Compact density'),onTap:(){Navigator.pop(ctx);update(()=>compact=!compact);}),ListTile(title:Text(charts?'Hide sparklines':'Show sparklines'),onTap:(){Navigator.pop(ctx);update(()=>charts=!charts);}),ListTile(title:Text(grouped?'Disable grouping':'Group instruments'),onTap:(){Navigator.pop(ctx);update(()=>grouped=!grouped);}),ListTile(title:Text(liveSort?'Freeze sorted order':'Enable live sorting'),onTap:(){Navigator.pop(ctx);update((){liveSort=!liveSort;frozen=[];});}),ListTile(title:const Text('Export selected watchlist'),onTap:(){Navigator.pop(ctx);backup(false);}),ListTile(title:const Text('Restore from clipboard'),onTap:(){Navigator.pop(ctx);backup(true);})])));
  }
  @override Widget build(BuildContext context)=>BlocConsumer<WatchlistBloc,WatchlistState>(listener:(context,s){if(s.message!=null && s.message!=lastMessage)message(s.message!);lastMessage=s.message;ticks(s);},builder:(context,s){
    final list=ordered(s); final up=list.where((f)=>change(s,f)>0).length;final down=list.where((f)=>change(s,f)<0).length;
    return Scaffold(body:SafeArea(child:Padding(padding:const EdgeInsets.all(AppSpacing.lg),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      AppSectionHeader(title:'Watchlist',level:AppSectionHeaderLevel.page,trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(tooltip:'Settings',onPressed:ready?settings:null,icon:const Icon(Icons.settings_outlined)),IconButton(tooltip:'Add instruments',onPressed:s.isSaving?null:search,icon:const Icon(Icons.search))])),
      const SizedBox(height:12),const WatchlistMarketIndices(),const SizedBox(height:12),
      if(s.status==WatchlistStatus.loading || s.status==WatchlistStatus.initial || !ready)const Expanded(child:WatchlistSkeleton()) else if(s.status==WatchlistStatus.error)Expanded(child:AppErrorState(title:'Unable to load watchlists',description:'Please retry.',onRetry:()=>bloc.add(const WatchlistRetryRequested()))) else ...[
        WatchlistTabs(labels:s.watchlists.map((w)=>w.name).toList(),selectedIndex:s.watchlists.indexWhere((w)=>w.id==s.selectedWatchlistId),onSelected:(i){if(s.isSaving)return;setState((){selected.clear();selecting=false;frozen=[];});bloc.add(WatchlistSelected(watchlistId:s.watchlists[i].id));},onLongPressed:(i)=>showWatchlistManagementSheet(context,bloc:bloc,watchlist:s.watchlists[i]),onAddPressed:s.watchlists.length<WatchlistBloc.maximumWatchlists&&!s.isSaving?()=>showCreateWatchlistSheet(context,bloc):null),
        const SizedBox(height:8),Text('${list.length} instruments • $up up • $down down • ${list.length-up-down} flat',style:Theme.of(context).textTheme.bodySmall),
        Row(children:[Expanded(child:DropdownButton<String>(isExpanded:true,value:sort,items:['Manual','Name','LTP','Change %','Volume'].map((v)=>DropdownMenuItem(value:v,child:Text(v=='Volume'?'Sample volume':v))).toList(),onChanged:(v){if(v!=null)update((){sort=v;frozen=[];});})),IconButton(tooltip:'Sort direction',onPressed:()=>update((){ascending=!ascending;frozen=[];}),icon:Icon(ascending?Icons.arrow_upward:Icons.arrow_downward)),IconButton(tooltip:'Select multiple',onPressed:()=>setState((){selecting=!selecting;selected.clear();}),icon:Icon(selecting?Icons.close:Icons.checklist)),if(selecting)IconButton(tooltip:'Remove selected',onPressed:selected.isEmpty||s.isSaving?null:(){final w=s.selectedWatchlist;if(w!=null)bloc.add(WatchlistReplaceFunds(w.id,w.fundIds.where((id)=>!selected.contains(id)).toList()));setState((){selected.clear();selecting=false;});},icon:const Icon(Icons.delete_outline))]),
        if(s.isSaving)const LinearProgressIndicator(),
        Expanded(child:list.isEmpty?Center(child:Column(mainAxisSize:MainAxisSize.min,children:[const Text('No fund added'),TextButton.icon(onPressed:search,icon:const Icon(Icons.add),label:const Text('Add instruments'))])):ReorderableListView.builder(buildDefaultDragHandles:false,itemCount:list.length,onReorder:(a,b){if(sort!='Manual'||grouped||selecting||s.isSaving)return;bloc.add(WatchlistFundsReorderRequested(watchlistId:s.selectedWatchlistId!,oldIndex:a,newIndex:b));},itemBuilder:(context,i){final f=list[i];final group=groups[groupKey(s,f)]??'Ungrouped';return Column(key:ValueKey(f.id),crossAxisAlignment:CrossAxisAlignment.start,children:[if(grouped&&(i==0||group!=(groups[groupKey(s,list[i-1])]??'Ungrouped')))Padding(padding:const EdgeInsets.only(top:12),child:Text(group,style:Theme.of(context).textTheme.labelLarge)),InkWell(onTap:selecting?()=>setState((){if(!selected.add(f.id))selected.remove(f.id);}):()=>details(f),onLongPress:()=>rowActions(s,f),child:Padding(padding:EdgeInsets.symmetric(vertical:compact?6:13),child:Row(children:[if(selecting)Checkbox(value:selected.contains(f.id),onChanged:(v)=>setState((){if(v==true){selected.add(f.id);}else{selected.remove(f.id);}}))else if(sort=='Manual'&&!grouped&&!s.isSaving)ReorderableDragStartListener(index:i,child:const Icon(Icons.drag_indicator,size:18)),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(f.symbol,style:context.appTextStyles.marketSymbol,maxLines:1,overflow:TextOverflow.ellipsis),Text(f.companyName,maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall),if(!compact)Text(f.tags.join(' • '),maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.labelSmall),if(alerts.containsKey(f.marketKey))Text('Alert ₹${alerts[f.marketKey]!.abs().toStringAsFixed(2)}',style:Theme.of(context).textTheme.labelSmall)])),if(charts)SizedBox(width:44,height:25,child:CustomPaint(painter:_Sparkline(List.of(history[f.marketKey]??const <double>[]),Theme.of(context).colorScheme.primary))),const SizedBox(width:6),MarketQuote(ltp:price(s,f),change:s.livePrices[f.marketKey]?.change??f.change,changePercent:change(s,f),liveDirection:s.livePrices[f.marketKey]?.direction==LivePriceDirection.up?LiveValueDirection.up:s.livePrices[f.marketKey]?.direction==LivePriceDirection.down?LiveValueDirection.down:LiveValueDirection.flat,liveUpdateId:s.livePrices[f.marketKey]?.sequence),IconButton(visualDensity:VisualDensity.compact,tooltip:'Instrument actions',onPressed:s.isSaving?null:()=>rowActions(s,f),icon:const Icon(Icons.more_vert,size:18))]))),const AppDivider()]);})),
      ]
    ]))));
  });
}
class _InstrumentPicker extends StatefulWidget {
 const _InstrumentPicker({required this.state});final WatchlistState state;
 @override State<_InstrumentPicker> createState()=>_InstrumentPickerState();
}
class _InstrumentPickerState extends State<_InstrumentPicker>{
 late String target=widget.state.selectedWatchlistId??widget.state.watchlists.first.id;String query='';final chosen=<String>{};
 @override Widget build(BuildContext context){final existing=widget.state.watchlists.firstWhere((w)=>w.id==target).fundIds;final items=widget.state.allFunds.where((f)=>'${f.symbol} ${f.companyName} ${f.category}'.toLowerCase().contains(query)).toList();return Scaffold(appBar:AppBar(title:const Text('Add instruments')),body:Column(children:[Padding(padding:const EdgeInsets.all(16),child:Column(children:[DropdownButton<String>(isExpanded:true,value:target,items:widget.state.watchlists.map((w)=>DropdownMenuItem(value:w.id,child:Text(w.name))).toList(),onChanged:(v){if(v!=null)setState((){target=v;chosen.clear();});}),TextField(decoration:const InputDecoration(hintText:'Search symbol or company',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>query=v.trim().toLowerCase()))])),Expanded(child:items.isEmpty?const Center(child:Text('No instruments found')):ListView.builder(itemCount:items.length,itemBuilder:(context,i){final f=items[i];final added=existing.contains(f.id);return CheckboxListTile(title:Text(f.symbol),subtitle:Text('${f.companyName} • ${f.exchange}'),value:added||chosen.contains(f.id),onChanged:added?null:(v)=>setState((){if(v==true){chosen.add(f.id);}else{chosen.remove(f.id);}}));})),SafeArea(child:Padding(padding:const EdgeInsets.all(16),child:FilledButton(onPressed:chosen.isEmpty?null:()=>Navigator.pop(context,(target,chosen.toList())),child:Text('Add ${chosen.length} instruments'))))]));}
}
class _Sparkline extends CustomPainter {
 const _Sparkline(this.values,this.color);final List<double> values;final Color color;
 @override void paint(Canvas canvas,Size size){if(values.length<2)return;final min=values.reduce((a,b)=>a<b?a:b),max=values.reduce((a,b)=>a>b?a:b);final span=max-min;final path=Path();for(var i=0;i<values.length;i++){final x=i*size.width/(values.length-1);final y=span==0?size.height/2:size.height-2-(values[i]-min)/span*(size.height-4);if(i==0){path.moveTo(x,y);}else{path.lineTo(x,y);}}canvas.drawPath(path,Paint()..color=color..strokeWidth=1.5..style=PaintingStyle.stroke);}
 @override bool shouldRepaint(covariant _Sparkline oldDelegate)=>true;
}
