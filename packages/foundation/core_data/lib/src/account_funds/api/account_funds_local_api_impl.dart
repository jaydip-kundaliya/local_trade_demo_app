import 'dart:async';
import 'dart:convert';

import 'package:injectable/injectable.dart';

import '../../cache/key_value_storage.dart';
import '../../orderbook/store/order_store.dart';
import '../../orderbook/models/order_dto.dart';
import '../../orderbook/api/orderbook_local_api_impl.dart';
import '../models/order_cash_ledger.dart';
import '../demo/demo_linked_banks.dart';
import '../exceptions/account_funds_exception.dart';
import '../models/account_funds_storage_dto.dart';
import '../models/linked_bank_account_dto.dart';
import '../models/local_fund_deposit_dto.dart';
import 'account_funds_local_api.dart';

@LazySingleton(as: AccountFundsLocalApi)
final class AccountFundsLocalApiImpl implements AccountFundsLocalApi {
  AccountFundsLocalApiImpl(this._storage, {OrderStore? orders, OrderBookLocalApiImpl? database})
    : _orders = orders, _database = database, _requestDelay = const Duration(milliseconds: 800) {
    _orders?.changes.listen((_) async {
      try { _balanceChanges.add((await read()).availableBalance); }
      catch (error, stack) { _balanceChanges.addError(error, stack); }
    });
  }

  AccountFundsLocalApiImpl.forTests(
    this._storage, {
    this._requestDelay = Duration.zero,
    OrderStore? orders,
  }) : _orders = orders, _database = null;

  static const storageKey = 'trading_account_funds_v1';
  static const maxAddPaise = 1000000;

  final KeyValueStorage _storage;
  final OrderStore? _orders;
  final OrderBookLocalApiImpl? _database;
  final Duration _requestDelay;
  Future<void>? _pendingMutation;
  final _balanceChanges = StreamController<double>.broadcast();

  @override
  List<LinkedBankAccountDto> get linkedBanks => _banks;
  List<LinkedBankAccountDto> _banks = DemoLinkedBanks.all;
  static const _banksKey = 'wallet_demo_banks_v1';
  Future<void> _loadBanks() async {
    final raw = await _storage.getString(_banksKey);
    if (raw == null) { _banks = DemoLinkedBanks.all; return; }
    final rows = jsonDecode(raw) as List;
    final banks = rows.map((v) => LinkedBankAccountDto(
      id: v['id'] as String, bankName: v['name'] as String,
      last4: v['last4'] as String, accountType: v['type'] as String,
      isPrimary: v['id'] == DemoLinkedBanks.hdfc.id)).toList();
    if (banks.isEmpty || banks.map((b) => b.id).toSet().length != banks.length ||
        !banks.any((b) => b.id == DemoLinkedBanks.hdfc.id)) {
      throw const FormatException('Invalid saved demo banks.');
    }
    _banks = List.unmodifiable(banks);
  }

  Future<void> saveDemoBank(LinkedBankAccountDto bank) => _runMutation(() async {
    await _loadBanks();
    if (await _storage.getString('wallet_pending_transfer_v1') != null) {
      throw const AccountFundsException('Resolve the pending transfer first.');
    }
    if (!RegExp(r'^[a-zA-Z0-9_]{1,80}$').hasMatch(bank.id) ||
        bank.bankName.trim().isEmpty || bank.bankName.length > 60 ||
        !RegExp(r'^\d{4}$').hasMatch(bank.last4) ||
        !['savings', 'current'].contains(bank.accountType)) {
      throw const AccountFundsException('Enter a fictional name, four digits and account type.');
    }
    final next = [..._banks.where((b) => b.id != bank.id), bank];
    if (next.length > 30) throw const AccountFundsException('Maximum 30 demo banks.');
    await _saveBanks(next);
  });

  Future<void> removeDemoBank(String id) => _runMutation(() async {
    await _loadBanks();
    if (await _storage.getString('wallet_pending_transfer_v1') != null) {
      throw const AccountFundsException('Resolve the pending transfer first.');
    }
    final wallet = await _readStored();
    if (id == DemoLinkedBanks.hdfc.id || id == wallet.primaryBankId) {
      throw const AccountFundsException('Default or fallback bank cannot be removed.');
    }
    await _saveBanks(_banks.where((b) => b.id != id).toList());
  });

  Future<void> _saveBanks(List<LinkedBankAccountDto> banks) async {
    await _storage.setString(_banksKey, jsonEncode([for (final b in banks)
      {'id': b.id, 'name': b.bankName, 'last4': b.last4, 'type': b.accountType}]));
    _banks = List.unmodifiable(banks);
  }

  @override
  Stream<double> get balanceChanges => _balanceChanges.stream;

  @override
  Future<AccountFundsStorageDto> read() async {
    await _loadBanks();
    final database = _database;
    if (database != null && _orders != null) return database.readLedgerAccount();
    if (_orders == null) await Future<void>.delayed(_requestDelay);
    return _snapshot(await _readStored());
  }

