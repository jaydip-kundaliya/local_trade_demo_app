import 'dart:math' as math;
import 'price_candle.dart';

enum ChartStyle { candle, line, area, ohlc }
enum ChartIndicator { none, sma, ema, bollinger, rsi, macd }

/// One viewport calculation for rendering, crosshair hit testing and labels.
/// Absolute indicator indexes are always viewport-local + hidden history.
final class ChartViewport {
  const ChartViewport(this.start, this.end);
  final int start;
  final int end;
  int get count => end - start;

  factory ChartViewport.forSeries({required int length, required double zoom,
      required bool followLive, required double pan}) {
    if (length <= 0) return const ChartViewport(0, 0);
    final visible = math.min(length, math.max(12, (length / zoom).round()));
    final maxStart = length - visible;
    final start = followLive ? maxStart : (maxStart - pan / 8).round().clamp(0, maxStart).toInt();
    return ChartViewport(start, start + visible);
  }

  double center(int index, double width) =>
      AdvancedChart.candleCenter(index - start, count, width);
  int indexAt(double x, double width) {
    if (count <= 0 || width <= 0) return start;
    return start + (x / (width / count)).floor().clamp(0, count - 1).toInt();
  }
}

/// Pure OHLC aggregation and indicators. Does not invent missing data.
abstract final class AdvancedChart {
  static int firstCompleteIndex(ChartIndicator indicator) => switch (indicator) {
    ChartIndicator.none => 0,
    ChartIndicator.sma || ChartIndicator.ema || ChartIndicator.bollinger => 19,
    ChartIndicator.rsi => 14,
    ChartIndicator.macd => 33,
  };

  /// Keep the requested range by default. Optional fit removes only the
  /// leading warm-up region, never fabricating observations.
  static int visibleStart({required int requestedStart, required int candleCount,
      required ChartIndicator indicator, required bool fitIndicator}) {
    final first = firstCompleteIndex(indicator);
    if (!fitIndicator || candleCount <= first) return requestedStart;
    return math.max(requestedStart, first);
  }

  /// Display the latest IST session; earlier sessions remain in the series
  /// exclusively for indicator warm-up. Bucketing happens before this step.
  static int intradayVisibleStart(List<PriceCandle> candles) {
    if (candles.isEmpty) return 0;
    final day = ChartMarketClock.sessionDate(candles.last.startedAt);
    var i = candles.length - 1;
    while (i > 0 && ChartMarketClock.sessionDate(candles[i - 1].startedAt) == day) {
      i--;
    }
    return i;
  }

  /// The first 33 raw daily observations are reserved for complete MACD
  /// warm-up, including when All is selected. Never hide every candle of a
  /// genuinely short history. The visible range includes the active candle.
  static int dailyVisibleStart(int candleCount, int lookback) {
    if (candleCount <= 0) return 0;
    final warmup = candleCount > 33 ? 33 : 0;
    return math.max(warmup, candleCount - lookback);
  }

  static double candleCenter(int localIndex, int count, double width) =>
      width / count * (localIndex + .5);

  static List<PriceCandle> aggregate(List<PriceCandle> source, int minutes) {
    if (minutes <= 1) return source;
    final result = <PriceCandle>[];
    for (final c in source) {
      final bucket = ChartMarketClock.intervalStart(c.startedAt, minutes);
      if (result.isNotEmpty && result.last.startedAt == bucket) {
        final previous = result.removeLast();
        result.add(PriceCandle(startedAt: bucket, openMinor: previous.openMinor,
          highMinor: math.max(previous.highMinor,c.highMinor), lowMinor: math.min(previous.lowMinor,c.lowMinor),
          closeMinor: c.closeMinor, volume: previous.volume+c.volume));
      } else {
        result.add(PriceCandle(startedAt: bucket, openMinor: c.openMinor, highMinor: c.highMinor,
          lowMinor: c.lowMinor, closeMinor: c.closeMinor, volume: c.volume));
      }
    }
    return List.unmodifiable(result);
  }
  static List<double?> sma(List<double> values, int period) {
    var sum = 0.0;
    return List.generate(values.length, (i) {
      sum += values[i];
      if (i >= period) sum -= values[i-period];
      return i+1 < period ? null : sum/period;
    });
  }
  static List<double?> ema(List<double> values, int period) {
    final seed = sma(values,period);
    double? previous;
    return List.generate(values.length, (i) {
      if (i+1 < period) return null;
      return previous = previous == null ? seed[i]! : previous! + (values[i]-previous!)*2/(period+1);
    });
  }
  static List<double?> rsi(List<double> values, {int period=14}) {
    var gain=0.0, loss=0.0;
    return List.generate(values.length, (i) {
      if (i==0) return null;
      final delta=values[i]-values[i-1];
      final up=math.max(0.0,delta), down=math.max(0.0,-delta);
      if(i<=period){gain+=up;loss+=down;if(i<period)return null;gain/=period;loss/=period;}
      else {gain=(gain*(period-1)+up)/period;loss=(loss*(period-1)+down)/period;}
      return loss==0 ? (gain==0 ? 50.0 : 100.0) : 100-100/(1+gain/loss);
    });
  }
  static List<List<double?>> bands(List<double> values, {int period=20}) {
    final middle=sma(values,period);
    final upper=<double?>[], lower=<double?>[];
    for(var i=0;i<values.length;i++){
      final mean=middle[i];
      if(mean==null){upper.add(null);lower.add(null);continue;}
      var variance=0.0;
      for(var j=i-period+1;j<=i;j++){final d=values[j]-mean;variance+=d*d;}
      final offset=2*math.sqrt(variance/period);
      upper.add(mean+offset);lower.add(mean-offset);
    }
    return [middle,upper,lower];
  }
  static List<List<double?>> indicatorLines(ChartIndicator indicator, List<double> values) => switch (indicator) {
    ChartIndicator.none => [],
    ChartIndicator.sma => [sma(values, 20)],
    ChartIndicator.ema => [ema(values, 20)],
    ChartIndicator.bollinger => bands(values),
    ChartIndicator.rsi => [rsi(values)],
    ChartIndicator.macd => macd(values),
  };
  static List<List<double?>> macd(List<double> values) {
    final fast=ema(values,12), slow=ema(values,26);
    final line=List<double?>.generate(values.length,(i)=>fast[i]==null||slow[i]==null?null:fast[i]!-slow[i]!);
    final signal=ema(line.whereType<double>().toList(),9);
    final aligned = [...List<double?>.filled(values.length-signal.length,null),...signal];
    final histogram = List<double?>.generate(values.length, (i) =>
        line[i] == null || aligned[i] == null ? null : line[i]! - aligned[i]!);
    return [line, aligned, histogram];
  }
}
