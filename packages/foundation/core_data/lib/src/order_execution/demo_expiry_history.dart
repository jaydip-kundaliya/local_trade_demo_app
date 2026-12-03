import 'package:flutter/services.dart';

import '../market/trade_exchange.dart';
import '../trading/api/mock_chart_history.dart';
import '../trading/models/fund_dto.dart';
import 'demo_expiry_policy.dart';
import 'demo_market_rules.dart';

/// Read-only settlement reference from immutable fictional history. Never
/// substitutes a current quote, nearest date, or derivative premium.
abstract final class DemoExpiryHistory {
  static Future<DemoExpiryReference?> resolve({
    required FundDto contract,
    required Iterable<FundDto> catalogue,
    required TradeExchange exchange,
    required DateTime now,
    AssetBundle? bundle,
  }) async {
    final expiry = contract.expiryDate;
    final type = contract.instrumentType.toUpperCase();
    final symbol = contract.underlyingSymbol;
    if (expiry == null || (type != 'FUTURE' && type != 'OPTION') ||
        symbol == null || symbol.trim().isEmpty ||
        contract.listingFor(exchange) == null) return null;
    final close = DemoMarketRules.contractExpiryClose(expiry);
    if (now.isBefore(close)) return null;
    final candidates = catalogue.where((fund) =>
        fund.instrumentType.toUpperCase() == 'EQUITY' &&
        fund.symbol == symbol && fund.listingFor(exchange) != null).toList();
    if (candidates.length != 1) return null;
    final underlying = candidates.single;
    // Asset loading/format failures propagate to the caller; a missing
    // date in valid history is an unavailable reference, not a zero price.
    final history = await MockChartHistory.load(
      fundId: underlying.id, exchange: exchange, bundle: bundle,
    );
    return referenceFromHistory(history: history, underlyingId: underlying.id,
        exchange: exchange, expiry: expiry, now: now);
  }

  /// The fixture's daily candles represent completed sessions and are
  /// timestamped at the regular session open (09:15 IST). The close value
  /// belongs to that same session, not the timestamp of the candle start.
  static DemoExpiryReference? referenceFromHistory({
    required MockChartHistory history,
    required String underlyingId,
    required TradeExchange exchange,
    required DateTime expiry,
    required DateTime now,
  }) {
    final close = DemoMarketRules.contractExpiryClose(expiry);
    if (now.isBefore(close) || underlyingId.trim().isEmpty) return null;
    final open = close.subtract(const Duration(hours: 6, minutes: 15));
    final matches = history.daily.where((candle) =>
        candle.startedAt.isAtSameMomentAs(open)).toList();
    if (matches.length != 1) return null;
    final price = matches.single.close;
    if (!DemoMarketRules.validQuotePrice(price)) return null;
    return DemoExpiryReference(underlyingId: underlyingId,
        exchange: exchange.code, closedAt: close,
        pricePaise: (price * 100).round(),
        sourceId: 'fixture-v1:$underlyingId:${exchange.code}:${open.toIso8601String()}');
  }
}
