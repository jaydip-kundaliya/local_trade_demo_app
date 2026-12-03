import 'dart:async';

import 'package:injectable/injectable.dart';

import '../market/trade_exchange.dart';
import '../orderbook/models/order_dto.dart';
import '../orderbook/api/orderbook_local_api_impl.dart';
import '../orderbook/store/order_store.dart';
import '../trading/api/trading_local_api.dart';
import '../trading/models/fund_dto.dart';
import 'exceptions/position_exception.dart';
import 'models/derived_position.dart';
import 'models/position_cost_basis.dart';
import 'models/position_inventory.dart';

abstract interface class PositionService {
  Future<List<DerivedPosition>> getPositions();

  Future<DerivedPosition?> getPosition({
    required String fundId,
    required TradeExchange exchange,
    String? product,
  });

  Future<int> getAvailableSellQuantity({
    required String fundId,
    required TradeExchange exchange,
    String? product,
  });

  Stream<List<DerivedPosition>> get positionChanges;

  int ownedQuantityFromOrders(
    List<OrderDto> orders, {
    required String fundId,
    required TradeExchange exchange,
    String? product,
  });

  int availableSellQuantityFromOrders(
    List<OrderDto> orders, {
    required String fundId,
    required TradeExchange exchange,
    String? product,
  });
}

@LazySingleton(as: PositionService)
final class PositionServiceImpl implements PositionService {
  PositionServiceImpl(this._orders, this._tradingApi, {OrderBookLocalApiImpl? ledger}) : _ledger = ledger {
    _orders.changes.listen((_) => _publish());
  }

  final OrderStore _orders;
  final OrderBookLocalApiImpl? _ledger;
  final TradingLocalApi _tradingApi;
  final StreamController<List<DerivedPosition>> _changes =
      StreamController<List<DerivedPosition>>.broadcast();
  Future<Map<String, FundDto>>? _funds;
  Future<void> _publishing = Future<void>.value();

  @override
  Stream<List<DerivedPosition>> get positionChanges => _changes.stream;

  Future<Map<String, FundDto>> _getFunds() =>
      _funds ??= _tradingApi.getFunds().then(
        (funds) => <String, FundDto>{for (final fund in funds) fund.id: fund},
      );

  void _publish() {
    _publishing = _publishing.then((_) async {
      try {
        _changes.add(await getPositions());
      } on Object catch (error, stackTrace) {
        _changes.addError(error, stackTrace);
      }
    });
  }

  @override
  Future<List<DerivedPosition>> getPositions() async {
    final ledger = _ledger;
    if (ledger != null) {
      final (orders, positions) = await ledger.readLedgerPositionState();
      return _derive(orders, await _getFunds(), ledgerPositions: positions);
    }
    final results = await Future.wait<dynamic>([
      _orders.getOrders(),
      _getFunds(),
    ]);
    return _derive(
      results[0] as List<OrderDto>,
      results[1] as Map<String, FundDto>,
    );
  }

  @override
  Future<DerivedPosition?> getPosition({
    required String fundId,
    required TradeExchange exchange,
    String? product,
  }) async {
    final matches = (await getPositions()).where((item) =>
        PositionIdentity(fundId: item.fundId, exchange: item.exchange,
            product: item.product).matches(fundId, exchange, product)).toList();
    // The old API returned one pooled holding. A scoped market can have
    // several holdings; do not return an arbitrary product to old callers.
    return matches.length == 1 ? matches.single : null;
  }

  @override
  Future<int> getAvailableSellQuantity({
    required String fundId,
    required TradeExchange exchange,
    String? product,
  }) async {
    final ledger = _ledger;
    if (ledger == null) {
      return availableSellQuantityFromOrders(await _orders.getOrders(),
          fundId: fundId, exchange: exchange, product: product);
    }
    final (orders, positions) = await ledger.readLedgerPositionState();
    return PositionInventory.availableFromProjection(
        {for (final row in positions.entries)
          PositionIdentity.fromEncoded(row.key): row.value.$1},
        orders, fundId, exchange, product: product);
  }

  @override
  int ownedQuantityFromOrders(
    List<OrderDto> orders, {
    required String fundId,
    required TradeExchange exchange,
    String? product,
  }) {
    final matching = orders.where((order) => order.fundId == fundId &&
        TradeExchange.parse(order.exchange) == exchange);
    try {
      return PositionInventory.replay(matching).owned(fundId, exchange, product: product);
    } on StateError {
      throw PositionDataException('Executed order history is inconsistent for $fundId:${exchange.code}.');
    }
  }

