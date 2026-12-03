import 'dart:convert';
import 'dart:math';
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
  WalletRepository(this.api, this.store, this.storage);
  final KeyValueStorage storage;
  static const pendingKey = 'wallet_pending_transfer_v1';
  static const lifecycleKey = 'wallet_transfer_lifecycle_v1';
  Future<List<WalletTransferRecord>> transferHistory() async {
    final raw = await storage.getString(lifecycleKey);
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((row) => WalletTransferRecord.fromJson(row as Map<String,dynamic>)).toList();
  }
  Future<void> _record(PendingWalletTransfer request, String status, {String? reason}) async {
    final records = await transferHistory();
    final index = records.indexWhere((r) => r.request.id == request.id);
    final previous = index < 0 ? null : records[index];
    if (previous != null && previous.status != 'Pending') {
      if (previous.status != status) throw StateError('Transfer lifecycle is terminal.');
      return;
    }
    final record = WalletTransferRecord(request, status, previous?.createdAt ?? DateTime.now().toUtc(), DateTime.now().toUtc(), reason);
    if (index < 0) { records.add(record); } else { records[index] = record; }
    await storage.setString(lifecycleKey, jsonEncode(records.map((r) => r.toJson()).toList()));
  }
  bool _requestBusy = false;
  final AccountFundsLocalApi api;
  final OrderStore store;
  Stream<double> get changes => api.balanceChanges;
  Future<WalletView> read() async {
    // Serialize reads against trading mutations so reconciliation uses one view.
    late WalletView view;
    await store.mutate((orders) async { view = WalletView(await api.read(), api.linkedBanks, orders); return orders; });
    return view;
  }
  Future<PendingWalletTransfer?> pendingTransfer() async {
    final raw = await storage.getString(pendingKey);
    if (raw == null) return null;
    return PendingWalletTransfer.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<({AccountFundsStorageDto account, int revision, bool isOriginalRevision})?>
      committedSnapshot(PendingWalletTransfer request) async {
    final source = api;
    if (source is! AccountFundsLocalApiImpl) return null;
    final receipt = await source.readTransferSnapshot(withdrawal: !request.deposit,
        requestId: request.id);
    if (receipt == null) return null;
    final transfers = request.deposit ? receipt.account.deposits : receipt.account.withdrawals;
    final transfer = transfers.where((item) => item.id == request.id).single;
    if (transfer.bankId != request.bank ||
        OrderCashLedger.paise(transfer.amount) != request.paise) {
      throw StateError('Saved wallet request conflicts with its committed receipt.');
    }
    return receipt;
  }

  Future<void> _exclusive(Future<void> Function() action) async {
    if (_requestBusy) throw StateError('Another wallet operation is in progress.');
    _requestBusy = true;
    try { await action(); } finally { _requestBusy = false; }
  }

  Future<void> transfer({required bool deposit, required double amount, required String bank}) => _exclusive(() async {
    if (await pendingTransfer() != null) throw StateError('Resolve the previous transfer first.');
    final paise = OrderCashLedger.paise(amount);
    if (!amount.isFinite || paise <= 0 || paise > 1000000 || !api.linkedBanks.any((b) => b.id == bank)) {
      throw StateError('Invalid transfer details.');
    }
    final random = Random.secure();
    final nonce = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final request = PendingWalletTransfer(id: 'wallet_$nonce', deposit: deposit, paise: paise, bank: bank);
    // The intent must be durable before any financial mutation is attempted.
    await storage.setString(pendingKey, jsonEncode(request.toJson()));
    await _record(request, 'Pending');
    if (!deposit && paise > OrderCashLedger.paise((await api.read()).availableBalance)) {
      await _record(request, 'Failed', reason: 'Insufficient available cash before submission.');
      await storage.remove(pendingKey);
      throw StateError('Insufficient available cash.');
    }
    await _submit(request);
  });

  Future<void> retryPendingTransfer() => _exclusive(() async {
    final request = await pendingTransfer();
    if (request == null) return;
    await _submit(request);
  });

  Future<void> _submit(PendingWalletTransfer request) async {
    final history = await transferHistory();
    final matching = history.where((r) => r.request.id == request.id).toList();
    if (matching.isNotEmpty && matching.single.status != 'Pending') {
      // A terminal local record may survive an interrupted cleanup. Never replay it.
      await storage.remove(pendingKey);
      return;
    }
    if (matching.isEmpty) await _record(request, 'Pending');
    if (request.deposit) {
      await api.addFunds(depositId: request.id, amount: request.paise / 100, bankId: request.bank);
    } else {
      await api.withdrawFunds(withdrawalId: request.id, amount: request.paise / 100, bankId: request.bank);
    }
    await _record(request, 'Completed');
    // If clearing fails, the same identifier remains available for safe retry.
    await storage.remove(pendingKey);
  }

  // Explicitly abandon a local intent, never reverse a committed transfer.
  Future<void> dismissPendingTransfer() => _exclusive(() async {
    final request = await pendingTransfer();
    if (request == null) return;
    final history = await transferHistory();
    final terminal = history.any((r) => r.request.id == request.id && r.status != 'Pending');
    if (!terminal) {
      final receipt = await committedSnapshot(request);
      final account = await api.read();
      final transfers = request.deposit ? account.deposits : account.withdrawals;
      final committed = receipt != null || transfers.any((t) => t.id == request.id && t.bankId == request.bank && OrderCashLedger.paise(t.amount) == request.paise);
      await _record(request, committed ? 'Completed' : 'Cancelled', reason: committed ? null : 'Cancelled by user after checking committed receipts.');
    }
    await storage.remove(pendingKey);
  });
  Future<void> saveBank({String? id, required String name, required String last4, required String type}) => _exclusive(() async {
    final source = api;
    if (source is! AccountFundsLocalApiImpl) throw StateError('Bank editing unavailable.');
    final random = Random.secure();
    final nonce = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await source.saveDemoBank(LinkedBankAccountDto(id: id ?? 'bank_demo_$nonce', bankName: name.trim(), last4: last4.trim(), accountType: type, isPrimary: false));
  });
  Future<void> removeBank(String id) => _exclusive(() async {
    final source = api;
    if (source is! AccountFundsLocalApiImpl) throw StateError('Bank editing unavailable.');
    await source.removeDemoBank(id);
  });
  Future<void> primary(String bank) async { await api.selectPrimaryBank(bank); }
  Future<void> reset() => _exclusive(() async {
    if (await pendingTransfer() != null) throw StateError('Resolve the previous transfer before resetting.');
    await api.resetWallet();
  });
}

