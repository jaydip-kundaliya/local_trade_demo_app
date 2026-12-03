import 'package:core_data/core_data.dart';
import 'wallet_ledger_page.dart';
import 'package:flutter/services.dart';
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
    final ok = await cubit.run(() => cubit.repository.transfer(deposit: deposit, amount: request.$1, bank: request.$2));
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
      content: const Text('This resets the virtual wallet balance and clears the current transfer list. The committed financial audit trail is retained. Reset is blocked if any order history exists.'),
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
        if (state.pending != null) AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Unfinished wallet request'),
          Text(state.pending!.deposit ? 'Deposit' : 'Withdrawal'),
          amountText(state.pending!.paise / 100),
          if (state.committedRevision != null) ...[
            const Text('Transfer already committed. Retry only acknowledges the existing receipt.'),
            if (state.originalAvailableBalance != null) ...[
              const Text('Available funds at original commit (historical)'),
              amountText(state.originalAvailableBalance!),
            ],
          ] else
            const Text('Check transaction history before retrying or dismissing. Retry uses the original request ID.'),
          Wrap(children: [
            TextButton(onPressed: state.busy ? null : () { final cubit = context.read<WalletCubit>(); cubit.run(cubit.repository.retryPendingTransfer); }, child: Text(state.committedRevision != null ? 'Acknowledge committed transfer' : 'Retry original request')),
            TextButton(onPressed: state.busy ? null : () async {
              final cubit = context.read<WalletCubit>();
              final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                title: const Text('Dismiss saved request?'),
                content: const Text('This only removes the local retry request. It does not undo any transfer already committed. Check transaction history first.'),
                actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep request')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dismiss'))],
              ));
              if (confirmed == true && context.mounted) await cubit.run(cubit.repository.dismissPendingTransfer);
            }, child: const Text('Dismiss request')),
          ]),
        ])),
        AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Available funds'), const SizedBox(height: 6),
          amountText(b.availableBalance, style: Theme.of(context).textTheme.headlineMedium),
          const Text('Available for trading or withdrawal'), const SizedBox(height: 16),
          Row(children: [Expanded(child: _metric('Reserved funds', b.reservedBalance)), Expanded(child: _metric('Utilised capital', b.utilisedBalance))]),
        ])),
        const SizedBox(height: 12),
        Row(children: [Expanded(child: FilledButton(onPressed: state.busy || state.pending != null ? null : () => _transfer(context, view, true), child: const Text('Add funds'))), const SizedBox(width: 10), Expanded(child: OutlinedButton(onPressed: state.busy || state.pending != null || b.availableBalance <= 0 ? null : () => _transfer(context, view, false), child: const Text('Withdraw')))]),
        const SizedBox(height: 12),
        AppCard(child: Column(children: [const AppSectionHeader(title: 'Fund breakdown'), _row('Settled cash', b.settledBalance ?? b.availableBalance), _row('Available funds', b.availableBalance), _row('Withdrawable cash (before transfer limit)', b.availableBalance < 0 ? 0 : b.availableBalance), _row('Order reservations', b.reservedBalance), _row('Open inventory cost', b.utilisedBalance), _row('Lifetime demo charges', view.chargesPaise/100), for (final entry in OrderCashLedger(view.orders).reservedByProductPaise.entries) _row('${entry.key} order holds', entry.value/100), const Text('Cash-funded mode: leveraged collateral and maintenance margin are not enabled.')])),
        const SizedBox(height: 12),
        AppCard(padding: EdgeInsets.zero, child: Column(children: [
          _tile(Icons.history, 'Transfer lifecycle', () => _page(context, 'Transfer lifecycle', const _TransferHistory())), const AppDivider(),
          _tile(Icons.receipt_long_outlined, 'Transaction history', () => _page(context, 'Transaction history', const _History())), const AppDivider(),
          _tile(Icons.account_balance_outlined, 'Bank accounts', () => _page(context, 'Demo bank accounts', const _Banks())), const AppDivider(),
          _tile(Icons.book_outlined, 'Committed cash ledger', () { final api = GetIt.I<OrderBookLocalApi>(); if (api is OrderBookLocalApiImpl) _page(context, 'Committed cash ledger', WalletLedgerPage(ledger: api)); }), const AppDivider(),
          _tile(Icons.verified_outlined, 'Balance reconciliation', () { final api = GetIt.I<OrderBookLocalApi>(); if (api is OrderBookLocalApiImpl) _page(context, 'Balance reconciliation', WalletLedgerPage(ledger: api)); }), const AppDivider(),
          _tile(Icons.refresh, 'Reset demo wallet', state.busy || state.pending != null ? null : () => _reset(context)),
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
  Future<void> _edit(BuildContext context, WalletCubit cubit, [LinkedBankAccountDto? bank]) async {
    final result = await showDialog<(String,String,String)>(context: context,
      builder: (_) => _BankEditor(bank: bank));
    if (result == null || !context.mounted) return;
    await cubit.run(() => cubit.repository.saveBank(id: bank?.id,
      name: result.$1, last4: result.$2, type: result.$3));
  }
  @override Widget build(BuildContext context) => BlocBuilder<WalletCubit,WalletState>(builder:(context,state){
    final v=state.view;
    if(v==null)return const Center(child:Text('No banks'));
    final c=context.read<WalletCubit>();
    final locked=state.busy || state.pending!=null;
    final private=PrivacyModeScope.of(context);
    return ListView(children:[
      const Text('Fictional banks only. Never enter a real account number. Resolve unfinished transfers before changing banks.'),
      if(state.error!=null)Text(state.error!),
      if(state.busy)const LinearProgressIndicator(),
      TextButton.icon(onPressed:locked || private?null:()=>_edit(context,c), icon:const Icon(Icons.add),label:const Text('Add demo bank')),
      for(final b in v.banks) ListTile(title:Text(b.bankName),
        subtitle:SensitiveValueText('•••• ${b.last4} · ${b.accountType}${v.primaryBank==b.id?' · Default':''}',maskedValue:'Account hidden'),
        onTap:locked?null:()=>c.run(()=>c.repository.primary(b.id)),
        leading:Icon(v.primaryBank==b.id?Icons.check_circle:Icons.radio_button_unchecked),
        trailing:PopupMenuButton<String>(enabled:!locked && !private,
          onSelected:(action) async {
            if(action=='edit') { await _edit(context,c,b); return; }
            final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
              title:const Text('Remove fictional bank?'),content:const Text('Past receipts retain their original bank reference.'),
              actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Remove'))]));
            if(confirmed==true && context.mounted) await c.run(()=>c.repository.removeBank(b.id));
          },itemBuilder:(_)=>[const PopupMenuItem(value:'edit',child:Text('Edit')),
            if(v.primaryBank!=b.id && b.id!='bank_hdfc_demo') const PopupMenuItem(value:'remove',child:Text('Remove'))])),
    ]);
  });
}
class _BankEditor extends StatefulWidget {
  const _BankEditor({this.bank});
  final LinkedBankAccountDto? bank;
  @override State<_BankEditor> createState()=>_BankEditorState();
}
class _BankEditorState extends State<_BankEditor> {
  late final _name=TextEditingController(text:widget.bank?.bankName ?? '');
  late final _digits=TextEditingController(text:widget.bank?.last4 ?? '');
  late String _type=widget.bank?.accountType ?? 'savings';
  String? _error;
  @override void dispose(){_name.dispose();_digits.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Fictional bank account'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:_name,maxLength:60,decoration:const InputDecoration(labelText:'Fictional bank name')),
      TextField(controller:_digits,maxLength:4,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],decoration:const InputDecoration(labelText:'Demo last four digits')),
      DropdownButton<String>(value:_type,items:const [DropdownMenuItem(value:'savings',child:Text('Savings')),DropdownMenuItem(value:'current',child:Text('Current'))],onChanged:(v){if(v!=null)setState(()=>_type=v);}),
      if(_error!=null) Text(_error!),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:(){
      if(_name.text.trim().isEmpty || !RegExp(r'^\d{4}$').hasMatch(_digits.text)){setState(()=>_error='Enter a name and exactly four fictional digits.');return;}
      Navigator.pop(context,(_name.text.trim(),_digits.text,_type));
    },child:const Text('Save'))]);
}