  @override
  int availableSellQuantityFromOrders(
    List<OrderDto> orders, {
    required String fundId,
    required TradeExchange exchange,
    String? product,
  }) {
    final matching = orders.where((order) => order.fundId == fundId &&
        TradeExchange.parse(order.exchange) == exchange).toList();
    try {
      return PositionInventory.replay(matching).available(matching, fundId, exchange, product: product);
    } on StateError {
      throw PositionDataException('Executed order history is inconsistent for $fundId:${exchange.code}.');
    }
  }

  List<DerivedPosition> _derive(
    List<OrderDto> orders,
    Map<String, FundDto> funds, {
    Map<String, (int, int)>? ledgerPositions,
  }) {
    final positions = <String, _PositionAccumulator>{};
    final executed = _executions(orders);
    for (final order in executed) {
      final exchange = TradeExchange.parse(order.exchange);
      final key = PositionIdentity.forOrder(order).encoded;
      final quantity = order.filledQuantity > 0
          ? order.filledQuantity
          : order.quantity;
      if (quantity <= 0) continue;
      final current = positions[key];
      if (_isSell(order.side) && (current == null || quantity > current.quantity)) {
        throw PositionDataException('Executed order history oversells $key.');
      }
      final fill = order.executionFills.single;
      final next = (current?.basis ?? const PositionCostBasis.flat())
          .applyFill(isBuy: !_isSell(order.side), units: fill.quantity,
              valuePaise: fill.valuePaise).position;
      if (next.quantity == 0) {
        positions.remove(key);
      } else if (current == null) {
        positions[key] = _PositionAccumulator(
          order: order, exchange: exchange, basis: next,
        );
      } else {
        current.basis = next;
        current.updatedAt = order.updatedAt;
      }
    }
    if (ledgerPositions != null && ledgerPositions.length != positions.length) {
      throw PositionDataException('Position projection count mismatch.');
    }
    return List<DerivedPosition>.unmodifiable(
      positions.values.map((value) {
        final fund = funds[value.order.fundId];
        final listing = fund?.listingFor(value.exchange);
        final instrumentType =
            fund?.instrumentType ?? value.order.instrumentType;
        final identity = PositionIdentity.forOrder(value.order);
        final projected = ledgerPositions?[identity.encoded];
        if (ledgerPositions != null && (projected == null || projected.$1 != value.quantity || projected.$2 != value.basis.costPaise)) {
          throw PositionDataException('Position projection quantity or cost mismatch.');
        }
        return DerivedPosition(
          fundId: value.order.fundId,
          exchange: value.exchange,
          symbol: fund?.symbol ?? value.order.symbol,
          companyName: fund?.companyName ?? value.order.companyName,
          instrumentType: instrumentType,
          category: _category(instrumentType),
          quantity: projected?.$1 ?? value.quantity,
          averageCost: projected == null ? value.averageCost : projected.$2 / projected.$1 / 100,
          lotSize: fund?.lotSize ?? 1,
          openedAt: value.openedAt,
          updatedAt: value.updatedAt,
          staticLtp: listing?.ltp ?? fund?.ltp ?? value.order.ltp,
          previousClose:
              listing?.previousClose ?? fund?.previousClose ?? value.order.ltp,
          tickSize: listing?.tickSize ?? fund?.tickSize ?? .05,
          product: identity.product,
        );
      }),
    );
  }

  static List<OrderDto> _executions(List<OrderDto> orders) {
    final result = <OrderDto>[
      for (final order in orders)
        for (final fill in order.executionFills)
          order.copyWith(status: 'executed', quantity: fill.quantity,
            filledQuantity: fill.quantity, pendingQuantity: 0,
            averagePrice: fill.price, updatedAt: fill.executedAt, fills: [fill]),
    ];
    final sequence = {for (var i = 0; i < result.length; i++) result[i]: i};
    result.sort((a,b) {
      final time = a.updatedAt.compareTo(b.updatedAt);
      if (time != 0) return time;
      final creation = a.createdAt.compareTo(b.createdAt);
      if (creation != 0) return creation;
      final order = a.id.compareTo(b.id);
      return order != 0 ? order : sequence[a]!.compareTo(sequence[b]!);
    });
    return result;
  }
  static bool _isSell(String value) => value.toLowerCase() == 'sell';

  static PortfolioCategory _category(String value) =>
      switch (value.toUpperCase()) {
        'FUTURE' => PortfolioCategory.future,
        'OPTION' || 'OPTIONS' => PortfolioCategory.options,
        _ => PortfolioCategory.equity,
      };
}

final class _PositionAccumulator {
  _PositionAccumulator({
    required this.order,
    required this.exchange,
    required this.basis,
  }) : openedAt = order.updatedAt,
       updatedAt = order.updatedAt;

  final OrderDto order;
  final TradeExchange exchange;
  PositionCostBasis basis;
  int get quantity => basis.quantity;
  double get averageCost => basis.averagePricePaise! / 100;
  final DateTime openedAt;
  DateTime updatedAt;
}
