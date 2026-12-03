import 'dart:convert';

import '../../live_price/models/live_price_tick.dart';
import '../../live_price/stream/live_price_stream_manager.dart';
import '../../market/market_instrument_key.dart';
import '../../market/trade_exchange.dart';
import '../../order_execution/demo_market_rules.dart';
import '../../orderbook/api/orderbook_local_api_impl.dart';

/// Read-only mark-to-market calculations. No trading authorization.
abstract final class PositionValuation {
  static const _maxPaise = 9007199254740991;

  static int checked(BigInt value) {
    if (value.abs() > BigInt.from(_maxPaise)) {
      throw RangeError('Valuation exceeds supported exact paise range.');
    }
    return value.toInt();
  }

  static int? freshMark(LivePriceTick? tick, String key, DateTime now) {
    if (tick == null || tick.instrumentId != key || tick.ltpMinor <= 0 ||
        !DemoMarketRules.freshQuote(tick.timestamp, now)) return null;
    return tick.ltpMinor;
  }

  /// Signed market value: negative for short positions (a liability).
  static int marketValue(int quantity, int markPaise) {
    if (markPaise < 0) throw ArgumentError('Negative mark.');
    return checked(BigInt.from(quantity) * BigInt.from(markPaise));
  }

  /// Gross P&L, excluding separately booked fees. Shorts are calculation-only.
  static int unrealised(int quantity, int costPaise, int markPaise) {
    if (costPaise < 0 || (quantity == 0 && costPaise != 0)) {
      throw ArgumentError('Invalid cost basis.');
    }
    final signedCost = quantity < 0 ? -costPaise : costPaise;
    return checked(BigInt.from(marketValue(quantity, markPaise)) -
        BigInt.from(signedCost));
  }

  /// Existing cash-funded model only. Holds are not liabilities: do not
  /// subtract reservations again from equity. Missing marks invalidate totals.
  static AccountValuation account({required int settledPaise,
      required int reservedPaise, required Map<String, (int, int)> positions,
      required Map<String, int> marks}) {
    if (reservedPaise < 0) throw ArgumentError('Negative reservation.');
    final missing = <String>[];
    var value = BigInt.zero;
    var pnl = BigInt.zero;
    for (final entry in positions.entries) {
      final (quantity, cost) = entry.value;
      if (quantity < 0) throw StateError('Short account valuation not enabled.');
      if (cost < 0 || (quantity == 0 && cost != 0)) {
        throw StateError('Invalid position basis.');
      }
      if (quantity == 0) continue;
      final mark = marks[entry.key];
      if (mark == null || mark <= 0) { missing.add(entry.key); continue; }
      value += BigInt.from(marketValue(quantity, mark));
      pnl += BigInt.from(unrealised(quantity, cost, mark));
    }
    final available = checked(BigInt.from(settledPaise) - BigInt.from(reservedPaise));
    return AccountValuation(settledPaise: settledPaise,
        reservedPaise: reservedPaise, availablePaise: available,
        equityPaise: missing.isEmpty ? checked(BigInt.from(settledPaise) + value) : null,
        marketValuePaise: missing.isEmpty ? checked(value) : null,
        unrealisedPaise: missing.isEmpty ? checked(pnl) : null,
        cashDeficitPaise: available < 0 ? -available : 0,
        missingMarks: List.unmodifiable(missing));
  }
}

final class AccountValuation {
  const AccountValuation({required this.settledPaise, required this.reservedPaise,
    required this.availablePaise, required this.equityPaise,
    required this.marketValuePaise, required this.unrealisedPaise,
    required this.cashDeficitPaise, required this.missingMarks});
  final int settledPaise, reservedPaise, availablePaise, cashDeficitPaise;
  final int? equityPaise, marketValuePaise, unrealisedPaise;
  final List<String> missingMarks;
}

/// Uses the existing stream cache; caller owns visible instrument leases.
/// No synthetic fallback, new subscriptions, timers or financial mutations.
final class LedgerValuationService {
  const LedgerValuationService(this.ledger, this.prices);
  final OrderBookLocalApiImpl ledger;
  final LivePriceStreamManager prices;

  Future<AccountValuation> read() async {
    final (settled, reserved, positions) = await ledger.readLedgerValuationState();
    final now = DateTime.now();
    final marks = <String, int>{};
    for (final key in positions.keys) {
      final identity = jsonDecode(key) as List<dynamic>;
      final marketKey = MarketInstrumentKey(fundId: identity[0] as String,
          exchange: TradeExchange.parse(identity[1] as String)).value;
      final mark = PositionValuation.freshMark(prices.latestFor(marketKey), marketKey, now);
      if (mark != null) marks[key] = mark;
    }
    return PositionValuation.account(settledPaise: settled,
        reservedPaise: reserved, positions: positions, marks: marks);
  }
}
