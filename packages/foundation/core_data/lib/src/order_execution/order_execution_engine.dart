import '../error/app_error_reporter.dart';
import 'dart:async';
import 'dart:math' as math;
import 'demo_market_rules.dart';
import 'demo_margin_policy.dart';
import 'intraday_square_off.dart';
import 'expiry_settlement.dart';
import '../positions/models/position_inventory.dart';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../account_funds/api/account_funds_local_api.dart';
import '../live_price/models/live_instrument_seed.dart';
import '../live_price/models/live_price_batch.dart';
import '../live_price/models/live_price_tick.dart';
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
  Set<String> get _activeMarketKeys => {
    ..._activeOrders().map((order) => _marketKey(order.fundId, order.exchange)),
    if (_accountFunds != null) ...PositionInventory.replay(_orders.current).positions.keys
      .where((key) => key.product == 'intraday').map((key) => key.marketKey),
  };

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
      unawaited(_enqueue(() async {
        await _expireDayOrders();
        await _synchronizeLease();
        await _evaluateLatest();
      }).catchError((Object error, StackTrace stack) {
        AppErrorReporter.report('execution.background', error, stack);
      }));
    });
    await _evaluateLatest();
  }

  void _onOrdersChanged(OrderBookChange change) {
    // A fill itself must not replay the same tick and consume liquidity again.
    unawaited(_enqueue(() async {
      await _expireDayOrders();
      await _synchronizeLease();
    }).catchError((Object error, StackTrace stack) {
        AppErrorReporter.report('execution.background', error, stack);
      }));
  }

  void _onPrices(LivePriceBatch batch) {
    unawaited(
      _enqueue(() async {
        await _evaluateBatch(batch.updates);
      }).catchError((Object error, StackTrace stack) {
        AppErrorReporter.report('execution.background', error, stack);
      }),
    );
  }

  Future<void> _synchronizeLease() async {
    final seeds = <LiveInstrumentSeed>[];
    for (final marketKey in _activeMarketKeys) {
      final order = _orders.current.firstWhere(
        (item) => _marketKey(item.fundId, item.exchange) == marketKey,
      );
      final fund = _funds[order.fundId];
      if (fund == null || DemoMarketRules.contractUnavailable(
          order.instrumentType, fund.expiryDate, DateTime.now())) continue;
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
    final ticks = _activeMarketKeys.map(_prices.latestFor)
        .whereType<LivePriceTick>().toList()..sort((a, b) {
      final time = a.timestamp.compareTo(b.timestamp);
      if (time != 0) return time;
      final sequence = a.sequence.compareTo(b.sequence);
      return sequence != 0 ? sequence : a.instrumentId.compareTo(b.instrumentId);
    });
    var start = 0;
    while (start < ticks.length) {
      var end = start + 1;
      while (end < ticks.length && ticks[end].timestamp == ticks[start].timestamp &&
          ticks[end].sequence == ticks[start].sequence) { end++; }
      await _evaluateBatch(ticks.sublist(start, end));
      start = end;
    }
  }

  /// Native tick arrays arrive in randomized instrument order. Within one
  /// quote batch, compare the eligible orders globally, not instrument by
  /// instrument. Immediate submissions still share the serialized store;
  /// they are not retroactively re-ranked against received batches.
  Future<void> _evaluateBatch(Iterable<LivePriceTick> ticks) async {
    if (_accountFunds != null && !DemoMarketRules.isOpen(DateTime.now())) return;
    final accepted = <String, LivePriceTick>{};
    for (final tick in ticks) {
      if (tick.sequence < 0 || !DemoMarketRules.validQuotePrice(tick.ltp) ||
          !DemoMarketRules.freshQuote(tick.timestamp, DateTime.now())) continue;
      final key = tick.instrumentId;
      final last = _lastTicks[key];
      if (last != null && (tick.timestamp.isBefore(last.$1) ||
          (tick.timestamp == last.$1 && tick.sequence <= last.$2))) continue;
      _lastTicks[key] = (tick.timestamp, tick.sequence);
      accepted[key] = tick;
    }
    if (_accountFunds != null && accepted.isNotEmpty) {
      await _squareOff(accepted);
    }
    final active = _activeOrders().where((order) => accepted.containsKey(
        _marketKey(order.fundId, order.exchange))).toList()
      ..sort(DemoMarketRules.compareExecutionPriority);
    final remaining = <String, int>{};
    for (final order in active) {
      final key = _marketKey(order.fundId, order.exchange);
      final tick = accepted[key]!;
      if (order.createdAt.isAfter(tick.timestamp)) continue;
      final fund = _funds[order.fundId];
      final budget = remaining.putIfAbsent(key, () => _accountFunds == null
          ? 2147483647 : DemoMarketRules.capacity(lotSize: fund?.lotSize ?? 1,
              derivative: order.instrumentType.toLowerCase() != 'equity'));
      final consumed = await _evaluateOrder(order.id, tick.ltp, budget,
          quoteTime: tick.timestamp);
      remaining[key] = math.max(0, budget - consumed);
    }
  }

  /// Conflicting cancellations and risk exits share the same transaction.
  Future<void> _squareOff(Map<String, LivePriceTick> quotes) async {
    await _orders.mutate((orders) => IntradaySquareOff.planExits(
        orders, quotes, _funds, DateTime.now()));
  }

  Future<void> _evaluateInstrument(
    String marketKey,
    double ltp, {
    DateTime? quoteTime,
  }) async {
    if (!DemoMarketRules.validQuotePrice(ltp)) return;
    if (quoteTime != null &&
        !DemoMarketRules.freshQuote(quoteTime, DateTime.now()))
      return;
    final active =
        _activeOrders()
            .where(
              (order) => _marketKey(order.fundId, order.exchange) == marketKey,
            )
            .toList()
          ..sort(DemoMarketRules.compareExecutionPriority);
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
      remaining -= await _evaluateOrder(order.id, ltp, remaining, quoteTime: quoteTime);
    }
  }

  Future<int> _evaluateOrder(String orderId, double ltp, int capacity, {DateTime? quoteTime}) async {
    if (!_processingOrderIds.add(orderId)) return 0;
    try {
      var order = _orders.current
          .where((item) => item.id == orderId)
          .firstOrNull;
      if (order == null || !_isActive(order.status)) return 0;
      final now = DateTime.now();
      if (DemoMarketRules.contractUnavailable(order.instrumentType, _funds[order.fundId]?.expiryDate, now)) {
        await _orders.cancel(order.id, reason: 'Contract expired or expiry unavailable');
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
      if (quoteTime != null && !DemoMarketRules.freshQuote(quoteTime, DateTime.now())) return 0;
      final fund = _funds[order.fundId];
      final listing = fund?.listingFor(TradeExchange.parse(order.exchange));
      if (fund == null || listing == null) return 0;
      bool withinCircuit(double p) => DemoMarketRules.withinCircuit(
          fund.instrumentType, p, listing.previousClose, listing.tickSize);
      if (!withinCircuit(ltp) ||
          (order.limitPrice != null && !withinCircuit(order.limitPrice!)) ||
          (order.triggerPrice != null && !withinCircuit(order.triggerPrice!))) return 0;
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
        return await _execute(order, ltp, capacity, quoteTime: quoteTime);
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

  Future<int> _execute(OrderDto order, double ltp, int capacity, {DateTime? quoteTime}) async {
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
      final now = DateTime.now();
      if (_accountFunds != null && !IntradaySquareOff.entryAllowed(orders, current, now)) {
        return IntradaySquareOff.cancelConflicts(orders, now);
      }
      if (quoteTime != null && !DemoMarketRules.freshQuote(quoteTime, now)) return orders;
      final fund = _funds[current.fundId];
      if (DemoMarketRules.contractUnavailable(current.instrumentType, fund?.expiryDate, now)) return orders;
      final listing = fund?.listingFor(TradeExchange.parse(current.exchange));
      if (fund == null || listing == null) return orders;
      bool withinCircuit(double p) => DemoMarketRules.withinCircuit(
          fund.instrumentType, p, listing.previousClose, listing.tickSize);
      if (!withinCircuit(ltp) ||
          (current.limitPrice != null && !withinCircuit(current.limitPrice!)) ||
          (current.triggerPrice != null && !withinCircuit(current.triggerPrice!))) return orders;
      final step = fund.instrumentType.toUpperCase() == 'EQUITY' ? 1 : fund.lotSize;
      if (!DemoMarketRules.validQuantity(current.pendingQuantity, step)) return orders;
      if (current.limitPrice != null && !DemoMarketRules.validPrice(current.limitPrice, listing.tickSize)) return orders;
      if (current.triggerPrice != null && !DemoMarketRules.validPrice(current.triggerPrice, listing.tickSize)) return orders;
      final isMarket =
          current.orderType == 'market' ||
          current.orderType == 'stopLossMarket';
      final unbounded = _accountFunds != null && isMarket
          ? DemoMarketRules.marketPrice(
              ltp,
              listing.tickSize,
              current.side,
            )
          : DemoMarketRules.limitExecutionPrice(
              ltp,
              listing.tickSize,
              current.side,
            );
      final price = DemoMarketRules.boundExecutionPrice(fund.instrumentType,
          unbounded, listing.previousClose, listing.tickSize);
      if (!DemoMarketRules.validPrice(price, listing.tickSize)) return orders;
      if (!isMarket && !_limitReached(current, price)) return orders;
      if (isMarket && !DemoMarketRules.withinMarketProtection(ltp, price)) {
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
              lotSize: fund.lotSize,
              derivative: current.instrumentType.toLowerCase() != 'equity',
            );
      final liquidityKey = DemoMarketRules.liquidityKey(
        _marketKey(current.fundId, current.exchange), quoteTime ?? now);
      final size = _accountFunds == null
          ? (math.min(pending, capacity) ~/ step) * step
          : DemoMarketRules.executableQuantity(orders, liquidityKey,
              pending: pending, capacity: cap, step: step, remainingInPass: capacity);
      if (size <= 0) return orders;
      var replacement = current.fillAt(
        size: size,
        price: price,
        time: now,
        liquidityKey: liquidityKey,
        cancelRemainder: current.validity.toUpperCase() == 'IOC',
      );
      if (current.side == 'buy' && _accountFunds != null) {
        final funds = await _accountFunds.read();
        final funding = const DemoMarginPolicy().assessCashMutation(funds,
            before: current, after: replacement);
        if (!funding.funded) {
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
            product: current.productScoped ? current.productType : null,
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
    if (_accountFunds != null) {
      await _orders.mutate((orders) => ExpirySettlement.plan(orders, _funds, DateTime.now(),
          onReferenceError: (error) => _log('Expiry reference unavailable: $error')));
    }
    if (_accountFunds != null) {
      await _orders.mutate((orders) => IntradaySquareOff.cancelConflicts(orders, DateTime.now()));
    }
    await _orders.cancelMatching((order, now) {
      // Contract expiry applies even when the optional account service is
      // absent. The existing day/IOC policy retains its account-service gate.
      final fund = _funds[order.fundId];
      final expiry = DemoMarketRules.pendingCancellationReason(
        order, fund?.expiryDate, now, enforceSession: _accountFunds != null,
      );
      if (expiry != null) return expiry;
      final listing = fund?.listingFor(TradeExchange.parse(order.exchange));
      if (fund == null || listing == null || fund.instrumentType.toUpperCase() != 'EQUITY') return null;
      final band = DemoMarketRules.equityCircuitBand(listing.previousClose, listing.tickSize);
      if (band == null) return null; // No valid reference; execution fails closed.
      bool valid(double? price) => price == null || DemoMarketRules.withinCircuit(
          fund.instrumentType, price, listing.previousClose, listing.tickSize);
      if (!valid(order.limitPrice) || !valid(order.triggerPrice)) {
        return 'Order price outside simulated equity circuit band';
      }
      return null;
    });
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
