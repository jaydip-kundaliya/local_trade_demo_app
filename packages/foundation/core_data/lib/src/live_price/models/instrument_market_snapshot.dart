import 'dart:math' as math;
import '../../trading/models/fund_dto.dart';
import '../../trading/models/market_depth_level_dto.dart';
import '../../order_execution/demo_market_rules.dart';
import 'live_price_tick.dart';

/// In-memory fictional market statistics, keyed by exchange-aware instrument ID.
class InstrumentMarketSnapshot {
  InstrumentMarketSnapshot({required this.ltp, required this.open,
    required this.previousClose, required this.high, required this.low,
    required this.volume, required this.turnover, required this.openInterest,
    required this.impliedVolatility, required this.sequence, required this.timestamp,
    required this.lastDerivativeUpdate, required this.tradeQuantity,
    required List<MarketDepthLevelDto> bids, required List<MarketDepthLevelDto> asks})
    : bids = List.unmodifiable(bids), asks = List.unmodifiable(asks);
  final double ltp, open, previousClose, high, low, turnover;
  final int volume, sequence, tradeQuantity;
  final int? openInterest;
  final double? impliedVolatility;
  final DateTime timestamp, lastDerivativeUpdate;
  final List<MarketDepthLevelDto> bids, asks;
  int get totalBidQuantity => bids.fold<int>(0, (sum, level) => sum + level.quantity);
  int get totalAskQuantity => asks.fold<int>(0, (sum, level) => sum + level.quantity);
  double? get averagePrice => volume == 0 ? null : turnover / volume;
  double? get spread => bids.isEmpty || asks.isEmpty || bids.first.price <= 0 || asks.first.price <= 0 ? null : asks.first.price - bids.first.price;
}

/// One mutation per accepted native tick; never called by widgets.
class InstrumentMarketSimulation {
  InstrumentMarketSimulation({math.Random? random}) : _random = random ?? math.Random();
  final math.Random _random;
  InstrumentMarketSnapshot? advance(FundDto fund, LivePriceTick tick, InstrumentMarketSnapshot? old) {
    if (DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, tick.timestamp)) return old;
    if (old != null && (tick.sequence <= old.sequence || tick.timestamp.isBefore(old.timestamp))) return old;
    final step = math.max(1, (fund.tickSize * 100).round());
    if (tick.ltpMinor <= 0 || tick.ltpMinor % step != 0) return old;
    final band = fund.instrumentType.toUpperCase() == 'EQUITY'
        ? DemoMarketRules.equityCircuitBand(fund.previousClose, fund.tickSize) : null;
    if (fund.instrumentType.toUpperCase() == 'EQUITY' &&
        (band == null || tick.ltpMinor < band.$1 || tick.ltpMinor > band.$2)) return old;
    final lot = math.max(1, fund.lotSize);
    final center = tick.ltpMinor ~/ step;
    final gap = 1 + _random.nextInt(3);
    List<MarketDepthLevelDto> levels(bool bid) {
      final previous = bid ? old?.bids : old?.asks;
      final initial = bid ? fund.marketDepth.bids : fund.marketDepth.asks;
      return List.generate(5, (i) {
        final units = bid ? center - 1 - i : center + gap - 1 + i;
        if (units <= 0 || (band != null &&
            (units * step < band.$1 || units * step > band.$2))) {
          return const MarketDepthLevelDto(price: 0, quantity: 0, orderCount: 0);
        }
        final prior = previous != null && i < previous.length ? previous[i] : i < initial.length ? initial[i] : null;
        final priorLots = prior == null || prior.quantity == 0 ? 5 + _random.nextInt(25) : math.max(1, prior.quantity ~/ lot);
        final lots = math.max(1, math.min(100000, priorLots + (_random.nextInt(3) == 0 ? _random.nextInt(9) - 4 : 0)));
        final orders = math.max(1, math.min(lots, (prior?.orderCount ?? 3) + (_random.nextInt(4) == 0 ? _random.nextInt(3) - 1 : 0)));
        return MarketDepthLevelDto(price: units * step / 100, quantity: lots * lot, orderCount: orders);
      });
    }
    final newSession = old != null && DemoMarketRules.ist(old.timestamp).toIso8601String().substring(0, 10) != DemoMarketRules.ist(tick.timestamp).toIso8601String().substring(0, 10);
    final baseVolume = newSession ? 0 : old?.volume ?? math.max(0, fund.volume);
    final baseTurnover = newSession ? 0.0 : old?.turnover ?? baseVolume * fund.ltp;
    final trade = tick.direction != LivePriceDirection.flat || _random.nextInt(3) == 0 ? lot * (1 + _random.nextInt(12)) : 0;
    final derivativeDue = old == null || tick.timestamp.difference(old.lastDerivativeUpdate) >= const Duration(seconds: 5);
    var oi = old?.openInterest ?? fund.openInterest;
    var iv = old?.impliedVolatility ?? fund.impliedVolatility;
    if (derivativeDue) {
      if (oi != null) oi = math.max(0, oi + (_random.nextInt(5)-2)*lot);
      if (iv != null) iv = math.max(0.0, math.min(500.0, iv + (_random.nextDouble()-.5)*.4));
    }
    return InstrumentMarketSnapshot(ltp: tick.ltp, open: newSession ? tick.ltp : old?.open ?? fund.open,
      previousClose: tick.previousClose, high: math.max(newSession ? tick.ltp : old?.high ?? fund.high, tick.ltp),
      low: math.min(newSession ? tick.ltp : old?.low ?? fund.low, tick.ltp), volume: baseVolume + trade,
      turnover: baseTurnover + trade * tick.ltp, openInterest: oi, impliedVolatility: iv,
      sequence: tick.sequence, timestamp: tick.timestamp, lastDerivativeUpdate: derivativeDue ? tick.timestamp : old!.lastDerivativeUpdate,
      tradeQuantity: trade, bids: levels(true), asks: levels(false));
  }
}
