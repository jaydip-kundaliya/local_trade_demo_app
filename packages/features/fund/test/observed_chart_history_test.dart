import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/domain/entities/advanced_chart.dart';

void main() {
  PriceCandleDto bar(DateTime t, double price) => PriceCandleDto(
    startedAt: t, open: price, high: price, low: price, close: price);
  test('observed daily candles replace fixture dates without duplicating', () {
    final t = DateTime.utc(2026, 12, 3, 3, 45);
    final bars = ObservedChartHistory.merge([bar(t, 10)],
      [bar(t.add(const Duration(minutes: 1)), 11)], daily: true);
    expect(bars.single.close, 11);
    expect(bars.single.startedAt, t);
  });
  test('minute merge leaves genuine gaps and preserves ordering', () {
    final t = DateTime.utc(2026, 12, 3, 3, 45);
    final bars = ObservedChartHistory.merge([bar(t, 10)],
      [bar(t.add(const Duration(minutes: 5)), 11)], daily: false);
    expect(bars.length, 2);
    expect(bars.last.startedAt.difference(bars.first.startedAt).inMinutes, 5);
  });
  test('custom SMA period retains exact warmup', () {
    final lines = AdvancedChart.indicatorLines(ChartIndicator.sma,
      [1, 2, 3, 4, 5], period: 3);
    expect(lines.single, [null, null, 2, 3, 4]);
    expect(AdvancedChart.firstCompleteIndex(ChartIndicator.sma, period: 3), 2);
    expect(() => AdvancedChart.indicatorLines(ChartIndicator.sma, [1], period: 0), throwsArgumentError);
  });
}
