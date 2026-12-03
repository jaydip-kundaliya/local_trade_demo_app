import 'dart:convert';
import 'package:fund/src/fund_details/domain/entities/incremental_chart_indicators.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/domain/entities/advanced_chart.dart';
import 'package:fund/src/fund_details/domain/entities/chart_tools.dart';
import 'package:fund/src/fund_details/domain/entities/price_candle.dart';

PriceCandle candle(int minute,int price) => PriceCandle(startedAt:DateTime.utc(2026,12,3,4,minute),openMinor:price,highMinor:price,lowMinor:price,closeMinor:price,volume:10);

void main() {
  test('incremental indicators match full reference on append, correction and truncation', () {
    final source=[for(var i=0;i<80;i++) candle(i,100+(i*i)%37)];
    for(final indicator in ChartIndicator.values) {
      final cache=IncrementalChartIndicators(indicator);
      void compare(List<PriceCandle> input) {
        final actual=cache.update(input);
        final expected=AdvancedChart.indicatorLines(indicator,input.map((c)=>c.closeMinor.toDouble()).toList());
        expect(actual.length,expected.length);
        for(var j=0;j<expected.length;j++) {
          expect(actual[j].length,expected[j].length);
          for(var i=0;i<expected[j].length;i++) {
            final v=expected[j][i];
            expect(actual[j][i],v==null ? isNull : closeTo(v,1e-8));
          }
        }
      }
      compare(source.take(79).toList());
      compare(source);
      expect(cache.lastRecomputedCount,1);
      compare([...source.take(79),candle(79,222)]);
      expect(cache.lastRecomputedCount,1);
      compare(source.take(40).toList());
      compare([...source.take(10),candle(10,999),...source.skip(11)]);
    }
  });
  test('right edge anchor and candle centre round trip', () {
    for(final zoom in [1.0,2.0,4.0,6.0]) {
      for(final right in [0,20,60,99]) {
        final pan=ChartViewport.panForRight(length:100,zoom:zoom,right:right);
        final view=ChartViewport.forSeries(length:100,zoom:zoom,followLive:false,pan:pan);
        expect(view.end-1,right.clamp(view.count-1,99));
        for(var i=view.start;i<view.end;i++) {expect(view.indexAt(view.center(i,300),300),i);}
      }
    }
  });
  test('comparison starts at shared observation and never fills gaps', () {
    final result=ChartComparison.normalize([candle(0,100),candle(1,110),candle(2,120),candle(3,130)],
      [[candle(1,200),candle(3,220)]],intraday:true);
    expect(result[0][0],isNull);
    expect(result[0][1],0);
    expect(result[1][2],isNull);
    expect(result[1][3],closeTo(10,1e-9));
  });
  test('no common observation gives only missing values', () {
    expect(ChartComparison.normalize([candle(0,100)],[[candle(1,200)]],intraday:true),[[null],[null]]);
  });
  test('drawing anchor round trip preserves timestamp and price', () {
    final a=ChartAnchor(DateTime.utc(2026,12,3,4),12345);
    for(final kind in ChartDrawingKind.values) {
      final original=ChartDrawing(kind,a,a);
      final restored=ChartDrawing.fromJson(jsonDecode(jsonEncode(original.toJson())) as Map<String,dynamic>);
      expect(restored.kind,kind); expect(restored.first.time,a.time); expect(restored.second.price,12345);
    }
  });
  test('custom MACD has correct warmup and histogram', () {
    final values=List<double>.generate(50,(i)=>100+i*i/10);
    final result=AdvancedChart.macd(values,fastPeriod:6,slowPeriod:13,signalPeriod:5);
    expect(result[1][15],isNull); expect(result[1][16],isNotNull);
    expect(result[2].last,closeTo(result[0].last!-result[1].last!,1e-10));
    expect(()=>AdvancedChart.macd(values,fastPeriod:20,slowPeriod:10),throwsArgumentError);
  });
  test('incremental active bucket matches full aggregate', () {
    final source=[for(var i=0;i<15;i++) candle(i,100+i)];
    for(final interval in [1,5,15,30,60]) {
      for(var n=0;n<source.length;n++) {
        final completed=AdvancedChart.aggregate(source.take(n).toList(),interval);
        expect(AdvancedChart.appendActive(completed,source[n],interval),AdvancedChart.aggregate(source.take(n+1).toList(),interval));
      }
    }
  });
}
