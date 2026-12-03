import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:sqflite/sqflite.dart';

import '../../cache/key_value_storage.dart';
import '../../positions/models/position_cost_basis.dart';
import '../../positions/models/position_inventory.dart';
import '../../positions/models/position_valuation.dart';
import '../../order_execution/demo_market_rules.dart';
import '../../live_price/models/live_price_tick.dart';
import '../../market/trade_exchange.dart';
import '../../account_funds/models/account_funds_storage_dto.dart';
import '../../account_funds/models/order_cash_ledger.dart';
import '../../account_funds/models/local_fund_deposit_dto.dart';
import '../exceptions/orderbook_data_exception.dart';
import '../models/order_dto.dart';
import 'orderbook_local_api.dart';

/// Central financial mutation boundary. Immutable journal revisions own order
/// lifecycle metadata; typed events own post-checkpoint financial effects.
/// SQLite snapshots are transactionally maintained projections. Legacy secure
/// storage is migrated once.
@LazySingleton(as: OrderBookLocalApi)
final class OrderBookLocalApiImpl implements OrderBookLocalApi, DurableOrderMutationApi {
  OrderBookLocalApiImpl(this._storage);
  static const storageKey = 'trading_orders_v1';
  final KeyValueStorage _storage;
  Future<Database>? _opening;

