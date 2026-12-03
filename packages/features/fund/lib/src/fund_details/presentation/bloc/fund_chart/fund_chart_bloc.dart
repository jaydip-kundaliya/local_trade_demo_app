import 'dart:async';

import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';

import '../../../domain/entities/price_candle.dart';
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
  String _instrumentType = 'EQUITY';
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
      if (DemoMarketRules.contractUnavailable(_instrumentType, _expiry, tick.timestamp) ||
          !DemoMarketRules.isOpen(tick.timestamp) || tick.timestamp.isAfter(DateTime.now())) {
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
      _instrumentType = snapshot.instrumentType;
      final now = DateTime.now();
      final expired = DemoMarketRules.contractUnavailable(_instrumentType, _expiry, now);
      final cached = _livePrices.latestFor(snapshot.marketKey);
      final fresh = cached != null && cached.sequence >= 0 && DemoMarketRules.freshQuote(cached.timestamp, now);
      final quote = fresh ? cached!.ltpMinor : snapshot.latestLtpMinor;
      final tickSize = snapshot.tickSizeMinor;
      final alignedQuote = (quote / tickSize).round().clamp(1, 1 << 40).toInt() * tickSize;
      _lastSequence = cached?.sequence;
      _lastTimestamp = cached?.timestamp;
      final minutes = snapshot.intradayCandles;
      final days = snapshot.dailyCandles;
      final liveSession = !expired && DemoMarketRules.isOpen(now);
      if (minutes.isEmpty || days.isEmpty) {
        throw const FormatException('No chart observations available.');
      }
      // Do not synthesize a session from catalogue prices. The next actual
      // tick opens a new bucket; the last known observations remain visible.
      final minute = CandleSeriesUpdate(historical: List.unmodifiable(minutes.take(minutes.length - 1)), active: minutes.last);
      final daily = CandleSeriesUpdate(historical: List.unmodifiable(days.take(days.length - 1)), active: days.last);
      final ltpMinor = liveSession && fresh ? alignedQuote : daily.active.closeMinor;
      emit(
        state.copyWith(
          status: FundChartStatus.loaded,
          minuteHistorical: minute.historical,
          minuteActive: minute.active,
          dailyHistorical: daily.historical,
          dailyActive: daily.active,
          latestLtpMinor: ltpMinor,
          lastTickDirection: liveSession && fresh ? cached!.direction : LivePriceDirection.flat,
          liveUnavailable: !liveSession || !fresh,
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
