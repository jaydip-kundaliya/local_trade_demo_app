import 'dart:async';
import 'dart:convert';

import 'package:injectable/injectable.dart';

import '../../cache/key_value_storage.dart';
import '../../orderbook/store/order_store.dart';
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
      try { _balanceChanges.add((await _snapshot(await _readStored())).availableBalance); }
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
  List<LinkedBankAccountDto> get linkedBanks => DemoLinkedBanks.all;

  @override
  Stream<double> get balanceChanges => _balanceChanges.stream;

  @override
  Future<AccountFundsStorageDto> read() async {
    if (_orders == null) await Future<void>.delayed(_requestDelay);
    return _snapshot(await _readStored());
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
      if (store == null || _database == null) return _credit(depositId: depositId, amount: amount, bankId: bankId);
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
      final amountPaise = _toPaise(amount);
      if (amountPaise <= 0) {
        throw const AccountFundsException('Enter an amount greater than ₹0.');
      }
      if (amountPaise > maxAddPaise) {
        throw const AccountFundsException(
          'You can add a maximum of ₹10,000 at a time.',
        );
      }
      if (!linkedBanks.any((bank) => bank.id == bankId)) {
        throw const AccountFundsException('Select a linked bank account.');
      }

      final current = await _readStored();
      if (current.deposits.any((deposit) => deposit.id == id)) {
        throw const AccountFundsException('Deposit ID must be unique.');
      }

      final credited = AccountFundsStorageDto(
        availableBalance: _toRupees(
          _toPaise(current.availableBalance) + amountPaise,
        ),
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
      );
      await _storage.setString(storageKey, jsonEncode(debited.toJson()));
      final snapshot = await _snapshot(debited);
      _balanceChanges.add(snapshot.availableBalance);
      return snapshot;
    });
  }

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
    final store = _orders;
    if (store == null) return base;
    final ledger = OrderCashLedger(await store.getOrders());
    final cash = _toPaise(base.availableBalance);
    return AccountFundsStorageDto(
      availableBalance: _toRupees(ledger.availablePaise(cash)),
      reservedBalance: _toRupees(ledger.reservedPaise),
      utilisedBalance: _toRupees(ledger.utilisedPaise),
      settledBalance: _toRupees(cash + ledger.settledPaise),
      deposits: base.deposits,
    );
  }

  static int _toPaise(double rupees) {
    if (!rupees.isFinite) throw const AccountFundsException('Invalid amount.');
    final normalized = double.parse(rupees.toStringAsFixed(2));
    if (normalized == 0) return 0;
    return (normalized * 100).round();
  }

  static double _toRupees(int paise) => paise / 100;
}
