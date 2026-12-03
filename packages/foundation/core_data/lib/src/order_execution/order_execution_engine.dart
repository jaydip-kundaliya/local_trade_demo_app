import 'dart:async';
import 'dart:math' as math;
import 'demo_market_rules.dart';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../account_funds/api/account_funds_local_api.dart';
import '../account_funds/models/order_cash_ledger.dart';
import '../live_price/models/live_instrument_seed.dart';
import '../live_price/models/live_price_batch.dart';
import '../live_price/stream/live_price_lease.dart';
import '../live_price/stream/live_price_stream_manager.dart';
import '../market/market_instrument_key.dart';
import '../market/trade_exchange.dart';
import '../orderbook/models/order_dto.dart';
import '../orderbook/store/order_book_change.dart';
import '../orderbook/store/order_store.dart';
import '../positions/exceptions/position_exception.dart';
import '../positions/position_service.dart';
import '../trading/api/trading_local_api.dart';
import '../trading/models/fund_dto.dart';

@lazySingleton
class OrderExecutionEngine {
  OrderExecutionEngine(
    this._orders,
    this._prices,
    this._tradingApi,
    this._positions, {
    AccountFundsLocalApi? accountFunds,
  }) : _accountFunds = accountFunds;

  final OrderStore _orders;
  final LivePriceStreamManager _prices;
  final TradingLocalApi _tradingApi;
  final PositionService _positions;
  final AccountFundsLocalApi? _accountFunds;
  Timer? _expiryTimer;
  final Map<String, (DateTime, int)> _lastTicks = {};
  final Set<String> _processingOrderIds = <String>{};
  Map<String, FundDto> _funds = const {};
  StreamSubscription<OrderBookChange>? _orderSubscription;
  StreamSubscription<LivePriceBatch>? _priceSubscription;
  LivePriceLease? _lease;
  Future<void> _operations = Future<void>.value();
  Future<void>? _starting;

  bool get isStarted => _starting != null;
  Set<String> get activeInstrumentIds =>
      _activeOrders().map((order) => order.fundId).toSet();
  Set<String> get _activeMarketKeys => _activeOrders()
      .map((order) => _marketKey(order.fundId, order.exchange))
      .toSet();

