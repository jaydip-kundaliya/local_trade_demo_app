import 'package:core_ui/core_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'wallet_cubit.dart';
import 'wallet_repository.dart';

String money(double amount) => '${amount < 0 ? '-' : ''}₹${amount.abs().toStringAsFixed(2)}';
Widget amountText(double amount, {TextStyle? style}) => SensitiveValueText(money(amount), type: SensitiveValueType.currency, style: style);

class WalletPage extends StatelessWidget {
  const WalletPage({required this.navigator, super.key});
  final AppNavigator navigator;
  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => GetIt.instance<WalletCubit>()..load(),
    child: _WalletContent(navigator: navigator),
  );
}

class _WalletContent extends StatelessWidget {
  const _WalletContent({required this.navigator});
  final AppNavigator navigator;

  Future<void> _transfer(BuildContext context, WalletView view, bool deposit) async {
    final cubit = context.read<WalletCubit>();
    final request = await showDialog<(double,String)>(context: context, builder: (_) => _TransferDialog(view: view, deposit: deposit));
    if (request == null || !context.mounted) return;
    final id = '${deposit ? 'deposit' : 'withdrawal'}_${DateTime.now().microsecondsSinceEpoch}';
    final ok = await cubit.run(() => cubit.repository.transfer(deposit: deposit, amount: request.$1, bank: request.$2, id: id));
    if (ok && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(deposit ? 'Virtual funds added.' : 'Virtual withdrawal completed.')));
  }

  void _page(BuildContext context, String title, Widget child) {
    final cubit = context.read<WalletCubit>();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BlocProvider.value(value: cubit, child: _WalletSubpage(title: title, child: child))));
  }

  Future<void> _reset(BuildContext context) async {
    final cubit = context.read<WalletCubit>();
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Reset virtual wallet?'),
      content: const Text('This deletes all virtual deposits and withdrawals and sets funds to zero. Reset is blocked if any order history exists.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset'))],
    ));
    if (confirmed == true && context.mounted) await cubit.run(cubit.repository.reset);
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Padding(padding: AppSpacing.screenPadding, child: Column(children: [
    AppSectionHeader(title: 'Funds', subtitle: 'Paper trading · Virtual money only', level: AppSectionHeaderLevel.page,
      trailing: IconButton(tooltip: 'Close', icon: const Icon(Icons.close, size: 20), onPressed: () => navigator.pop())),
    const SizedBox(height: 12),
    Expanded(child: BlocBuilder<WalletCubit, WalletState>(builder: (context, state) {
      final view = state.view;
      if (view == null) return Center(child: state.error == null ? const CircularProgressIndicator() : Column(mainAxisSize: MainAxisSize.min, children: [Text(state.error!), TextButton(onPressed: context.read<WalletCubit>().load, child: const Text('Retry'))]));
      final b = view.balance;
      return RefreshIndicator(onRefresh: context.read<WalletCubit>().load, child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        if (state.busy) const LinearProgressIndicator(),
        if (state.error != null) Text(state.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Available funds'), const SizedBox(height: 6),
          amountText(b.availableBalance, style: Theme.of(context).textTheme.headlineMedium),
          const Text('Available for trading or withdrawal'), const SizedBox(height: 16),
          Row(children: [Expanded(child: _metric('Reserved funds', b.reservedBalance)), Expanded(child: _metric('Utilised capital', b.utilisedBalance))]),
        ])),
        const SizedBox(height: 12),
        Row(children: [Expanded(child: FilledButton(onPressed: state.busy ? null : () => _transfer(context, view, true), child: const Text('Add funds'))), const SizedBox(width: 10), Expanded(child: OutlinedButton(onPressed: state.busy || b.availableBalance <= 0 ? null : () => _transfer(context, view, false), child: const Text('Withdraw')))]),
        const SizedBox(height: 12),
        AppCard(child: Column(children: [const AppSectionHeader(title: 'Fund breakdown'), _row('Settled cash', b.settledBalance ?? b.availableBalance), _row('Available funds', b.availableBalance), _row('Order reservations', b.reservedBalance), _row('Open inventory cost', b.utilisedBalance), _row('Lifetime demo charges', view.chargesPaise/100)])),
        const SizedBox(height: 12),
        AppCard(padding: EdgeInsets.zero, child: Column(children: [
          _tile(Icons.receipt_long_outlined, 'Transaction history', () => _page(context, 'Transaction history', const _History())), const AppDivider(),
          _tile(Icons.account_balance_outlined, 'Bank accounts', () => _page(context, 'Demo bank accounts', const _Banks())), const AppDivider(),
          _tile(Icons.book_outlined, 'Cash ledger', () => _page(context, 'Cash ledger', const _History(cashOnly: true))), const AppDivider(),
          _tile(Icons.verified_outlined, 'Balance reconciliation', () => _page(context, 'Balance reconciliation', const _Reconciliation())), const AppDivider(),
          _tile(Icons.refresh, 'Reset demo wallet', state.busy ? null : () => _reset(context)),
        ])), const SizedBox(height: 12),
        const Text('No real money or bank connection. Transfers complete locally. Maximum ₹10,000 per transfer; reserved cash cannot be withdrawn.'),
      ]));
    })),
  ]))));
  Widget _metric(String label, double value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label), amountText(value)]);
  Widget _tile(IconData icon, String label, VoidCallback? tap) => ListTile(leading: Icon(icon), title: Text(label), trailing: const Icon(Icons.chevron_right), onTap: tap);
}
Widget _row(String label, double value) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [Expanded(child: Text(label)), Flexible(child: amountText(value))]));

