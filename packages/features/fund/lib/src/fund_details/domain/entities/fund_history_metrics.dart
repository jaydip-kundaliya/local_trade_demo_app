import 'package:core_data/core_data.dart';
import 'price_candle.dart';

abstract final class FundHistoryMetrics {
  static List<PriceCandle> ordered(List<PriceCandle> input, DateTime now) {
    final byDay = <DateTime, PriceCandle>{};
    for (final c in input) {
      final day = ChartMarketClock.sessionDate(c.startedAt);
      if (day.isAfter(ChartMarketClock.sessionDate(now)) || c.lowMinor <= 0 || c.highMinor < c.lowMinor || c.closeMinor <= 0) continue;
      byDay[day] = c;
    }
    return byDay.values.toList()..sort((a,b) => a.startedAt.compareTo(b.startedAt));
  }
  static DateTime monthsBefore(DateTime date, int months) {
    final first = DateTime.utc(date.year, date.month - months, 1);
    final last = DateTime.utc(first.year, first.month + 1, 0).day;
    return DateTime.utc(first.year, first.month, date.day > last ? last : date.day);
  }
  static double? priceReturn(List<PriceCandle> sorted, DateTime cutoff, double latest) {
    if (sorted.isEmpty || !latest.isFinite || latest <= 0) return null;
    final base = sorted.where((c) => !ChartMarketClock.sessionDate(c.startedAt).isAfter(cutoff)).lastOrNull;
    if (base == null || cutoff.difference(ChartMarketClock.sessionDate(base.startedAt)).inDays > 7) return null;
    return (latest / base.close - 1) * 100;
  }
  static (double, double)? range(List<PriceCandle> sorted, DateTime cutoff) {
    final eligible = sorted.where((c) => !ChartMarketClock.sessionDate(c.startedAt).isBefore(cutoff)).toList();
    if (eligible.isEmpty) return null;
    return (eligible.map((c)=>c.low).reduce((a,b)=>a<b?a:b), eligible.map((c)=>c.high).reduce((a,b)=>a>b?a:b));
  }
  // Backwards-compatible method name; shares the execution/streamer policy.
  static (double,double)? indicativeBand(double close, double tick) {
    final band = DemoMarketRules.equityCircuitBand(close, tick);
    return band == null ? null : (band.$1 / 100, band.$2 / 100);
  }
}