  /// A historical receipt is not a spendable balance. Keep [read] current.
  Future<({AccountFundsStorageDto account, int revision, bool isOriginalRevision})?>
      readTransferSnapshot({required bool withdrawal, required String requestId}) async {
    final database = _database;
    if (database == null) return null;
    return database.readWalletReceiptSnapshot(
        withdrawal: withdrawal, requestId: requestId);
  }

  @override
  Future<AccountFundsStorageDto> addFunds({
    required String depositId,
    required double amount,
    required String bankId,
  }) async {
    return _runMutation(() async {
      await Future<void>.delayed(_requestDelay);
      final store = _orders;
      if (store == null) return _credit(depositId: depositId, amount: amount, bankId: bankId);
      late AccountFundsStorageDto credited;
      await store.mutate((orders) async {
        credited = await _credit(depositId: depositId, amount: amount, bankId: bankId);
        return orders;
      });
      return credited;
    });
  }

  Future<AccountFundsStorageDto> _credit({
    required String depositId,
    required double amount,
    required String bankId,
  }) async {
    try {
      final id = depositId.trim();
      if (id.isEmpty) {
        throw const AccountFundsException('Deposit ID is required.');
      }
      if (!amount.isFinite || amount > maxAddPaise / 100) throw const AccountFundsException('Invalid transfer amount; maximum ₹10,000.');
      final amountPaise = _toPaise(amount);
      if (amountPaise <= 0) {
        throw const AccountFundsException('Enter an amount greater than ₹0.');
      }
      if (amountPaise > maxAddPaise) {
        throw const AccountFundsException(
          'You can add a maximum of ₹10,000 at a time.',
        );
      }
      await _loadBanks();

      final current = await _readStored();
      if (await _isCommittedTransfer(false, current.deposits, id, amountPaise, bankId)) {
        // A retry acknowledges the existing transfer without crediting again.
        return _snapshot(current);
      }

      if (!linkedBanks.any((bank) => bank.id == bankId)) {
        throw const AccountFundsException('Select a linked bank account.');
      }
      final credited = AccountFundsStorageDto(
        availableBalance: _toRupees(
          _toPaise(current.availableBalance) + amountPaise,
        ),
        withdrawals: current.withdrawals,
        primaryBankId: current.primaryBankId,
        deposits: List<LocalFundDepositDto>.unmodifiable([
          ...current.deposits,
          LocalFundDepositDto(
            id: id,
            amount: _toRupees(amountPaise),
            bankId: bankId,
            createdAt: DateTime.now(),
          ),
        ]),
      );
      if (_database != null) {
        await _database.writeWallet(credited);
      } else {
        await _storage.setString(storageKey, jsonEncode(credited.toJson()));
      }
      final snapshot = await _snapshot(credited);
      _balanceChanges.add(snapshot.availableBalance);
      return snapshot;
    } on AccountFundsException {
      rethrow;
    } on Object catch (error) {
      throw AccountFundsException('Unable to add funds.', error);
    }
  }

  @override
  Future<AccountFundsStorageDto> debitFunds({required double amount}) async {
    // Trading debits are committed as order fills. Direct debits are not a
    // supported withdrawal path on the live app; keep standalone API tests.
    if (_orders != null) throw const AccountFundsException('Use order settlement for trading debits.');
    return _runMutation(() async {
      await Future<void>.delayed(_requestDelay);
      final amountPaise = _toPaise(amount);
      if (amountPaise <= 0) {
        throw const AccountFundsException(
          'Debit amount must be greater than ₹0.',
        );
      }
      final current = await _readStored();
      final currentPaise = _toPaise(current.availableBalance);
      if (amountPaise > _toPaise((await _snapshot(current)).availableBalance)) {
        throw const AccountFundsException('Insufficient available funds.');
      }
      final debited = AccountFundsStorageDto(
        availableBalance: _toRupees(currentPaise - amountPaise),
        deposits: current.deposits,
        withdrawals: current.withdrawals,
        primaryBankId: current.primaryBankId,
      );
      await _storage.setString(storageKey, jsonEncode(debited.toJson()));
      final snapshot = await _snapshot(debited);
      _balanceChanges.add(snapshot.availableBalance);
      return snapshot;
    });
  }

  @override
  Future<AccountFundsStorageDto> withdrawFunds({required String withdrawalId, required double amount, required String bankId}) => _walletMutation((base, orders) async {
    if (!amount.isFinite || amount > maxAddPaise / 100) throw const AccountFundsException('Invalid withdrawal amount; maximum ₹10,000.');
    final paise = _toPaise(amount);
    final id = withdrawalId.trim();
    if (id.isEmpty || paise <= 0 || paise > maxAddPaise) {
      throw const AccountFundsException('Enter a withdrawal between ₹0.01 and ₹10,000.');
    }
    await _loadBanks();
    if (await _isCommittedTransfer(true, base.withdrawals, id, paise, bankId)) return base;
    if (!linkedBanks.any((b) => b.id == bankId)) throw const AccountFundsException('Select a demo bank.');
    final ledger = OrderCashLedger(orders);
    if (paise > ledger.availablePaise(_toPaise(base.availableBalance))) throw const AccountFundsException('Insufficient unreserved funds.');
    return AccountFundsStorageDto(availableBalance: _toRupees(_toPaise(base.availableBalance) - paise), deposits: base.deposits,
      primaryBankId: base.primaryBankId, withdrawals: List.unmodifiable([...base.withdrawals, LocalFundDepositDto(id: id, amount: _toRupees(paise), bankId: bankId, createdAt: DateTime.now())]));
  });