  Future<Database> _database() async {
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  static const schemaVersion = 11;

  Future<Database> _open() async {
    final path = '${await getDatabasesPath()}/local_trade_orders.db';
    final db = await openDatabase(path, version: schemaVersion,
      onConfigure: (db) async { await db.execute('PRAGMA synchronous = FULL'); },
      onUpgrade: (db, old, _) async {
        if (old < 1 || old >= schemaVersion) {
          throw StateError('Unsupported financial schema: $old');
        }
        if (old < 2) await db.execute('CREATE TABLE wallet_snapshot (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
        if (old < 3) await _createJournal(db);
        if (old < 4) await _createMovements(db);
        if (old < 5) await _createDepositEvents(db);
        if (old < 6) await _createTypedEvents(db);
        if (old < 7) await _createReleaseEvents(db);
        if (old < 8) await _migrate(db, old);
        await _verifySnapshotIdentity(db);
        await _verifyReplay(db);
        if (old < 9) {
          await _createRequestRegistry(db);
          await _seedRequests(db);
        }
        await _verifyRequests(db);
        if (old < 10) {
          await _createWalletRequests(db);
          await _seedWalletRequests(db);
          await _createOrderMutationRequests(db);
        }
        await _verifyWalletRequests(db);
        await _createNavSnapshots(db);
      },
      onCreate: (db, _) async {
        await _createJournal(db);
        await _createMovements(db);
        await _createDepositEvents(db);
        await _createTypedEvents(db);
        await _createReleaseEvents(db);
        await db.execute('CREATE TABLE order_snapshot (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
        await db.execute('CREATE TABLE wallet_snapshot (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
        await _migrate(db, 0);
        await _createRequestRegistry(db);
        await _seedRequests(db);
        await _verifyRequests(db);
        await _createWalletRequests(db);
        await _seedWalletRequests(db);
        await _createOrderMutationRequests(db);
        await _verifyWalletRequests(db);
        await _createNavSnapshots(db);
      },
      onDowngrade: (db, old, next) async {
        throw StateError('Financial database downgrade is not supported: $old to $next.');
      });
    try {
      await db.transaction((txn) async {
        final integrity = await txn.rawQuery('PRAGMA quick_check');
        if (integrity.length != 1 || integrity.single.values.single != 'ok') {
          throw StateError('Financial database integrity check failed.');
        }
        await _verifySnapshotIdentity(txn);
        await _verifyReplay(txn);
        await _verifyRequests(txn);
        await _verifyWalletRequests(txn);
      });
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  // sqflite runs onCreate/onUpgrade inside its own transaction. Never open a
  // nested transaction here: schema, import, checkpoint and verification must
  // succeed together or the old schema and all records remain intact.
  Future<void> _migrate(DatabaseExecutor db, int oldVersion) async {
    final journal = await db.query('financial_journal', orderBy: 'id DESC', limit: 1);
    final orderRows = await db.query('order_snapshot', where: 'id = 1');
    final walletRows = await db.query('wallet_snapshot', where: 'id = 1');
    if (journal.isNotEmpty) await _verifySnapshotIdentity(db);
    if (oldVersion >= 7 && (journal.isEmpty ||
        (await db.query('financial_replay_baseline')).length != 1)) {
      throw StateError('Missing existing financial checkpoint. Recovery required.');
    }
    final orderSource = orderRows.isNotEmpty ? 'sqlite' : 'legacy';
    final walletSource = walletRows.isNotEmpty ? 'sqlite' : 'legacy';
    final rawOrders = orderRows.isNotEmpty ? orderRows.single['payload'] as String : await _storage.getString(storageKey);
    final rawWallet = walletRows.isNotEmpty ? walletRows.single['payload'] as String : await _storage.getString('trading_account_funds_v1');
    // Empty legacy keys were historically treated as absent. Empty SQLite
    // payloads, however, are corruption and must not silently reset money.
    final orderPayload = orderRows.isEmpty && (rawOrders == null || rawOrders.trim().isEmpty)
        ? _encode(<OrderDto>[]) : rawOrders!;
    final walletPayload = walletRows.isEmpty && (rawWallet == null || rawWallet.trim().isEmpty)
        ? jsonEncode(AccountFundsStorageDto.empty().toJson()) : rawWallet!;
    final orders = _decode(orderPayload);
    final wallet = AccountFundsStorageDto.fromJson(jsonDecode(walletPayload) as Map<String, dynamic>);
    _validateMigrationRecords(wallet, orders);
    await _createMigrationBackup(db);
    await db.insert('financial_migration_backup', {
      'id': 1, 'from_version': oldVersion, 'to_version': 8,
      'at_utc': DateTime.now().toUtc().toIso8601String(),
      'order_source': orderSource, 'wallet_source': walletSource,
      'order_payload': rawOrders, 'wallet_payload': rawWallet,
      'journal_id': journal.isEmpty ? null : journal.single['id'],
    });
    if (orderRows.isEmpty) await db.insert('order_snapshot', {'id': 1, 'payload': orderPayload});
    if (walletRows.isEmpty) await db.insert('wallet_snapshot', {'id': 1, 'payload': walletPayload});
    if (journal.isEmpty) {
      await _journal(db, 'migration_baseline');
    } else {
      await _ensureMovementBaseline(db);
    }
    if ((await db.query('financial_replay_baseline')).isEmpty) {
      final latest = (await db.query('financial_journal', orderBy: 'id DESC', limit: 1)).single;
      await db.insert('financial_replay_baseline', {'id': 1, 'journal_id': latest['id']});
    }
    await _verifySnapshotIdentity(db);
    await _verifyReplay(db);
  }

  // The committed request registry is immutable and shares the order commit.
  // Uncommitted attempts remain retryable using the existing saved ticket ID.
  static Future<void> _createRequestRegistry(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE financial_order_requests ('
        'order_id TEXT PRIMARY KEY NOT NULL, fingerprint TEXT NOT NULL '
        'CHECK(length(fingerprint) > 0), created_at_utc TEXT NOT NULL)');
    await db.execute("CREATE TRIGGER financial_order_requests_no_update BEFORE UPDATE ON financial_order_requests BEGIN SELECT RAISE(ABORT, 'Request identity is immutable'); END");
    await db.execute("CREATE TRIGGER financial_order_requests_no_delete BEFORE DELETE ON financial_order_requests BEGIN SELECT RAISE(ABORT, 'Request identity is immutable'); END");
  }

  // Separate operation namespaces prevent a deposit ID from colliding with
  // a withdrawal ID. Receipts survive wallet resets and are append-only.
  static Future<void> _createWalletRequests(DatabaseExecutor db) async {
    await db.execute("CREATE TABLE financial_wallet_requests (kind TEXT NOT NULL CHECK(kind IN ('deposit','withdrawal')), request_id TEXT NOT NULL CHECK(length(request_id)>0), amount_paise INTEGER NOT NULL CHECK(amount_paise>0), bank_id TEXT NOT NULL CHECK(length(bank_id)>0), created_at_utc TEXT NOT NULL, journal_id INTEGER NOT NULL, PRIMARY KEY(kind,request_id))");
    await db.execute("CREATE TRIGGER financial_wallet_requests_no_update BEFORE UPDATE ON financial_wallet_requests BEGIN SELECT RAISE(ABORT, 'Wallet receipt is immutable'); END");
    await db.execute("CREATE TRIGGER financial_wallet_requests_no_delete BEFORE DELETE ON financial_wallet_requests BEGIN SELECT RAISE(ABORT, 'Wallet receipt is immutable'); END");
    await db.execute("CREATE TRIGGER financial_wallet_requests_require_journal BEFORE INSERT ON financial_wallet_requests WHEN NOT EXISTS (SELECT 1 FROM financial_journal WHERE id = NEW.journal_id) BEGIN SELECT RAISE(ABORT, 'Missing wallet receipt journal'); END");
  }

  static Future<Map<String, Object?>?> _walletRequest(DatabaseExecutor db,
      String kind, String id) async {
    final rows = await db.query('financial_wallet_requests',
        where: 'kind = ? AND request_id = ?', whereArgs: [kind, id]);
    return rows.isEmpty ? null : rows.single;
  }

  static Future<void> _registerWalletRequest(DatabaseExecutor db, String kind,
      LocalFundDepositDto transfer, int revision, {bool migrating = false}) async {
    final amount = OrderCashLedger.paise(transfer.amount);
    final created = transfer.createdAt.toUtc().toIso8601String();
    final existing = await _walletRequest(db, kind, transfer.id);
    if (existing != null) {
      if (migrating && existing['amount_paise'] == amount &&
          existing['bank_id'] == transfer.bankId && existing['created_at_utc'] == created) return;
      throw StateError('Wallet request identity already committed or conflicts with history.');
    }
    await db.insert('financial_wallet_requests', {
      'kind': kind, 'request_id': transfer.id, 'amount_paise': amount,
      'bank_id': transfer.bankId, 'created_at_utc': created, 'journal_id': revision,
    });
  }

  // Import actual journal evidence, including records removed by a reset.
  // Never infer transfers that predate the retained journal.
  static Future<void> _seedWalletRequests(DatabaseExecutor db) async {
    var cursor = 0;
    while (true) {
      final rows = await db.query('financial_journal', columns: ['id', 'wallet_payload'],
          where: 'id > ?', whereArgs: [cursor], orderBy: 'id ASC', limit: 50);
      if (rows.isEmpty) return;
      for (final row in rows) {
        cursor = row['id'] as int;
        final wallet = AccountFundsStorageDto.fromJson(
            jsonDecode(row['wallet_payload'] as String) as Map<String, dynamic>);
        for (final transfer in wallet.deposits) {
          await _registerWalletRequest(db, 'deposit', transfer, cursor, migrating: true);
        }
        for (final transfer in wallet.withdrawals) {
          await _registerWalletRequest(db, 'withdrawal', transfer, cursor, migrating: true);
        }
      }
    }
  }

  /// Original committed transfer receipt, even after a wallet reset.
  Future<LocalFundDepositDto?> readWalletTransferReceipt({required bool withdrawal,
      required String requestId}) async {
    final db = await _database();
    final row = await _walletRequest(db, withdrawal ? 'withdrawal' : 'deposit', requestId);
    if (row == null) return null;
    return LocalFundDepositDto(id: requestId, amount: (row['amount_paise'] as int) / 100,
        bankId: row['bank_id'] as String, createdAt: DateTime.parse(row['created_at_utc'] as String));
  }

  /// Historical committed account projection associated with a wallet receipt.
  /// The current account must still be read separately for funding decisions.
  /// Imported legacy transfers may only have a migration snapshot, rather
  /// than an original transfer revision; [isOriginalRevision] reports that.
  Future<({AccountFundsStorageDto account, int revision, bool isOriginalRevision})?>
      readWalletReceiptSnapshot({required bool withdrawal,
      required String requestId}) async {
    final db = await _database();
    return db.transaction((txn) async {
      final receipt = await _walletRequest(txn,
          withdrawal ? 'withdrawal' : 'deposit', requestId);
      if (receipt == null) return null;
      final revision = receipt['journal_id'] as int;
      final journal = (await txn.query('financial_journal',
          where: 'id = ?', whereArgs: [revision])).single;
      final wallet = AccountFundsStorageDto.fromJson(jsonDecode(
          journal['wallet_payload'] as String) as Map<String, dynamic>);
      final transfers = withdrawal ? wallet.withdrawals : wallet.deposits;
      final transfer = transfers.where((item) => item.id == requestId).single;
      if (receipt['amount_paise'] != OrderCashLedger.paise(transfer.amount) ||
          receipt['bank_id'] != transfer.bankId ||
          receipt['created_at_utc'] != transfer.createdAt.toUtc().toIso8601String()) {
        throw StateError('Historical wallet receipt conflicts with its journal.');
      }
      final orders = _decode(journal['order_payload'] as String);
      final positions = _projectPositions(_fillRows(orders));
      final utilised = positions.values.fold<int>(0, (sum, p) => sum + p.$2);
      final account = AccountFundsStorageDto(
        availableBalance: (journal['available_paise'] as int) / 100,
        settledBalance: (journal['settled_paise'] as int) / 100,
        reservedBalance: (journal['reserved_paise'] as int) / 100,
        utilisedBalance: utilised / 100,
        deposits: wallet.deposits, withdrawals: wallet.withdrawals,
        primaryBankId: wallet.primaryBankId,
      );
      return (account: account, revision: revision,
          isOriginalRevision: journal['kind'] == 'wallet_commit');
    });
  }

  static Future<void> _createOrderMutationRequests(DatabaseExecutor db) async {
    await db.execute("CREATE TABLE financial_order_mutation_requests (request_id TEXT PRIMARY KEY NOT NULL CHECK(length(request_id)>0), fingerprint TEXT NOT NULL CHECK(length(fingerprint)>0), changed_count INTEGER NOT NULL CHECK(changed_count>=0), journal_id INTEGER UNIQUE NOT NULL)");
    await db.execute("CREATE TRIGGER financial_order_mutation_requests_no_update BEFORE UPDATE ON financial_order_mutation_requests BEGIN SELECT RAISE(ABORT, 'Order mutation receipt is immutable'); END");
    await db.execute("CREATE TRIGGER financial_order_mutation_requests_no_delete BEFORE DELETE ON financial_order_mutation_requests BEGIN SELECT RAISE(ABORT, 'Order mutation receipt is immutable'); END");
    await db.execute("CREATE TRIGGER financial_order_mutation_requests_require_journal BEFORE INSERT ON financial_order_mutation_requests WHEN NOT EXISTS (SELECT 1 FROM financial_journal WHERE id = NEW.journal_id AND kind = 'order_commit') BEGIN SELECT RAISE(ABORT, 'Missing order mutation journal'); END");
  }

  static void _validateMutationIdentity(String id, String fingerprint) {
    if (id.trim().isEmpty || id.length > 128 || fingerprint.isEmpty) {
      throw ArgumentError('Invalid order modification identity.');
    }
  }

  @override
  Future<OrderMutationReceipt?> readOrderMutationReceipt({required String requestId,
      required String fingerprint}) async {
    _validateMutationIdentity(requestId, fingerprint);
    final db = await _database();
    final rows = await db.rawQuery('SELECT r.fingerprint, r.changed_count, r.journal_id, j.order_payload '
        'FROM financial_order_mutation_requests r JOIN financial_journal j ON j.id = r.journal_id '
        'WHERE r.request_id = ?', [requestId]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['fingerprint'] != fingerprint) throw StateError('Modification ID was used with different details.');
    return OrderMutationReceipt(requestId: requestId, revision: row['journal_id'] as int,
        changedCount: row['changed_count'] as int, orders: _decode(row['order_payload'] as String));
  }

  static List<OrderDto> _normalizedOrders(List<OrderDto> orders) => orders.map((o) =>
      o.fills.isEmpty && o.executionFills.isNotEmpty ? o.copyWith(fills: List.unmodifiable(o.executionFills)) : o).toList();

  static Future<void> _verifyWalletRequests(DatabaseExecutor db) async {
    final (wallet, _) = await _readPair(db);
    for (final (kind, transfers) in [('deposit', wallet.deposits), ('withdrawal', wallet.withdrawals)]) {
      for (final transfer in transfers) {
        final row = await _walletRequest(db, kind, transfer.id);
        if (row == null || row['amount_paise'] != OrderCashLedger.paise(transfer.amount) ||
            row['bank_id'] != transfer.bankId || row['created_at_utc'] != transfer.createdAt.toUtc().toIso8601String()) {
          throw StateError('Wallet receipt differs from committed transfer.');
        }
      }
    }
    final orphaned = await db.rawQuery('SELECT 1 FROM financial_wallet_requests r '
        'LEFT JOIN financial_journal j ON j.id = r.journal_id WHERE j.id IS NULL LIMIT 1');
    if (orphaned.isNotEmpty) throw StateError('Wallet receipt journal is missing.');
    final orphanedOrders = await db.rawQuery('SELECT 1 FROM financial_order_mutation_requests r '
        "LEFT JOIN financial_journal j ON j.id = r.journal_id WHERE j.id IS NULL OR j.kind <> 'order_commit' LIMIT 1");
    if (orphanedOrders.isNotEmpty) throw StateError('Order modification receipt journal is missing.');
  }

  static Future<void> _registerRequest(DatabaseExecutor db, OrderDto order) async {
    final fingerprint = order.requestFingerprint;
    if (fingerprint == null) return; // Legacy/system orders have no client key.
    if (fingerprint.isEmpty || !order.id.startsWith('order_') || order.id.length <= 6) {
      throw StateError('Invalid committed request identity.');
    }
    await db.insert('financial_order_requests', {
      'order_id': order.id,
      'fingerprint': fingerprint,
      'created_at_utc': order.createdAt.toUtc().toIso8601String(),
    });
  }

  static Future<void> _seedRequests(DatabaseExecutor db) async {
    final (_, orders) = await _readPair(db);
    for (final order in orders) {
      await _registerRequest(db, order);
    }
  }

  static Future<void> _verifyRequests(DatabaseExecutor db) async {
    final (_, orders) = await _readPair(db);
    final expected = {for (final o in orders) if (o.requestFingerprint != null) o.id: o};
    final rows = await db.query('financial_order_requests');
    if (rows.length != expected.length) throw StateError('Request registry differs from orders.');
    for (final row in rows) {
      final order = expected[row['order_id']];
      if (order == null || row['fingerprint'] != order.requestFingerprint ||
          row['created_at_utc'] != order.createdAt.toUtc().toIso8601String()) {
        throw StateError('Committed request identity differs from order.');
      }
    }
  }

  /// Opening SQLite recovers interrupted transactions before verifying the
  /// committed snapshots, replay and request identities. Never reset on error.
  Future<void> verifyStartupRecovery() async {
    final db = await _database();
    await db.transaction((txn) async {
      await _verifySnapshotIdentity(txn);
      await _verifyReplay(txn);
      await _verifyRequests(txn);
      await _verifyWalletRequests(txn);
    });
  }

  static Future<void> _createMigrationBackup(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE financial_migration_backup ('
        'id INTEGER PRIMARY KEY CHECK(id = 1), from_version INTEGER NOT NULL, '
        'to_version INTEGER NOT NULL CHECK(to_version > from_version), at_utc TEXT NOT NULL, '
        'order_source TEXT NOT NULL, wallet_source TEXT NOT NULL, '
        'order_payload TEXT, wallet_payload TEXT, journal_id INTEGER)');
    await db.execute("CREATE TRIGGER financial_migration_backup_no_update BEFORE UPDATE ON financial_migration_backup BEGIN SELECT RAISE(ABORT, 'Migration backup is immutable'); END");
    await db.execute("CREATE TRIGGER financial_migration_backup_no_delete BEFORE DELETE ON financial_migration_backup BEGIN SELECT RAISE(ABORT, 'Migration backup is immutable'); END");
  }

  static Future<void> _verifySnapshotIdentity(DatabaseExecutor db) async {
    final journal = await db.query('financial_journal', orderBy: 'id DESC', limit: 1);
    if (journal.length != 1 ||
        journal.single['order_payload'] != await _payload(db, 'order_snapshot') ||
        journal.single['wallet_payload'] != await _payload(db, 'wallet_snapshot')) {
      throw StateError('Financial snapshots differ from committed journal. Recovery required.');
    }
  }

  static void _validateMigrationRecords(AccountFundsStorageDto wallet, List<OrderDto> orders) {
    if (!wallet.availableBalance.isFinite) throw StateError('Invalid legacy wallet balance.');
    for (final transfers in [wallet.deposits, wallet.withdrawals]) {
      final ids = <String>{};
      for (final transfer in transfers) {
        if (transfer.id.trim().isEmpty || !ids.add(transfer.id) ||
            !transfer.amount.isFinite || OrderCashLedger.paise(transfer.amount) <= 0) {
          throw StateError('Invalid or duplicate legacy transfer.');
        }
      }
    }
    final ids = <String>{};
    for (final order in orders) {
      if (!ids.add(order.id) || !const {'buy', 'sell'}.contains(order.side) ||
          order.quantity <= 0 || order.filledQuantity < 0 || order.pendingQuantity < 0 ||
          order.filledQuantity + order.pendingQuantity > order.quantity) {
        throw StateError('Invalid or duplicate legacy order.');
      }
      for (final fill in order.executionFills) {
        if (fill.quantity <= 0 || !fill.price.isFinite || fill.price < 0 ||
            fill.brokeragePaise < 0 || fill.taxPaise < 0) {
          throw StateError('Invalid legacy fill.');
        }
      }
    }
  }

  static Future<void> _createJournal(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE financial_journal ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, '
        'at_utc TEXT NOT NULL, order_payload TEXT NOT NULL, '
        'wallet_payload TEXT NOT NULL, settled_paise INTEGER NOT NULL, '
        'reserved_paise INTEGER NOT NULL, available_paise INTEGER NOT NULL)');
    await db.execute("CREATE TRIGGER financial_journal_no_update BEFORE UPDATE ON financial_journal BEGIN SELECT RAISE(ABORT, 'Journal is append-only'); END");
    await db.execute("CREATE TRIGGER financial_journal_no_delete BEFORE DELETE ON financial_journal BEGIN SELECT RAISE(ABORT, 'Journal is append-only'); END");
  }

  // One movement per committed snapshot revision. Later subtasks will
  // split these aggregate deltas into typed domain events.
  static Future<void> _createMovements(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE financial_movements ('
        'journal_id INTEGER PRIMARY KEY, kind TEXT NOT NULL, '
        'at_utc TEXT NOT NULL, settled_delta_paise INTEGER NOT NULL, '
        'reserved_delta_paise INTEGER NOT NULL, '
        'available_delta_paise INTEGER NOT NULL, '
        'CHECK(available_delta_paise = settled_delta_paise - reserved_delta_paise))');
    await db.execute("CREATE TRIGGER financial_movements_no_update BEFORE UPDATE ON financial_movements BEGIN SELECT RAISE(ABORT, 'Movements are append-only'); END");
    await db.execute("CREATE TRIGGER financial_movements_no_delete BEFORE DELETE ON financial_movements BEGIN SELECT RAISE(ABORT, 'Movements are append-only'); END");
    await db.execute("CREATE TRIGGER financial_movements_require_journal BEFORE INSERT ON financial_movements WHEN NOT EXISTS (SELECT 1 FROM financial_journal WHERE id = NEW.journal_id) BEGIN SELECT RAISE(ABORT, 'Missing journal revision'); END");
  }

  // Deposit events are a typed detail of the aggregate movement, not
  // additional cash credits. Existing deposits belong to the opening history.
  static Future<void> _createDepositEvents(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE financial_deposit_events ('
        'deposit_id TEXT PRIMARY KEY NOT NULL CHECK(length(trim(deposit_id)) > 0), '
        'journal_id INTEGER NOT NULL, bank_id TEXT NOT NULL, '
        'amount_paise INTEGER NOT NULL CHECK(amount_paise > 0), '
        'created_at_utc TEXT NOT NULL, committed_at_utc TEXT NOT NULL)');
    await db.execute('CREATE INDEX financial_deposit_events_revision '
        'ON financial_deposit_events(journal_id, deposit_id)');
    await db.execute("CREATE TRIGGER financial_deposit_events_no_update BEFORE UPDATE ON financial_deposit_events BEGIN SELECT RAISE(ABORT, 'Deposits are append-only'); END");
    await db.execute("CREATE TRIGGER financial_deposit_events_no_delete BEFORE DELETE ON financial_deposit_events BEGIN SELECT RAISE(ABORT, 'Deposits are append-only'); END");
    await db.execute("CREATE TRIGGER financial_deposit_events_require_movement BEFORE INSERT ON financial_deposit_events WHEN NOT EXISTS (SELECT 1 FROM financial_movements WHERE journal_id = NEW.journal_id AND kind = 'wallet_commit') BEGIN SELECT RAISE(ABORT, 'Missing wallet movement'); END");
  }

  static List<LocalFundDepositDto> _newDeposits(
      AccountFundsStorageDto before, AccountFundsStorageDto after) {
    final existing = {for (final d in before.deposits) d.id: d};
    final seen = <String>{};
    final added = <LocalFundDepositDto>[];
    for (final deposit in after.deposits) {
      if (!seen.add(deposit.id)) throw StateError('Duplicate deposit ID.');
      final previous = existing[deposit.id];
      if (previous == null) {
        if (deposit.id.trim().isEmpty || deposit.bankId.trim().isEmpty ||
            !deposit.amount.isFinite || OrderCashLedger.paise(deposit.amount) <= 0) {
          throw StateError('Invalid deposit event.');
        }
        added.add(deposit);
      } else if (previous.amount != deposit.amount ||
          previous.bankId != deposit.bankId ||
          !previous.createdAt.isAtSameMomentAs(deposit.createdAt)) {
        throw StateError('Existing deposit records cannot be changed.');
      }
    }
    if (added.isNotEmpty) {
      if (!existing.keys.every(seen.contains) ||
          jsonEncode(before.withdrawals.map((w) => w.toJson()).toList()) !=
              jsonEncode(after.withdrawals.map((w) => w.toJson()).toList())) {
        throw StateError('Deposit commits cannot remove history or change withdrawals.');
      }
      final total = added.fold<int>(0, (sum, d) => sum + OrderCashLedger.paise(d.amount));
      if (OrderCashLedger.paise(after.availableBalance) -
          OrderCashLedger.paise(before.availableBalance) != total) {
        throw StateError('Deposit events do not reconcile with wallet credit.');
      }
    }
    return added;
  }

  /// Typed deposit details, ordered by commit revision. A page includes all
  /// deposits in the selected revisions so a cursor cannot skip a deposit.
  Future<List<Map<String, Object?>>> readDepositEvents({
    int afterJournalId = 0, int limit = 100,
  }) async {
    if (afterJournalId < 0) throw ArgumentError.value(afterJournalId);
    if (limit < 1 || limit > 1000) throw ArgumentError.value(limit);
    final db = await _database();
    return db.rawQuery('SELECT * FROM financial_deposit_events '
        'WHERE journal_id IN (SELECT DISTINCT journal_id FROM financial_deposit_events '
        'WHERE journal_id > ? ORDER BY journal_id LIMIT ?) '
        'ORDER BY journal_id, deposit_id', [afterJournalId, limit]);
  }

  // Typed details describe existing snapshot effects; never apply cash twice.
  static Future<void> _createTypedEvents(DatabaseExecutor db) async {
    await db.execute("CREATE TABLE financial_typed_events ("
        "event_id TEXT PRIMARY KEY NOT NULL, journal_id INTEGER NOT NULL, "
        "kind TEXT NOT NULL CHECK(kind IN ('withdrawal','buy_fill','sell_fill','brokerage','tax','reservation')), "
        "source_id TEXT NOT NULL, order_id TEXT, fund_id TEXT, exchange TEXT, product TEXT, "
        "fill_index INTEGER, quantity INTEGER, price_paise INTEGER, bank_id TEXT, "
        "amount_paise INTEGER NOT NULL CHECK(amount_paise >= 0), "
        "settled_delta_paise INTEGER NOT NULL, reserved_delta_paise INTEGER NOT NULL, "
        "occurred_at_utc TEXT NOT NULL, committed_at_utc TEXT NOT NULL, "
        "CHECK((kind = 'reservation' AND amount_paise > 0 AND settled_delta_paise = 0 AND reserved_delta_paise = amount_paise) OR "
        "(kind = 'sell_fill' AND amount_paise >= 0 AND settled_delta_paise = amount_paise AND reserved_delta_paise = 0) OR "
        "(kind IN ('withdrawal','buy_fill','brokerage','tax') AND settled_delta_paise = -amount_paise AND reserved_delta_paise = 0)))");
    await db.execute('CREATE INDEX financial_typed_events_revision ON financial_typed_events(journal_id,event_id)');
    await db.execute("CREATE TRIGGER financial_typed_events_no_update BEFORE UPDATE ON financial_typed_events BEGIN SELECT RAISE(ABORT, 'Events are append-only'); END");
    await db.execute("CREATE TRIGGER financial_typed_events_no_delete BEFORE DELETE ON financial_typed_events BEGIN SELECT RAISE(ABORT, 'Events are append-only'); END");
    await db.execute("CREATE TRIGGER financial_typed_events_require_movement BEFORE INSERT ON financial_typed_events WHEN NOT EXISTS (SELECT 1 FROM financial_movements WHERE journal_id = NEW.journal_id AND kind = CASE WHEN NEW.kind = 'withdrawal' THEN 'wallet_commit' ELSE 'order_commit' END) BEGIN SELECT RAISE(ABORT, 'Missing matching movement'); END");
  }

  static Future<void> _createReleaseEvents(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE financial_release_events ('
        'event_id TEXT PRIMARY KEY NOT NULL, journal_id INTEGER NOT NULL, '
        'order_id TEXT NOT NULL, amount_paise INTEGER NOT NULL CHECK(amount_paise > 0), '
        'reason TEXT NOT NULL CHECK(reason IN (\'fill\',\'cancel\',\'amend\',\'terminal\')), '
        'occurred_at_utc TEXT NOT NULL)');
    await db.execute('CREATE INDEX financial_release_revision ON financial_release_events(journal_id,event_id)');
    await db.execute("CREATE TRIGGER financial_release_no_update BEFORE UPDATE ON financial_release_events BEGIN SELECT RAISE(ABORT, 'Releases are append-only'); END");
    await db.execute("CREATE TRIGGER financial_release_no_delete BEFORE DELETE ON financial_release_events BEGIN SELECT RAISE(ABORT, 'Releases are append-only'); END");
    await db.execute("CREATE TRIGGER financial_release_require_movement BEFORE INSERT ON financial_release_events WHEN NOT EXISTS (SELECT 1 FROM financial_movements WHERE journal_id = NEW.journal_id AND kind = 'order_commit') BEGIN SELECT RAISE(ABORT, 'Missing order movement'); END");
    await db.execute('CREATE TABLE financial_replay_baseline (id INTEGER PRIMARY KEY CHECK(id = 1), journal_id INTEGER NOT NULL)');
    await db.execute('CREATE TABLE financial_reset_events (journal_id INTEGER PRIMARY KEY, settled_delta_paise INTEGER NOT NULL CHECK(settled_delta_paise <= 0))');
    await db.execute("CREATE TRIGGER financial_reset_no_update BEFORE UPDATE ON financial_reset_events BEGIN SELECT RAISE(ABORT, 'Resets are append-only'); END");
    await db.execute("CREATE TRIGGER financial_reset_no_delete BEFORE DELETE ON financial_reset_events BEGIN SELECT RAISE(ABORT, 'Resets are append-only'); END");
    await db.execute("CREATE TRIGGER financial_reset_require_movement BEFORE INSERT ON financial_reset_events WHEN NOT EXISTS (SELECT 1 FROM financial_movements WHERE journal_id = NEW.journal_id AND kind = 'wallet_commit') BEGIN SELECT RAISE(ABORT, 'Missing wallet movement'); END");
    await db.execute("CREATE TRIGGER financial_replay_baseline_no_update BEFORE UPDATE ON financial_replay_baseline BEGIN SELECT RAISE(ABORT, 'Baseline is immutable'); END");
    await db.execute("CREATE TRIGGER financial_replay_baseline_no_delete BEFORE DELETE ON financial_replay_baseline BEGIN SELECT RAISE(ABORT, 'Baseline is immutable'); END");
  }

  Future<List<Map<String, Object?>>> readReleaseEvents({int afterJournalId = 0, int limit = 100}) async {
    if (afterJournalId < 0 || limit < 1 || limit > 1000) throw ArgumentError('Invalid event cursor or limit.');
    final db = await _database();
    return db.rawQuery('SELECT * FROM financial_release_events WHERE journal_id IN '
        '(SELECT DISTINCT journal_id FROM financial_release_events WHERE journal_id > ? '
        'ORDER BY journal_id LIMIT ?) ORDER BY journal_id,event_id', [afterJournalId, limit]);
  }

  static List<LocalFundDepositDto> _newWithdrawals(
      AccountFundsStorageDto before, AccountFundsStorageDto after) {
    final existing = {for (final w in before.withdrawals) w.id: w};
    final seen = <String>{};
    final added = <LocalFundDepositDto>[];
    for (final w in after.withdrawals) {
      if (!seen.add(w.id)) throw StateError('Duplicate withdrawal ID.');
      final old = existing[w.id];
      if (old == null) {
        if (w.id.trim().isEmpty || w.bankId.trim().isEmpty ||
            !w.amount.isFinite || OrderCashLedger.paise(w.amount) <= 0) {
          throw StateError('Invalid withdrawal event.');
        }
        added.add(w);
      } else if (old.amount != w.amount || old.bankId != w.bankId ||
          !old.createdAt.isAtSameMomentAs(w.createdAt)) {
        throw StateError('Existing withdrawal records cannot be changed.');
      }
    }
    if (added.isNotEmpty) {
      if (!existing.keys.every(seen.contains) ||
          jsonEncode(before.deposits.map((d) => d.toJson()).toList()) !=
              jsonEncode(after.deposits.map((d) => d.toJson()).toList())) {
        throw StateError('Withdrawal commits cannot remove or change history.');
      }
      final total = added.fold<int>(0, (sum, w) => sum + OrderCashLedger.paise(w.amount));
      if (OrderCashLedger.paise(before.availableBalance) -
          OrderCashLedger.paise(after.availableBalance) != total) {
        throw StateError('Withdrawal events do not reconcile with wallet debit.');
      }
    }
    return added;
  }

  static int _reservation(OrderDto order) => OrderCashLedger.reservationFor(order);

  static List<Map<String, Object?>> _orderEvents(
      List<OrderDto> before, List<OrderDto> after, int revision) {
    final old = {for (final o in before) o.id: o};
    final events = <Map<String, Object?>>[];
    for (final o in after) {
      final previous = old.remove(o.id);
      final priorFills = previous?.executionFills ?? const <OrderFill>[];
      final fills = o.executionFills;
      if (previous != null && (previous.side != o.side || previous.fundId != o.fundId ||
          previous.exchange != o.exchange || previous.productType != o.productType ||
          previous.submittedFeeEstimatePaise != o.submittedFeeEstimatePaise)) {
        throw StateError('Committed order identity cannot change.');
      }
      if (fills.length < priorFills.length) throw StateError('Committed fills cannot be removed.');
      for (var i = 0; i < priorFills.length; i++) {
        if (jsonEncode(priorFills[i].toJson()) != jsonEncode(fills[i].toJson())) {
          throw StateError('Committed fills cannot change.');
        }
      }
      final identity = <String, Object?>{'order_id': o.id, 'fund_id': o.fundId,
        'exchange': o.exchange, 'product': o.productType};
      for (var i = priorFills.length; i < fills.length; i++) {
        final f = fills[i];
        if (!const {'buy','sell'}.contains(o.side) || f.quantity <= 0 ||
            !f.price.isFinite || f.price < 0 ||
            (f.price == 0 && o.orderType != 'expirySettlement') || f.valuePaise < 0 ||
            f.brokeragePaise < 0 || f.taxPaise < 0) {
          throw StateError('Invalid execution event.');
        }
        final source = jsonEncode([o.id, i]);
        final details = <String, Object?>{...identity, 'source_id': source,
          'fill_index': i, 'quantity': f.quantity, 'price_paise': OrderCashLedger.paise(f.price),
          'occurred_at_utc': f.executedAt.toUtc().toIso8601String(), 'reserved_delta_paise': 0};
        final kind = o.side == 'buy' ? 'buy_fill' : 'sell_fill';
        events.add({...details, 'event_id': jsonEncode([kind, o.id, i]), 'kind': kind,
          'amount_paise': f.valuePaise, 'settled_delta_paise': o.side == 'buy' ? -f.valuePaise : f.valuePaise});
        for (final charge in {'brokerage': f.brokeragePaise, 'tax': f.taxPaise}.entries) {
          events.add({...details, 'event_id': jsonEncode([charge.key, o.id, i]),
            'kind': charge.key, 'amount_paise': charge.value, 'settled_delta_paise': -charge.value});
        }
      }
      final increase = _reservation(o) - (previous == null ? 0 : _reservation(previous));
      if (increase > 0) {
        events.add({...identity, 'event_id': jsonEncode(['reservation', o.id, revision]),
          'kind': 'reservation', 'source_id': o.id, 'amount_paise': increase,
          'settled_delta_paise': 0, 'reserved_delta_paise': increase,
          'occurred_at_utc': o.updatedAt.toUtc().toIso8601String()});
      }
    }
    if (old.isNotEmpty) throw StateError('Committed orders cannot be removed.');
    return events;
  }

  static Future<void> _writeTypedEvents(Transaction txn, int revision,
      List<Map<String, Object?>> events, {required int expectedSettled, required int expectedReserved}) async {
    final movement = (await txn.query('financial_movements', where: 'journal_id = ?', whereArgs: [revision])).single;
    final committed = movement['at_utc'];
    final settled = events.fold<int>(0, (sum, e) => sum + (e['settled_delta_paise'] as int));
    final reserved = events.fold<int>(0, (sum, e) => sum + (e['reserved_delta_paise'] as int));
    if (settled != expectedSettled || settled != movement['settled_delta_paise'] || reserved != expectedReserved ||
        reserved < (movement['reserved_delta_paise'] as int)) {
      throw StateError('Typed events do not reconcile with committed effects.');
    }
    for (final event in events) {
      await txn.insert('financial_typed_events', {...event, 'journal_id': revision, 'committed_at_utc': committed});
    }
  }

  /// Pages include entire revisions, including all fills and fee components.
  Future<List<Map<String, Object?>>> readTypedEvents({int afterJournalId = 0, int limit = 100}) async {
    if (afterJournalId < 0 || limit < 1 || limit > 1000) throw ArgumentError('Invalid event cursor or limit.');
    final db = await _database();
    return db.rawQuery('SELECT * FROM financial_typed_events WHERE journal_id IN '
        '(SELECT DISTINCT journal_id FROM financial_typed_events WHERE journal_id > ? '
        'ORDER BY journal_id LIMIT ?) ORDER BY journal_id,event_id', [afterJournalId, limit]);
  }

  static Future<void> _ensureMovementBaseline(DatabaseExecutor txn) async {
    if ((await txn.query('financial_movements', limit: 1)).isNotEmpty) return;
    final latest = (await txn.query('financial_journal',
        orderBy: 'id DESC', limit: 1)).single;
    await _insertMovement(txn, latest, null, kind: 'opening_balance');
  }

  static Future<void> _insertMovement(DatabaseExecutor txn,
      Map<String, Object?> current, Map<String, Object?>? previous,
      {String? kind}) async {
    int delta(String key) => (current[key] as int) -
        (previous?[key] as int? ?? 0);
    await txn.insert('financial_movements', {
      'journal_id': current['id'],
      'kind': kind ?? current['kind'],
      'at_utc': current['at_utc'],
      'settled_delta_paise': delta('settled_paise'),
      'reserved_delta_paise': delta('reserved_paise'),
      'available_delta_paise': delta('available_paise'),
    });
  }

  /// Returns committed aggregate movements, oldest first within the page.
  Future<List<Map<String, Object?>>> readFinancialMovements({
    int afterJournalId = 0, int limit = 100,
  }) async {
    if (afterJournalId < 0) throw ArgumentError.value(afterJournalId);
    if (limit < 1 || limit > 1000) throw ArgumentError.value(limit);
    final db = await _database();
    return db.query('financial_movements', where: 'journal_id > ?',
        whereArgs: [afterJournalId], orderBy: 'journal_id ASC', limit: limit);
  }

  static Future<String> _payload(DatabaseExecutor db, String table) async {
    final rows = await db.query(table, where: 'id = 1');
    return rows.single['payload'] as String;
  }

  static Future<(AccountFundsStorageDto, List<OrderDto>)> _readPair(
      DatabaseExecutor db) async {
    final wallet = AccountFundsStorageDto.fromJson(
        jsonDecode(await _payload(db, 'wallet_snapshot')) as Map<String, dynamic>);
    final orders = _decode(await _payload(db, 'order_snapshot'));
    return (wallet, orders);
  }

  static Future<(AccountFundsStorageDto, List<OrderDto>)> _readCommittedPair(DatabaseExecutor db) async {
    final latest = (await db.query('financial_journal', orderBy: 'id DESC', limit: 1)).single;
    return (AccountFundsStorageDto.fromJson(jsonDecode(latest['wallet_payload'] as String) as Map<String, dynamic>),
      _decode(latest['order_payload'] as String));
  }

  /// Consistent committed read, never mixes wallet and order revisions.
  Future<(AccountFundsStorageDto, List<OrderDto>)> readFinancialState() async {
    final db = await _database();
    return db.transaction(_readCommittedPair);
  }

  static int _available(AccountFundsStorageDto wallet, List<OrderDto> orders) =>
      OrderCashLedger(orders).availablePaise(OrderCashLedger.paise(wallet.availableBalance));

  static Future<int> _journal(DatabaseExecutor txn, String kind, {int? previousAvailable}) async {
    final (wallet, orders) = await _readPair(txn);
    final ledger = OrderCashLedger(orders);
    final cash = OrderCashLedger.paise(wallet.availableBalance);
    final available = ledger.availablePaise(cash);
    // Existing legacy deficits remain visible and may be reduced, never worsened.
    if (previousAvailable != null && available < 0 && available < previousAvailable) {
      throw StateError('Financial mutation would increase an unreserved cash deficit.');
    }
    final prior = await txn.query('financial_journal', orderBy: 'id DESC', limit: 1);
    final record = <String, Object?>{
      'kind': kind,
      'at_utc': DateTime.now().toUtc().toIso8601String(),
      'order_payload': await _payload(txn, 'order_snapshot'),
      'wallet_payload': await _payload(txn, 'wallet_snapshot'),
      'settled_paise': cash + ledger.settledPaise,
      'reserved_paise': ledger.reservedPaise,
      'available_paise': available,
    };
    final id = await txn.insert('financial_journal', record);
    await _insertMovement(txn, {...record, 'id': id},
        prior.isEmpty ? null : prior.single,
        kind: prior.isEmpty ? 'opening_balance' : null);
    return id;
  }

  /// Local diagnostic only; contains sensitive simulated financial records.
  Future<List<Map<String, Object?>>> readFinancialJournal({int limit = 100}) async {
    if (limit < 1 || limit > 1000) throw ArgumentError.value(limit, 'limit');
    final db = await _database();
    return db.query('financial_journal', orderBy: 'id DESC', limit: limit);
  }

  static Future<void> _commit(Database db, Future<void> Function(Transaction) mutate) async {
    await db.transaction((txn) async {
      final prior = (await txn.query('financial_journal', orderBy: 'id DESC', limit: 1)).single;
      if (prior['order_payload'] != await _payload(txn, 'order_snapshot') ||
          prior['wallet_payload'] != await _payload(txn, 'wallet_snapshot')) {
        throw StateError('Financial snapshots differ from journal.');
      }
      await _verifyRequests(txn);
      await mutate(txn);
      await _verifyReplay(txn);
      await _verifyRequests(txn);
    });
  }

  // Verify aggregate movement replay from the original opening balance, and
  // typed events for revisions after the v7 checkpoint. Older revisions had
  // no typed releases; never invent historical events during migration.
  static Future<void> _verifyReplay(DatabaseExecutor txn) async {
    final latest = (await txn.query('financial_journal', orderBy: 'id DESC', limit: 1)).single;
    final sums = (await txn.rawQuery('SELECT SUM(settled_delta_paise) AS s, '
        'SUM(reserved_delta_paise) AS r, SUM(available_delta_paise) AS a FROM financial_movements')).single;
    if (sums['s'] != latest['settled_paise'] || sums['r'] != latest['reserved_paise'] ||
        sums['a'] != latest['available_paise']) throw StateError('Financial movement replay mismatch.');
    final checkpoint = (await txn.query('financial_replay_baseline')).single['journal_id'];
    final mismatches = await txn.rawQuery('SELECT m.journal_id FROM financial_movements m '
        "WHERE m.journal_id > ? AND m.kind = 'order_commit' AND ("
        'm.settled_delta_paise != COALESCE((SELECT SUM(e.settled_delta_paise) FROM financial_typed_events e WHERE e.journal_id=m.journal_id),0) OR '
        'm.reserved_delta_paise != COALESCE((SELECT SUM(e.reserved_delta_paise) FROM financial_typed_events e WHERE e.journal_id=m.journal_id),0) '
        '- COALESCE((SELECT SUM(r.amount_paise) FROM financial_release_events r WHERE r.journal_id=m.journal_id),0)) LIMIT 1', [checkpoint]);
    if (mismatches.isNotEmpty) throw StateError('Typed order event replay mismatch.');
    final walletMismatches = await txn.rawQuery('SELECT m.journal_id FROM financial_movements m '
        "WHERE m.journal_id > ? AND m.kind = 'wallet_commit' AND ("
        'm.reserved_delta_paise != 0 OR m.settled_delta_paise != '
        'COALESCE((SELECT SUM(d.amount_paise) FROM financial_deposit_events d WHERE d.journal_id=m.journal_id),0) + '
        'COALESCE((SELECT SUM(e.settled_delta_paise) FROM financial_typed_events e WHERE e.journal_id=m.journal_id),0) + '
        'COALESCE((SELECT SUM(r.settled_delta_paise) FROM financial_reset_events r WHERE r.journal_id=m.journal_id),0)) LIMIT 1', [checkpoint]);
    if (walletMismatches.isNotEmpty) throw StateError('Typed wallet event replay mismatch.');
    final (replayedSettled, replayedReserved) = await _replayBalances(txn);
    if (replayedSettled != latest['settled_paise'] || replayedReserved != latest['reserved_paise']) {
      throw StateError('Typed balance replay mismatch.');
    }
    final (wallet, orders) = await _readPair(txn);
    final baseline = (await txn.query('financial_journal', where: 'id = ?', whereArgs: [checkpoint])).single;
    final baselineFills = _fillRows(_decode(baseline['order_payload'] as String));
    String fillKey(Map<String, Object?> row) => jsonEncode([row['order_id'], row['fill_index']]);
    final existingKeys = baselineFills.map(fillKey).toSet();
    final expectedFills = {for (final f in _fillRows(orders)) if (!existingKeys.contains(fillKey(f))) fillKey(f): f};
    final recordedFills = await txn.query('financial_typed_events', where: "journal_id > ? AND kind IN ('buy_fill','sell_fill')", whereArgs: [checkpoint]);
    for (final f in recordedFills) {
      final expected = expectedFills.remove(fillKey(f));
      if (expected == null || ['fund_id', 'exchange', 'product', 'kind', 'quantity', 'price_paise', 'amount_paise', 'occurred_at_utc'].any((k) => expected[k] != f[k])) {
        throw StateError('Fill event identity or value mismatch.');
      }
    }
    if (expectedFills.isNotEmpty) throw StateError('Missing fill events.');
    // Verify each charge against the original committed fill, never today's rates.
    final expectedCharges = <String, int>{};
    for (final order in orders) {
      for (var i = 0; i < order.executionFills.length; i++) {
        if (existingKeys.contains(jsonEncode([order.id, i]))) continue;
        final fill = order.executionFills[i];
        expectedCharges[jsonEncode(['brokerage', order.id, i])] = fill.brokeragePaise;
        expectedCharges[jsonEncode(['tax', order.id, i])] = fill.taxPaise;
      }
    }
    final recordedCharges = await txn.query('financial_typed_events',
      where: "journal_id > ? AND kind IN ('brokerage','tax')", whereArgs: [checkpoint]);
    for (final event in recordedCharges) {
      final key = jsonEncode([event['kind'], event['order_id'], event['fill_index']]);
      final expected = expectedCharges.remove(key);
      if (expected == null || event['event_id'] != key ||
          event['amount_paise'] != expected || event['settled_delta_paise'] != -expected) {
        throw StateError('Fill charge event mismatch.');
      }
    }
    if (expectedCharges.isNotEmpty) throw StateError('Missing fill charge events.');

    // Aggregate reservation sums alone cannot detect a hold assigned to
    // the wrong order. Replay each order from its opening checkpoint.
    final expectedHolds = <String, int>{
      for (final o in orders) o.id: _reservation(o),
    };
    final holds = <String, int>{
      for (final o in _decode(baseline['order_payload'] as String))
        o.id: _reservation(o),
    };
    final changes = await txn.rawQuery(
        "SELECT order_id, SUM(delta) AS delta FROM ("
        "SELECT order_id, reserved_delta_paise AS delta FROM financial_typed_events "
        "WHERE journal_id > ? AND kind = 'reservation' "
        "UNION ALL SELECT order_id, -amount_paise AS delta FROM financial_release_events "
        "WHERE journal_id > ?) GROUP BY order_id", [checkpoint, checkpoint]);
    for (final change in changes) {
      final id = change['order_id'];
      if (id is! String || !expectedHolds.containsKey(id)) {
        throw StateError('Reservation event has no committed order.');
      }
      holds[id] = (holds[id] ?? 0) + (change['delta'] as int);
    }
    if (holds.keys.any((id) => !expectedHolds.containsKey(id)) ||
        expectedHolds.entries.any((e) => (holds[e.key] ?? 0) != e.value)) {
      throw StateError('Order reservation replay mismatch.');
    }

    PositionInventory.validateScopedOrders(orders);
    final projected = await _replayPositions(txn);
    final expected = _projectPositions(_fillRows(orders));
    if (projected.length != expected.length || expected.entries.any((e) => projected[e.key] != e.value)) {
      throw StateError('Position event replay mismatch.');
    }
    final ledger = OrderCashLedger(orders);
    final cash = OrderCashLedger.paise(wallet.availableBalance);
    if (cash + ledger.settledPaise != latest['settled_paise'] || ledger.reservedPaise != latest['reserved_paise'] ||
        ledger.availablePaise(cash) != latest['available_paise']) throw StateError('Financial projection mismatch.');
  }

  static List<Map<String, Object?>> _fillRows(List<OrderDto> orders) => [
    for (final o in orders)
      for (var i = 0; i < o.executionFills.length; i++)
        {'order_id': o.id, 'fill_index': i, 'fund_id': o.fundId,
          'exchange': o.exchange, 'product': o.productType, 'product_scoped': o.productScoped,
          'kind': o.side == 'buy' ? 'buy_fill' : 'sell_fill',
          'price_paise': OrderCashLedger.paise(o.executionFills[i].price),
          'quantity': o.executionFills[i].quantity, 'amount_paise': o.executionFills[i].valuePaise,
          'order_created_at': o.createdAt.toUtc().toIso8601String(),
          'occurred_at_utc': o.executionFills[i].executedAt.toUtc().toIso8601String()},
  ];

  // Immutable per-order scope preserves legacy replay. Product-scoped orders
  // use a separate key for each product; live quote identity remains shared.
  static Map<String, (int, int)> _projectPositions(List<Map<String, Object?>> rows) {
    rows.sort((a, b) {
      final time = DateTime.parse(a['occurred_at_utc'] as String).compareTo(DateTime.parse(b['occurred_at_utc'] as String));
      if (time != 0) return time;
      final creation = DateTime.parse(a['order_created_at'] as String).compareTo(DateTime.parse(b['order_created_at'] as String));
      if (creation != 0) return creation;
      final order = (a['order_id'] as String).compareTo(b['order_id'] as String);
      return order != 0 ? order : (a['fill_index'] as int).compareTo(b['fill_index'] as int);
    });
    final positions = <String, (int, int)>{};
    for (final row in rows) {
      final key = PositionIdentity(fundId: row['fund_id'] as String,
          exchange: TradeExchange.parse(row['exchange'] as String),
          product: row['product_scoped'] == true ? row['product'] as String : null).encoded;
      final (quantity, cost) = positions[key] ?? (0, 0);
      final size = row['quantity'] as int;
      final value = row['amount_paise'] as int;
      final kind = row['kind'];
      if (kind != 'buy_fill' && kind != 'sell_fill') {
        throw StateError('Invalid replay fill kind.');
      }
      if (size <= 0 || value < 0) throw StateError('Invalid replay fill.');
      final next = PositionCostBasis(quantity: quantity, costPaise: cost)
          .applyFill(isBuy: kind == 'buy_fill', units: size, valuePaise: value)
          .position;
      if (next.quantity == 0) {
        positions.remove(key);
      } else {
        positions[key] = (next.quantity, next.costPaise);
      }
    }
    return positions;
  }

  static Future<Map<String, (int, int)>> _replayPositions(DatabaseExecutor txn) async {
    final checkpoint = (await txn.query('financial_replay_baseline')).single['journal_id'];
    final baseline = (await txn.query('financial_journal', where: 'id = ?', whereArgs: [checkpoint])).single;
    final rows = _fillRows(_decode(baseline['order_payload'] as String));
    final (_, orders) = await _readCommittedPair(txn);
    final metadata = {for (final o in orders) o.id: o};
    final events = await txn.query('financial_typed_events',
        where: "journal_id > ? AND kind IN ('buy_fill','sell_fill')", whereArgs: [checkpoint]);
    for (final e in events) {
      final order = metadata[e['order_id']];
      if (order == null) throw StateError('Replay fill has no order metadata.');
      rows.add({...e, 'order_created_at': order.createdAt.toUtc().toIso8601String(),
        'product_scoped': order.productScoped});
    }
    return _projectPositions(rows);
  }

  /// Event projection of long-only positions. JSON keys contain fund and
  /// exchange, plus product for scoped orders; values are units and cost in paise.
  Future<Map<String, (int, int)>> readLedgerPositions() async {
    final db = await _database();
    return db.transaction(_replayPositions);
  }

  static Future<(int, int)> _replayBalances(DatabaseExecutor txn) async {
    final checkpoint = (await txn.query('financial_replay_baseline')).single['journal_id'];
    final baseline = (await txn.query('financial_journal', where: 'id = ?', whereArgs: [checkpoint])).single;
    final typed = (await txn.rawQuery('SELECT COALESCE(SUM(settled_delta_paise),0) AS settled, '
        'COALESCE(SUM(reserved_delta_paise),0) AS reserved FROM financial_typed_events WHERE journal_id > ?', [checkpoint])).single;
    final deposits = (await txn.rawQuery('SELECT COALESCE(SUM(amount_paise),0) AS amount FROM financial_deposit_events WHERE journal_id > ?', [checkpoint])).single['amount'] as int;
    final releases = (await txn.rawQuery('SELECT COALESCE(SUM(amount_paise),0) AS amount FROM financial_release_events WHERE journal_id > ?', [checkpoint])).single['amount'] as int;
    final resets = (await txn.rawQuery('SELECT COALESCE(SUM(settled_delta_paise),0) AS amount FROM financial_reset_events WHERE journal_id > ?', [checkpoint])).single['amount'] as int;
    return ((baseline['settled_paise'] as int) + (typed['settled'] as int) + deposits + resets,
        (baseline['reserved_paise'] as int) + (typed['reserved'] as int) - releases);
  }

  /// Authoritative financial read for account screens and order risk previews.
  /// Replay from the immutable v7 checkpoint and subsequent typed events.
  Future<AccountFundsStorageDto> readLedgerAccount() async {
    final db = await _database();
    return db.transaction((txn) async {
      final (settled, reserved) = await _replayBalances(txn);
      final positions = await _replayPositions(txn);
      final (wallet, _) = await _readCommittedPair(txn);
      final utilised = positions.values.fold<int>(0, (total, position) => total + position.$2);
      return AccountFundsStorageDto(availableBalance: (settled - reserved) / 100,
          settledBalance: settled / 100, reservedBalance: reserved / 100,
          utilisedBalance: utilised / 100, deposits: wallet.deposits,
          withdrawals: wallet.withdrawals, primaryBankId: wallet.primaryBankId);
    });
  }

  /// Position metadata and replayed economic quantities from the same revision.
  Future<(List<OrderDto>, Map<String, (int, int)>)> readLedgerPositionState() async {
    final db = await _database();
    return db.transaction((txn) async {
      final (_, orders) = await _readCommittedPair(txn);
      return (orders, await _replayPositions(txn));
    });
  }

  /// Cash and open position cost bases from the same committed revision.
  Future<(int, int, Map<String, (int, int)>)> readLedgerValuationState() async {
    final db = await _database();
    return db.transaction((txn) async {
      final (settled, reserved) = await _replayBalances(txn);
      return (settled, reserved, await _replayPositions(txn));
    });
  }

  static Future<void> _createNavSnapshots(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE portfolio_nav_snapshots (session_date TEXT PRIMARY KEY NOT NULL, captured_at TEXT NOT NULL, journal_id INTEGER NOT NULL CHECK(journal_id > 0), equity_paise INTEGER, payload TEXT NOT NULL CHECK(length(payload) > 0))');
    await db.execute("CREATE TRIGGER portfolio_nav_require_journal BEFORE INSERT ON portfolio_nav_snapshots WHEN NOT EXISTS (SELECT 1 FROM financial_journal WHERE id = NEW.journal_id) BEGIN SELECT RAISE(ABORT, 'Missing NAV journal'); END");
    await db.execute("CREATE TRIGGER portfolio_nav_no_update BEFORE UPDATE ON portfolio_nav_snapshots BEGIN SELECT RAISE(ABORT, 'NAV snapshot is immutable'); END");
    await db.execute("CREATE TRIGGER portfolio_nav_no_delete BEFORE DELETE ON portfolio_nav_snapshots BEGIN SELECT RAISE(ABORT, 'NAV snapshot is immutable'); END");
  }

  /// Close-window observation, not an exchange closing price. No backfill.
  /// Journal, cash and inventory are read within one SQLite transaction.
  Future<bool> capturePortfolioClose(Map<String, LivePriceTick> quotes) async {
    final db = await _database();
    return db.transaction((txn) async {
      final now = DateTime.now().toUtc();
      final day = DemoMarketRules.sessionDate(now);
      final close = DemoMarketRules.regularClose(now);
      if (!DemoMarketRules.tradingDay(day) || now.isBefore(close) ||
          now.difference(close) > const Duration(seconds: 10)) return false;
      final date = day.toIso8601String().substring(0, 10);
      if ((await txn.query('portfolio_nav_snapshots', where: 'session_date = ?', whereArgs: [date])).isNotEmpty) return false;
      final revision = (await txn.query('financial_journal', orderBy: 'id DESC', limit: 1)).single['id'] as int;
      final (settled, reserved) = await _replayBalances(txn);
      final positions = await _replayPositions(txn);
      final (_, orders) = await _readCommittedPair(txn);
      final marks = <String,int>{};
      for (final key in positions.keys) {
        final market = PositionIdentity.fromEncoded(key).marketKey;
        final tick = quotes[market];
        final mark = PositionValuation.freshMark(tick, market, now);
        if (mark != null && tick != null && !tick.timestamp.isAfter(close) &&
            DemoMarketRules.regularSession(tick.timestamp)) marks[key] = mark;
      }
      final value = PositionValuation.account(settledPaise: settled, reservedPaise: reserved, positions: positions, marks: marks);
      final flows = (await txn.rawQuery("SELECT COALESCE(SUM(CASE WHEN kind = 'deposit' THEN amount_paise ELSE -amount_paise END),0) AS total FROM financial_wallet_requests WHERE journal_id <= ?", [revision])).single['total'] as int;
      final resets = (await txn.rawQuery('SELECT COALESCE(SUM(settled_delta_paise),0) AS total, COUNT(*) AS count FROM financial_reset_events WHERE journal_id <= ?', [revision])).single; 
      final fees = orders.expand((o) => o.executionFills).fold<int>(0, (sum,f) => sum + f.chargesPaise);
      await txn.insert('portfolio_nav_snapshots', {'session_date':date, 'captured_at':now.toIso8601String(), 'journal_id':revision, 'equity_paise':value.equityPaise,
        'payload':jsonEncode({'settled':settled, 'reserved':reserved, 'fees':fees, 'externalFlows':flows, 'resetAdjustments':resets['total'], 'resetCount':resets['count'], 'liabilities':0,
          'positions':{for(final e in positions.entries)e.key:[e.value.$1,e.value.$2]}, 'marks':marks, 'missing':value.missingMarks})});
      return true;
    });
  }

  Future<List<Map<String, Object?>>> readPortfolioCloseHistory() async {
    final db = await _database();
    return db.query('portfolio_nav_snapshots', orderBy:'session_date DESC', limit: 365);
  }

  /// Read a stable page of typed events after the replay checkpoint.
  /// The limit counts journal revisions, not individual events. Empty
  /// revisions are retained via nextCursor; no financial payload is exported.
  Future<({int checkpoint, int nextCursor, int throughRevision,
      List<Map<String, Object?>> events})> readFinancialEventHistory({
    int? afterJournalId, int limit = 50, int? throughRevision,
  }) async {
    if ((afterJournalId ?? 0) < 0 || limit < 1 || limit > 1000 ||
        (throughRevision ?? 0) < 0) {
      throw ArgumentError('Invalid history cursor or limit.');
    }
    final db = await _database();
    return db.transaction((txn) async {
      final checkpoint = (await txn.query('financial_replay_baseline')).single['journal_id'] as int;
      final latest = (await txn.query('financial_journal', columns: ['id'],
          orderBy: 'id DESC', limit: 1)).single['id'] as int;
      final upper = throughRevision ?? latest;
      final cursor = afterJournalId == null || afterJournalId < checkpoint
          ? checkpoint : afterJournalId;
      if (upper > latest || upper < cursor) throw ArgumentError('Invalid history revision range.');
      final revisions = await txn.query('financial_journal', columns: ['id'],
          where: 'id > ? AND id <= ?', whereArgs: [cursor, upper], orderBy: 'id', limit: limit);
      final end = revisions.isEmpty ? upper : revisions.last['id'] as int;
      final events = await txn.rawQuery(
          "SELECT journal_id, event_id, kind, source_id, order_id, fund_id, exchange, product, "
          "fill_index, quantity, price_paise, amount_paise, settled_delta_paise, reserved_delta_paise, occurred_at_utc "
          "FROM financial_typed_events WHERE journal_id > ? AND journal_id <= ? "
          "UNION ALL SELECT journal_id, deposit_id, 'deposit', deposit_id, NULL, NULL, NULL, NULL, NULL, NULL, NULL, "
          "amount_paise, amount_paise, 0, created_at_utc FROM financial_deposit_events WHERE journal_id > ? AND journal_id <= ? "
          "UNION ALL SELECT journal_id, event_id, 'release', order_id, order_id, NULL, NULL, NULL, NULL, NULL, NULL, "
          "amount_paise, 0, -amount_paise, occurred_at_utc FROM financial_release_events WHERE journal_id > ? AND journal_id <= ? "
          "UNION ALL SELECT r.journal_id, CAST(r.journal_id AS TEXT), 'reset', CAST(r.journal_id AS TEXT), NULL, NULL, NULL, NULL, NULL, NULL, NULL, "
          "-r.settled_delta_paise, r.settled_delta_paise, 0, j.at_utc FROM financial_reset_events r JOIN financial_journal j ON j.id = r.journal_id "
          "WHERE r.journal_id > ? AND r.journal_id <= ? ORDER BY journal_id, kind, event_id",
          [cursor, end, cursor, end, cursor, end, cursor, end]);
      final balances = await txn.query('financial_journal',
        columns: ['id', 'settled_paise', 'reserved_paise', 'available_paise'],
        where: 'id > ? AND id <= ?', whereArgs: [cursor, end]);
      final byRevision = {for (final row in balances) row['id']: row};
      return (checkpoint: checkpoint, nextCursor: end, throughRevision: upper,
        events: [for (final event in events) {
          ...event,
          'settled_after_paise': byRevision[event['journal_id']]!['settled_paise'],
          'reserved_after_paise': byRevision[event['journal_id']]!['reserved_paise'],
          'available_after_paise': byRevision[event['journal_id']]!['available_paise'],
        }]);
    });
  }

  /// Read-only audit of the current committed revision. Throws on a mismatch;
  /// callers must not interpret a failure as a zero balance.
  Future<({int revision, int settledPaise, int reservedPaise,
      int availablePaise, int openPositionCount, int brokeragePaise,
      int taxPaise, Map<String, int> reservedByProductPaise})> readFinancialAudit() async {
    final db = await _database();
    return db.transaction((txn) async {
      await _verifySnapshotIdentity(txn);
      await _verifyReplay(txn);
      await _verifyRequests(txn);
      final latest = (await txn.query('financial_journal', orderBy: 'id DESC', limit: 1)).single;
      final (_, orders) = await _readCommittedPair(txn);
      final positions = await _replayPositions(txn);
      var brokerage = 0;
      var tax = 0;
      for (final order in orders) {
        for (final fill in order.executionFills) {
          brokerage += fill.brokeragePaise;
          tax += fill.taxPaise;
        }
      }
      return (revision: latest['id'] as int, settledPaise: latest['settled_paise'] as int,
          reservedPaise: latest['reserved_paise'] as int, availablePaise: latest['available_paise'] as int,
          openPositionCount: positions.length, brokeragePaise: brokerage, taxPaise: tax,
          reservedByProductPaise: OrderCashLedger(orders).reservedByProductPaise);
    });
  }

  /// Explicit full SQLite integrity check, not run on every financial write.
  Future<void> verifyDatabaseIntegrity() async {
    final db = await _database();
    await db.transaction((txn) async {
      final result = await txn.rawQuery('PRAGMA integrity_check');
      if (result.length != 1 || result.single.values.single != 'ok') {
        throw StateError('Financial database integrity check failed.');
      }
      await _verifySnapshotIdentity(txn);
      await _verifyReplay(txn);
      await _verifyRequests(txn);
      await _verifyWalletRequests(txn);
    });
  }

  Future<void> verifyFinancialReplay() async {
    final db = await _database();
    await db.transaction(_verifyReplay);
  }

  Future<AccountFundsStorageDto> readWallet() async {
    final db = await _database();
    final (wallet, _) = await db.transaction(_readCommittedPair);
    return wallet;
  }

  Future<void> writeWallet(AccountFundsStorageDto wallet) async {
    final db = await _database();
    await _commit(db, (txn) async {
      final (beforeWallet, beforeOrders) = await _readPair(txn);
      final deposits = _newDeposits(beforeWallet, wallet);
      final withdrawals = _newWithdrawals(beforeWallet, wallet);
      final reset = beforeOrders.isEmpty && wallet.deposits.isEmpty &&
          wallet.withdrawals.isEmpty && wallet.availableBalance == 0;
      if (!reset && (wallet.deposits.length < beforeWallet.deposits.length ||
          wallet.withdrawals.length < beforeWallet.withdrawals.length)) {
        throw StateError('Wallet history can only be removed by an eligible reset.');
      }
      if (!reset && deposits.isEmpty && withdrawals.isEmpty &&
          OrderCashLedger.paise(wallet.availableBalance) != OrderCashLedger.paise(beforeWallet.availableBalance)) {
        throw StateError('Wallet cash change has no transfer event.');
      }
      final count = await txn.update('wallet_snapshot', {'payload': jsonEncode(wallet.toJson())}, where: 'id = 1');
      if (count != 1) throw StateError('Missing wallet snapshot.');
      final journalId = await _journal(txn, 'wallet_commit', previousAvailable: _available(beforeWallet, beforeOrders));
      for (final deposit in deposits) {
        await _registerWalletRequest(txn, 'deposit', deposit, journalId);
      }
      for (final withdrawal in withdrawals) {
        await _registerWalletRequest(txn, 'withdrawal', withdrawal, journalId);
      }
      if (reset && OrderCashLedger.paise(beforeWallet.availableBalance) != 0) {
        await txn.insert('financial_reset_events', {'journal_id': journalId,
          'settled_delta_paise': -OrderCashLedger.paise(beforeWallet.availableBalance)});
      }
      final committed = (await txn.query('financial_journal',
          columns: ['at_utc'], where: 'id = ?', whereArgs: [journalId])).single;
      final withdrawalEvents = <Map<String, Object?>>[
        for (final w in withdrawals) {
          'event_id': jsonEncode(['withdrawal', w.id]), 'kind': 'withdrawal',
          'source_id': w.id, 'bank_id': w.bankId,
          'amount_paise': OrderCashLedger.paise(w.amount),
          'settled_delta_paise': -OrderCashLedger.paise(w.amount), 'reserved_delta_paise': 0,
          'occurred_at_utc': w.createdAt.toUtc().toIso8601String(),
        },
      ];
      if (withdrawals.isNotEmpty) {
        await _writeTypedEvents(txn, journalId, withdrawalEvents,
          expectedSettled: OrderCashLedger.paise(wallet.availableBalance) - OrderCashLedger.paise(beforeWallet.availableBalance), expectedReserved: 0);
      }
      for (final deposit in deposits) {
        await txn.insert('financial_deposit_events', {
          'deposit_id': deposit.id,
          'journal_id': journalId,
          'bank_id': deposit.bankId,
          'amount_paise': OrderCashLedger.paise(deposit.amount),
          'created_at_utc': deposit.createdAt.toUtc().toIso8601String(),
          'committed_at_utc': committed['at_utc'],
        });
      }
    });
  }

  static String _encode(List<OrderDto> orders) => jsonEncode({'orders': orders.map((o) => o.toJson()).toList()});
  static List<OrderDto> _decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> || decoded['orders'] is! List) {
      throw const FormatException('Invalid order book document.');
    }
    return List<OrderDto>.unmodifiable((decoded['orders'] as List).map((value) {
      if (value is! Map<String, dynamic>) throw const FormatException('Invalid order entry.');
      return OrderDto.fromJson(value);
    }));
  }

  @override
  Future<List<OrderDto>> getOrders() async {
    try {
      final db = await _database();
      final (_, orders) = await db.transaction(_readCommittedPair);
      return orders;
    } on Object catch (error) {
      throw OrderBookDataException('Unable to read orders.', error);
    }
  }

  @override
  Future<void> saveOrders(List<OrderDto> orders) async {
    await _saveOrders(orders);
  }

  @override
  Future<OrderMutationReceipt> saveOrdersWithRequest(List<OrderDto> previous,
      List<OrderDto> orders, {required String requestId, required String fingerprint}) async {
    _validateMutationIdentity(requestId, fingerprint);
    return (await _saveOrders(orders, previous: previous, requestId: requestId, fingerprint: fingerprint))!;
  }

  Future<OrderMutationReceipt?> _saveOrders(List<OrderDto> orders,
      {List<OrderDto>? previous, String? requestId, String? fingerprint}) async {
    OrderMutationReceipt? receipt;
    try {
      if (orders.map((o) => o.id).toSet().length != orders.length) {
        throw const OrderBookDataException('Order IDs must be unique.');
      }
      final payload = _encode(orders);
      final db = await _database();
      await _commit(db, (txn) async {
        final (beforeWallet, beforeOrders) = await _readPair(txn);
        final priorIds = beforeOrders.map((o) => o.id).toSet();
        PositionInventory.validateTransition(beforeOrders, orders);
        if (requestId != null) {
          final existing = await txn.query('financial_order_mutation_requests',
              where: 'request_id = ?', whereArgs: [requestId], limit: 1);
          if (existing.isNotEmpty) throw StateError('Order modification already committed; retry with the original ID.');
          if (_encode(_normalizedOrders(beforeOrders)) != _encode(previous!)) {
            throw StateError('Committed order book changed. Reload before retrying.');
          }
          if (orders.length != priorIds.length || !orders.every((o) => priorIds.contains(o.id))) {
            throw StateError('Order modifications cannot add or remove orders.');
          }
        }
        for (final order in orders) {
          if (!priorIds.contains(order.id)) await _registerRequest(txn, order);
        }
        final changed = await txn.update('order_snapshot', {'payload': payload}, where: 'id = 1');
        if (changed != 1) throw StateError('Missing committed order snapshot.');
        final revision = await _journal(txn, 'order_commit', previousAvailable: _available(beforeWallet, beforeOrders));
        final events = _orderEvents(beforeOrders, orders, revision);
        final oldById = {for (final o in beforeOrders) o.id: o};
        var increased = 0;
        var released = 0;
        for (final o in orders) {
          final previous = oldById[o.id];
          final delta = _reservation(o) - (previous == null ? 0 : _reservation(previous));
          if (delta > 0) increased += delta;
          if (delta < 0) {
            released -= delta;
            await txn.insert('financial_release_events', {
              'event_id': jsonEncode(['release', o.id, revision]),
              'journal_id': revision, 'order_id': o.id,
              'amount_paise': -delta,
              'reason': o.filledQuantity > (previous?.filledQuantity ?? 0) ? 'fill' :
                  o.status == 'cancelled' ? 'cancel' : OrderCashLedger.isActive(o.status) ? 'amend' : 'terminal',
              'occurred_at_utc': o.updatedAt.toUtc().toIso8601String(),
            });
          }
        }
        if (increased - released != OrderCashLedger(orders).reservedPaise - OrderCashLedger(beforeOrders).reservedPaise) {
          throw StateError('Reservation releases do not reconcile.');
        }
        await _writeTypedEvents(txn, revision, events,
          expectedSettled: OrderCashLedger(orders).settledPaise - OrderCashLedger(beforeOrders).settledPaise,
          expectedReserved: increased);
        if (requestId != null) {
          final changedCount = orders.where((o) =>
              jsonEncode(o.toJson()) != jsonEncode(previous!.firstWhere((p) => p.id == o.id).toJson())).length;
          await txn.insert('financial_order_mutation_requests', {
            'request_id': requestId, 'fingerprint': fingerprint!,
            'changed_count': changedCount, 'journal_id': revision,
          });
          receipt = OrderMutationReceipt(requestId: requestId, revision: revision,
              changedCount: changedCount, orders: orders);
        }
      });
      return receipt;
    } on OrderBookDataException { rethrow; }
    on Object catch (error) { throw OrderBookDataException('Unable to save orders.', error); }
  }
}
