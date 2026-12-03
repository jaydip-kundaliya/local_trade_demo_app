import 'package:material_ui/material_ui.dart';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import '../widgets/fund_bloc_scope.dart';
import '../widgets/fund_content.dart';

class FundPage extends StatelessWidget {
  const FundPage({required this.fundId, this.exchange = TradeExchange.nse, required this.navigator, super.key});
  final String fundId;
  final TradeExchange exchange;
  final AppNavigator navigator;
  @override Widget build(BuildContext context) => FundBlocScope(
    fundId: fundId, exchange: exchange,
    child: Scaffold(body: SafeArea(child: Column(children: [
      Padding(padding: AppSpacing.screenPadding, child: AppSectionHeader(title: 'Fund details', level: AppSectionHeaderLevel.page, trailing: IconButton(tooltip: 'Close', onPressed: () => navigator.pop(), icon: const Icon(Icons.close, size:20)))),
      Expanded(child: FundContent(
        onBuy: () => navigator.openOrders(fundId: fundId, exchange: exchange, side: TradeSide.buy),
        onSell: () => navigator.openOrders(fundId: fundId, exchange: exchange, side: TradeSide.sell),
        onViewRelated: () => navigator.openRelatedInstruments(fundId: fundId, exchange: exchange),
        onOpenFund: (id, ex) => navigator.openFund(fundId:id, exchange:ex, fullScreen:true),
      )),
    ]))),
  );
}
