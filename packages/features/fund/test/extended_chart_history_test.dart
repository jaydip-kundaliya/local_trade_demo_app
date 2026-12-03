import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/data/mappers/fund_chart_mapper.dart';
import 'package:fund/src/fund_details/domain/entities/advanced_chart.dart';
import 'package:fund/src/fund_details/domain/entities/chart_session_seed.dart';
import 'package:fund/src/fund_details/domain/entities/price_candle.dart';
import 'package:fund/src/fund_details/presentation/bloc/fund_chart/fund_chart_state.dart';

Directory projectRoot() {
  var directory = Directory.current;
  while (!Directory('${directory.path}/packages/foundation/core_data/assets/mock/chart_history').existsSync()) {
    final parent = directory.parent;
    if (parent.path == directory.path) throw StateError('Project root not found.');
    directory = parent;
  }
  return directory;
}

void expectValidCoverage(List<PriceCandle> series, int start) {
  expect(start, greaterThanOrEqualTo(33));
  expect(start, lessThan(series.length));
  final values = series.map((c) => c.closeMinor.toDouble()).toList();
  for (final indicator in ChartIndicator.values.where((v) => v != ChartIndicator.none)) {
    final lines = AdvancedChart.indicatorLines(indicator, values);
    for (final line in lines) {
      expect(line.length, values.length);
      expect(line.skip(start).every((v) => v != null && v.isFinite), isTrue,
          reason: '$indicator must cover every displayed candle, including both endpoints');
    }
    if (indicator == ChartIndicator.bollinger) {
      for (var i = start; i < values.length; i++) {
        expect(lines[1][i]! - lines[0][i]!, closeTo(lines[0][i]! - lines[2][i]!, 1e-7));
      }
    }
    if (indicator == ChartIndicator.rsi) {
      expect(lines.single.skip(start).every((v) => v != null && v >= 0 && v <= 100), isTrue);
    }
    if (indicator == ChartIndicator.macd) {
      for (var i = start; i < values.length; i++) {
        expect(lines[2][i], closeTo(lines[0][i]! - lines[1][i]!, 1e-8));
      }
    }
  }
  final count = series.length - start;
  for (final zoom in [1.0, 2.0, 6.0]) {
    for (final follow in [true, false]) {
      for (final pan in [-100000.0, 0.0, 100000.0]) {
        final viewport = ChartViewport.forSeries(length: count, zoom: zoom, followLive: follow, pan: pan);
        for (final width in [240.0, 320.0, 640.0]) {
          expect(viewport.indexAt(0, width), viewport.start);
          expect(viewport.indexAt(width, width), viewport.end - 1);
          expect(viewport.indexAt(viewport.center(viewport.start, width), width), viewport.start);
          expect(viewport.indexAt(viewport.center(viewport.end - 1, width), width), viewport.end - 1);
        }
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final directory = Directory('${projectRoot().path}/packages/foundation/core_data/assets/mock/chart_history');
  final fixtures = directory.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('all 78 instrument and exchange fixtures exist', () => expect(fixtures.length, 78));

  for (final fixture in fixtures) {
    final name = fixture.uri.pathSegments.last;
    test('$name: actual asset decode, OHLCV, all ranges/intervals and endpoints', () {
      final source = fixture.readAsStringSync();
      final metadata = jsonDecode(source) as Map<String, dynamic>;
      final exchange = TradeExchange.parse(metadata['exchange'] as String);
      final history = MockChartHistory.decode(source,
          fundId: metadata['fundId'] as String, exchange: exchange);
      final daily = FundChartMapper.candles(history.daily);
      final minute = FundChartMapper.candles(history.minutes);
      expect(minute.length, 6000);
      expect(daily.length, greaterThan(33));
      for (var i = 0; i < 16; i++) {
        final session = minute.sublist(i * 375, (i + 1) * 375);
        expect(ChartSessionSeed.dailyFromMinutes(session), daily[daily.length - 16 + i]);
      }
      for (final period in FundChartPeriod.values.where((p) => !p.isIntraday)) {
        final start = AdvancedChart.dailyVisibleStart(daily.length, period.dailyHistoricalLookback);
        expectValidCoverage(daily, start);
        final state = FundChartState(period: period, dailyHistorical: daily.sublist(0, daily.length - 1), dailyActive: daily.last);
        expect(state.visibleCount, daily.length - start);
        expect(state.candleAt(0), daily[start]);
        expect(state.candleAt(state.visibleCount - 1), daily.last);
      }
      for (final interval in [1, 5, 15, 30, 60]) {
        final bars = AdvancedChart.aggregate(minute, interval);
        final expected = (375 / interval).ceil();
        expect(bars.length, expected * 16);
        final start = AdvancedChart.intradayVisibleStart(bars);
        expect(bars.length - start, expected);
        expectValidCoverage(bars, start);
        final atOpen = bars.sublist(0, start + 1);
        expectValidCoverage(atOpen, start);
        expect(ChartMarketClock.ist(bars[start].startedAt).hour, 9);
        expect(ChartMarketClock.ist(bars[start].startedAt).minute, 15);
      }
    });
  }

  test('actual Flutter package asset lookup for both exchanges', () async {
    for (final exchange in TradeExchange.values) {
      final history = await MockChartHistory.load(fundId: 'TCS_EQ', exchange: exchange);
      expect(history.daily.length, 730);
      expect(history.minutes.length, 6000);
    }
  });

  test('current IST session plus live tick: history stays intact, all intervals warm up', () {
    final file = File('${directory.path}/TCS_EQ__NSE.json');
    final history = MockChartHistory.decode(file.readAsStringSync(), fundId: 'TCS_EQ', exchange: TradeExchange.nse);
    final historicalMinutes = FundChartMapper.candles(history.minutes);
    final historicalDaily = FundChartMapper.candles(history.daily);
    final now = DateTime.utc(2026, 12, 3, 4, 10, 20); // 09:40:20 IST
    final elapsed = ChartSessionSeed.elapsedMinutes(now: now, openingMinor: 229940,
      catalogueLtpMinor: 229800, currentLtpMinor: 230070, tickSizeMinor: 5,
      lotSize: 1, sessionVolume: 1000000);
    expect(elapsed.length, 26);
    expect(elapsed.first.startedAt, DateTime.utc(2026, 12, 3, 3, 45));
    expect(elapsed.last.closeMinor, 230070);
    expect(elapsed.last.startedAt, ChartMarketClock.minuteStart(now));
    expect(elapsed.every((c) => c.startedAt.isBefore(now) && c.lowMinor > 0), isTrue);
    final daily = ChartSessionSeed.dailyFromMinutes(elapsed);
    var minutes = CandleAggregator.seed(candles: [...historicalMinutes, ...elapsed], ltpMinor: 230070, timestamp: now);
    var days = CandleAggregator.seed(candles: [...historicalDaily, daily], ltpMinor: 230070, timestamp: now, bucket: CandleBucket.day);
    // Same-minute update, next-minute rollover and stale tick rejection.
    for (final (time, price, volume) in [(now.add(const Duration(seconds: 10)), 230100, 5),
      (now.add(const Duration(minutes: 1)), 230120, 8)]) {
      minutes = CandleAggregator.apply(historical: minutes.historical, active: minutes.active,
          ltpMinor: price, timestamp: time, tradeQuantity: volume);
      days = CandleAggregator.apply(historical: days.historical, active: days.active,
          ltpMinor: price, timestamp: time, tradeQuantity: volume, bucket: CandleBucket.day);
      final allMinutes = [...minutes.historical, minutes.active];
      final allDays = [...days.historical, days.active];
      expect(allMinutes.take(6000), historicalMinutes);
      expect(allDays.take(730), historicalDaily);
      expect(minutes.active.closeMinor, price);
      expect(days.active.closeMinor, price);
      final current = allMinutes.where((c) => ChartMarketClock.sessionDate(c.startedAt) == ChartMarketClock.sessionDate(now)).toList();
      expect(ChartSessionSeed.dailyFromMinutes(current), days.active);
      for (final interval in [1, 5, 15, 30, 60]) {
        final bars = AdvancedChart.aggregate(allMinutes, interval);
        expectValidCoverage(bars, AdvancedChart.intradayVisibleStart(bars));
      }
      expectValidCoverage(allDays, AdvancedChart.dailyVisibleStart(allDays.length, 252));
    }
    final stale = CandleAggregator.apply(historical: minutes.historical, active: minutes.active,
        ltpMinor: 100, timestamp: now.subtract(const Duration(minutes: 2)));
    expect(stale.active, minutes.active);
  });

  test('IST session alignment and bounded retention', () {
    final start = DateTime.utc(2026, 12, 3, 3, 45);
    expect(ChartMarketClock.intervalStart(start.add(const Duration(minutes: 59)), 60), start);
    expect(ChartMarketClock.intervalStart(start.add(const Duration(minutes: 60)), 60), start.add(const Duration(hours: 1)));
    expect(ChartMarketClock.sessionClose(start), DateTime.utc(2026, 12, 3, 10));
    expect(ChartSessionSeed.elapsedMinutes(now: DateTime.utc(2026, 12, 3, 10), openingMinor: 100,
        catalogueLtpMinor: 100, currentLtpMinor: 100, tickSizeMinor: 5, lotSize: 1, sessionVolume: 100), isEmpty);
    expect(CandleBucket.minute.maxCandles, greaterThanOrEqualTo(6375));
    expect(CandleBucket.day.maxCandles, greaterThanOrEqualTo(731));
    final lowPrice = ChartSessionSeed.elapsedMinutes(now: start.add(const Duration(minutes: 30)), openingMinor: 5,
        catalogueLtpMinor: 5, currentLtpMinor: 5, tickSizeMinor: 5, lotSize: 75, sessionVolume: 100);
    for (final c in lowPrice) {
      expect(c.lowMinor, greaterThan(0));
      expect(c.highMinor, greaterThanOrEqualTo(math.max(c.openMinor, c.closeMinor)));
      expect(c.volume % 75, 0);
    }
  });
}
