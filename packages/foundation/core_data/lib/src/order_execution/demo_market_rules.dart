import '../orderbook/models/order_dto.dart';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';

enum DemoSessionMode { automatic, open, closed }

/// Deterministic paper-market rules. Holidays are user-supplied ISO dates,
/// not an official exchange calendar.
abstract final class DemoMarketRules {
  static const alwaysOpen = bool.fromEnvironment('LOCAL_TRADE_ALWAYS_OPEN');
  static final sessionMode = ValueNotifier<DemoSessionMode>(DemoSessionMode.automatic);
  static bool get forcedOpen => sessionMode.value == DemoSessionMode.open ||
      (sessionMode.value == DemoSessionMode.automatic && alwaysOpen);
  static String sessionLabel(DateTime now) => isOpen(now) ? 'Open' : 'Closed';
  static const _holidayInput = String.fromEnvironment('LOCAL_TRADE_HOLIDAYS');
  static const istOffset = Duration(hours: 5, minutes: 30);
  static const openMinute = 555;
  static const closeMinute = 930;
  static final Set<String> holidays = parseHolidays(_holidayInput);
  static Set<String> parseHolidays(String input) {
    final result = <String>{};
    for (final token in input.split(',')) {
      final value = token.trim();
      if (value.isEmpty) continue;
      final parsed = DateTime.tryParse(value);
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
          parsed == null || _date(parsed) != value) {
        throw FormatException('Invalid demo holiday: $value');
      }
      result.add(value);
    }
    return Set.unmodifiable(result);
  }
  static DateTime sessionDate(DateTime instant) {
    final local = ist(instant);
    return DateTime.utc(local.year, local.month, local.day);
  }
  static DateTime regularOpen(DateTime instant) => sessionDate(instant)
      .subtract(istOffset).add(const Duration(minutes: openMinute));
  static DateTime regularClose(DateTime instant) => sessionDate(instant)
      .subtract(istOffset).add(const Duration(minutes: closeMinute));
  static bool regularSession(DateTime instant) => tradingDay(sessionDate(instant)) &&
      !instant.isBefore(regularOpen(instant)) && instant.isBefore(regularClose(instant));
  static bool canSubmit(String validity, DateTime now) => switch (validity.toUpperCase()) {
    'AMO' => forcedOpen || !isOpen(now),
    'GTT' => true,
    'DAY' || 'IOC' => isOpen(now),
    _ => false,
  };
  static bool validQuantity(int quantity, int step) =>
      quantity > 0 && step > 0 && quantity % step == 0;
  static DateTime ist(DateTime time) => time.toUtc().add(istOffset);
  static String _date(DateTime time) => time.toIso8601String().substring(0, 10);
  static bool tradingDay(DateTime local) => local.weekday <= DateTime.friday && !holidays.contains(_date(local));
  /// Demo-only cutoff, configured at build time in minutes since IST midnight.
  /// Defaults to 15:15; must fall within the regular trading session.
  static const configuredSquareOffMinute = int.fromEnvironment(
    'LOCAL_TRADE_SQUARE_OFF_IST_MINUTE', defaultValue: 915,
  );
  static int get squareOffMinute {
    if (configuredSquareOffMinute < 555 || configuredSquareOffMinute >= 930) {
      throw StateError('Square-off cutoff must be within the demo session.');
    }
    return configuredSquareOffMinute;
  }
  static DateTime squareOffCutoff(DateTime session, {int? minute}) {
    final local = ist(session);
    final cutoff = minute ?? squareOffMinute;
    if (cutoff < 555 || cutoff >= 930) {
      throw ArgumentError.value(cutoff, 'minute', 'Outside demo session');
    }
    return DateTime.utc(local.year, local.month, local.day, 0, cutoff)
        .subtract(const Duration(hours: 5, minutes: 30));
  }
  static bool squareOffDue(DateTime now, {int? minute}) =>
      tradingDay(ist(now)) && !now.toUtc().isBefore(squareOffCutoff(now, minute: minute));
  static bool isOpen(DateTime time) {
    if (sessionMode.value == DemoSessionMode.closed) return false;
    if (forcedOpen) return true;
    return regularSession(time);
  }
  static DateTime sessionClose(DateTime createdAt) {
    final local = ist(createdAt);
    var close = DateTime.utc(local.year, local.month, local.day, 0, closeMinute);
    if (alwaysOpen) return DateTime.utc(local.year, local.month, local.day + 1).subtract(const Duration(hours: 5, minutes: 30));
    if (!local.isBefore(close)) close = close.add(const Duration(days: 1));
    while (!tradingDay(close)) { close = close.add(const Duration(days: 1)); }
    return close.subtract(const Duration(hours: 5, minutes: 30));
  }
  static DateTime nextSessionOpen(DateTime createdAt) {
    final close = ist(sessionClose(createdAt));
    return DateTime.utc(close.year, close.month, close.day, 0, openMinute).subtract(const Duration(hours: 5, minutes: 30));
  }
  static bool expired(String validity, DateTime createdAt, DateTime now) =>
    const {'DAY', 'AMO'}.contains(validity.toUpperCase()) && !now.toUtc().isBefore(sessionClose(createdAt));
  static bool eligible(String validity, DateTime createdAt, DateTime now) =>
    isOpen(now) && !expired(validity, createdAt, now) &&
    (forcedOpen || validity.toUpperCase() != 'AMO' || !now.toUtc().isBefore(nextSessionOpen(createdAt)));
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
  static DateTime contractExpiryClose(DateTime expiry) =>
      DateTime.utc(expiry.year, expiry.month, expiry.day, 10);

  static bool contractExpired(DateTime? expiry, DateTime now) =>
      expiry != null && !now.toUtc().isBefore(contractExpiryClose(expiry));

  /// A missing derivative expiry must not be interpreted as an active contract.
  /// Equity has no mandatory expiry. The catalogue date is authoritative;
  /// alwaysOpen does not extend a derivative's lifetime.
  static bool contractUnavailable(String instrumentType, DateTime? expiry,
      DateTime now) {
    final type = instrumentType.trim().toUpperCase();
    return ((type == 'FUTURE' || type == 'OPTION') && expiry == null) ||
        contractExpired(expiry, now);
  }
  /// Contract expiry takes precedence over session/IOC expiry, including GTT.
  static String? pendingCancellationReason(OrderDto order, DateTime? expiry,
      DateTime now, {required bool enforceSession}) {
    if (contractUnavailable(order.instrumentType, expiry, now)) {
      return 'Contract expired or expiry unavailable';
    }
    if (!enforceSession) return null;
    if (order.validity.toUpperCase() == 'IOC') return 'IOC remainder expired';
    if (expired(order.validity, order.createdAt, now)) return 'Session expired';
    return null;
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
  static int? _exactPaise(double? value) {
    if (value == null || !value.isFinite || value <= 0) return null;
    final scaled = value * 100;
    if (!scaled.isFinite || scaled > 1000000000000) return null;
    final paise = scaled.round();
    return paise > 0 && (scaled - paise).abs() <= 0.000001 ? paise : null;
  }
  /// Fictional equity-only circuit bands from the immutable catalogue
  /// previous close. This is not a rolling daily exchange reference.
  static (int, int)? equityCircuitBand(double referenceClose, double tickSize) {
    final close = _exactPaise(referenceClose);
    final step = _exactPaise(tickSize);
    if (close == null || step == null) return null;
    // The exact bounds are 90% and 110%, rounded inward to valid ticks.
    final denominator = step * 10;
    final lower = ((close * 9 + denominator - 1) ~/ denominator) * step;
    final upper = ((close * 11) ~/ denominator) * step;
    if (lower <= 0 || lower > upper) return null;
    return (lower, upper);
  }

  static bool withinCircuit(String instrumentType, double price,
      double referenceClose, double tickSize) {
    if (instrumentType.toUpperCase() != 'EQUITY') return true;
    final band = equityCircuitBand(referenceClose, tickSize);
    final minor = _exactPaise(price);
    return band != null && minor != null && minor >= band.$1 && minor <= band.$2;
  }

  /// A simulated market order can trade at the boundary, but adverse
  /// slippage must never cross the band. Caller must validate the quote first.
  static double boundExecutionPrice(String instrumentType, double price,
      double referenceClose, double tickSize) {
    if (instrumentType.toUpperCase() != 'EQUITY') return price;
    final band = equityCircuitBand(referenceClose, tickSize);
    final minor = _exactPaise(price);
    if (band == null || minor == null) return double.nan;
    return minor.clamp(band.$1, band.$2) / 100;
  }

  static bool validPrice(double? price, double tickSize) {
    final p = _exactPaise(price);
    final t = _exactPaise(tickSize);
    return p != null && t != null && p % t == 0;
  }
  /// A present but invalid live quote must never silently fall back to seed data.
  static double? placementQuote({required double cataloguePrice,
      double? livePrice, DateTime? liveTimestamp, required DateTime now}) {
    if (livePrice != null || liveTimestamp != null) {
      if (livePrice == null || liveTimestamp == null ||
          !freshQuote(liveTimestamp, now) || !validQuotePrice(livePrice)) return null;
      return livePrice;
    }
    return validQuotePrice(cataloguePrice) ? cataloguePrice : null;
  }
  static bool validQuotePrice(double price) => _exactPaise(price) != null;

  static int compareExecutionPriority(OrderDto a, OrderDto b) {
    final time = a.createdAt.compareTo(b.createdAt);
    return time != 0 ? time : a.id.compareTo(b.id);
  }

  /// Both placement and stream execution use the same persisted fill budget.
  static int executableQuantity(Iterable<OrderDto> orders, String key,
      {required int pending, required int capacity, required int step,
      int? remainingInPass}) {
    if (pending <= 0 || capacity <= 0 || step <= 0) return 0;
    final available = remainingLiquidity(orders, key, capacity);
    final budget = math.min(available, math.max(0, remainingInPass ?? capacity));
    return (math.min(pending, budget) ~/ step) * step;
  }

  /// One adverse tick from the nearest tick, never below the first valid tick.
  /// Invalid inputs return NaN so callers can reject them without filling.
  static double marketPrice(double quote, double tickSize, String side) {
    final p = _exactPaise(quote);
    final t = _exactPaise(tickSize);
    if (p == null || t == null || (side != 'buy' && side != 'sell')) return double.nan;
    final units = (p + t ~/ 2) ~/ t;
    final slipped = side == 'buy' ? math.max(1, units + 1) : math.max(1, units - 1);
    return slipped * t / 100;
  }
  static double limitExecutionPrice(double quote, double tickSize, String side) {
    final p = _exactPaise(quote);
    final t = _exactPaise(tickSize);
    if (p == null || t == null || (side != 'buy' && side != 'sell')) return double.nan;
    final units = side == 'buy' ? p ~/ t : (p + t - 1) ~/ t;
    return math.max(1, units) * t / 100;
  }
  static bool withinMarketProtection(double quote, double price) {
    final q = _exactPaise(quote);
    final p = _exactPaise(price);
    return q != null && p != null && (p - q).abs() * 100 <= q * 3;
  }
}
