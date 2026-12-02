import '../orderbook/models/order_dto.dart';
import 'dart:math' as math;

/// Deterministic paper-market rules. Holidays are user-supplied ISO dates,
/// not an official exchange calendar.
abstract final class DemoMarketRules {
  static const alwaysOpen = bool.fromEnvironment('LOCAL_TRADE_ALWAYS_OPEN');
  static const _holidayInput = String.fromEnvironment('LOCAL_TRADE_HOLIDAYS');
  static final Set<String> holidays = _holidayInput.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
  static DateTime ist(DateTime time) => time.toUtc().add(const Duration(hours: 5, minutes: 30));
  static String _date(DateTime time) => time.toIso8601String().substring(0, 10);
  static bool tradingDay(DateTime local) => local.weekday <= DateTime.friday && !holidays.contains(_date(local));
  static bool isOpen(DateTime time) {
    if (alwaysOpen) return true;
    final local = ist(time);
    final minute = local.hour * 60 + local.minute;
    return tradingDay(local) && minute >= 555 && minute < 930;
  }
  static DateTime sessionClose(DateTime createdAt) {
    final local = ist(createdAt);
    var close = DateTime.utc(local.year, local.month, local.day, 15, 30);
    if (alwaysOpen) return DateTime.utc(local.year, local.month, local.day + 1).subtract(const Duration(hours: 5, minutes: 30));
    if (!local.isBefore(close)) close = close.add(const Duration(days: 1));
    while (!tradingDay(close)) { close = close.add(const Duration(days: 1)); }
    return close.subtract(const Duration(hours: 5, minutes: 30));
  }
  static DateTime nextSessionOpen(DateTime createdAt) {
    final close = ist(sessionClose(createdAt));
    return DateTime.utc(close.year, close.month, close.day, 9, 15).subtract(const Duration(hours: 5, minutes: 30));
  }
  static bool expired(String validity, DateTime createdAt, DateTime now) =>
    const {'DAY', 'AMO'}.contains(validity.toUpperCase()) && !now.toUtc().isBefore(sessionClose(createdAt));
  static bool eligible(String validity, DateTime createdAt, DateTime now) =>
    isOpen(now) && !expired(validity, createdAt, now) &&
    (alwaysOpen || validity.toUpperCase() != 'AMO' || !now.toUtc().isBefore(nextSessionOpen(createdAt)));
  /// One persisted budget per instrument and UTC second, shared by placement
  /// and streaming execution. A synthetic catalogue quote uses the same bucket.
  static String liquidityKey(String marketKey, DateTime time) => '$marketKey:${time.millisecondsSinceEpoch ~/ 1000}';
  static int remainingLiquidity(Iterable<OrderDto> orders, String key, int capacity) {
    final used = orders.expand((o) => o.executionFills).where((f) => f.liquidityKey == key).fold<int>(0, (n, f) => n + f.quantity);
    return math.max(0, capacity - used);
  }
  static bool freshQuote(DateTime timestamp, DateTime now) {
    final age = now.difference(timestamp);
    return !age.isNegative && age <= const Duration(seconds: 10);
  }
  /// Expiry is a catalogue calendar date, interpreted at the IST session close.
  static bool contractExpired(DateTime? expiry, DateTime now) {
    if (expiry == null) return false;
    final close = DateTime.utc(expiry.year, expiry.month, expiry.day, 10);
    return !now.toUtc().isBefore(close);
  }
  static double optionSettlement(double spot, double strike, String type) {
    if (!spot.isFinite || spot <= 0 || !strike.isFinite || strike <= 0) throw ArgumentError('Invalid settlement inputs.');
    final raw = switch (type.toUpperCase()) {
      'CE' || 'CALL' => math.max(0.0, spot - strike),
      'PE' || 'PUT' => math.max(0.0, strike - spot),
      _ => throw ArgumentError('Unknown option type.'),
    };
    return (raw * 100).round() / 100;
  }
  static int capacity({required int lotSize, required bool derivative}) => derivative ? math.max(1, lotSize) * 2 : 100;
  static bool validPrice(double? price, double tickSize) => price != null && price.isFinite && price > 0 && tickSize.isFinite && tickSize > 0 && (price / tickSize - (price / tickSize).round()).abs() < 0.00001;
  static double marketPrice(double quote, double tickSize, String side) {
    if (tickSize <= 0 || !tickSize.isFinite) return quote;
    final units = (quote / tickSize).round();
    final slipped = side == 'buy' ? units + 1 : units > 1 ? units - 1 : units;
    return ((slipped * tickSize) * 100).round() / 100;
  }
  static double limitExecutionPrice(double quote, double tickSize, String side) {
    if (tickSize <= 0 || !tickSize.isFinite) return quote;
    final units = side == 'buy' ? (quote / tickSize).floor() : (quote / tickSize).ceil();
    return (math.max(1, units) * tickSize * 100).round() / 100;
  }
}
