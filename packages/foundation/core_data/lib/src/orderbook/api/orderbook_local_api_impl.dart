import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:sqflite/sqflite.dart';

import '../../cache/key_value_storage.dart';
import '../../account_funds/models/account_funds_storage_dto.dart';
import '../exceptions/orderbook_data_exception.dart';
import '../models/order_dto.dart';
import 'orderbook_local_api.dart';

/// A single committed SQLite snapshot is the authority for orders, fills and
/// their derived cash/position effects. Legacy secure storage is migrated once.
@LazySingleton(as: OrderBookLocalApi)
final class OrderBookLocalApiImpl implements OrderBookLocalApi {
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

  Future<Database> _open() async {
    final path = '${await getDatabasesPath()}/local_trade_orders.db';
    final db = await openDatabase(path, version: 2,
      onUpgrade: (db, old, _) async {
        if (old < 2) await db.execute('CREATE TABLE wallet_snapshot (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
      },
      onConfigure: (db) async { await db.execute('PRAGMA synchronous = FULL'); },
      onCreate: (db, _) async {
        await db.execute('CREATE TABLE order_snapshot (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
        await db.execute('CREATE TABLE wallet_snapshot (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
      });
    try {
      await db.transaction((txn) async {
        if ((await txn.query('wallet_snapshot', where: 'id = 1')).isEmpty) {
          final legacyWallet = await _storage.getString('trading_account_funds_v1');
          final wallet = legacyWallet == null || legacyWallet.trim().isEmpty ? AccountFundsStorageDto.empty() : AccountFundsStorageDto.fromJson(jsonDecode(legacyWallet) as Map<String, dynamic>);
          await txn.insert('wallet_snapshot', {'id': 1, 'payload': jsonEncode(wallet.toJson())});
        }
        if ((await txn.query('order_snapshot', where: 'id = 1')).isNotEmpty) return;
        final legacy = await _storage.getString(storageKey);
        final orders = legacy == null || legacy.trim().isEmpty ? <OrderDto>[] : _decode(legacy);
        await txn.insert('order_snapshot', {'id': 1, 'payload': _encode(orders)});
      });
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  Future<AccountFundsStorageDto> readWallet() async {
    final db = await _database();
    final rows = await db.query('wallet_snapshot', where: 'id = 1');
    return AccountFundsStorageDto.fromJson(jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>);
  }

  Future<void> writeWallet(AccountFundsStorageDto wallet) async {
    final db = await _database();
    await db.transaction((txn) async {
      final count = await txn.update('wallet_snapshot', {'payload': jsonEncode(wallet.toJson())}, where: 'id = 1');
      if (count != 1) throw StateError('Missing wallet snapshot.');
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
      final rows = await db.query('order_snapshot', where: 'id = 1');
      return _decode(rows.single['payload'] as String);
    } on Object catch (error) {
      throw OrderBookDataException('Unable to read orders.', error);
    }
  }

  @override
  Future<void> saveOrders(List<OrderDto> orders) async {
    try {
      if (orders.map((o) => o.id).toSet().length != orders.length) {
        throw const OrderBookDataException('Order IDs must be unique.');
      }
      final payload = _encode(orders);
      final db = await _database();
      await db.transaction((txn) async {
        final changed = await txn.update('order_snapshot', {'payload': payload}, where: 'id = 1');
        if (changed != 1) throw StateError('Missing committed order snapshot.');
      });
    } on OrderBookDataException { rethrow; }
    on Object catch (error) { throw OrderBookDataException('Unable to save orders.', error); }
  }
}
