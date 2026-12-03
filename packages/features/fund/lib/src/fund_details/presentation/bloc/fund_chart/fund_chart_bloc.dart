import 'dart:async';

import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';

import '../../../domain/entities/price_candle.dart';
import '../../../domain/entities/chart_session_seed.dart';
import '../../../domain/repositories/fund_chart_repository.dart';
import 'fund_chart_state.dart';

@injectable
class FundChartBloc extends Bloc<FundChartEvent, FundChartState> {
  FundChartBloc(this._repository, this._livePrices)
    : super(const FundChartState()) {
    on<FundChartStarted>(_onStarted);
    on<FundChartPeriodChanged>(_onPeriodChanged);
    on<FundChartLivePricesReceived>(_onLivePrices);
    on<FundChartRetryRequested>(_onRetry);
    on<FundChartStreamFailed>(_onStreamFailed);
  }

  final FundChartRepository _repository;
  final LivePriceStreamManager _livePrices;
  LivePriceLease? _lease;
  int? _lastSequence;
  DateTime? _lastTimestamp;
  DateTime? _expiry;
  int _generation = 0;
  StreamSubscription<LivePriceBatch>? _subscription;

  Future<void> _detach() async {
    final subscription = _subscription;
    final lease = _lease;
    _subscription = null;
    _lease = null;
    await subscription?.cancel();
    await lease?.dispose();
  }

  @override
  Future<void> close() async {
    _generation++;
    await _detach();
    return super.close();
  }

  Future<void> _onStarted(
    FundChartStarted event,
    Emitter<FundChartState> emit,
  ) async {
    final generation = ++_generation;
    _lastSequence = null;
    _lastTimestamp = null;
    _expiry = null;
    emit(FundChartState(
      status: FundChartStatus.loading,
      fundId: event.fundId,
      exchange: event.exchange,
      period: state.period,
    ));
    await _detach();
    if (isClosed || emit.isDone || generation != _generation) return;
    await _load(emit, generation);
  }

  Future<void> _onRetry(
    FundChartRetryRequested event,
    Emitter<FundChartState> emit,
  ) async {
    if (state.fundId == null) return;
    final generation = ++_generation;
    emit(state.copyWith(status: FundChartStatus.loading, clearError: true));
    await _detach();
    if (isClosed || emit.isDone || generation != _generation) return;
    await _load(emit, generation);
  }

  void _onPeriodChanged(
    FundChartPeriodChanged event,
    Emitter<FundChartState> emit,
  ) {
    if (state.status != FundChartStatus.loaded) return;
    if (state.period == event.period) return;
    emit(state.copyWith(period: event.period));
  }

  void _onStreamFailed(
    FundChartStreamFailed event,
    Emitter<FundChartState> emit,
  ) {
    if (state.status == FundChartStatus.loaded) {
      emit(state.copyWith(liveUnavailable: true));
    }
  }

  void _onLivePrices(
    FundChartLivePricesReceived event,
    Emitter<FundChartState> emit,
  ) {
    if (state.status != FundChartStatus.loaded || state.fundId == null) {
      return;
    }
    final marketKey = MarketInstrumentKey(
      fundId: state.fundId!,
      exchange: state.exchange,
    ).value;
    for (final tick in event.batch.updates) {
      if (tick.instrumentId != marketKey) continue;
      if (DemoMarketRules.contractExpired(_expiry, tick.timestamp) ||
          !DemoMarketRules.isOpen(tick.timestamp)) {
        if (!state.liveUnavailable) emit(state.copyWith(liveUnavailable: true));
        continue;
      }
      if (_lastSequence != null && tick.sequence <= _lastSequence! ||
          _lastTimestamp != null && tick.timestamp.isBefore(_lastTimestamp!)) continue;
      _lastSequence = tick.sequence;
      _lastTimestamp = tick.timestamp;
      final next = _applyTick(tick);
      if (_isNoOpTick(state, next)) return;
      emit(next);
      return;
    }
  }

