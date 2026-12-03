import 'dart:math' as math;
import 'price_candle.dart';

/// Seed only elapsed minutes of a fictional current trading session. The
/// already completed fixture and actual live ticks are not rewritten.
abstract final class ChartSessionSeed {
  static List<PriceCandle> elapsedMinutes({
    required DateTime now,
    required int openingMinor,
    required int catalogueLtpMinor,
    required int currentLtpMinor,
    required int tickSizeMinor,
    required int lotSize,
    required int sessionVolume,
  }) {
    if (!ChartMarketClock.withinSession(now)) return const [];
    final open = ChartMarketClock.sessionOpen(now);
    final count = math.min(ChartMarketClock.sessionMinutes,
        now.difference(open).inMinutes + 1);
    final tick = math.max(1, tickSizeMinor);
    final lot = math.max(1, lotSize);
    int aligned(int p) => math.max(1, (p / tick).round()) * tick;
    var previous = aligned(openingMinor);
    final result = <PriceCandle>[];
    final lots = math.max(0, sessionVolume ~/ lot);
    for (var i = 0; i < count; i++) {
      // Stable earlier bars on a reopen; only the current active close
      // is anchored to the most recent live price.
      final fraction = math.min(1.0, (i + 1) / 60);
      final reference = (openingMinor + (catalogueLtpMinor - openingMinor) * fraction).round();
      final close = i == count - 1 ? aligned(currentLtpMinor) :
          aligned(reference + ((i * 17 + open.day) % 7 - 3) * tick);
      final quantity = i == count - 1 ? 0 :
          ((lots * (i + 1) ~/ ChartMarketClock.sessionMinutes) -
              (lots * i ~/ ChartMarketClock.sessionMinutes)) * lot;
      result.add(PriceCandle(
        startedAt: open.add(Duration(minutes: i)),
        openMinor: previous,
        highMinor: math.max(previous, close) + tick,
        lowMinor: math.max(tick, math.min(previous, close) - tick),
        closeMinor: close,
        volume: quantity,
      ));
      previous = close;
    }
    return List.unmodifiable(result);
  }

  static PriceCandle dailyFromMinutes(List<PriceCandle> candles) {
    if (candles.isEmpty) throw ArgumentError('No session candles.');
    return PriceCandle(
      startedAt: ChartMarketClock.sessionOpen(candles.first.startedAt),
      openMinor: candles.first.openMinor,
      highMinor: candles.map((c) => c.highMinor).reduce(math.max),
      lowMinor: candles.map((c) => c.lowMinor).reduce(math.min),
      closeMinor: candles.last.closeMinor,
      volume: candles.fold<int>(0, (n, c) => n + c.volume),
    );
  }
}
