import 'package:core_data/core_data.dart';
import 'package:injectable/injectable.dart';

import '../../domain/entities/price_candle.dart';
import '../../domain/repositories/fund_chart_repository.dart';
import '../../domain/repositories/fund_repository.dart';
import '../mappers/fund_chart_mapper.dart';

@LazySingleton(as: FundChartRepository)
final class FundChartRepositoryImpl implements FundChartRepository {
  const FundChartRepositoryImpl(this._tradingLocalApi);

  final TradingLocalApi _tradingLocalApi;

  @override
  Future<FundChartSnapshot> getChartData({
    required String fundId,
    required TradeExchange exchange,
  }) async {
    final funds = await _tradingLocalApi.getFunds();
    for (final fund in funds) {
      if (fund.id != fundId) continue;
      final FundDto resolved;
      try {
        resolved = fund.forExchange(exchange);
      } on Object {
        throw FundNotFoundException(fundId);
      }
      final history = await MockChartHistory.load(fundId: fundId, exchange: exchange);
      final now = DateTime.now();
      final expiry = resolved.expiryDate;
      // Respect extra simulation holidays configured at runtime and never
      // expose a completed bar after expiry or ahead of the current clock.
      bool included(PriceCandleDto c, {required bool minute}) {
        final date = ChartMarketClock.sessionDate(c.startedAt);
        if (!DemoMarketRules.tradingDay(date)) return false;
        if (expiry != null && date.isAfter(DateTime.utc(expiry.year, expiry.month, expiry.day))) return false;
        final end = minute ? c.startedAt.add(const Duration(minutes: 1)) :
            ChartMarketClock.sessionClose(c.startedAt);
        return !end.isAfter(now);
      }
      MockChartHistory? observed;
      try {
        observed = await ObservedChartHistory.instance.read(
          MarketInstrumentKey(fundId: fundId, exchange: exchange).value, now);
      } catch (_) {
        ObservedChartHistory.instance.recordingFailed = true;
      }
      bool observedIncluded(PriceCandleDto c, {bool daily = false}) =>
        !DemoMarketRules.contractUnavailable(resolved.instrumentType, expiry, c.startedAt) &&
        (daily ? !ChartMarketClock.sessionDate(c.startedAt).isAfter(ChartMarketClock.sessionDate(now)) : !c.startedAt.isAfter(now));
      final minutes = ObservedChartHistory.merge(
        history.minutes.where((c) => included(c, minute: true)),
        (observed?.minutes ?? const <PriceCandleDto>[]).where(observedIncluded), daily: false);
      final days = ObservedChartHistory.merge(
        history.daily.where((c) => included(c, minute: false)),
        (observed?.daily ?? const <PriceCandleDto>[]).where((c) => observedIncluded(c, daily: true)), daily: true);
      return FundChartSnapshot(
        fundId: resolved.id,
        exchange: exchange,
        symbol: resolved.symbol,
        instrumentType: resolved.instrumentType,
        intradayCandles: FundChartMapper.candles(minutes),
        dailyCandles: FundChartMapper.candles(days),
        latestLtpMinor: (resolved.ltp * 100).round(),
        previousCloseMinor: (resolved.previousClose * 100).round(),
        tickSizeMinor: (resolved.tickSize * 100).round().clamp(1, 1 << 30),
        expiryDate: expiry,
        openingPriceMinor: (resolved.open * 100).round(),
        lotSize: resolved.instrumentType == 'EQUITY' ? 1 : resolved.lotSize,
        sessionVolume: resolved.volume,
      );
    }
    throw FundNotFoundException(fundId);
  }
}