  Future<void> start() =>
      _starting ??= _start().catchError((Object error, StackTrace stack) async {
        await stop();
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _start() async {
    final results = await Future.wait<dynamic>([
      _orders.initialize(),
      _tradingApi.getFunds(),
    ]);
    final funds = results[1] as List<FundDto>;
    _funds = <String, FundDto>{for (final fund in funds) fund.id: fund};
    _orderSubscription = _orders.changes.listen(_onOrdersChanged);
    await _expireDayOrders();
    await _synchronizeLease();
    _expiryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_enqueue(_expireDayOrders).catchError((Object _) {}));
    });
    await _evaluateLatest();
  }

  void _onOrdersChanged(OrderBookChange change) {
    // A fill itself must not replay the same tick and consume liquidity again.
    unawaited(_enqueue(_synchronizeLease).catchError((Object _) {}));
  }

  void _onPrices(LivePriceBatch batch) {
    unawaited(
      _enqueue(() async {
        for (final tick in batch.updates) {
          await _evaluateTick(
            tick.instrumentId,
            tick.ltp,
            tick.timestamp,
            tick.sequence,
          );
        }
      }).catchError((Object _) {}),
    );
  }

  Future<void> _synchronizeLease() async {
    final seeds = <LiveInstrumentSeed>[];
    for (final marketKey in _activeMarketKeys) {
      final order = _activeOrders().firstWhere(
        (item) => _marketKey(item.fundId, item.exchange) == marketKey,
      );
      final fund = _funds[order.fundId];
      if (fund == null) continue;
      final exchange = TradeExchange.parse(order.exchange);
      final listing = fund.listingFor(exchange);
      if (listing == null) continue;
      seeds.add(
        LiveInstrumentSeed.fromPrices(
          marketKey: marketKey,
          fundId: fund.id,
          exchange: exchange,
          assetType: switch (fund.instrumentType) {
            'FUTURE' => LiveMarketAssetType.future,
            'OPTION' => LiveMarketAssetType.option,
            _ => LiveMarketAssetType.equity,
          },
          symbol: fund.symbol,
          ltp: listing.ltp,
          previousClose: listing.previousClose,
          tickSize: listing.tickSize,
        ),
      );
    }
    final lease = _lease;
    if (lease == null) {
      if (seeds.isEmpty) return;
      final acquired = _prices.acquire(instruments: seeds);
      _lease = acquired;
      _priceSubscription = acquired.stream.listen(_onPrices);
    } else {
      await lease.update(seeds);
    }
  }

  Future<void> _evaluateLatest() async {
    for (final marketKey in _activeMarketKeys) {
      final tick = _prices.latestFor(marketKey);
      if (tick != null)
        await _evaluateTick(marketKey, tick.ltp, tick.timestamp, tick.sequence);
    }
  }

  Future<void> _evaluateTick(
    String key,
    double ltp,
    DateTime timestamp,
    int sequence,
  ) async {
    final last = _lastTicks[key];
    if (last != null &&
        (timestamp.isBefore(last.$1) ||
            (timestamp == last.$1 && sequence <= last.$2)))
      return;
    _lastTicks[key] = (timestamp, sequence);
    await _evaluateInstrument(key, ltp, quoteTime: timestamp);
  }

  Future<void> _evaluateInstrument(
    String marketKey,
    double ltp, {
    DateTime? quoteTime,
  }) async {
    if (!ltp.isFinite || ltp <= 0) return;
    if (quoteTime != null &&
        DateTime.now().difference(quoteTime) > const Duration(seconds: 10))
      return;
    final active =
        _activeOrders()
            .where(
              (order) => _marketKey(order.fundId, order.exchange) == marketKey,
            )
            .toList()
          ..sort((a, b) {
            final time = a.createdAt.compareTo(b.createdAt);
            return time != 0 ? time : a.id.compareTo(b.id);
          });
    if (active.isEmpty) return;
    final fund = _funds[active.first.fundId];
    var remaining = _accountFunds == null
        ? 2147483647
        : DemoMarketRules.capacity(
            lotSize: fund?.lotSize ?? 1,
            derivative: active.first.instrumentType.toLowerCase() != 'equity',
          );
    for (final order in active) {
      if (quoteTime != null && order.createdAt.isAfter(quoteTime)) continue;
      remaining -= await _evaluateOrder(order.id, ltp, remaining);
    }
  }

  Future<int> _evaluateOrder(String orderId, double ltp, int capacity) async {
    if (!_processingOrderIds.add(orderId)) return 0;
    try {
      var order = _orders.current
          .where((item) => item.id == orderId)
          .firstOrNull;
      if (order == null || !_isActive(order.status)) return 0;
      final now = DateTime.now();
      if (DemoMarketRules.contractExpired(_funds[order.fundId]?.expiryDate, now)) {
        await _orders.cancel(order.id, reason: 'Contract expired');
        return 0;
      }
      if (_accountFunds != null && _dayExpired(order, now)) {
        await _orders.cancel(order.id, reason: 'Session expired');
        return 0;
      }
      if (_accountFunds != null &&
          !DemoMarketRules.eligible(order.validity, order.createdAt, now))
        return 0;
      if (order.validity.toUpperCase() == 'IOC') {
        // IOC is resolved in its original placement transaction. A legacy
        // persisted IOC must never execute on a later tick.
        await _orders.cancel(order.id, reason: 'IOC remainder expired');
        return 0;
      }
      if (order.status == 'triggerPending') {
        if (!_triggerReached(order, ltp)) return 0;
        final previous = order;
        order = order.copyWith(status: 'open', updatedAt: now);
        if (!await _orders.replace(order, expected: previous)) return 0;
        final triggered = _orders.current
            .where((item) => item.id == orderId)
            .firstOrNull;
        if (triggered == null || triggered.status != 'open') return 0;
        order = triggered;
      }
      if (capacity <= 0) return 0;
      if (order.orderType == 'market' ||
          order.orderType == 'stopLossMarket' ||
          ((order.orderType == 'limit' || order.orderType == 'stopLoss') &&
              _limitReached(order, ltp))) {
        return await _execute(order, ltp, capacity);
      }
      return 0;
    } finally {
      _processingOrderIds.remove(orderId);
    }
  }

  bool _triggerReached(OrderDto order, double ltp) {
    final trigger = order.triggerPrice;
    if (trigger == null) return false;
    return order.side == 'buy' ? ltp >= trigger : ltp <= trigger;
  }

  bool _limitReached(OrderDto order, double ltp) {
    final limit = order.limitPrice;
    if (limit == null) return false;
    return order.side == 'buy' ? ltp <= limit : ltp >= limit;
  }

  Future<int> _execute(OrderDto order, double ltp, int capacity) async {
    var consumed = 0;
    var outcome = '';
    await _orders.mutate((orders) async {
      final current = orders.where((item) => item.id == order.id).firstOrNull;
      if (current == null ||
          !_isActive(current.status) ||
          !identical(current, order))
        return orders;
      if (current.orderType == 'limit' || current.orderType == 'stopLoss') {
        if (current.status == 'triggerPending' || !_limitReached(current, ltp))
          return orders;
      }
      if (current.orderType == 'stopLossMarket' &&
          current.status == 'triggerPending' &&
          !_triggerReached(current, ltp))
        return orders;
      if (_accountFunds != null &&
          !DemoMarketRules.eligible(
            current.validity,
            current.createdAt,
            DateTime.now(),
          ))
        return orders;
      final fund = _funds[current.fundId];
      final listing = fund?.listingFor(TradeExchange.parse(current.exchange));
      final isMarket =
          current.orderType == 'market' ||
          current.orderType == 'stopLossMarket';
      final price = _accountFunds != null && isMarket
          ? DemoMarketRules.marketPrice(
              ltp,
              listing?.tickSize ?? .05,
              current.side,
            )
          : DemoMarketRules.limitExecutionPrice(
              ltp,
              listing?.tickSize ?? .05,
              current.side,
            );
      if (!isMarket && !_limitReached(current, price)) return orders;
      if (isMarket && (price - ltp).abs() / ltp > 0.03) {
        return orders
            .map(
              (item) => item.id == current.id
                  ? current.copyWith(
                      status: 'rejected',
                      pendingQuantity: 0,
                      rejectionReason:
                          'Simulated execution exceeds 3% price protection.',
                      updatedAt: DateTime.now(),
                    )
                  : item,
            )
            .toList();
      }
      final pending = current.pendingQuantity;
      if (pending <= 0) return orders;
      final cap = _accountFunds == null
          ? pending
          : DemoMarketRules.capacity(
              lotSize: fund?.lotSize ?? 1,
              derivative: current.instrumentType.toLowerCase() != 'equity',
            );
      final step = current.instrumentType.toLowerCase() == 'equity'
          ? 1
          : math.max(1, fund?.lotSize ?? 1);
      final size = (math.min(math.min(pending, cap), capacity) ~/ step) * step;
      if (size <= 0) return orders;
      var replacement = current.fillAt(
        size: size,
        price: price,
        time: DateTime.now(),
        cancelRemainder: current.validity.toUpperCase() == 'IOC',
      );
      if (current.side == 'buy' && _accountFunds != null) {
        final funds = await _accountFunds.read();
        final before = OrderCashLedger([current]);
        final after = OrderCashLedger([replacement]);
        final delta =
            (after.settledPaise - after.reservedPaise) -
            (before.settledPaise - before.reservedPaise);
        if (OrderCashLedger.paise(funds.availableBalance) + delta < 0) {
          replacement = current.copyWith(
            status: 'rejected',
            pendingQuantity: 0,
            rejectionReason: 'Insufficient available funds at execution.',
            updatedAt: DateTime.now(),
          );
          outcome = 'REJECTED: insufficient funds';
        }
      }
      if (current.side == 'sell') {
        try {
          final owned = _positions.ownedQuantityFromOrders(
            orders,
            fundId: current.fundId,
            exchange: TradeExchange.parse(current.exchange),
          );
          if (size > owned) {
            replacement = current.copyWith(
              status: 'rejected',
              pendingQuantity: 0,
              rejectionReason: 'Insufficient holding quantity.',
              updatedAt: DateTime.now(),
            );
            outcome = 'REJECTED: insufficient holding quantity';
          }
        } on PositionDataException {
          replacement = current.copyWith(
            status: 'rejected',
            pendingQuantity: 0,
            rejectionReason: 'Insufficient holding quantity.',
            updatedAt: DateTime.now(),
          );
          outcome = 'REJECTED: inconsistent position history';
        }
      }
      consumed = replacement.filledQuantity - current.filledQuantity;
      outcome = outcome.isEmpty ? 'FILLED $consumed at $price' : outcome;
      return orders
          .map((item) => item.id == current.id ? replacement : item)
          .toList(growable: false);
    });
    if (outcome.isNotEmpty) {
      _log('${order.side} ${order.orderType} ${order.id}: $outcome');
    }
    return consumed;
  }

  static bool _dayExpired(OrderDto order, DateTime now) {
    return DemoMarketRules.expired(order.validity, order.createdAt, now);
  }

  Future<void> _expireDayOrders() async {
    if (_accountFunds == null) return;
    for (final order in _activeOrders()) {
      if (DemoMarketRules.contractExpired(_funds[order.fundId]?.expiryDate, DateTime.now())) {
        await _orders.cancel(order.id, reason: 'Contract expired');
      } else if (order.validity.toUpperCase() == 'IOC') {
        await _orders.cancel(order.id, reason: 'IOC remainder expired');
      } else if (_dayExpired(order, DateTime.now())) {
        await _orders.cancel(order.id, reason: 'Session expired');
      }
    }
  }

  List<OrderDto> _activeOrders() => _orders.current
      .where((order) => _isActive(order.status))
      .toList(growable: false);

  static bool _isActive(String status) => const <String>{
    'open',
    'pending',
    'triggerPending',
    'partiallyFilled',
  }.contains(status);

  static String _marketKey(String fundId, String exchange) =>
      MarketInstrumentKey(
        fundId: fundId,
        exchange: TradeExchange.parse(exchange),
      ).value;

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _operations.then((_) => operation());
    _operations = result.catchError((Object error, StackTrace stackTrace) {
      _log('Execution operation failed: $error');
    });
    return result;
  }

  void _log(String message) {
    if (kDebugMode) debugPrint('[Execution] $message');
  }

  @visibleForTesting
  Future<void> evaluatePrice(String instrumentId, double ltp) {
    final marketKey = instrumentId.contains(':')
        ? instrumentId
        : MarketInstrumentKey(
            fundId: instrumentId,
            exchange: TradeExchange.nse,
          ).value;
    return _enqueue(() => _evaluateInstrument(marketKey, ltp));
  }

  @visibleForTesting
  Future<void> stop() async {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    await _orderSubscription?.cancel();
    await _priceSubscription?.cancel();
    await _lease?.dispose();
    _orderSubscription = null;
    _priceSubscription = null;
    _lease = null;
    _lastTicks.clear();
    _starting = null;
  }
}
