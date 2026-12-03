import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'fund_bloc_scope.dart';
import 'fund_content.dart';

class FundSheet extends StatelessWidget {
  const FundSheet({required this.fundId, required this.exchange, required this.navigator, required this.onAction, super.key});
  final String fundId;
  final TradeExchange exchange;
  final AppNavigator navigator;
  final ValueChanged<String> onAction;
  @override Widget build(BuildContext context) => Align(alignment: Alignment.bottomCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth:720), child: DraggableScrollableSheet(initialChildSize:.84,minChildSize:.52,maxChildSize:1,expand:false,builder:(context,controller)=>Material(color:context.appColors.surface,clipBehavior:Clip.antiAlias,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(AppRadius.xl))),child:ScaffoldMessenger(child:Scaffold(backgroundColor:Colors.transparent,body:SafeArea(top:false,child:FundBlocScope(fundId:fundId,exchange:exchange,child:Column(children:[
    Padding(padding:AppSpacing.screenPadding,child:AppSectionHeader(title:'Fund details',level:AppSectionHeaderLevel.page,trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(tooltip:'Full screen',onPressed:()=>onAction('full'),icon:const Icon(Icons.open_in_full,size:20)),IconButton(tooltip:'Close',onPressed:()=>onAction('close'),icon:const Icon(Icons.close,size:20))]))),
    Expanded(child:FundContent(scrollController:controller,showDragHandle:true,onBuy:()=>onAction('buy'),onSell:()=>onAction('sell'),onViewRelated:()=>onAction('related'),onOpenFund:(id,ex)=>navigator.openFund(fundId:id,exchange:ex,fullScreen:true))),
  ])))))))));
}