class _WalletSubpage extends StatelessWidget {
  const _WalletSubpage({required this.title, required this.child});
  final String title;
  final Widget child;
  @override Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Padding(padding: AppSpacing.screenPadding, child: Column(children: [
    AppSectionHeader(title: title, level: AppSectionHeaderLevel.page, trailing: IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size:20))),
    const SizedBox(height: 12), Expanded(child: child),
  ]))));
}

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({required this.view, required this.deposit});
  final WalletView view;
  final bool deposit;
  @override State<_TransferDialog> createState() => _TransferDialogState();
}
class _TransferDialogState extends State<_TransferDialog> {
  final _amount = TextEditingController();
  late String bank = widget.view.banks.any((b) => b.id == widget.view.primaryBank) ? widget.view.primaryBank : widget.view.banks.first.id;
  String? error;
  @override void dispose() { _amount.dispose(); super.dispose(); }
  void submit() {
    final value = double.tryParse(_amount.text.trim());
    if (value == null || !value.isFinite || value < .01 || value > 10000 || !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(_amount.text.trim())) { setState(() => error = 'Enter ₹0.01–₹10,000 with up to two decimals.'); return; }
    if (!widget.deposit && (value * 100).round() > (widget.view.balance.availableBalance * 100).round()) { setState(() => error = 'Insufficient available funds.'); return; }
    Navigator.pop(context, (value, bank));
  }
  @override Widget build(BuildContext context) => AlertDialog(title: Text(widget.deposit ? 'Add virtual funds' : 'Withdraw virtual funds'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
    TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Amount (₹)', errorText: error)),
    const SizedBox(height: 12), DropdownButton<String>(isExpanded: true, value: bank, items: [for (final b in widget.view.banks) DropdownMenuItem(value: b.id, child: SensitiveValueText('${b.bankName} • ${b.last4}', maskedValue: b.bankName))], onChanged: (v) { if (v != null) setState(() => bank = v); }),
    const Text('Simulated transfer only. No actual bank transaction.'),
  ])), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: submit, child: const Text('Confirm'))]);
}