class PendingWalletTransfer {
  const PendingWalletTransfer({required this.id, required this.deposit, required this.paise, required this.bank});
  final String id, bank;
  final bool deposit;
  final int paise;
  Map<String, dynamic> toJson() => {'id': id, 'deposit': deposit, 'paise': paise, 'bank': bank};
  factory PendingWalletTransfer.fromJson(Map<String, dynamic> json) {
    final id = json['id']; final bank = json['bank'];
    final deposit = json['deposit']; final paise = json['paise'];
    if (id is! String || id.isEmpty || bank is! String || bank.isEmpty || deposit is! bool || paise is! int || paise <= 0 || paise > 1000000) {
      throw const FormatException('Invalid saved wallet request.');
    }
    return PendingWalletTransfer(id: id, deposit: deposit, paise: paise, bank: bank);
  }
}

/// Local intent timeline. The ledger remains the authority for actual cash effects.
class WalletTransferRecord {
  const WalletTransferRecord(this.request, this.status, this.createdAt, this.updatedAt, this.reason);
  final PendingWalletTransfer request;
  final String status;
  final DateTime createdAt, updatedAt;
  final String? reason;
  Map<String,dynamic> toJson() => {'request':request.toJson(),'status':status,
    'createdAt':createdAt.toUtc().toIso8601String(),'updatedAt':updatedAt.toUtc().toIso8601String(),'reason':reason};
  factory WalletTransferRecord.fromJson(Map<String,dynamic> json) {
    final status=json['status'] as String;
    if (!['Pending','Completed','Failed','Cancelled'].contains(status)) throw const FormatException('Invalid transfer status.');
    return WalletTransferRecord(PendingWalletTransfer.fromJson(json['request'] as Map<String,dynamic>),status,
      DateTime.parse(json['createdAt'] as String),DateTime.parse(json['updatedAt'] as String),json['reason'] as String?);
  }
}
