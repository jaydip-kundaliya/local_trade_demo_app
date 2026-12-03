import '../../error/app_error_reporter.dart';
import 'package:sqflite/sqflite.dart';

import '../../live_price/models/live_price_tick.dart';
import '../../order_execution/demo_market_rules.dart';
import '../models/price_candle_dto.dart';
import 'mock_chart_history.dart';

/// A separate, disposable market-data cache, never part of the cash ledger.
/// Rows represent observed simulation ticks, not complete exchange sessions.
final class ObservedChartHistory {
  ObservedChartHistory._();
  static final instance = ObservedChartHistory._();
  Future<Database>? _opening;
  int _queued = 0;
  DateTime? _prunedOn;
  bool recordingFailed = false;

  Future<Database> _open() async {
    try {
      return await (_opening ??= _create());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<Database> _create() async => openDatabase(
    '${await getDatabasesPath()}/local_trade_chart_history.db',
    version: 2,
    onUpgrade: (db, oldVersion, _) async {
      if (oldVersion < 2) await _createQuotes(db);
    },
    onCreate: (db, _) async {
      await db.execute("""CREATE TABLE observed_bars (
        market_key TEXT NOT NULL, interval INTEGER NOT NULL,
        started_ms INTEGER NOT NULL, last_ms INTEGER NOT NULL,
        open_minor INTEGER NOT NULL, high_minor INTEGER NOT NULL,
        low_minor INTEGER NOT NULL, close_minor INTEGER NOT NULL,
        volume INTEGER NOT NULL,
        PRIMARY KEY (market_key, interval, started_ms)
      )""");
      await db.execute('CREATE INDEX observed_retention ON observed_bars(interval, started_ms)');
      await _createQuotes(db);
    },
  );

  static Future<void> _createQuotes(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS latest_quotes (market_key TEXT PRIMARY KEY, symbol TEXT NOT NULL, ltp INTEGER NOT NULL, previous_ltp INTEGER NOT NULL, previous_close INTEGER NOT NULL, last_ms INTEGER NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS market_settings (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  }

  Future<DemoSessionMode> readSessionMode() async {
    final db = await _open();
    final rows = await db.query('market_settings', where: 'name=?', whereArgs: ['session']);
    final value = rows.isEmpty ? null : rows.first['value'];
    return DemoSessionMode.values.firstWhere((mode) => mode.name == value,
      orElse: () => DemoSessionMode.automatic);
  }

  Future<void> setSessionMode(DemoSessionMode mode) async {
    // Apply immediately; persist independently of order and wallet data.
    DemoMarketRules.sessionMode.value = mode;
    try {
      final db = await _open();
      await db.insert('market_settings', {'name': 'session', 'value': mode.name},
        conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (error, stack) {
      AppErrorReporter.report('market.saveSessionMode', error, stack);
      rethrow;
    }
  }

  Future<List<double>> recentCloses(String key) async {
    final db = await _open();
    final rows = await db.query('observed_bars', columns: ['close_minor'],
      where: 'market_key=? AND interval=1', whereArgs: [key],
      orderBy: 'started_ms DESC', limit: 60);
    return rows.reversed.map((r) => (r['close_minor'] as int) / 100).toList();
  }

  Future<List<LivePriceTick>> restoreQuotes() async {
    final db = await _open();
    final rows = await db.query('latest_quotes');
    return rows.map((row) => LivePriceTick.fromMessage({
      'instrumentId': row['market_key'], 'symbol': row['symbol'],
      'ltpMinor': row['ltp'], 'previousLtpMinor': row['previous_ltp'],
      'previousCloseMinor': row['previous_close'],
    }, batchSequence: -1, batchTimestamp: DateTime.fromMillisecondsSinceEpoch(
      row['last_ms'] as int, isUtc: true))).toList(growable: false);
  }

  static const upsertSql = """INSERT INTO observed_bars
    (market_key,interval,started_ms,last_ms,open_minor,high_minor,low_minor,close_minor,volume)
    VALUES (?,?,?,?,?,?,?,?,?)
    ON CONFLICT(market_key,interval,started_ms) DO UPDATE SET
      last_ms=excluded.last_ms,
      high_minor=max(observed_bars.high_minor,excluded.high_minor),
      low_minor=min(observed_bars.low_minor,excluded.low_minor),
      close_minor=excluded.close_minor,
      volume=observed_bars.volume+excluded.volume
    WHERE excluded.last_ms > observed_bars.last_ms""";

  /// Called once per normalized native batch, not once per chart subscriber.
  /// Limit outstanding writes to avoid unbounded memory during storage failure.
  Future<void> record(Iterable<LivePriceTick> ticks, {required DateTime now}) async {
    final valid = ticks.where((t) => t.ltpMinor > 0 && t.tradeQuantity >= 0 &&
      !t.timestamp.isAfter(now) && DemoMarketRules.isOpen(t.timestamp)).toList();
    if (valid.isEmpty) return;
    if (_queued >= 16) { recordingFailed = true; return; }
    _queued++;
    try {
      final db = await _open();
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final tick in valid) {
          final ms = tick.timestamp.millisecondsSinceEpoch;
          batch.rawInsert('INSERT INTO latest_quotes VALUES (?,?,?,?,?,?) ON CONFLICT(market_key) DO UPDATE SET symbol=excluded.symbol,ltp=excluded.ltp,previous_ltp=excluded.previous_ltp,previous_close=excluded.previous_close,last_ms=excluded.last_ms WHERE excluded.last_ms > latest_quotes.last_ms',
            [tick.instrumentId, tick.symbol, tick.ltpMinor, tick.previousLtpMinor, tick.previousCloseMinor, ms]);
          for (final interval in [1, 1440]) {
            final start = interval == 1 ? ms ~/ 60000 * 60000 :
                DemoMarketRules.regularOpen(tick.timestamp).millisecondsSinceEpoch;
            batch.rawInsert(upsertSql, [tick.instrumentId, interval, start, ms,
              tick.ltpMinor, tick.ltpMinor, tick.ltpMinor, tick.ltpMinor, tick.tradeQuantity]);
          }
        }
        await batch.commit(noResult: true);
        final today = DemoMarketRules.sessionDate(now);
        if (_prunedOn != today) {
          await txn.delete('observed_bars', where: 'interval=? AND started_ms<?',
            whereArgs: [1, now.subtract(const Duration(days: 45)).millisecondsSinceEpoch]);
          await txn.delete('observed_bars', where: 'interval=? AND started_ms<?',
            whereArgs: [1440, now.subtract(const Duration(days: 1600)).millisecondsSinceEpoch]);
        }
      });
      _prunedOn = DemoMarketRules.sessionDate(now);
    } catch (error, stack) {
      AppErrorReporter.report('chart.historyWrite', error, stack);
      recordingFailed = true;
    } finally {
      _queued--;
    }
  }

  Future<MockChartHistory> read(String marketKey, DateTime now) async {
    final db = await _open();
    Future<List<PriceCandleDto>> bars(int interval, int limit) async {
      final rows = await db.query('observed_bars',
        where: 'market_key=? AND interval=? AND last_ms<=?',
        whereArgs: [marketKey, interval, now.millisecondsSinceEpoch],
        orderBy: 'started_ms DESC', limit: limit);
      return rows.reversed.map((r) => PriceCandleDto(
        startedAt: DateTime.fromMillisecondsSinceEpoch(r['started_ms'] as int, isUtc: true),
        open: (r['open_minor'] as int)/100, high: (r['high_minor'] as int)/100,
        low: (r['low_minor'] as int)/100, close: (r['close_minor'] as int)/100,
        volume: r['volume'] as int,
      )).toList(growable: false);
    }
    return MockChartHistory(minutes: await bars(1, 9000), daily: await bars(1440, 1100));
  }

  /// Recorded data wins over fixtures at the same timestamp/session.
  static List<PriceCandleDto> merge(Iterable<PriceCandleDto> fixture,
      Iterable<PriceCandleDto> observed, {required bool daily}) {
    DateTime key(PriceCandleDto c) => daily ? DemoMarketRules.regularOpen(c.startedAt) : c.startedAt.toUtc();
    final byTime = <DateTime, PriceCandleDto>{};
    for (final c in [...fixture, ...observed]) {
      final start = key(c);
      byTime[start] = PriceCandleDto(startedAt: start, open: c.open,
        high: c.high, low: c.low, close: c.close, volume: c.volume);
    }
    final keys = byTime.keys.toList()..sort();
    return List.unmodifiable(keys.map((k) => byTime[k]!));
  }
}
