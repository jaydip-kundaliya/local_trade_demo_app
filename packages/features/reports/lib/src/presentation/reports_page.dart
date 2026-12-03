import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:core_ui/core_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'package:path_provider/path_provider.dart';
import '../domain/report.dart';
import '../domain/report_history.dart';
import 'reports_cubit.dart';

class ReportsPage extends StatelessWidget {
  const ReportsPage({required this.navigator,super.key});
  final AppNavigator navigator;
  @override Widget build(BuildContext context)=>BlocProvider(create:(_)=>GetIt.I<ReportsCubit>()..load(),child:_ReportsContent(navigator:navigator));
}
class _ReportsContent extends StatefulWidget {
  const _ReportsContent({required this.navigator});
  final AppNavigator navigator;
  @override State<_ReportsContent> createState()=>_ReportsContentState();
}
class _ReportsContentState extends State<_ReportsContent> {
  String period='Month', segment='All', product='All', tab='Overview', query='';
  DateTime month = DateTime.utc(reportDay(DateTime.now()).year, reportDay(DateTime.now()).month);
  DateTime? selectedDay;
  DateTime? customStart,customEnd;
  bool oldestFirst=false;
  final ScrollController _scroll=ScrollController();
  @override void dispose(){_scroll.dispose();super.dispose();}
  Widget metric(String label,int? n)=>Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[Expanded(child:Text(label,style:context.appTextStyles.bodySecondary)),SensitiveValueText(n==null?'Unavailable':'₹${rupees(n)}',type:SensitiveValueType.currency)]));
  Widget card(String title,List<Widget> children)=>Padding(padding:const EdgeInsets.only(bottom:12),child:AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[AppSectionHeader(title:title),const SizedBox(height:8),...children])));
  Future<void> custom() async {
    final d=reportDay(DateTime.now());
    final today=DateTime(d.year,d.month,d.day);
    final r=await showDateRangePicker(context:context,firstDate:DateTime(2000),lastDate:today);
    if(r!=null&&mounted)setState((){period='Custom';customStart=DateTime.utc(r.start.year,r.start.month,r.start.day);customEnd=DateTime.utc(r.end.year,r.end.month,r.end.day);});
  }
  TradingReport report(ReportData data){
    final now=reportDay(DateTime.now());
    final start=switch(period){'Today'=>now,'Week'=>now.subtract(Duration(days:now.weekday-1)),'Month'=>DateTime.utc(now.year,now.month),'Custom'=>customStart??now,_=>DateTime.utc(2000)};
    return TradingReport(data.fills,data.wallet,start,period=='Custom'?customEnd??now:now,segment:segment,product:product);
  }
  Future<void> export(TradingReport r,Map<String,String> notes,bool file) async {
    if(PrivacyModeScope.of(context))return;
    try {
      final csv=r.csv(notes:notes);
      if(file){
        final dir=await getApplicationDocumentsDirectory();
        if(!mounted||PrivacyModeScope.of(context))return;
        final target=File('${dir.path}/demo_trades_${DateTime.now().microsecondsSinceEpoch}.csv');
        await target.writeAsString(csv,flush:true);
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Saved: ${target.path}'),action:SnackBarAction(label:'Copy path',onPressed:(){if(!PrivacyModeScope.of(context))Clipboard.setData(ClipboardData(text:target.path));})));
      }else{await Clipboard.setData(ClipboardData(text:csv));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('CSV copied')));}
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Export failed')));}
  }
  Future<void> editNote(ReportFill f,String existing) async {
    if(PrivacyModeScope.of(context))return;
    final controller=TextEditingController(text:existing);
    final cubit=context.read<ReportsCubit>();
    final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text('Journal · ${f.order.symbol}'),content:TextField(controller:controller,maxLength:1000,maxLines:5,decoration:const InputDecoration(hintText:'Reason, plan, outcome or lesson')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),TextButton(onPressed:()=>Navigator.pop(ctx,controller.text),child:const Text('Save'))]));
    controller.dispose();
    if(value!=null&&mounted&&!PrivacyModeScope.of(context))await cubit.note(f.id,value);
  }
  Map<String,int> breakdown(TradingReport r,String group) {
    final result=<String,int>{};
    for(final f in r.rows) {
      final key=group=='Segment'?f.order.instrumentType:group=='Product'?f.order.productType:f.order.symbol;
      result.update(key,(v)=>v+f.periodNet,ifAbsent:()=>f.periodNet);
    }
    return result;
  }
  List<Widget> historyRow(Map<String,Object?> h) {
    final o=ReportObservation(h);
    return [metric(dateLabel(o.day),o.equity),metric('Inventory cost',o.cost),metric('Reserved cash',o.reserved),metric('Recorded gross exposure',o.exposure),metric('Unrealised P&L before entry fees',o.unrealised),Text('Cost + holds / equity: ${o.utilisation?.toStringAsFixed(2)??"N/A"}${o.utilisation==null?"":"%"}')];
  }
  Future<void> reconcile() async {
    if(PrivacyModeScope.of(context))return;
    final ledger=context.read<ReportsCubit>().repository.ledger;
    if(ledger==null)return;
    try {
      await ledger.verifyDatabaseIntegrity();
      final a=await ledger.readFinancialAudit();
      if(!mounted||PrivacyModeScope.of(context))return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Committed ledger audit'),content:Column(mainAxisSize:MainAxisSize.min,children:[Text('Verified revision ${a.revision}'),metric('Settled cash',a.settledPaise),metric('Reserved cash',a.reservedPaise),metric('Available cash',a.availablePaise),metric('Lifetime brokerage',a.brokeragePaise),metric('Lifetime tax',a.taxPaise),const Text('Account-wide committed balances; not filtered statement totals.')]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
    }catch(_){if(mounted&&!PrivacyModeScope.of(context))ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Ledger verification failed or unavailable. Do not rely on reconciled totals.')));}
  }
  Widget calendar(ReportData data) {
    final end=DateTime.utc(month.year,month.month+1,0);
    final r=TradingReport(data.fills,data.wallet,month,end,segment:segment,product:product);
    final daily=r.daily;
    final offset=month.weekday-1;
    return card('Monthly P&L · ${dateLabel(month).substring(0,7)}',[
      Row(children:[IconButton(onPressed:()=>setState((){month=DateTime.utc(month.year,month.month-1);selectedDay=null;}),icon:const Icon(Icons.chevron_left)),const Spacer(),IconButton(onPressed:()=>setState((){month=DateTime.utc(month.year,month.month+1);selectedDay=null;}),icon:const Icon(Icons.chevron_right))]),
      metric('Month net less booked fees',r.net),
      Row(children:[for(final d in ['M','T','W','T','F','S','S'])Expanded(child:Center(child:Text(d)))]),
      for(var week=0;week<(offset+end.day+6)~/7;week++)Row(children:[for(var col=0;col<7;col++)Expanded(child:calendarCell(week*7+col-offset+1,end.day,daily))]),
      const Text('Green: gain · Red: loss · Neutral: flat · Dash: no executions. Calendar uses its own month.'),
      if(selectedDay!=null)...[Text(dateLabel(selectedDay!)),for(final f in r.rows.where((f)=>f.day==selectedDay))metric('${f.order.symbol} · ${f.order.side}',f.periodNet)],
    ]);
  }
  Widget calendarCell(int n,int max,Map<DateTime,int> daily) {
    if(n<1||n>max)return const SizedBox(height:48);
    final day=DateTime.utc(month.year,month.month,n);
    final v=daily[day];
    final color=v==null||v==0?Theme.of(context).colorScheme.surface:v>0?context.appColors.positiveStrong:Theme.of(context).colorScheme.error;
    return Semantics(button:true,label:'${dateLabel(day)}: ${v==null?"no executions":rupees(v)}',child:InkWell(onTap:()=>setState(()=>selectedDay=day),child:Container(height:48,margin:const EdgeInsets.all(2),decoration:BoxDecoration(color:color.withValues(alpha: v == null ? 0.05 : 0.18),border:selectedDay==day?Border.all(color:color):null,borderRadius:BorderRadius.circular(4)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Text('$n'),Text(v==null?'–':v>0?'+':v<0?'−':'0')]))));
  }
  @override Widget build(BuildContext context)=>Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(children:[
    AppSectionHeader(title:'Reports & analytics',subtitle:'Paper trading · IST',level:AppSectionHeaderLevel.page,trailing:IconButton(onPressed:()=>widget.navigator.pop(),icon:const Icon(Icons.close,size:20))),
    const SizedBox(height:12),
    Expanded(child:BlocBuilder<ReportsCubit,ReportsState>(builder:(context,state){
      final data=state.data;
      if(data==null)return Center(child:state.loading?const CircularProgressIndicator():Column(mainAxisSize:MainAxisSize.min,children:[Text(state.error??'Reports unavailable'),TextButton(onPressed:()=>context.read<ReportsCubit>().load(),child:const Text('Retry'))]));
      final r=report(data);final private=PrivacyModeScope.of(context);
      final rows=r.rows.reversed.where((f) => !['Trades','Journal'].contains(tab) || query.isEmpty || '${f.order.symbol} ${f.order.id} ${data.notes[f.id]??""}'.toLowerCase().contains(query.toLowerCase())).toList();
      if(oldestFirst)rows.sort((a,b)=>a.fill.executedAt.compareTo(b.fill.executedAt));
      final history=ReportHistory(data.history.where((h)=>r.includes(DateTime.parse(h['session_date'] as String))));
      final cycles=CycleMetrics(r);
      return RefreshIndicator(onRefresh:()=>context.read<ReportsCubit>().load(),child:ListView(controller:_scroll,physics:const AlwaysScrollableScrollPhysics(),children:[
        if(state.loading||state.saving)const LinearProgressIndicator(),
        if(state.error!=null)Text(state.error!),
        Wrap(spacing:6,children:[for(final p in ['Today','Week','Month','All','Custom'])ChoiceChip(label:Text(p),selected:period==p,onSelected:(_){if(p=='Custom'){custom();}else{setState(()=>period=p);}})]),
        Text('${dateLabel(r.start)} – ${dateLabel(r.end)}',style:context.appTextStyles.bodySecondary),
        DropdownButton<String>(value:segment,items:[for(final s in ['All','Equity','Futures','Options'])DropdownMenuItem(value:s,child:Text(s))],onChanged:(s)=>setState(()=>segment=s??'All')),
        DropdownButton<String>(value:product,items:[for(final s in ['All','Delivery','Intraday','Overnight'])DropdownMenuItem(value:s,child:Text(s))],onChanged:(s)=>setState(()=>product=s??'All')),
        Wrap(spacing:6,children:[for(final t in ['Overview','Calendar','Trades','Journal','Statements'])ChoiceChip(label:Text(t),selected:tab==t,onSelected:(_)=>setState(()=>tab=t))]),
        const SizedBox(height:8),
        if(private)const Text('Financial details, charts, journal and exports are hidden in privacy mode.')
        else if(tab=='Overview')...[
          card('Period performance',[metric('Net realised less period fees',r.net),metric('Gross realised',r.gross),metric('Brokerage',r.brokerage),metric('Demo tax',r.tax),metric('Turnover',r.turnover),metric('Buy value',r.buys),metric('Sell value',r.sells),Text('${rows.length} fills · ${r.exits.length} closing fills'),const Text('Net realised subtracts all charges booked during the period, including opening buys. Unrealised P&L is excluded.')]),
          card('Closing-fill statistics',[Text('Win rate: ${r.winRate?.toStringAsFixed(1)??'Unavailable'}${r.winRate==null?'':'%'}'),Text('${r.wins} wins · ${r.losses} losses · ${r.flat} flat'),metric('Average win',r.average(true)),metric('Average loss',r.average(false)),if(r.extreme(true)!=null)metric('Best exit · ${r.extreme(true)!.order.symbol}',r.extreme(true)!.exitNet),if(r.extreme(false)!=null)metric('Worst exit · ${r.extreme(false)!.order.symbol}',r.extreme(false)!.exitNet),const Text('Each sell fill is one observation; entry fees are allocated proportionally. Not round-trip trade statistics.')]),
          card('Completed round trips',[Text('${cycles.cycles.length} cycles · ${cycles.wins} wins · ${cycles.losses} losses'),Text('Win rate: ${cycles.winRate?.toStringAsFixed(1)??"N/A"}${cycles.winRate==null?"":"%"}'),Text('Profit factor: ${cycles.profitFactor?.toStringAsFixed(2)??(cycles.gains>0?"No losses":"N/A")}'),Text('Average holding hours: ${cycles.meanHours?.toStringAsFixed(1)??"N/A"}'),metric('Expectancy per cycle',cycles.expectancy),const Text('Cycles close at zero inventory; all entry and exit fees included.')]),
          for(final group in ['Segment','Product','Symbol'])card('$group realised breakdown',[for(final e in breakdown(r,group).entries)metric(e.key,e.value)]),
          card('Recorded account equity (all segments)',[if(data.history.isEmpty)const Text('No close observations recorded'),for(final h in data.history.where((h)=>r.includes(DateTime.parse(h['session_date'] as String))))...historyRow(h),Text('Observed return (no net external flows): ${history.observedReturn?.toStringAsFixed(2)??"N/A"}'),Text('Observed drawdown: ${history.drawdown?.toStringAsFixed(2)??"N/A"}'),const Text('Percentages. Recorded observations only; not exact TWR or intraday drawdown. Missing marks and resets invalidate calculations.')]),
          card('Capital & wallet (all segments)',[metric('Deposits in period',r.deposits),metric('Withdrawals in period',r.withdrawals),metric('Current available cash',(data.wallet.availableBalance*100).round()),metric('Current reserved cash',(data.wallet.reservedBalance*100).round()),metric('Current inventory cost',(data.wallet.utilisedBalance*100).round()),const Text('Current balances are not historical NAV or period-end balances.')]),
        ]else if(tab=='Calendar')...[
          calendar(data),
        ]else if(tab=='Trades'||tab=='Journal')...[
          SwitchListTile(title:const Text('Oldest executions first'),value:oldestFirst,onChanged:(v)=>setState(()=>oldestFirst=v)),
          TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(labelText:'Search symbol, reference or note')),
          if(rows.isEmpty)const Text('No matching executions'),
          for(final f in rows)card('${f.order.symbol} · ${f.order.side.toUpperCase()}',[Text('${dateLabel(f.day)} · ${f.order.exchange} · ${f.order.id} / ${f.index+1}'),Text('${f.fill.quantity} units × ₹${f.fill.price.toStringAsFixed(2)}'),metric('Value',f.fill.valuePaise),metric('Charges',f.fill.chargesPaise),if(!f.buy)metric('Closing fill net',f.exitNet),if(tab=='Journal')...[Text(data.notes[f.id]??'No journal note'),TextButton(onPressed:state.saving||state.loading?null:()=>editNote(f,data.notes[f.id]??''),child:const Text('Edit note'))]]),
        ]else ...[
          card('Ledger reconciliation',[TextButton(onPressed:state.loading?null:reconcile,child:const Text('Verify committed ledger'))]),
          card('Demo execution statement',[const Text('Not an official broker contract note. Fictional trades and charges only. Exported files and clipboard contents cannot be recalled.'),Text('${rows.length} executions for selected filters'),metric('Buy turnover',r.buys),metric('Sell turnover',r.sells),metric('Brokerage',r.brokerage),metric('Demo tax',r.tax),metric('Net execution cash flow',r.sells-r.buys-r.brokerage-r.tax),TextButton(onPressed:rows.isEmpty?null:()=>export(r,data.notes,false),child:const Text('Copy CSV')),TextButton(onPressed:rows.isEmpty?null:()=>export(r,data.notes,true),child:const Text('Save CSV locally'))]),
          for(final f in rows)card('${f.order.symbol} · Fill ${f.index+1}',[Text('${f.order.id} · ${dateLabel(f.day)} · ${f.order.exchange}'),Text('${f.order.side.toUpperCase()} ${f.fill.quantity} × ₹${f.fill.price.toStringAsFixed(2)}'),metric('Execution amount',f.fill.valuePaise),metric('Brokerage',f.fill.brokeragePaise),metric('Demo tax',f.fill.taxPaise)]),
        ],
      ]));
    })),
  ]))));
}
