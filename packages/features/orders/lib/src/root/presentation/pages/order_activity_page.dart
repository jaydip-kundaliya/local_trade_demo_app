import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get_it/get_it.dart';
import 'package:navigation_contract/navigation_contract.dart';

class OrderActivityPage extends StatelessWidget {
  const OrderActivityPage({required this.navigator, super.key});
  final AppNavigator navigator;
  @override Widget build(BuildContext context) {

    final store = GetIt.instance<OrderStore>();
    return Scaffold(body: SafeArea(child: Padding(padding: AppSpacing.screenPadding, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AppSectionHeader(title: 'Orders', level: AppSectionHeaderLevel.page, trailing: IconButton(tooltip: 'New order', icon: const Icon(Icons.add), onPressed: () async {
        final result = await navigator.openSearch();
        if (result is SearchInstrumentResult) await navigator.openOrders(fundId: result.fundId, exchange: result.exchange);
      })),
      const SizedBox(height: AppSpacing.md),
      const Text('Local order activity • Full Order Book coming in its own module'),
      const SizedBox(height: AppSpacing.md),
      Expanded(child: StreamBuilder<OrderBookChange>(stream: store.changes, builder: (context, snapshot) {
        final orders = store.current.reversed.toList();
        if (orders.isEmpty) return const Center(child: Text('No orders yet. Tap + to place an order.'));
        return ListView.separated(itemCount: orders.length, separatorBuilder: (_, _) => const AppDivider(), itemBuilder: (context, i) {
          final order = orders[i];
          return ListTile(contentPadding: EdgeInsets.zero, title: Text(order.symbol), subtitle: Text('${order.side.toUpperCase()} • ${order.status}'), trailing: Row(mainAxisSize: MainAxisSize.min, children: [SensitiveValueText('${order.filledQuantity}/${order.quantity}', type: SensitiveValueType.quantity), if (OrderCashLedger.isActive(order.status)) IconButton(tooltip: 'Cancel pending order', icon: const Icon(Icons.close), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Cancel order?'), content: const Text('Any completed fills will remain.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel order'))])); if (ok == true) { try { await store.cancel(order.id); } catch (_) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to cancel order.'))); } } })]));
        });
      })),
    ]))));
  }
}
