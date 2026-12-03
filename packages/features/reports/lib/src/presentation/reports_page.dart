import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:core_ui/core_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'package:path_provider/path_provider.dart';
import '../domain/report.dart';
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
  String period='Month', segment='All', tab='Overview';
  DateTime? customStart,customEnd;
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
    return TradingReport(data.fills,data.wallet,start,period=='Custom'?customEnd??now:now,segment:segment);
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
  @override Widget build(BuildContext context)=>Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(children:[
    AppSectionHeader(title:'Reports & analytics',subtitle:'Paper trading · IST',level:AppSectionHeaderLevel.page,trailing:IconButton(onPressed:()=>widget.navigator.pop(),icon:const Icon(Icons.close,size:20))),
    const SizedBox(height:12),
    Expanded(child:BlocBuilder<ReportsCubit,ReportsState>(builder:(context,state){
      final data=state.data;
      if(data==null)return Center(child:state.loading?const CircularProgressIndicator():Column(mainAxisSize:MainAxisSize.min,children:[Text(state.error??'Reports unavailable'),TextButton(onPressed:()=>context.read<ReportsCubit>().load(),child:const Text('Retry'))]));
      final r=report(data);final private=PrivacyModeScope.of(context);
      final rows=r.rows.reversed.toList();final days=r.daily.entries.toList()..sort((a,b)=>b.key.compareTo(a.key));
      return RefreshIndicator(onRefresh:()=>context.read<ReportsCubit>().load(),child:ListView(controller:_scroll,physics:const AlwaysScrollableScrollPhysics(),children:[
        if(state.loading||state.saving)const LinearProgressIndicator(),
        if(state.error!=null)Text(state.error!),
        Wrap(spacing:6,children:[for(final p in ['Today','Week','Month','All','Custom'])ChoiceChip(label:Text(p),selected:period==p,onSelected:(_){if(p=='Custom'){custom();}else{setState(()=>period=p);}})]),
        Text('${dateLabel(r.start)} – ${dateLabel(r.end)}',style:context.appTextStyles.bodySecondary),
        DropdownButton<String>(value:segment,items:[for(final s in ['All','Equity','Futures','Options'])DropdownMenuItem(value:s,child:Text(s))],onChanged:(s)=>setState(()=>segment=s??'All')),
        Wrap(spacing:6,children:[for(final t in ['Overview','Calendar','Trades','Journal','Statements'])ChoiceChip(label:Text(t),selected:tab==t,onSelected:(_)=>setState(()=>tab=t))]),
        const SizedBox(height:8),
        if(private)const Text('Financial details, charts, journal and exports are hidden in privacy mode.')
        else if(tab=='Overview')...[
          card('Period performance',[metric('Net realised less period fees',r.net),metric('Gross realised',r.gross),metric('Brokerage',r.brokerage),metric('Demo tax',r.tax),metric('Turnover',r.turnover),metric('Buy value',r.buys),metric('Sell value',r.sells),Text('${rows.length} fills · ${r.exits.length} closing fills'),const Text('Net realised subtracts all charges booked during the period, including opening buys. Unrealised P&L is excluded.')]),
          card('Closing-fill statistics',[Text('Win rate: ${r.winRate?.toStringAsFixed(1)??'Unavailable'}${r.winRate==null?'':'%'}'),Text('${r.wins} wins · ${r.losses} losses · ${r.flat} flat'),metric('Average win',r.average(true)),metric('Average loss',r.average(false)),if(r.extreme(true)!=null)metric('Best exit · ${r.extreme(true)!.order.symbol}',r.extreme(true)!.exitNet),if(r.extreme(false)!=null)metric('Worst exit · ${r.extreme(false)!.order.symbol}',r.extreme(false)!.exitNet),const Text('Each sell fill is one observation; entry fees are allocated proportionally. Not round-trip trade statistics.')]),
          card('Capital & wallet (all segments)',[metric('Deposits in period',r.deposits),metric('Withdrawals in period',r.withdrawals),metric('Current available cash',(data.wallet.availableBalance*100).round()),metric('Current reserved cash',(data.wallet.reservedBalance*100).round()),metric('Current inventory cost',(data.wallet.utilisedBalance*100).round()),const Text('Current balances are not historical NAV or period-end balances.')]),
        ]else if(tab=='Calendar')...[
          card('Daily P&L',[if(days.isEmpty)const Text('No executions in this period'),for(final d in days)...[metric(dateLabel(d.key),d.value),LinearProgressIndicator(value:d.value.abs()/days.fold<int>(1,(m,e)=>e.value.abs()>m?e.value.abs():m),color:d.value>=0?context.appColors.positiveStrong:Theme.of(context).colorScheme.error),const SizedBox(height:8)],const Text('Trading dates with fills only; gross realised less fees booked that day.')]),
        ]else if(tab=='Trades'||tab=='Journal')...[
          if(rows.isEmpty)const Text('No executions in this period'),
          for(final f in rows)card('${f.order.symbol} · ${f.order.side.toUpperCase()}',[Text('${dateLabel(f.day)} · ${f.order.exchange} · ${f.order.id} / ${f.index+1}'),Text('${f.fill.quantity} units × ₹${f.fill.price.toStringAsFixed(2)}'),metric('Value',f.fill.valuePaise),metric('Charges',f.fill.chargesPaise),if(!f.buy)metric('Closing fill net',f.exitNet),if(tab=='Journal')...[Text(data.notes[f.id]??'No journal note'),TextButton(onPressed:state.saving||state.loading?null:()=>editNote(f,data.notes[f.id]??''),child:const Text('Edit note'))]]),
        ]else ...[
          card('Demo execution statement',[const Text('Not an official broker contract note. Fictional trades and charges only.'),Text('${rows.length} executions for selected filters'),metric('Buy turnover',r.buys),metric('Sell turnover',r.sells),metric('Brokerage',r.brokerage),metric('Demo tax',r.tax),metric('Net execution cash flow',r.sells-r.buys-r.brokerage-r.tax),TextButton(onPressed:rows.isEmpty?null:()=>export(r,data.notes,false),child:const Text('Copy CSV')),TextButton(onPressed:rows.isEmpty?null:()=>export(r,data.notes,true),child:const Text('Save CSV locally'))]),
          for(final f in rows)card('${f.order.symbol} · Fill ${f.index+1}',[Text('${f.order.id} · ${dateLabel(f.day)} · ${f.order.exchange}'),Text('${f.order.side.toUpperCase()} ${f.fill.quantity} × ₹${f.fill.price.toStringAsFixed(2)}'),metric('Execution amount',f.fill.valuePaise),metric('Brokerage',f.fill.brokeragePaise),metric('Demo tax',f.fill.taxPaise)]),
        ],
      ]));
    })),
  ]))));
}
