import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/domain/entities/advanced_chart.dart';
import 'package:fund/src/fund_details/domain/entities/price_candle.dart';
void main(){
  test('fit retains real warmup and never hides all insufficient history', () {
    expect(AdvancedChart.visibleStart(requestedStart: 0, candleCount: 66,
      indicator: ChartIndicator.sma, fitIndicator: true), 19);
    expect(AdvancedChart.visibleStart(requestedStart: 0, candleCount: 10,
      indicator: ChartIndicator.ema, fitIndicator: true), 0);
    expect(AdvancedChart.visibleStart(requestedStart: 30, candleCount: 66,
      indicator: ChartIndicator.macd, fitIndicator: true), 33);
  });
  test('last candle and indicator share the last slot center', () {
    expect(AdvancedChart.candleCenter(9, 10, 300), 285);
    final values = List<double>.generate(66, (i) => 100 + i.toDouble());
    for (final mode in ChartIndicator.values.where((v) => v != ChartIndicator.none)) {
      final lines = AdvancedChart.indicatorLines(mode, values);
      expect(lines.every((line) => line.length == values.length && line.last != null), isTrue);
    }
  });
  test('MACD histogram equals line minus signal and retains warmup', () {
    final values = List<double>.generate(60, (i) => 100 + i * i / 10);
    final lines = AdvancedChart.macd(values);
    expect(lines.length, 3);
    expect(lines[0][24], isNull);
    expect(lines[1][32], isNull);
    expect(lines[2][32], isNull);
    for (var i = 33; i < values.length; i++) {
      expect(lines[2][i], closeTo(lines[0][i]! - lines[1][i]!, 1e-10));
    }
  });
  test('full history provides SMA warmup for a five-candle viewport', () {
    final values = List<double>.generate(40, (i) => 100 + i.toDouble());
    final full = AdvancedChart.indicatorLines(ChartIndicator.sma, values).single;
    expect(full[35], 125.5);
    expect(AdvancedChart.sma(values.sublist(35), 20).every((v) => v == null), isTrue);
  });
  test('Bollinger bands are symmetric about SMA', () {
    final values = List<double>.generate(40, (i) => i.toDouble());
    final bands = AdvancedChart.bands(values);
    expect(bands[0][19], 9.5);
    expect(bands[1][19]! - bands[0][19]!, closeTo(2 * 5.766281297335398, 1e-9));
    expect(bands[0][19]! - bands[2][19]!, closeTo(bands[1][19]! - bands[0][19]!, 1e-9));
  });
  test('RSI is bounded for monotonically changing values', () {
    expect(AdvancedChart.rsi(List<double>.generate(30, (i) => i.toDouble())).last, 100);
    expect(AdvancedChart.rsi(List<double>.generate(30, (i) => 30.0-i)).last, 0);
  });
  test('aggregation preserves OHLC and observed volume',(){
    final start=DateTime.utc(2026,12,3,10);
    final data=[for(var i=0;i<5;i++) PriceCandle(startedAt:start.add(Duration(minutes:i)),openMinor:100+i,highMinor:105+i,lowMinor:95+i,closeMinor:102+i,volume:10)];
    final c=AdvancedChart.aggregate(data,5).single;
    expect([c.openMinor,c.highMinor,c.lowMinor,c.closeMinor,c.volume],[100,109,95,106,50]);
  });
  test('indicators have warmup and stable flat values',(){
    final data=List<double>.filled(40,100);
    expect(AdvancedChart.sma(data,20)[18],isNull);
    expect(AdvancedChart.sma(data,20).last,100);
    expect(AdvancedChart.ema(data,20).last,100);
    expect(AdvancedChart.rsi(data).last,50);
    expect(AdvancedChart.bands(data)[1].last,100);
    expect(AdvancedChart.macd(data)[0].last,0);
    expect(AdvancedChart.macd(data)[1].last,0);
  });
  test('flat trade increments volume, stale candle does not mutate',(){
    final start=DateTime.utc(2026,12,3,10);
    final c=PriceCandle(startedAt:start,openMinor:100,highMinor:100,lowMinor:100,closeMinor:100);
    final update=CandleAggregator.apply(historical:[],active:c,ltpMinor:100,timestamp:start,tradeQuantity:5);
    expect(update.active.volume,5);
    expect(CandleAggregator.apply(historical:[],active:update.active,ltpMinor:50,timestamp:start.subtract(const Duration(minutes:1))).active,update.active);
  });
}
