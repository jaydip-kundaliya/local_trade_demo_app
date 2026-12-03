import '../../error/app_error_reporter.dart';
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:injectable/injectable.dart';

import '../exceptions/live_price_exception.dart';
import '../models/live_instrument_seed.dart';
import '../models/live_price_batch.dart';
import '../models/live_price_tick.dart';
import '../platform/live_price_platform_api.dart';
import 'live_price_lease.dart';
import '../../market/trade_exchange.dart';
import '../../trading/api/trading_local_api.dart';
import '../../trading/models/fund_dto.dart';
import '../../order_execution/demo_market_rules.dart';
import '../models/instrument_market_snapshot.dart';
import '../../trading/api/observed_chart_history.dart';

@lazySingleton
class LivePriceStreamManager with WidgetsBindingObserver {
  LivePriceStreamManager(this._platform, {TradingLocalApi? catalogue}) : _catalogue = catalogue;

  final TradingLocalApi? _catalogue;
  Future<Map<String, FundDto>>? _catalogueFuture;
  Map<String, FundDto> _funds = {};
  final _simulation = InstrumentMarketSimulation();
  final Map<String, InstrumentMarketSnapshot> _snapshots = {};
  final Map<String, FundDto> _resolvedFunds = {};
  final Set<String> _expiredSubscriptions = {};
  InstrumentMarketSnapshot? marketSnapshotFor(String key) => _snapshots[key];

  Future<void> _ensureCatalogue() async {
    final api = _catalogue;
    if (api == null) return;
    try {
      _funds = await (_catalogueFuture ??= api.getFunds().then((funds) => {for (final f in funds) f.id: f}));
    } catch (_) {
      _catalogueFuture = null;
      rethrow;
    }
  }

  final LivePricePlatformApi _platform;
  final Map<String, int> _referenceCounts = {};
  final Map<String, LiveInstrumentSeed> _activeSeeds = {};
  final Map<int, _Lease> _leases = {};
  final Map<String, LivePriceTick> _latest = {};
  StreamSubscription<Object?>? _nativeSubscription;
  Future<void> _operations = Future<void>.value();
  int _nextConsumerId = 0;
  int _lastSequence = -1;
  bool _observingLifecycle = false;
  bool _streamerPaused = false;
  bool _background = false;
  Timer? _sessionTimer;
  Future<void>? _restoreFuture;
  final Map<String, List<double>> _recent = {};
  List<double> recentPrices(String key) => List.unmodifiable(_recent[key] ?? const <double>[]);

  Future<void> restoreQuotes() => _restoreFuture ??= _restore();
  Future<void> _restore() async {
    if (_catalogue == null) return;
    try {
      DemoMarketRules.sessionMode.value = await ObservedChartHistory.instance.readSessionMode();
      for (final tick in await ObservedChartHistory.instance.restoreQuotes()) {
        if (tick.timestamp.isAfter(DateTime.now())) continue;
        _latest.putIfAbsent(tick.instrumentId, () => tick);
        final points = await ObservedChartHistory.instance.recentCloses(tick.instrumentId);
        _recent[tick.instrumentId] = points.isEmpty ? [tick.ltp] : points;
      }
    } catch (error, stack) {
      AppErrorReporter.report('market.restoreQuotes', error, stack);
    }
  }

  void _syncSession() => _setStreamerPaused(_background || (_catalogue != null && !DemoMarketRules.isOpen(DateTime.now())));

  Map<String, LivePriceTick> get latestByInstrumentId =>
      Map<String, LivePriceTick>.unmodifiable(_latest);

  LivePriceTick? latestFor(String instrumentId) => _latest[instrumentId];