  Future<void> _load(Emitter<FundChartState> emit, int generation) async {
    final fundId = state.fundId;
    if (fundId == null) return;
    try {
      final snapshot = await _repository.getChartData(
        fundId: fundId,
        exchange: state.exchange,
      );
      if (isClosed || emit.isDone || generation != _generation) return;
      _expiry = snapshot.expiryDate;
      final now = DateTime.now();
      final expired = DemoMarketRules.contractExpired(_expiry, now);
      final cached = _livePrices.latestFor(snapshot.marketKey);
      final fresh = cached != null && DemoMarketRules.freshQuote(cached.timestamp, now);
      final quote = fresh ? cached!.ltpMinor : snapshot.latestLtpMinor;
      final tickSize = snapshot.tickSizeMinor;
      final alignedQuote = (quote / tickSize).round().clamp(1, 1 << 40).toInt() * tickSize;
      _lastSequence = cached?.sequence;
      _lastTimestamp = cached?.timestamp;
      var minutes = snapshot.intradayCandles;
      var days = snapshot.dailyCandles;
      final date = ChartMarketClock.sessionDate(now);
      final regularSession = !expired && DemoMarketRules.tradingDay(date) &&
          ChartMarketClock.withinSession(now);
      final liveSession = !expired && DemoMarketRules.isOpen(now);
      if (regularSession) {
        final existing = minutes.where((c) => ChartMarketClock.sessionDate(c.startedAt) == date).toList();
        final current = existing.isEmpty ? ChartSessionSeed.elapsedMinutes(
          now: now,
          openingMinor: snapshot.openingPriceMinor ?? snapshot.previousCloseMinor,
          catalogueLtpMinor: snapshot.latestLtpMinor,
          currentLtpMinor: alignedQuote,
          tickSizeMinor: tickSize,
          lotSize: snapshot.lotSize,
          sessionVolume: snapshot.sessionVolume,
        ) : existing;
        if (current.isNotEmpty) {
          if (existing.isEmpty) minutes = [...minutes, ...current];
          days = [
            ...days.where((c) => ChartMarketClock.sessionDate(c.startedAt) != date),
            ChartSessionSeed.dailyFromMinutes(current),
          ];
        }
      }
      // Do not seed a new candle on a weekend, holiday, after the regular
      // session, or after a contract expires. The always-open development
      // override intentionally still allows off-session live candles.
      if (!liveSession && (minutes.isEmpty || days.isEmpty)) {
        throw const FormatException('No completed chart session.');
      }
      final minute = CandleAggregator.seed(
        candles: minutes,
        ltpMinor: liveSession ? alignedQuote : minutes.last.closeMinor,
        timestamp: liveSession ? now : minutes.last.startedAt,
      );
      final daily = CandleAggregator.seed(
        candles: days,
        ltpMinor: liveSession ? alignedQuote : days.last.closeMinor,
        timestamp: liveSession ? now : days.last.startedAt,
        bucket: CandleBucket.day,
      );
      final ltpMinor = liveSession ? alignedQuote : daily.active.closeMinor;
      emit(
        state.copyWith(
          status: FundChartStatus.loaded,
          minuteHistorical: minute.historical,
          minuteActive: minute.active,
          dailyHistorical: daily.historical,
          dailyActive: daily.active,
          latestLtpMinor: ltpMinor,
          lastTickDirection: liveSession && fresh ? cached!.direction : LivePriceDirection.flat,
          liveUnavailable: !liveSession,
          clearError: true,
          symbol: snapshot.symbol,
        ),
      );
      if (!expired) _watch(snapshot.liveSeed, generation);
    } on Object {
      if (isClosed || emit.isDone || generation != _generation) return;
      emit(
        state.copyWith(
          status: FundChartStatus.error,
          errorMessage: 'Unable to load chart',
        ),
      );
    }
  }

  void _watch(LiveInstrumentSeed seed, int generation) {
    if (isClosed || generation != _generation) return;
    final acquired = _livePrices.acquire(instruments: [seed]);
    _lease = acquired;
    _subscription = acquired.stream.listen(
      (batch) {
        if (!isClosed && generation == _generation) add(FundChartLivePricesReceived(batch));
      },
      onError: (_) {
        if (!isClosed && generation == _generation) add(const FundChartStreamFailed());
      },
    );
  }

  FundChartState _applyTick(LivePriceTick tick) {
    final quantity = tick.tradeQuantity;
    final minute = _advance(
      historical: state.minuteHistorical,
      active: state.minuteActive,
      tick: tick,
      tradeQuantity: quantity,
    );
    final daily = _advance(
      historical: state.dailyHistorical,
      active: state.dailyActive,
      tick: tick,
      tradeQuantity: quantity,
      bucket: CandleBucket.day,
    );
    return state.copyWith(
      minuteHistorical: minute.historical,
      minuteActive: minute.active,
      dailyHistorical: daily.historical,
      dailyActive: daily.active,
      latestLtpMinor: tick.ltpMinor,
      lastTickDirection: tick.direction,
      liveUnavailable: false,
    );
  }

  CandleSeriesUpdate _advance({
    required List<PriceCandle> historical,
    required PriceCandle? active,
    required LivePriceTick tick,
    CandleBucket bucket = CandleBucket.minute,
    required int tradeQuantity,
  }) {
    if (active == null) {
      return CandleAggregator.seed(
        candles: historical,
        ltpMinor: tick.ltpMinor,
        timestamp: tick.timestamp,
        bucket: bucket,
        tradeQuantity: tradeQuantity,
      );
    }
    return CandleAggregator.apply(
      historical: historical,
      active: active,
      ltpMinor: tick.ltpMinor,
      timestamp: tick.timestamp,
      bucket: bucket,
      tradeQuantity: tradeQuantity,
    );
  }

  static bool _isNoOpTick(FundChartState current, FundChartState next) =>
      current.liveUnavailable == next.liveUnavailable &&
      current.latestLtpMinor == next.latestLtpMinor &&
      current.lastTickDirection == next.lastTickDirection &&
      current.minuteActive == next.minuteActive &&
      current.dailyActive == next.dailyActive &&
      identical(current.minuteHistorical, next.minuteHistorical) &&
      identical(current.dailyHistorical, next.dailyHistorical);
}
