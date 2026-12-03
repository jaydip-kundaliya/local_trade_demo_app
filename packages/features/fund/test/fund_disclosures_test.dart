import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/data/repositories/demo_fundamentals.dart';
import 'package:fund/src/fund_details/domain/entities/fund_history_metrics.dart';
import 'package:fund/src/fund_details/domain/entities/price_candle.dart';

void main() {
  test('all ten fictional equity fixtures reconcile', () {
    expect(DemoFundamentals.catalog.length, 10);
    for (final f in DemoFundamentals.catalog.values) {
      expect(f.eps * f.shares, closeTo(f.ttmProfit, .00001));
      expect(f.assets, closeTo(f.equity + f.debt + f.currentLiabilities, .00001));
      expect(f.closingCash, closeTo(f.openingCash + f.operatingCash + f.investingCash + f.financingCash, .00001));
      expect(f.equity, closeTo(f.openingEquity + f.ttmProfit - f.dividends, .00001));
      expect(f.assets - f.closingCash, greaterThan(0));
      expect(f.roe, greaterThan(0));
      if (f.sector == 'Banking') expect(f.roce, isNull);
    }
    expect(DemoFundamentals.ratio(10,0), isNull);
  });
  test('dated history uses candle extremes and rejects missing anchors', () {
    final now = DateTime.utc(2026,12,3,12);
    PriceCandle bar(int day, int low, int high, int close) => PriceCandle(startedAt: DateTime.utc(2026,12,day),openMinor: close, highMinor:high,lowMinor:low,closeMinor:close);
    final bars=FundHistoryMetrics.ordered([bar(3,900,1500,1200),bar(1,800,1300,1000),bar(4,100,2000,1500)],now);
    expect(bars.length,2);
    expect(FundHistoryMetrics.range(bars,DateTime.utc(2026,12,1)),(8.0,15.0));
    expect(FundHistoryMetrics.priceReturn(bars,DateTime.utc(2026,12,1),12),closeTo(20,.00001));
    expect(FundHistoryMetrics.priceReturn(bars,DateTime.utc(2025),12),isNull);
    expect(FundHistoryMetrics.monthsBefore(DateTime.utc(2026,3,31),1),DateTime.utc(2026,2,28));
    expect(FundHistoryMetrics.indicativeBand(100,.05),(90.0,110.0));
  });
}