  LivePriceLease acquire({required Iterable<LiveInstrumentSeed> instruments}) {
    _ensureConnected();
    final lease = _Lease(++_nextConsumerId, this);
    _leases[lease.id] = lease;
    if (_catalogue != null) {
      _sessionTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _syncSession());
      _syncSession();
    }
    unawaited(
      lease.update(instruments).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        lease.addError(
          LivePriceException('Unable to subscribe to live prices.', error),
          stackTrace,
        );
      }),
    );
    return lease;
  }

  void _ensureConnected() {
    if (_nativeSubscription != null) return;
    if (!_observingLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      _observingLifecycle = true;
      final lifecycleState = WidgetsBinding.instance.lifecycleState;
      _background = lifecycleState != null && lifecycleState != AppLifecycleState.resumed;
      if (_catalogue != null) {
        DemoMarketRules.sessionMode.addListener(_syncSession);
      }
      _syncSession();
    }
    _nativeSubscription = _platform.batches.listen(
      _handleNativeBatch,
      onError: (Object error, StackTrace stackTrace) {
        AppErrorReporter.report('market.nativeStream', error, stackTrace);
        final exception = LivePriceException(
          'Native price stream failed.',
          error,
        );
        for (final lease in _leases.values) {
          lease.addError(exception, stackTrace);
        }
      },
    );
  }

  Future<void> _updateLease(
    _Lease lease,
    Iterable<LiveInstrumentSeed> instruments,
  ) => _serialize(() async {
    if (lease.disposed) return;
    await _ensureCatalogue();
    await restoreQuotes();
    if (lease.disposed) return;
    final next = <String, LiveInstrumentSeed>{};
    for (final seed in instruments) {
      if (seed.instrumentId.isEmpty ||
          seed.ltpMinor <= 0 ||
          seed.previousCloseMinor <= 0 ||
          seed.tickSizeMinor <= 0) {
        throw const LivePriceException('Invalid live instrument seed.');
      }
      if (_funds[seed.fundId] != null && DemoMarketRules.contractUnavailable(_funds[seed.fundId]!.instrumentType, _funds[seed.fundId]!.expiryDate, DateTime.now())) continue;
      final fund = _funds[seed.fundId];
      if (fund != null && fund.instrumentType.toUpperCase() == 'EQUITY') {
        final listing = fund.listingFor(seed.exchange);
        if (listing == null) {
          throw const LivePriceException('Equity listing is unavailable.');
        }
        final band = DemoMarketRules.equityCircuitBand(listing.previousClose, listing.tickSize);
        if (band == null) throw const LivePriceException('Invalid equity circuit reference.');
        // Every consumer of the same listing uses its authoritative catalogue
        // close/tick and the same native circuit bounds.
        next[seed.instrumentId] = LiveInstrumentSeed(
          marketKey: seed.marketKey, fundId: seed.fundId, exchange: seed.exchange,
          assetType: LiveMarketAssetType.equity, symbol: fund.symbol,
          ltpMinor: (listing.ltp * 100).round(),
          previousCloseMinor: (listing.previousClose * 100).round(),
          tickSizeMinor: (listing.tickSize * 100).round(),
          lowerCircuitMinor: band.$1, upperCircuitMinor: band.$2,
        );
      } else {
        next[seed.instrumentId] = seed;
      }
    }
    final oldIds = lease.seeds.keys.toSet();
    final nextIds = next.keys.toSet();
    final removed = oldIds.difference(nextIds);
    final added = nextIds.difference(oldIds);
    final nativeUnsubscribe = <String>[];
    final nativeSubscribe = <LiveInstrumentSeed>[];

    for (final id in removed) {
      final count = (_referenceCounts[id] ?? 0) - 1;
      if (count <= 0) {
        _referenceCounts.remove(id);
        _activeSeeds.remove(id);
        nativeUnsubscribe.add(id);
      } else {
        _referenceCounts[id] = count;
      }
    }
    for (final id in added) {
      final count = _referenceCounts[id] ?? 0;
      _referenceCounts[id] = count + 1;
      if (count == 0) {
        var seed = next[id]!;
        final saved = _latest[id];
        if (saved != null && saved.previousCloseMinor == seed.previousCloseMinor &&
            saved.ltpMinor % seed.tickSizeMinor == 0 && seed.acceptsCircuitPrice(saved.ltpMinor)) {
          seed = LiveInstrumentSeed(marketKey: seed.marketKey, fundId: seed.fundId,
            exchange: seed.exchange, assetType: seed.assetType, symbol: seed.symbol,
            ltpMinor: saved.ltpMinor, previousCloseMinor: seed.previousCloseMinor,
            tickSizeMinor: seed.tickSizeMinor, lowerCircuitMinor: seed.lowerCircuitMinor,
            upperCircuitMinor: seed.upperCircuitMinor);
        }
        _activeSeeds[id] = seed;
        nativeSubscribe.add(seed);
      }
    }
    lease.seeds = next;
    if (nativeUnsubscribe.isNotEmpty) await _platform.unsubscribe(nativeUnsubscribe);
    if (nativeSubscribe.isNotEmpty) await _platform.subscribe(nativeSubscribe);
  });

  Future<void> _disposeLease(_Lease lease) => _serialize(() async {
    if (lease.disposed) return;
    final ids = lease.seeds.keys.toList(growable: false);
    final nativeUnsubscribe = <String>[];
    for (final id in ids) {
      final count = (_referenceCounts[id] ?? 0) - 1;
      if (count <= 0) {
        _referenceCounts.remove(id);
        _activeSeeds.remove(id);
        nativeUnsubscribe.add(id);
      } else {
        _referenceCounts[id] = count;
      }
    }
    lease.disposed = true;
    lease.seeds = const {};
    _leases.remove(lease.id);
    if (_leases.isEmpty) {
      _sessionTimer?.cancel();
      _sessionTimer = null;
    }
    try {
      if (nativeUnsubscribe.isNotEmpty) await _platform.unsubscribe(nativeUnsubscribe);
    } finally {
      await lease.close();
    }
  });

  Future<void> _serialize(Future<void> Function() operation) {
    final result = _operations.then((_) => operation());
    // Keep the queue usable after a failed operation; the caller receives result.
    _operations = result.catchError((Object error, StackTrace stack) {
      AppErrorReporter.report('market.subscriptionOperation', error, stack);
    });
    return result;
  }

  void _handleNativeBatch(Object? raw) {
    try {
      if (_background || (_catalogue != null && !DemoMarketRules.isOpen(DateTime.now()))) return;
      final batch = LivePriceBatch.fromMessage(raw);
      if (batch.sequence <= _lastSequence) return;
      _lastSequence = batch.sequence;
      final normalized = <LivePriceTick>[];
      for (final rawTick in batch.updates) {
        final tick = _normalizeLegacyTick(rawTick);
        if (tick != null) {
          final seed = _activeSeeds[tick.instrumentId];
          if (seed == null || tick.ltpMinor % seed.tickSizeMinor != 0 ||
              !seed.acceptsCircuitPrice(tick.ltpMinor) ||
              (seed.lowerCircuitMinor != null && tick.previousCloseMinor != seed.previousCloseMinor)) continue;
          final fund = _funds[seed.fundId];
          if (fund != null && DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, DateTime.now())) {
            if (_expiredSubscriptions.add(tick.instrumentId)) {
              unawaited(_serialize(() => _platform.unsubscribe([tick.instrumentId])).catchError((Object error, StackTrace stack) {
                AppErrorReporter.report('market.expiredUnsubscribe', error, stack);
              }));
            }
            continue;
          }
          final prior = _latest[tick.instrumentId];
          if (prior != null && (prior.sequence >= tick.sequence || tick.timestamp.isBefore(prior.timestamp))) continue;
          var tradeQuantity = 0;
          if (fund != null && fund.availableExchanges.contains(seed.exchange)) {
            final resolved = _resolvedFunds.putIfAbsent(tick.instrumentId, () => fund.forExchange(seed.exchange));
            final snapshot = _simulation.advance(resolved, tick, _snapshots[tick.instrumentId]);
            if (snapshot != null) {
              _snapshots[tick.instrumentId] = snapshot;
              if (snapshot.sequence == tick.sequence) tradeQuantity = snapshot.tradeQuantity;
            }
          }
          final enriched = tick.withTradeQuantity(tradeQuantity);
          _latest[tick.instrumentId] = enriched;
          final prices = _recent.putIfAbsent(tick.instrumentId, () => <double>[]);
          prices.add(enriched.ltp);
          if (prices.length > 60) prices.removeAt(0);
          normalized.add(enriched);
        }
      }
      if (_catalogue != null && normalized.isNotEmpty) {
        unawaited(ObservedChartHistory.instance.record(normalized, now: DateTime.now()));
      }
      for (final lease in _leases.values.toList(growable: false)) {
        final filtered = normalized
            .where((tick) => lease.seeds.containsKey(tick.instrumentId))
            .toList(growable: false);
        if (filtered.isNotEmpty) {
          lease.add(
            LivePriceBatch(
              sequence: batch.sequence,
              timestamp: batch.timestamp,
              updates: List<LivePriceTick>.unmodifiable(filtered),
            ),
          );
        }
      }
    } on Object catch (error, stackTrace) {
      AppErrorReporter.report('market.decodeBatch', error, stackTrace);
      final exception = LivePriceException(
        'Invalid native price batch.',
        error,
      );
      for (final lease in _leases.values) {
        lease.addError(exception, stackTrace);
      }
    }
  }

  LivePriceTick? _normalizeLegacyTick(LivePriceTick tick) {
    if (_referenceCounts.containsKey(tick.instrumentId)) return tick;
    final candidates = _activeSeeds.values
        .where(
          (seed) =>
              seed.fundId == tick.instrumentId &&
              seed.exchange == TradeExchange.nse,
        )
        .toList(growable: false);
    if (candidates.length != 1) return null;
    return tick.withInstrumentId(candidates.single.marketKey);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    _syncSession();
  }

  void _setStreamerPaused(bool paused) {
    if (_streamerPaused == paused) return;
    _streamerPaused = paused;
    unawaited(
      _serialize(paused ? _platform.pause : _platform.resume).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        final exception = LivePriceException(
          paused
              ? 'Unable to pause live prices.'
              : 'Unable to resume live prices.',
          error,
        );
        for (final lease in _leases.values) {
          lease.addError(exception, stackTrace);
        }
      }),
    );
  }
}

final class _Lease implements LivePriceLease {
  _Lease(this.id, this.manager);

  final int id;
  final LivePriceStreamManager manager;
  final StreamController<LivePriceBatch> _controller =
      StreamController<LivePriceBatch>.broadcast(sync: true);
  Map<String, LiveInstrumentSeed> seeds = const {};
  bool disposed = false;

  @override
  Stream<LivePriceBatch> get stream => _controller.stream;

  @override
  Future<void> update(Iterable<LiveInstrumentSeed> instruments) =>
      manager._updateLease(this, instruments);

  @override
  Future<void> dispose() => manager._disposeLease(this);

  void add(LivePriceBatch batch) {
    if (!disposed) _controller.add(batch);
  }

  void addError(Object error, StackTrace stackTrace) {
    if (!disposed) _controller.addError(error, stackTrace);
  }

  Future<void> close() => _controller.close();
}
