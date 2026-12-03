class PriceCandle {
  const PriceCandle({
    required this.startedAt,
    required this.openMinor,
    required this.highMinor,
    required this.lowMinor,
    required this.closeMinor,
    this.volume = 0,
  });

  factory PriceCandle.fromPrices({
    required DateTime startedAt,
    required double open,
    required double high,
    required double low,
    required double close,
    int volume = 0,
  }) => PriceCandle(
    startedAt: startedAt,
    openMinor: _toMinor(open),
    highMinor: _toMinor(high),
    lowMinor: _toMinor(low),
    closeMinor: _toMinor(close),
    volume: volume,
  );

  final DateTime startedAt;
  final int openMinor;
  final int highMinor;
  final int lowMinor;
  final int closeMinor;
  final int volume;

  double get open => openMinor / 100;
  double get high => highMinor / 100;
  double get low => lowMinor / 100;
  double get close => closeMinor / 100;
  bool get isBullish => closeMinor >= openMinor;
  bool get isBearish => closeMinor < openMinor;

  static int _toMinor(double value) => (value * 100).round();

  @override
  bool operator ==(Object other) =>
      other is PriceCandle &&
      other.startedAt == startedAt &&
      other.openMinor == openMinor &&
      other.highMinor == highMinor &&
      other.lowMinor == lowMinor &&
      other.closeMinor == closeMinor && other.volume == volume;

  @override
  int get hashCode =>
      Object.hash(startedAt, openMinor, highMinor, lowMinor, closeMinor, volume);
}

class CandleSeriesUpdate {
  const CandleSeriesUpdate({required this.historical, required this.active});

  final List<PriceCandle> historical;
  final PriceCandle active;
}

/// All bucket timestamps are real UTC instants. Calendar dates and session
/// boundaries are computed in the simulated exchange timezone (IST).
abstract final class ChartMarketClock {
  static const offset = Duration(hours: 5, minutes: 30);
  static const sessionMinutes = 375;

  static DateTime ist(DateTime instant) => instant.toUtc().add(offset);
  static DateTime sessionDate(DateTime instant) {
    final local = ist(instant);
    return DateTime.utc(local.year, local.month, local.day);
  }

  static DateTime dayStart(DateTime instant) => sessionDate(instant).subtract(offset);
  static DateTime sessionOpen(DateTime instant) =>
      dayStart(instant).add(const Duration(hours: 9, minutes: 15));
  static DateTime sessionClose(DateTime instant) =>
      sessionOpen(instant).add(const Duration(minutes: sessionMinutes));
  static DateTime minuteStart(DateTime instant) => DateTime.fromMillisecondsSinceEpoch(
    instant.millisecondsSinceEpoch ~/ 60000 * 60000, isUtc: true,
  );

  static bool withinSession(DateTime instant) =>
      !instant.isBefore(sessionOpen(instant)) && instant.isBefore(sessionClose(instant));

  /// 60m bars start at 09:15 IST, not at arbitrary UTC hour boundaries.
  /// Off-hours ticks in the explicit always-open test mode are bucketed
  /// separately and never merged into a regular-session interval.
  static DateTime intervalStart(DateTime instant, int minutes) {
    final start = sessionOpen(instant);
    final end = sessionClose(instant);
    final anchor = instant.isBefore(start) ? dayStart(instant) :
        instant.isBefore(end) ? start : end;
    final elapsed = instant.difference(anchor).inMinutes;
    return anchor.add(Duration(minutes: elapsed ~/ minutes * minutes));
  }
}

enum CandleBucket {
  minute,
  day;

  DateTime startOf(DateTime timestamp) => switch (this) {
    CandleBucket.minute => ChartMarketClock.minuteStart(timestamp),
    CandleBucket.day => ChartMarketClock.dayStart(timestamp),
  };

  int get maxCandles => switch (this) {
    CandleBucket.minute => 9000,
    CandleBucket.day => 1100,
  };
}

abstract final class CandleAggregator {
  static const int maxCandles = 9000;
  static const Duration interval = Duration(minutes: 1);

  static DateTime bucketStart(DateTime timestamp) =>
      CandleBucket.minute.startOf(timestamp);

  static CandleSeriesUpdate seed({
    required List<PriceCandle> candles,
    required int ltpMinor,
    required DateTime timestamp,
    CandleBucket bucket = CandleBucket.minute,
    int tradeQuantity = 0,
  }) {
    if (candles.isEmpty) {
      return CandleSeriesUpdate(
        historical: const [],
        active: PriceCandle(
          startedAt: bucket.startOf(timestamp),
          openMinor: ltpMinor,
          highMinor: ltpMinor,
          lowMinor: ltpMinor,
          closeMinor: ltpMinor,
          volume: tradeQuantity,
        ),
      );
    }
    final historical = List<PriceCandle>.of(candles);
    final last = historical.removeLast();
    return apply(
      historical: historical,
      active: last,
      ltpMinor: ltpMinor,
      timestamp: timestamp,
      bucket: bucket,
      tradeQuantity: tradeQuantity,
    );
  }

  static CandleSeriesUpdate apply({
    required List<PriceCandle> historical,
    required PriceCandle active,
    required int ltpMinor,
    required DateTime timestamp,
    CandleBucket bucket = CandleBucket.minute,
    int tradeQuantity = 0,
  }) {
    final start = bucket.startOf(timestamp);
    if (start.isBefore(bucket.startOf(active.startedAt))) {
      return CandleSeriesUpdate(historical: historical, active: active);
    }
    if (bucket.startOf(active.startedAt) == start) {
      final highMinor = ltpMinor > active.highMinor
          ? ltpMinor
          : active.highMinor;
      final lowMinor = ltpMinor < active.lowMinor ? ltpMinor : active.lowMinor;
      if (ltpMinor == active.closeMinor &&
          highMinor == active.highMinor &&
          lowMinor == active.lowMinor && tradeQuantity == 0) {
        return CandleSeriesUpdate(historical: historical, active: active);
      }
      return CandleSeriesUpdate(
        historical: historical,
        active: PriceCandle(
          startedAt: active.startedAt,
          openMinor: active.openMinor,
          highMinor: highMinor,
          lowMinor: lowMinor,
          closeMinor: ltpMinor,
          volume: active.volume + tradeQuantity,
        ),
      );
    }

    final committed = [...historical, active];
    final max = bucket.maxCandles;
    final bounded = committed.length > max
        ? committed.sublist(committed.length - max)
        : committed;
    return CandleSeriesUpdate(
      historical: List<PriceCandle>.unmodifiable(bounded),
      active: PriceCandle(
        startedAt: start,
        openMinor: ltpMinor,
        highMinor: ltpMinor,
        lowMinor: ltpMinor,
        closeMinor: ltpMinor,
        volume: tradeQuantity,
      ),
    );
  }
}