class _TransferHistory extends StatelessWidget {
  const _TransferHistory();
  @override Widget build(BuildContext context) => BlocBuilder<WalletCubit,WalletState>(builder:(context,state){
    final repo=context.read<WalletCubit>().repository;
    return FutureBuilder<List<WalletTransferRecord>>(future:repo.transferHistory(),builder:(context,snapshot){
      if(snapshot.hasError)return const Center(child:Text('Transfer history unavailable.'));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final records=snapshot.data!.reversed.toList();
      if(records.isEmpty)return const Center(child:Text('No recorded transfer intents yet.'));
      return ListView(children:[const Text('Local transfer timeline. Committed cash ledger remains authoritative.'),
        for(final record in records) ListTile(
          title:Text('${record.request.deposit?'Deposit':'Withdrawal'} · ${record.status}'),
          subtitle:Text('${record.updatedAt.toLocal().toString().substring(0,16)}${record.reason==null?'':' · ${record.reason}'}'),
          trailing:amountText(record.request.paise/100),
          onTap:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(record.status),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
            SensitiveValueText(record.request.id,maskedValue:'Reference hidden'),amountText(record.request.paise/100),
            Text('Created: ${record.createdAt.toLocal()}'),Text('Updated: ${record.updatedAt.toLocal()}'),
            if(record.reason!=null)Text(record.reason!),
          ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]))),
      ]);
    });
  });
}