class _History extends StatefulWidget {
  const _History({this.cashOnly = false});
  final bool cashOnly;
  @override State<_History> createState() => _HistoryState();
}
class _HistoryState extends State<_History> {
  String type = 'All', period = 'All time', status = 'All';
  @override Widget build(BuildContext context) => BlocBuilder<WalletCubit, WalletState>(builder: (context, state) {
    final view = state.view;
    if (view == null) return const Center(child: Text('Wallet unavailable'));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final entries = view.entries.where((e) => (!widget.cashOnly || e.paise != null) && (type == 'All' || e.type == type) && (status == 'All' || (status == 'Completed' ? e.paise != null : e.type == status)) && (period == 'All time' || !e.at.toLocal().isBefore(period == 'Today' ? today : today.subtract(const Duration(days: 6))))).toList();
    return Column(children: [Wrap(spacing: 12, children: [
      DropdownButton<String>(value: type, items: [for (final v in ['All','Deposit','Withdrawal','Buy','Sell','Brokerage','Tax',if(!widget.cashOnly)'Cancelled',if(!widget.cashOnly)'Rejected']) DropdownMenuItem(value:v,child:Text(v))], onChanged:(v)=>setState(()=>type=v??'All')),
      DropdownButton<String>(value:period,items:[for(final v in ['All time','Today','Last 7 days'])DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>setState(()=>period=v??'All time')),
      if (!widget.cashOnly) DropdownButton<String>(value:status,items:[for(final v in ['All','Completed','Cancelled','Rejected'])DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>setState(()=>status=v??'All')),
    ]), Expanded(child: entries.isEmpty ? const Center(child:Text('No matching transactions')) : ListView.separated(itemCount:entries.length,separatorBuilder:(_,__)=>const AppDivider(),itemBuilder:(context,i){final e=entries[i];return ListTile(title:Text(e.type),subtitle:Text(e.at.toLocal().toString().substring(0,16)),trailing:e.paise==null?const Text('Non-cash'):amountText(e.paise!/100),onTap:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(e.type),content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[SensitiveValueText(e.id,maskedValue:'Reference hidden'),SensitiveValueText(e.detail,maskedValue:'Details hidden'),Text(e.at.toLocal().toString()),if(e.paise!=null)amountText(e.paise!/100),Text(e.paise!=null?'Completed · simulated':'Order lifecycle event; not an additional cash credit')]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))])));}))]);
  });
}
class _Banks extends StatelessWidget {
  const _Banks();
  @override Widget build(BuildContext context) => BlocBuilder<WalletCubit,WalletState>(builder:(context,state){final v=state.view;if(v==null)return const Center(child:Text('No banks'));final c=context.read<WalletCubit>();return ListView(children:[const Text('Fictional linked banks. Select the default account for future virtual transfers.'),if(state.error!=null)Text(state.error!),if(state.busy)const LinearProgressIndicator(),for(final b in v.banks)ListTile(title:Text(b.bankName),subtitle:SensitiveValueText('•••• ${b.last4} · ${b.accountType}',maskedValue:'Account hidden'),trailing:Icon(v.primaryBank==b.id?Icons.check_circle:Icons.radio_button_unchecked),onTap:state.busy?null:()=>c.run(()=>c.repository.primary(b.id)))]);});
}
class _Reconciliation extends StatelessWidget {
  const _Reconciliation();
  @override Widget build(BuildContext context)=>BlocBuilder<WalletCubit,WalletState>(builder:(context,state){final v=state.view;if(v==null)return const Center(child:Text('Unavailable'));return ListView(children:[AppCard(child:Column(children:[Text(v.cashDifferencePaise==0&&v.reservationDifferencePaise==0?'Reconciled':'Difference detected'),_row('Cash history difference',v.cashDifferencePaise/100),_row('Reservation difference',v.reservationDifferencePaise/100),const Text('Settled cash is compared to deposits, withdrawals, executions and charges. Available cash plus reserved cash must equal settled cash. Legacy adjustments may cause differences; no balance is silently changed.')]))]);});
}
