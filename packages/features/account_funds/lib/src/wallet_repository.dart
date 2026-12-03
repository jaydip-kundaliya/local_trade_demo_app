import 'package:core_data/core_data.dart';

class WalletEntry {
  const WalletEntry(this.id, this.type, this.at, this.paise, this.detail);
  final String id, type, detail;
  final DateTime at;
  final int? paise;
}
class WalletView {
  WalletView(this.balance, this.banks, this.orders);
  final AccountFundsStorageDto balance;
  final List<LinkedBankAccountDto> banks;
  final List<OrderDto> orders;
  String get primaryBank => balance.primaryBankId ?? banks.firstWhere((b) => b.isPrimary, orElse: () => banks.first).id;
  List<WalletEntry> get entries {
    final result = <WalletEntry>[
      for (final d in balance.deposits) WalletEntry(d.id, 'Deposit', d.createdAt, OrderCashLedger.paise(d.amount), d.bankId),
      for (final w in balance.withdrawals) WalletEntry(w.id, 'Withdrawal', w.createdAt, -OrderCashLedger.paise(w.amount), w.bankId),
      for (final o in orders) ...[
        for (final (i, fill) in o.executionFills.indexed) ...[
          WalletEntry('${o.id}:$i', o.side == 'buy' ? 'Buy' : 'Sell', fill.executedAt, (o.side == 'buy' ? -1 : 1) * fill.valuePaise, '${o.symbol} · ${fill.quantity} units'),
          if (fill.brokeragePaise > 0) WalletEntry('${o.id}:$i:brokerage', 'Brokerage', fill.executedAt, -fill.brokeragePaise, o.symbol),
          if (fill.taxPaise > 0) WalletEntry('${o.id}:$i:tax', 'Tax', fill.executedAt, -fill.taxPaise, o.symbol),
        ],
        if (o.status == 'cancelled' || o.status == 'rejected') WalletEntry(o.id, o.status == 'cancelled' ? 'Cancelled' : 'Rejected', o.updatedAt, null, '${o.symbol} · remaining reservation released if applicable'),
      ],
    ];
    return result..sort((a,b) => b.at.compareTo(a.at));
  }
  int get chargesPaise => orders.fold(0, (sum,o) => sum + o.executionFills.fold<int>(0,(s,f)=>s+f.chargesPaise));
  int get cashDifferencePaise => OrderCashLedger.paise(balance.settledBalance ?? balance.availableBalance) - entries.fold<int>(0,(s,e)=>s+(e.paise??0));
  int get reservationDifferencePaise => OrderCashLedger.paise(balance.settledBalance ?? balance.availableBalance) - OrderCashLedger.paise(balance.availableBalance) - OrderCashLedger.paise(balance.reservedBalance);
}
class WalletRepository {
  WalletRepository(this.api, this.store);
  final AccountFundsLocalApi api;
  final OrderStore store;
  Stream<double> get changes => api.balanceChanges;
  Future<WalletView> read() async {
    // Serialize reads against trading mutations so reconciliation uses one view.
    late WalletView view;
    await store.mutate((orders) async { view = WalletView(await api.read(), api.linkedBanks, orders); return orders; });
    return view;
  }
  Future<void> transfer({required bool deposit, required double amount, required String bank, required String id}) async {
    if (deposit) { await api.addFunds(depositId:id, amount:amount, bankId:bank); }
    else { await api.withdrawFunds(withdrawalId:id, amount:amount, bankId:bank); }
  }
  Future<void> primary(String bank) async { await api.selectPrimaryBank(bank); }
  Future<void> reset() async { await api.resetWallet(); }
}
