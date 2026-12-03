import 'dart:math' as math;
import 'advanced_chart.dart';
import 'price_candle.dart';

/// Caches indicator recurrence state at each observation. A corrected active
/// candle or a changed historical prefix invalidates only the affected suffix.
/// No synthetic observations are inserted; warm-up matches AdvancedChart.
final class IncrementalChartIndicators {
  IncrementalChartIndicators(this.indicator, {int? period, this.fast = 12,
    this.slow = 26, this.signal = 9}) : period = period ?? (indicator == ChartIndicator.rsi ? 14 : 20) {
    if (this.period < 2 || this.period > 200 || fast < 2 || slow <= fast || slow > 200 || signal < 2 || signal > 200) {
      throw ArgumentError('Invalid indicator periods');
    }
  }
  final ChartIndicator indicator;
  final int period, fast, slow, signal;
  final _prices = <int>[];
  final _states = <_IndicatorState>[];
  late final List<List<double?>> _lines = List.generate(
    indicator == ChartIndicator.none ? 0 :
    indicator == ChartIndicator.bollinger || indicator == ChartIndicator.macd ? 3 : 1,
    (_) => <double?>[]);
  List<PriceCandle>? _source;
  int lastRecomputedCount = 0;

  /// Returned lists belong to this cache; consumers must not modify them.
  List<List<double?>> update(List<PriceCandle> source) {
    lastRecomputedCount = 0;
    if (identical(source, _source)) return _lines;
    _source = source;
    var common = 0;
    while (common < _prices.length && common < source.length && _prices[common] == source[common].closeMinor) {
      common++;
    }
    _prices.length = common;
    _states.length = common;
    for (final line in _lines) { line.length = common; }
    for (var i = common; i < source.length; i++) {
      final price = source[i].closeMinor.toDouble();
      final prev = i == 0 ? const _IndicatorState() : _states.last;
      _prices.add(source[i].closeMinor);
      var sum = prev.sum, gain = prev.gain, loss = prev.loss;
      var fastSeed = prev.fastSeed, slowSeed = prev.slowSeed, signalSeed = prev.signalSeed;
      var ema = prev.ema, fastEma = prev.fastEma, slowEma = prev.slowEma, signalEma = prev.signalEma;
      switch (indicator) {
        case ChartIndicator.none:
          break;
        case ChartIndicator.sma:
        case ChartIndicator.ema:
        case ChartIndicator.bollinger:
          sum += price;
          if (i >= period) sum -= _prices[i-period];
          final mean = i+1 < period ? null : sum/period;
          if (indicator == ChartIndicator.ema) {
            if (mean != null) ema = ema == null ? mean : ema + (price-ema)*2/(period+1);
            _lines[0].add(ema);
          } else {
            _lines[0].add(mean);
            if (indicator == ChartIndicator.bollinger) {
              var variance = 0.0;
              if (mean != null) {
                for (var j=i-period+1; j<=i; j++) { final d=_prices[j]-mean; variance+=d*d; }
              }
              final offset=2*math.sqrt(variance/period);
              _lines[1].add(mean == null ? null : mean+offset);
              _lines[2].add(mean == null ? null : mean-offset);
            }
          }
          break;
        case ChartIndicator.rsi:
          if (i > 0) {
            final delta=price-_prices[i-1];
            final up=math.max(0.0,delta), down=math.max(0.0,-delta);
            if(i<=period) { gain+=up; loss+=down; if(i==period){gain/=period;loss/=period;} }
            else {gain=(gain*(period-1)+up)/period;loss=(loss*(period-1)+down)/period;}
          }
          _lines[0].add(i<period ? null : loss==0 ? (gain==0 ? 50.0 : 100.0) : 100-100/(1+gain/loss));
          break;
        case ChartIndicator.macd:
          if (i<fast) fastSeed+=price;
          if (i<slow) slowSeed+=price;
          if(i+1>=fast) fastEma=fastEma==null ? fastSeed/fast : fastEma+(price-fastEma)*2/(fast+1);
          if(i+1>=slow) slowEma=slowEma==null ? slowSeed/slow : slowEma+(price-slowEma)*2/(slow+1);
          final line=fastEma==null || slowEma==null ? null : fastEma-slowEma;
          if(line!=null) {
            final n=i-slow+2;
            if(n<=signal) signalSeed+=line;
            if(n>=signal) signalEma=signalEma==null ? signalSeed/signal : signalEma+(line-signalEma)*2/(signal+1);
          }
          _lines[0].add(line);_lines[1].add(signalEma);
          _lines[2].add(line==null || signalEma==null ? null : line-signalEma);
          break;
      }
      _states.add(_IndicatorState(sum:sum,gain:gain,loss:loss,ema:ema,fastSeed:fastSeed,slowSeed:slowSeed,signalSeed:signalSeed,fastEma:fastEma,slowEma:slowEma,signalEma:signalEma));
      lastRecomputedCount++;
    }
    return _lines;
  }
}

final class _IndicatorState {
  const _IndicatorState({this.sum=0,this.gain=0,this.loss=0,this.ema,this.fastSeed=0,this.slowSeed=0,this.signalSeed=0,this.fastEma,this.slowEma,this.signalEma});
  final double sum,gain,loss,fastSeed,slowSeed,signalSeed;
  final double? ema,fastEma,slowEma,signalEma;
}
