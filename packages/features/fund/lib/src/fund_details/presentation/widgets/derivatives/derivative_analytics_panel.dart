import 'dart:math' as math;
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import '../../../domain/entities/option_chain.dart';
import '../../../domain/entities/derivative_analytics.dart';
import '../../../domain/entities/strategy_scenarios.dart';
import '../../../domain/entities/option_observation_history.dart';
import '../../bloc/option_chain/option_chain_bloc.dart';
import '../../bloc/option_chain/option_chain_state.dart';
import '../fund_format.dart';

/// Read-only analytics; uses the same snapshots as Fund Details.
class DerivativeAnalyticsPanel extends StatefulWidget {
  const DerivativeAnalyticsPanel({super.key,required this.onOpenFund});
  final void Function(String,TradeExchange) onOpenFund;
  @override
  State<DerivativeAnalyticsPanel> createState()=>_DerivativeAnalyticsPanelState();
}
class _DerivativeAnalyticsPanelState extends State<DerivativeAnalyticsPanel>{
  bool _greeks=false;
  bool _interest=true;
  bool _distribution=true;
  int _range=5;
  final _history=<String,List<OptionObservation>>{};
  final _requested=<String,DateTime>{};
  bool _recording=false;
  Future<void> _observe(List<OptionContract> contracts,LivePriceStreamManager manager,double? spot,DateTime now) async {
    if(_recording||!mounted)return;
    _recording=true;
    bool changed=false;
    try {
      if(!GetIt.I.isRegistered<KeyValueStorage>())return;
      final history=OptionObservationHistory(GetIt.I<KeyValueStorage>());
      for(final c in contracts){
        if(!mounted)break;
        final last=_requested[c.marketKey];
        if(last!=null&&now.difference(last)<const Duration(minutes:1))continue;
        _requested[c.marketKey]=now;
        final snap=manager.marketSnapshotFor(c.marketKey);
        try {
          final rows=snap==null?await history.read(c.marketKey):await history.record(c.marketKey,OptionObservation(snap.timestamp,snap.openInterest,spot==null?null:impliedVolatility(spot:spot,strike:c.strike,premium:snap.ltp,years:DerivativeAnalytics.years(c.expiry,snap.timestamp),side:c.side)));
          _history[c.marketKey]=rows;changed=true;
        } catch (_) { /* unavailable history must not block quotes */ }
      }
    } finally { _recording=false;if(mounted&&changed)setState((){}); }
  }
  String _signed(num? v)=>v==null?'—': '${v>0?'+':''}${v.toStringAsFixed(0)}';
  String _number(num? v,[int digits=2])=>v==null?'—':v.toStringAsFixed(digits);
  @override
  Widget build(BuildContext context)=>BlocBuilder<OptionChainBloc,OptionChainState>(builder:(context,state){
    final now=DateTime.now();
    final expiry=state.selectedExpiry;
    if(expiry==null||state.contracts.isEmpty)return const SizedBox.shrink();
    final manager=GetIt.I<LivePriceStreamManager>();
    final active=state.contracts.where((c)=>!DemoMarketRules.contractExpired(c.expiry,now)).toList();
    if(active.isEmpty)return const Text('Contract expired. Analytics unavailable.');
    final spot=state.underlyingLtp;
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_observe(active,manager,spot,now);});
    final private=PrivacyModeScope.of(context);
    final observations=[for(final c in active)(contract:c,oi:manager.marketSnapshotFor(c.marketKey)?.openInterest??c.openInterest)];
    final complete=observations.every((r)=>r.oi!=null&&r.oi!>=0);
    final calls=observations.where((r)=>r.contract.side==OptionSide.call).fold<int>(0,(s,r)=>s+(r.oi??0));
    final puts=observations.where((r)=>r.contract.side==OptionSide.put).fold<int>(0,(s,r)=>s+(r.oi??0));
    final pcr=complete&&calls>0&&active.any((c)=>c.side==OptionSide.put)&&active.any((c)=>c.side==OptionSide.call)?puts/calls:null;
    final pain=active.any((c)=>c.side==OptionSide.put)&&active.any((c)=>c.side==OptionSide.call)?DerivativeAnalytics.maxPain(observations):null;
    final remaining=DerivativeAnalytics.expiryInstant(expiry).difference(now.toUtc());
    final strikes=active.map((c)=>c.strikeMinor).toSet().toList()..sort();
    if(_range>0&&state.atmStrikeMinor!=null)strikes.sort((a,b)=>(a-state.atmStrikeMinor!).abs().compareTo((b-state.atmStrikeMinor!).abs()));
    final selected=(_range==0?strikes:strikes.take(_range).toList())..sort();
    String mask(String value)=>private?'••••':value;
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const SizedBox(height:12),Text('F&O ANALYTICS',style:context.appTextStyles.sectionTitle),
      const SizedBox(height:8),
      Wrap(spacing:16,runSpacing:8,children:[Text('Expiry ${remaining.inDays}d ${remaining.inHours%24}h ${remaining.inMinutes%60}m'),Text('OI PCR ${mask(_number(pcr))}'),Text('Max pain ${mask(FundFormat.money(pain==null?null:pain/100))}')]),
      const SizedBox(height:6),Text('Listed contracts only · ΔOI versus last observed sample of the preceding trading session; missing sessions show —. IV inferred from displayed quote; invalid prices show —. Greeks: European model, 6% rate, no dividends. ${state.liveUnavailable?'Live stream unavailable; cached data.':'Simulated quotes and OI.'}',style:context.appTextStyles.financialCaption),
      Wrap(spacing:8,children:[FilterChip(label:const Text('OI / IV'),selected:_interest,onSelected:(v)=>setState(()=>_interest=v)),FilterChip(label:const Text('Greeks'),selected:_greeks,onSelected:(v)=>setState(()=>_greeks=v)),DropdownButton<int>(value:_range,items:const [DropdownMenuItem(value:5,child:Text('5 strikes')),DropdownMenuItem(value:10,child:Text('10 strikes')),DropdownMenuItem(value:0,child:Text('All strikes'))],onChanged:(v){if(v!=null)setState(()=>_range=v);})]),
      FilterChip(label:const Text('OI distribution'),selected:_distribution,onSelected:(v)=>setState(()=>_distribution=v)),
      if(_distribution&&!private) _OiDistribution(strikes:selected, observations:observations, atm:state.atmStrikeMinor, changes:{for(final r in observations)r.contract.marketKey:_oiChange(r.contract,_currentOi(manager,r.contract,now),now)}),
      if(_interest||_greeks) SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(columns:[const DataColumn(label:Text('Contract')),if(_interest)...const [DataColumn(label:Text('OI')),DataColumn(label:Text('ΔOI')),DataColumn(label:Text('IV %'))],if(_greeks)...const [DataColumn(label:Text('Delta')),DataColumn(label:Text('Gamma')),DataColumn(label:Text('Theta/day')),DataColumn(label:Text('Vega/1%')),DataColumn(label:Text('Rho/1%')),DataColumn(label:Text('Model price'))]],rows:[
        for(final c in active.where((c)=>selected.contains(c.strikeMinor))) _row(context,c,spot,manager,now,mask),
      ])),
      const SizedBox(height:8),AppButton(label:'Strategy builder',onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>_StrategyPage(contracts:active, premiums:{for(final c in active)c.marketKey:state.livePrices[c.marketKey]?.ltpMinor??manager.latestFor(c.marketKey)?.ltpMinor??c.ltpMinor},spotMinor:state.underlyingLtpMinor,private:private)))),
    ]);
  });
  int? _currentOi(LivePriceStreamManager manager,OptionContract c,DateTime now){
    final snap=manager.marketSnapshotFor(c.marketKey);
    return snap!=null&&DemoMarketRules.sessionDate(snap.timestamp)==DemoMarketRules.sessionDate(now)?snap.openInterest:null;
  }
  int? _oiChange(OptionContract c,int? oi,DateTime now){
    final baseline=OptionObservationHistory.priorSession(_history[c.marketKey]??[],now)?.oi;
    return oi==null||baseline==null?null:oi-baseline;
  }
  DataRow _row(BuildContext context,OptionContract c,double? spot,LivePriceStreamManager manager,DateTime now,String Function(String) mask){
    final snap=manager.marketSnapshotFor(c.marketKey); final oi=snap?.openInterest??c.openInterest;final premium=manager.latestFor(c.marketKey)?.ltpMinor??c.ltpMinor;
    final iv=spot==null?null:impliedVolatility(spot:spot,strike:c.strike,premium:premium/100,years:DerivativeAnalytics.years(c.expiry,now),side:c.side);
    final g=spot==null||iv==null?null:DerivativeAnalytics.greeks(spot:spot,strike:c.strike,volatilityPercent:iv,years:DerivativeAnalytics.years(c.expiry,now),side:c.side);
    DataCell cell(String s)=>DataCell(Text(mask(s)));
    return DataRow(cells:[DataCell(Text('${mask(c.strike.toStringAsFixed(2))} ${c.side==OptionSide.call?'CE':'PE'}'),onTap:()=>widget.onOpenFund(c.fundId,c.exchange)),if(_interest)...[DataCell(Text(mask(_number(oi,0))),onTap:PrivacyModeScope.of(context)?null:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text('${c.symbol} observed history'),content:SizedBox(width:400,child:ListView(shrinkWrap:true,children:[const Text('Last recorded sample per session, not official close.'),if((_history[c.marketKey]??[]).isEmpty)const Text('No recorded sessions'),for(final r in (_history[c.marketKey]??[]).reversed)ListTile(title:Text(r.day),subtitle:Text('OI ${_number(r.oi,0)} · IV ${_number(r.iv)}%'))])),actions:[TextButton(onPressed:()=>Navigator.of(ctx).pop(),child:const Text('Close'))]))),cell(_signed(_oiChange(c,snap!=null&&DemoMarketRules.sessionDate(snap.timestamp)==DemoMarketRules.sessionDate(now)?snap.openInterest:null,now))),cell(_number(iv))],if(_greeks)...[cell(_number(g?.delta,4)),cell(_number(g?.gamma,6)),cell(_number(g?.theta)),cell(_number(g?.vega)),cell(_number(g?.rho)),cell(_number(g?.theoretical))]]);
  }
}

