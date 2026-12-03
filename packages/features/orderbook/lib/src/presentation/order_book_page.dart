import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:navigation_contract/navigation_contract.dart';
import '../data/order_book_repository.dart';
import 'order_book_cubit.dart';
import 'order_book_format.dart';
import 'financial_audit_sheet.dart';
import 'order_public_quote.dart';

class OrderBookPage extends StatelessWidget {
  const OrderBookPage({required this.navigator, super.key});
  final AppNavigator navigator;
  @override Widget build(BuildContext context) => BlocProvider(
    create: (_) => GetIt.instance<OrderBookCubit>()..load(),
    child: _OrderBookContent(navigator: navigator),
  );
}

class _OrderBookContent extends StatefulWidget {
  const _OrderBookContent({required this.navigator});
  final AppNavigator navigator;
  @override State<_OrderBookContent> createState() => _OrderBookContentState();
}
class _OrderBookContentState extends State<_OrderBookContent> {
  int _tab = 0;
  String _query = '', _status = 'All', _side = 'All', _segment = 'All', _date = 'All';
  bool _matches(OrderDto o) {
    final q = _query.trim().toLowerCase();
    final now = DateTime.now();
    final dates = _tab == 2 ? o.executionFills.map((f) => f.executedAt) : [o.createdAt];
    return '${o.symbol} ${o.companyName} ${o.id}'.toLowerCase().contains(q) &&
      (_status == 'All' || o.status == _status) && (_side == 'All' || o.side == _side) &&
      (_segment == 'All' || o.instrumentType.toLowerCase() == _segment) && dates.any((d) => _dateMatches(d, now));
  }
  bool _dateMatches(DateTime d, DateTime now) {
    final local = d.toLocal();
    return _date == 'All' || (_date == 'Today' ? DateUtils.isSameDay(local,now) : !local.isBefore(DateTime(now.year,now.month,now.day).subtract(const Duration(days:6))));
  }
  Future<void> _newOrder([OrderDto? o]) async {
    if (o != null) {
      await widget.navigator.openOrders(fundId:o.fundId, exchange:TradeExchange.parse(o.exchange),side:o.side=='buy'?TradeSide.buy:TradeSide.sell, previousOrder:o);
      return;
    }
    final result = await widget.navigator.openSearch();
    if (result is SearchInstrumentResult) await widget.navigator.openOrders(fundId:result.fundId,exchange:result.exchange);
  }
  Future<void> _cancel(Set<String> ids) async {
    final cubit = context.read<OrderBookCubit>();
    final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Cancel ${ids.length} order(s)?'),content:const Text('Unfilled reservations will be released. Completed fills are retained.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep orders')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm cancellation'))]));
    if (ok==true && mounted) await cubit.run(() async { await cubit.repository.cancel(ids); });
  }
  Widget _filter(String label,String value,List<String> values,ValueChanged<String> change,{String Function(String)? format}) => DropdownButtonFormField<String>(
    key:ValueKey('$label:$value'), value:value, isExpanded:true, decoration:InputDecoration(labelText:label),
    items:values.map((v)=>DropdownMenuItem(value:v,child:Text(format?.call(v)??v))).toList(),onChanged:(v){if(v!=null)change(v);});
  Future<void> _filters() async {
    var status=_status, side=_side, segment=_segment, date=_date;
    final apply=await showModalBottomSheet<bool>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:SingleChildScrollView(child:StatefulBuilder(builder:(context,update)=>Column(mainAxisSize:MainAxisSize.min,children:[
      AppSectionHeader(title:'Order filters',trailing:IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close,size:20))),
      const SizedBox(height:12),_filter('Status',status,['All','open','pending','triggerPending','partiallyFilled','executed','cancelled','rejected'],(v)=>update(()=>status=v),format:orderStatus),
      const SizedBox(height:12),_filter('Side',side,['All','buy','sell'],(v)=>update(()=>side=v)),
      const SizedBox(height:12),_filter('Segment',segment,['All','equity','future','option'],(v)=>update(()=>segment=v)),
      const SizedBox(height:12),_filter('Date',date,['All','Today','Last 7 days'],(v)=>update(()=>date=v)),
      const SizedBox(height:16),Row(children:[Expanded(child:OutlinedButton(onPressed:()=>update((){status=side=segment=date='All';}),child:const Text('Reset'))),const SizedBox(width:8),Expanded(child:FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Apply')))])
    ]))))));
    if(apply==true && mounted)setState((){_status=status;_side=side;_segment=segment;_date=date;});
  }
  Future<void> _details(OrderDto order) async {
    final cubit=context.read<OrderBookCubit>();
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(ctx)=>BlocProvider.value(value:cubit,child:FractionallySizedBox(heightFactor:.86,child:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:BlocBuilder<OrderBookCubit,OrderBookState>(builder:(context,state){
      final o=state.orders.where((e)=>e.id==order.id).firstOrNull??order;
      return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        AppSectionHeader(title:o.symbol,subtitle:'${o.companyName} · ${o.exchange}',level:AppSectionHeaderLevel.page,trailing:IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close,size:20))),
        const SizedBox(height:12),Expanded(child:ListView(padding:EdgeInsets.zero,children:[
          AppCard(child:Column(children:[_line('Status',orderStatus(o.status)),_line('Side',o.side.toUpperCase()),_line('Order ID',o.id),_line('Exchange order ID',o.exchangeOrderId??'—'),_line('Segment',o.instrumentType),_line('Product',o.productType),_line('Inventory scope',o.productScoped?'Product-specific':'Legacy pooled'),_line('Type',orderType(o.orderType)),_line('Validity',o.validity),_line('Quantity','${o.quantity}',sensitive:true),_line('Filled','${o.filledQuantity}',sensitive:true),_line('Pending','${o.pendingQuantity}',sensitive:true),_line('Average price',cash(o.averagePrice)),_line('Limit price',cash(o.limitPrice)),_line('Trigger price',cash(o.triggerPrice)),_line('Order quote at submission',cash(o.ltp)),OrderPublicQuote(order:o,repository:cubit.repository),_line('Executed value',cash(o.executionValuePaise/100),sensitive:true),_line('Created',timeLabel(o.createdAt)),_line('Updated',timeLabel(o.updatedAt)),if(o.rejectionReason!=null)_line('Rejection',o.rejectionReason!)])),
          const SizedBox(height:16),const AppSectionHeader(title:'Trading charges'),const SizedBox(height:8),
          AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            _line('Original accepted-order estimate',cash(o.submittedFeeEstimatePaise == null ? null : o.submittedFeeEstimatePaise! / 100),sensitive:true),
            _line('Actual charges so far',cash(o.actualChargesPaise / 100),sensitive:true),
            if(o.finalFeeDifferencePaise != null)
              _line('Actual minus original estimate',cash(o.finalFeeDifferencePaise! / 100),sensitive:true),
            if(o.submittedFeeEstimatePaise == null)
              const Text('Original estimate unavailable for this historical order.')
            else if(OrderStore.isActive(o.status))
              const Text('Actual charges may change as remaining quantities execute.')
            else
              const Text('The original estimate covers the submitted quantity and price. Amendments, partial fills, cancellation and execution prices may change actual charges.'),
          ])),
          const SizedBox(height:16),const AppSectionHeader(title:'Order timeline'),const SizedBox(height:8),
          ..._timeline(o).map((e)=>ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.history,size:18),title:Text(e.$1),subtitle:Text(timeLabel(e.$2)))),
          if(o.history.isEmpty)const Text('Earlier events were not recorded; timeline is reconstructed from stored order and fills.'),
        ])),
        const SizedBox(height:8),Wrap(spacing:8,runSpacing:8,children:[
          if(OrderStore.isActive(o.status))OutlinedButton(onPressed:state.busy||state.pending!=null?null:(){Navigator.pop(ctx);_cancel({o.id});},child:const Text('Cancel order')),
          if(!PrivacyModeScope.of(context)&&OrderBookRepository.canAmend(o))FilledButton(onPressed:state.busy||state.pending!=null?null:(){Navigator.pop(ctx);_amend(o);},child:const Text('Modify')),
          if(!PrivacyModeScope.of(context)&&!OrderStore.isActive(o.status))FilledButton(onPressed:(){Navigator.pop(ctx);_newOrder(o);},child:const Text('Reorder')),
        ])
      ]);
    }))))));
  }
  List<(String,DateTime)> _timeline(OrderDto o) {
    final entries=<(String,DateTime)>[if(o.history.isEmpty)('Submitted',o.createdAt),...o.history.map((e)=>(orderStatus(e.label),e.at)),...o.executionFills.map((f)=>('Trade executed',f.executedAt)),if(o.history.isEmpty)(orderStatus(o.status),o.updatedAt)];
    entries.sort((a,b)=>a.$2.compareTo(b.$2));return entries;
  }
  Widget _line(String label,String value,{bool sensitive=false})=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Expanded(child:Text(label,style:context.appTextStyles.bodySecondary)),Expanded(child:sensitive?SensitiveValueText(value,textAlign:TextAlign.end):Text(value,textAlign:TextAlign.end))]));
  Future<void> _amend(OrderDto order) async {
    final cubit=context.read<OrderBookCubit>();
    final q=TextEditingController(text:'${order.quantity}'), l=TextEditingController(text:order.limitPrice?.toString()??''), t=TextEditingController(text:order.triggerPrice?.toString()??'');
    final needsLimit=order.orderType=='limit'||order.orderType=='stopLoss';final needsTrigger=order.status=='triggerPending';
    try {
      final ok=await showModalBottomSheet<bool>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(child:Padding(padding:EdgeInsets.fromLTRB(16,16,16,16+MediaQuery.of(ctx).viewInsets.bottom),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        AppSectionHeader(title:'Modify ${order.symbol}',trailing:IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close,size:20))),
        const SizedBox(height:8),const Text('Completed fills are immutable. Enter the new total order quantity.'),const SizedBox(height:12),
        TextField(controller:q,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Total quantity')),
        if(needsLimit)...[const SizedBox(height:12),TextField(controller:l,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Limit price'))],
        if(needsTrigger)...[const SizedBox(height:12),TextField(controller:t,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Trigger price'))],
        const SizedBox(height:16),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save changes'))
      ])))));
      if(ok==true && mounted)await cubit.run(()=>cubit.repository.amend(order,quantity:int.tryParse(q.text)??0,limit:double.tryParse(l.text),trigger:double.tryParse(t.text)));
    } finally {q.dispose();l.dispose();t.dispose();}
  }
  Future<void> _dismissModification() async {
    final cubit = context.read<OrderBookCubit>();
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Dismiss saved modification?'),
      content: const Text('This clears the unfinished request only. It will not undo a committed amendment or cancellation.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep request')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dismiss'))],
    ));
    if (confirmed == true && mounted) await cubit.run(cubit.repository.dismissPendingModification);
  }

  Widget _pendingModification(OrderBookState state) {
    final request = state.pending!;
    final cubit = context.read<OrderBookCubit>();
    final amendment = request.kind == 'amend';
    final masked = PrivacyModeScope.of(context);
    final retryDisabled = state.busy || (amendment && masked && !state.pendingCommitted);
    return AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(state.pendingCommitted ? 'Committed order modification' : 'Unfinished order modification',
        style: context.appTextStyles.cardTitle),
      const SizedBox(height: 4),
      Text(amendment ? 'Amend ${request.expected!.symbol}' : 'Cancel ${request.orderIds.length} order(s)'),
      if (amendment) ...[
        _line('Order ID', request.orderIds.single),
        _line('New total quantity', '${request.quantity}', sensitive: true),
        if (request.limit != null) _line('New limit', cash(request.limit), sensitive: true),
        if (request.trigger != null) _line('New trigger', cash(request.trigger), sensitive: true),
      ] else ...[
        Text(request.orderIds.take(3).join(', '), style: context.appTextStyles.bodySecondary),
        if (request.orderIds.length > 3) Text('And ${request.orderIds.length - 3} more orders'),
      ],
      Text(state.pendingCommitted ? 'The original request was committed. Acknowledging it will not execute it again.' :
        'Retry the original request only. Changed orders cannot be amended using an outdated request. Dismissing will not undo any committed changes.',
        style: context.appTextStyles.bodySecondary),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        FilledButton(onPressed: retryDisabled ? null : () => cubit.run(cubit.repository.retryPendingModification),
          child: Text(state.pendingCommitted ? 'Acknowledge' : 'Retry original request')),
        TextButton(onPressed: state.busy ? null : _dismissModification, child: const Text('Dismiss request')),
      ]),
    ]));
  }

  Future<void> _export(List<OrderDto> orders) async {
    if(PrivacyModeScope.of(context))return;
    final data = _tab==2 ? orders.map((o)=>o.copyWith(fills:o.executionFills.where((f)=>_dateMatches(f.executedAt,DateTime.now())).toList())).where((o)=>o.fills.isNotEmpty).toList() : orders;
    try {
      final csv=ordersCsv(data,trades:_tab==2);
      final dir=await getApplicationDocumentsDirectory();
      if(!mounted || PrivacyModeScope.of(context))return;
      final file=File('${dir.path}/trade_${_tab==2?'fills':'orders'}_${DateTime.now().millisecondsSinceEpoch}.csv');
      await file.writeAsString(csv);
      await Clipboard.setData(ClipboardData(text:csv));
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('CSV saved to app documents and copied: ${file.uri.pathSegments.last}')));
    } catch(e) { if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Unable to export CSV.'))); }
  }
  @override Widget build(BuildContext context)=>Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    AppSectionHeader(title:'Orders',level:AppSectionHeaderLevel.page,trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(tooltip:'Financial audit',onPressed:PrivacyModeScope.of(context)?null:()=>showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(_)=>const FinancialAuditSheet()),icon:const Icon(Icons.history,size:20)),IconButton(tooltip:'Filters',onPressed:_filters,icon:const Icon(Icons.tune,size:20)),IconButton(tooltip:'New order',onPressed:()=>_newOrder(),icon:const Icon(Icons.add,size:20))])),
    const SizedBox(height:AppSpacing.md),TextField(onChanged:(v)=>setState(()=>_query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Symbol, company or order ID')),
    const SizedBox(height:AppSpacing.md),Expanded(child:BlocListener<OrderBookCubit,OrderBookState>(listenWhen:(a,b)=>b.error!=null&&a.error!=b.error,listener:(context,state)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(state.error!))),child:BlocBuilder<OrderBookCubit,OrderBookState>(builder:(context,state){
      final all=state.orders; final active=all.where((o)=>OrderStore.isActive(o.status)).length;
      final rows=all.where((o)=>_matches(o)&&(_tab==0?OrderStore.isActive(o.status):_tab==1?!OrderStore.isActive(o.status):o.executionFills.isNotEmpty)).toList()..sort((a,b)=>b.createdAt.compareTo(a.createdAt));
      final trades=<(OrderDto,OrderFill)>[for(final o in rows)for(final f in o.executionFills)if(_dateMatches(f.executedAt,DateTime.now()))(o,f)]..sort((a,b)=>b.$2.executedAt.compareTo(a.$2.executedAt));
      return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(state.pending!=null) ...[
          ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .38),
            child: SingleChildScrollView(child: _pendingModification(state))),
          const SizedBox(height:8),
        ],
        Wrap(spacing:6,children:[for(final (i,label) in [(0,'Open ($active)'),(1,'Closed (${all.length-active})'),(2,'Trades (${all.fold<int>(0,(sum,o)=>sum+o.executionFills.length)})')])ChoiceChip(label:Text(label),selected:_tab==i,onSelected:(_)=>setState(()=>_tab=i))]),
        Row(children:[Expanded(child:Text('${_tab==2?trades.length:rows.length} results',style:context.appTextStyles.bodySecondary)),if(_tab==0&&rows.isNotEmpty)TextButton(onPressed:state.busy||state.pending!=null?null:()=>_cancel(rows.map((o)=>o.id).toSet()),child:const Text('Cancel visible')),IconButton(tooltip:'Copy CSV',onPressed:PrivacyModeScope.of(context)?null:()=>_export(rows),icon:const Icon(Icons.file_download_outlined,size:20))]),
        if(state.busy)const LinearProgressIndicator(),
        Expanded(child:state.loading?const Center(child:CircularProgressIndicator()):state.error!=null&&all.isEmpty?Center(child:TextButton(onPressed:context.read<OrderBookCubit>().load,child:const Text('Unable to load orders. Retry'))):(_tab==2?trades.isEmpty:rows.isEmpty)?const Center(child:Text('No matching orders or trades.')):ListView.separated(padding:EdgeInsets.zero,itemCount:_tab==2?trades.length:rows.length,separatorBuilder:(_,_)=>const SizedBox(height:8),itemBuilder:(context,index){
          final o=_tab==2?trades[index].$1:rows[index];final f=_tab==2?trades[index].$2:null;
          return AppCard(onTap:()=>_details(o),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Expanded(child:Text(o.symbol,style:context.appTextStyles.cardTitle)),Text(o.side.toUpperCase(),style:TextStyle(color:o.side=='buy'?Colors.green:context.colorScheme.error)),const SizedBox(width:8),Text(f==null?orderStatus(o.status):'Trade')]),Text('${o.exchange} · ${o.instrumentType} · ${orderType(o.orderType)} · ${o.productType}',style:context.appTextStyles.bodySecondary),const SizedBox(height:8),Row(children:[Expanded(child:SensitiveValueText(f==null?'${o.filledQuantity}/${o.quantity} filled':'${f.quantity} executed',type:SensitiveValueType.quantity)),Text(cash(f?.price??o.averagePrice??o.limitPrice??o.triggerPrice??o.ltp))]),const SizedBox(height:4),OrderPublicQuote(order:o,repository:context.read<OrderBookCubit>().repository),Text(timeLabel(f?.executedAt??o.createdAt),style:context.appTextStyles.bodySecondary),if(o.rejectionReason!=null)Text(o.rejectionReason!,style:TextStyle(color:context.colorScheme.error))]));
        })),
      ]);
    })))
  ]))));
}