  @override
  Future<AccountFundsStorageDto> selectPrimaryBank(String bankId) => _walletMutation((base, orders) async {
    await _loadBanks();
    if (!linkedBanks.any((b) => b.id == bankId)) throw const AccountFundsException('Unknown demo bank.');
    return AccountFundsStorageDto(availableBalance: base.availableBalance, deposits: base.deposits, withdrawals: base.withdrawals, primaryBankId: bankId);
  });

  @override
  Future<AccountFundsStorageDto> resetWallet() => _walletMutation((base, orders) {
    if (orders.isNotEmpty) throw const AccountFundsException('Reset is blocked while any trading history exists.');
    return AccountFundsStorageDto(availableBalance: 0, deposits: const [], primaryBankId: base.primaryBankId);
  });

  Future<AccountFundsStorageDto> _walletMutation(FutureOr<AccountFundsStorageDto> Function(AccountFundsStorageDto, List<OrderDto>) change) => _runMutation(() async {
    late AccountFundsStorageDto saved;
    Future<void> commit(List<OrderDto> orders) async {
      final before = await _readStored();
      saved = await change(before, orders);
      if (identical(saved, before)) return;
      if (_database != null) {
        await _database.writeWallet(saved);
      } else {
        await _storage.setString(storageKey, jsonEncode(saved.toJson()));
      }
    }
    final store = _orders;
    if (store == null) {
      await commit(const []);
    } else {
      await store.mutate((orders) async { await commit(orders); return orders; });
    }
    final result = await _snapshot(saved);
    _balanceChanges.add(result.availableBalance);
    return result;
  });

  Future<T> _runMutation<T>(Future<T> Function() mutation) async {
    final previous = _pendingMutation;
    final release = Completer<void>();
    _pendingMutation = release.future;
    if (previous != null) await previous;
    try {
      return await mutation();
    } finally {
      release.complete();
    }
  }

  Future<AccountFundsStorageDto> _readStored() async {
    try {
      if (_database != null) return _database.readWallet();
      final source = await _storage.getString(storageKey);
      if (source == null || source.trim().isEmpty) {
        return AccountFundsStorageDto.empty();
      }
      final decoded = jsonDecode(source);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid account funds document.');
      }
      return AccountFundsStorageDto.fromJson(decoded);
    } on AccountFundsException {
      rethrow;
    } on Object catch (error) {
      throw AccountFundsException('Unable to read account funds.', error);
    }
  }

  Future<AccountFundsStorageDto> _snapshot(AccountFundsStorageDto base) async {
    final database = _database;
    if (database != null && _orders != null) return database.readLedgerAccount();
    final store = _orders;
    if (store == null) return base;
    return _project(base, await store.getOrders());
  }

  static AccountFundsStorageDto _project(AccountFundsStorageDto base, List<OrderDto> orders) {
    final ledger = OrderCashLedger(orders);
    final cash = _toPaise(base.availableBalance);
    return AccountFundsStorageDto(
      availableBalance: _toRupees(ledger.availablePaise(cash)),
      reservedBalance: _toRupees(ledger.reservedPaise),
      utilisedBalance: _toRupees(ledger.utilisedPaise),
      settledBalance: _toRupees(cash + ledger.settledPaise),
      deposits: base.deposits,
      withdrawals: base.withdrawals,
      primaryBankId: base.primaryBankId,
    );
  }

  Future<bool> _isCommittedTransfer(bool withdrawal, List<LocalFundDepositDto> current,
      String id, int amountPaise, String bankId) async {
    final receipt = await _database?.readWalletTransferReceipt(withdrawal: withdrawal, requestId: id);
    if (receipt != null) {
      return _isMatchingTransfer([receipt], id, amountPaise, bankId);
    }
    return _isMatchingTransfer(current, id, amountPaise, bankId);
  }

  /// Transfer identifiers are scoped by operation type. A reused identifier
  /// must carry the same normalized amount and bank as the committed record.
  static bool _isMatchingTransfer(List<LocalFundDepositDto> transfers,
      String id, int amountPaise, String bankId) {
    for (final transfer in transfers) {
      if (transfer.id != id) continue;
      if (_toPaise(transfer.amount) != amountPaise || transfer.bankId != bankId) {
        throw const AccountFundsException(
          'Transfer ID was already used with different details.',
        );
      }
      return true;
    }
    return false;
  }

  static int _toPaise(double rupees) {
    if (!rupees.isFinite) throw const AccountFundsException('Invalid amount.');
    final normalized = double.parse(rupees.toStringAsFixed(2));
    if (normalized == 0) return 0;
    return (normalized * 100).round();
  }

  static double _toRupees(int paise) => paise / 100;
}