class _StrategyPage extends StatefulWidget {
  const _StrategyPage({required this.contracts,required this.premiums,required this.spotMinor,required this.private});
  final List<OptionContract> contracts;final Map<String,int> premiums;final int? spotMinor;final bool private;
  @override
  State<_StrategyPage> createState()=>_StrategyPageState();
}
class _StrategyPageState extends State<_StrategyPage>{
  final List<StrategyLeg> _legs=[];
  OptionContract? _selected;
  bool _buy=true;
  int _lots=1;
  double _scenario=0;
  double _days=0,_ivShift=0;
  StrategyPreset? _preset;
  @override void initState(){super.initState();_selected=widget.contracts.firstOrNull;_scenario=(widget.spotMinor??_selected?.strikeMinor??100)/100;}
  String money(num? minor)=>widget.private?'••••':minor==null?'Unlimited':FundFormat.money(minor/100);
  @override Widget build(BuildContext context){
    final payoff=_legs.isEmpty?null:StrategyPayoff(_legs);
    final upper=math.max(1.0, math.max((widget.spotMinor??0)/100,widget.contracts.map((c)=>c.strike).reduce(math.max))*1.5);
    final center=widget.spotMinor==null?null:widget.spotMinor!/100;
    final model=payoff==null||center==null?null:evaluateStrategy(payoff,originalSpot:center,scenarioSpot:_scenario,now:DateTime.now(),daysForward:_days,ivShift:_ivShift);
    final expired=widget.contracts.any((c)=>DemoMarketRules.contractExpired(c.expiry,DateTime.now()));
    return Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(children:[
      AppSectionHeader(title:'Strategy builder',subtitle:'Hypothetical expiry payoff',level:AppSectionHeaderLevel.page,trailing:IconButton(icon:const Icon(Icons.close,size:20),onPressed:()=>Navigator.of(context).pop())),
      Expanded(child:ListView(children:[
        Text('Premiums captured on entry · same expiry only · gross payoff excludes charges; separate entry fee estimate. Short legs are analytical only, not supported by current execution engine.',style:context.appTextStyles.bodySecondary),
        const SizedBox(height:12),
        DropdownButton<StrategyPreset>(isExpanded:true,value:_preset,hint:const Text('Choose strategy preset'),items:[for(final p in StrategyPreset.values)DropdownMenuItem(value:p,child:Text(p.name))],onChanged:expired?null:(p){if(p==null)return;final legs=buildStrategyPreset(p,widget.contracts,widget.premiums,widget.spotMinor??0);if(legs==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Required listed strikes or valid premiums unavailable.')));return;}setState((){_preset=p;_legs..clear()..addAll(legs);});}),
        DropdownButton<OptionContract>(isExpanded:true,value:_selected,items:[for(final c in widget.contracts)DropdownMenuItem(value:c,child:Text(c.symbol,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>_selected=v)),
        Row(children:[Expanded(child:DropdownButton<bool>(value:_buy,items:const [DropdownMenuItem(value:true,child:Text('Buy')),DropdownMenuItem(value:false,child:Text('Sell (analysis only)'))],onChanged:(v){if(v!=null)setState(()=>_buy=v); })),IconButton(onPressed:_lots>1?()=>setState(()=>_lots--):null,icon:const Icon(Icons.remove)),Text('$_lots lots'),IconButton(onPressed:_lots<100?()=>setState(()=>_lots++):null,icon:const Icon(Icons.add))]),
        if(_selected!=null) Text('Premium ${money(widget.premiums[_selected!.marketKey])} / unit · ${_selected!.lotSize} units per lot'),
        AppButton(label:'Add leg',onPressed:_legs.length>=8||_selected==null||expired?null:(){final c=_selected!;setState(()=>_legs.add(StrategyLeg(contract:c,buy:_buy,lots:_lots,premiumMinor:widget.premiums[c.marketKey]??c.ltpMinor)));}),
        for(var i=0;i<_legs.length;i++) ListTile(title:Text('${_legs[i].buy?'BUY':'SELL'} ${_legs[i].contract.symbol}'),subtitle:Text('${_legs[i].quantity} units · ${money(_legs[i].premiumMinor)} per unit'),trailing:IconButton(icon:const Icon(Icons.close),onPressed:()=>setState(()=>_legs.removeAt(i)))),
        if(payoff!=null)...[
          const AppDivider(),Text('EXPIRY PAYOFF',style:context.appTextStyles.sectionTitle),
          Text('Net premium debit (+) / credit (−): ${money(payoff.netDebitMinor)}'),
          Text('Maximum profit: ${money(payoff.maxProfitMinor)}'),Text('Maximum loss: ${money(payoff.maxLossMinor)}'),
          Text('Break-even: ${payoff.breakevensMinor.isEmpty?'None':payoff.breakevensMinor.map(money).join(', ')}${payoff.hasZeroInterval?' · zero-payoff interval exists':''}'),
          Text('Full-cash premium requirement: ${payoff.fullCashRequirementMinor==null?'Unavailable for short legs':money(payoff.fullCashRequirementMinor)} (before fees)'),
          if(!widget.private)...[
            SizedBox(height:180,child:CustomPaint(painter:_PayoffPainter(payoff,upper,context.appColors.priceUp,context.appColors.priceDown,context.appColors.chartAxis),child:const SizedBox.expand())),
            Text('Expiry spot ${FundFormat.money(_scenario)}${center==null?'':' · snapshot ${FundFormat.money(center)}'}'),
            Slider(min:0,max:upper,value:_scenario.clamp(0.0,upper).toDouble(),onChanged:(v)=>setState(()=>_scenario=v)),
            Text('Hypothetical P&L: ${money(payoff.payoffMinor((_scenario*100).round()))}'),
            Text('Estimated entry charges: ${money(strategyEntryFees(payoff))}'),
            Text('Expiry P&L less entry charges: ${money(payoff.payoffMinor((_scenario*100).round())-strategyEntryFees(payoff))}'),
            const AppDivider(),const Text('Pre-expiry model scenario (not executable margin)'),
            Text('Days forward: ${_days.round()}'),Slider(min:0,max:30,divisions:30,value:_days,onChanged:(v)=>setState(()=>_days=v)),
            Text('IV shift: ${_ivShift.round()} percentage points'),Slider(min:-20,max:20,divisions:40,value:_ivShift,onChanged:(v)=>setState(()=>_ivShift=v)),
            Text('Model P&L less entry charges: ${model==null?'Unavailable':money(model.pnlMinor)}'),
            if(model!=null) Text('Aggregate Δ ${model.delta.toStringAsFixed(2)} · Γ ${model.gamma.toStringAsFixed(4)} · Θ/day ${model.theta.toStringAsFixed(2)} · Vega/1% ${model.vega.toStringAsFixed(2)} · Rho/1% ${model.rho.toStringAsFixed(2)}'),
            const Text('Short legs remain analysis only. Scenario results do not authorize orders.'),
          ],
        ],
      ])),
    ]))));
  }
}
class _PayoffPainter extends CustomPainter {
  _PayoffPainter(this.payoff,this.upper,this.up,this.down,this.axis);
  final StrategyPayoff payoff;final double upper;final Color up,down,axis;
  @override void paint(Canvas canvas,Size size){
    final samples=<int>{0,(upper*100).round(),...payoff.knots.where((k)=>k<=upper*100)}.toList()..sort();
    final values=samples.map(payoff.payoffMinor).toList();
    final low=math.min(0,values.reduce(math.min)),high=math.max(0,values.reduce(math.max));final span=math.max(1,high-low);
    final rect=Rect.fromLTWH(4,12,math.max(1.0,size.width-8),math.max(1.0,size.height-24));
    Offset pos(int i)=>Offset(rect.left+samples[i]/(upper*100)*rect.width,rect.top+(high-values[i])/span*rect.height);
    final zero=rect.top+high/span*rect.height;
    canvas.drawLine(Offset(rect.left,zero),Offset(rect.right,zero),Paint()..color=axis);
    for(var i=1;i<samples.length;i++){
      final a=pos(i-1),b=pos(i);final pen=Paint()..strokeWidth=2;
      if(values[i-1]*values[i]<0){final cross=Offset(a.dx+(b.dx-a.dx)*(-values[i-1])/(values[i]-values[i-1]),zero);canvas.drawLine(a,cross,pen..color=values[i-1]>=0?up:down);canvas.drawLine(cross,b,pen..color=values[i]>=0?up:down);}else{canvas.drawLine(a,b,pen..color=values[i-1]+values[i]>=0?up:down);}
    }
  }
  @override bool shouldRepaint(covariant _PayoffPainter old)=>true;
}

class _OiDistribution extends StatelessWidget {
  const _OiDistribution({required this.strikes,required this.observations,required this.atm,required this.changes});
  final List<int> strikes;
  final List<({OptionContract contract,int? oi})> observations;
  final int? atm;
  final Map<String,int?> changes;
  @override Widget build(BuildContext context){
    final maxOi=observations.fold<int>(1,(m,r)=>math.max(m,r.oi??0));
    int? oi(int strike,OptionSide side)=>observations.where((r)=>r.contract.strikeMinor==strike&&r.contract.side==side).firstOrNull?.oi;
    int? change(int strike,OptionSide side){final row=observations.where((r)=>r.contract.strikeMinor==strike&&r.contract.side==side).firstOrNull;return row==null?null:changes[row.contract.marketKey];}
    final maxChange=changes.values.fold<int>(1,(m,v)=>math.max(m,v?.abs()??0));
    Widget delta(int? value)=>Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(value==null?'—':'${value>0?'+':''}$value'),LinearProgressIndicator(value:(value?.abs()??0).clamp(0,maxChange)/maxChange,color:(value??0)>=0?context.appColors.priceUp:context.appColors.priceDown)]));
    Widget bar(int? value,Color color)=>Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(value==null?'—':value.toString()),LinearProgressIndicator(value:(value??0).clamp(0,maxOi)/maxOi,color:color)]));
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Call OI / Put OI · listed strikes'),for(final strike in strikes) Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[SizedBox(width:100,child:Text('${strike/100}${strike==atm?' ATM':''}')),bar(oi(strike,OptionSide.call),context.appColors.priceUp),const SizedBox(width:8),bar(oi(strike,OptionSide.put),context.appColors.priceDown)])),const SizedBox(height:8),const Text('Call ΔOI / Put ΔOI · sign and magnitude'),for(final strike in strikes) Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[SizedBox(width:100,child:Text('${strike/100}${strike==atm?' ATM':''}')),delta(change(strike,OptionSide.call)),const SizedBox(width:8),delta(change(strike,OptionSide.put))]))]);
  }
}
