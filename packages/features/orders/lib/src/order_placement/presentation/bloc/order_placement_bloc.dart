import 'dart:convert';
import 'dart:async';
import 'dart:math' as math;
import 'package:uuid/uuid.dart';

import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:navigation_contract/navigation_contract.dart';

import '../../domain/enums/order_enums.dart';
import '../../domain/exceptions/order_placement_exception.dart';
import '../../domain/entities/order_draft.dart';
import '../../domain/entities/order_instrument.dart';
import '../../domain/repositories/order_placement_repository.dart';
import 'order_placement_event.dart';
import 'order_placement_state.dart';

@injectable
class OrderPlacementBloc
    extends Bloc<OrderPlacementEvent, OrderPlacementState> {
  OrderPlacementBloc(this._repository, [this._livePrices, this._preferences, this._draftStorage])
    : super(const OrderPlacementState()) {
    on<OrderPlacementStarted>(_start);
    on<OrderSideChanged>(
      (event, emit) => _edit(emit, state.copyWith(side: event.side)),
    );
    on<OrderExchangeChanged>(_exchangeChanged);
    on<OrderQuantityIncremented>(
      (_, emit) => _changeQuantity(
        emit,
        state.quantity + (state.instrument?.quantityStep ?? 1),
      ),
    );
    on<OrderQuantityDecremented>(
      (_, emit) => _changeQuantity(
        emit,
        math.max(
          state.instrument?.quantityStep ?? 1,
          state.quantity - (state.instrument?.quantityStep ?? 1),
        ),
      ),
    );
    on<OrderQuantityChanged>(
      (event, emit) => _changeQuantity(emit, int.tryParse(event.value) ?? 0),
    );
    on<OrderTypeChanged>(
      (event, emit) => _edit(emit, state.copyWith(orderType: event.orderType)),
    );
    on<OrderLimitPriceChanged>((event, emit) {
      final value = double.tryParse(event.value);
      _edit(
        emit,
        state.copyWith(limitPrice: value, clearLimitPrice: value == null),
      );
    });
    on<OrderTriggerPriceChanged>((event, emit) {
      final value = double.tryParse(event.value);
      _edit(
        emit,
        state.copyWith(triggerPrice: value, clearTriggerPrice: value == null),
      );
    });
    on<OrderProductChanged>(_productChanged);
    on<OrderValidityChanged>(
      (event, emit) => _edit(emit, state.copyWith(validity: event.validity)),
    );
    on<OrderReviewPreferenceChanged>((event, emit) {
      if (state.isPlacingOrder || state.isAddingFunds) return;
      emit(state.copyWith(reviewBeforeSubmit: event.enabled));
      unawaited(_queueStorage(() async { await _draftStorage?.setString('order_review_preference_v1', '${event.enabled}'); }).catchError((Object error, StackTrace stack) {
        AppErrorReporter.report('orders.draftStorage', error, stack);
      }));
    });
    on<OrderReviewRequested>(_review);
    on<OrderReviewCancelled>(
      (_, emit) => emit(
        state.recoveringRequest ? state : state.copyWith(status: OrderPlacementStatus.ready, clearError: true),
      ),
    );
    on<OrderPlacementConfirmed>(_confirm);
    on<OrderPlacementRetryRequested>(_confirm);
    on<OrderFundsAddedAndRetryRequested>(_addFundsAndRetry);
    on<OrderSellAvailableRequested>(_sellAvailable);
    on<OrderLivePricesReceived>(_onLivePrices);
    on<OrderPositionAvailabilityChanged>(_refreshAvailability);
  }

  final AppPreferencesRepository? _preferences;
  final KeyValueStorage? _draftStorage;
  Future<void> _storageTail = Future<void>.value();
  Future<void> _queueStorage(Future<void> Function() work) {
    final next = _storageTail.then((_) => work());
    _storageTail = next.then<void>((_) {}, onError: (Object e, StackTrace st) { addError(e, st); });
    return next;
  }
  String _draftKey(String fundId) => 'pending_order_ticket_v1:$fundId';

  Future<Map<String, dynamic>?> _readRecovery(String fundId) async {
    final raw = await _draftStorage?.getString(_draftKey(fundId));
    if (raw == null) return null;
    try {
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      final id = saved['requestId'];
      if (id == null && saved['savedAt'] is String) {
        final savedAt = DateTime.tryParse(saved['savedAt'] as String);
        if (savedAt != null && DateTime.now().difference(savedAt) > const Duration(days: 7)) {
          await _queueStorage(() async { await _draftStorage?.remove(_draftKey(fundId)); });
          return null;
        }
      }
      if (!TradeExchange.values.any((v) => v.name == saved['exchange']) ||
          !OrderSide.values.any((v) => v.name == saved['side']) ||
          !TradeOrderType.values.any((v) => v.name == saved['orderType']) ||
          !TradeProduct.values.any((v) => v.name == saved['product']) ||
          !OrderValidity.values.any((v) => v.name == saved['validity']) ||
          saved['quantity'] is! int ||
          (saved['requestId'] != null && saved['requestId'] is! String) ||
          (saved['limitPrice'] != null && saved['limitPrice'] is! num) ||
          (saved['triggerPrice'] != null && saved['triggerPrice'] is! num)) {
        throw const FormatException('Invalid saved order ticket');
      }
      return saved;
    }
    on Object { rethrow; }
  }

  Future<void> _saveRecovery(OrderDraft draft) async {
    await _queueStorage(() async { await _draftStorage?.setString(_draftKey(draft.instrument.id), jsonEncode({
      'requestId': draft.clientRequestId,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'exchange': draft.exchange.name,
      'side': draft.side.name,
      'quantity': draft.quantity,
      'orderType': draft.orderType.name,
      'product': draft.product.name,
      'validity': draft.validity.name,
      'limitPrice': draft.limitPrice,
      'triggerPrice': draft.triggerPrice,
    })); });
  }

  AppPreferences _settings = const AppPreferences();
  final OrderPlacementRepository _repository;
  final LivePriceStreamManager? _livePrices;
  LivePriceLease? _lease;
  StreamSubscription<LivePriceBatch>? _liveSubscription;
  StreamSubscription<void>? _positionSubscription;

  @override
  Future<void> close() async {
    await _liveSubscription?.cancel();
    await _positionSubscription?.cancel();
    await _lease?.dispose();
    await _storageTail;
    return super.close();
  }

  Future<void> _start(
    OrderPlacementStarted event,
    Emitter<OrderPlacementState> emit,
  ) async {
    emit(
      OrderPlacementState(
        status: OrderPlacementStatus.loading,
        side: event.side == TradeSide.sell ? OrderSide.sell : OrderSide.buy,
      ),
    );
    try {
      _settings = await _preferences?.getPreferences() ?? const AppPreferences();
      final loaded = await _repository.getInstrument(event.fundId);
      final stored = await _readRecovery(event.fundId);
      final saved = event.previousOrder == null || stored?['requestId'] != null ? stored : null;
      // An explicit Portfolio action may replace an ordinary draft, but
      // never bypass an unfinished idempotent submission.
      final recovery = event.initialProduct != null && saved?['requestId'] == null ? null : saved;
      final recoveredExchange = TradeExchange.values.where((v) => v.name == recovery?['exchange']).firstOrNull ?? event.exchange;
      final exchange = loaded.availableExchanges.contains(recoveredExchange)
          ? recoveredExchange
          : loaded.defaultExchange;
      var instrument = loaded.forExchange(exchange);
      final cached = _livePrices?.latestFor(instrument.marketKey);
      if (cached != null) instrument = instrument.withLivePrice(cached);
      _watch(instrument);
      _positionSubscription ??= _repository.positionChanges.listen(
        (_) => add(const OrderPositionAvailabilityChanged()),
      );
      final previous = event.previousOrder;
      final previousType = TradeOrderType.values.where((v) => v.name == previous?.orderType).firstOrNull;
      final previousProduct = TradeProduct.values.where((v) =>
          v.name == (previous?.productType ?? event.initialProduct)).firstOrNull;
      final previousValidity = OrderValidity.values.where((v) => v.name.toUpperCase() == previous?.validity.toUpperCase()).firstOrNull;
      var ready = OrderPlacementState(
          status: OrderPlacementStatus.ready,
          reviewBeforeSubmit: (await _draftStorage?.getString('order_review_preference_v1')) != 'false',
          instrument: instrument,
          liveTick: cached,
          side: event.side == TradeSide.sell || (event.side == null && _settings.defaultOrderSide == DefaultOrderSide.sell) ? OrderSide.sell : OrderSide.buy,
          exchange: exchange,
          quantity: previous != null && previous.quantity > 0 && previous.quantity % instrument.quantityStep == 0 ? previous.quantity : instrument.quantityStep,
          product: previousProduct != null && instrument.allowedProducts.contains(previousProduct) ? previousProduct : _settings.defaultProductType == DefaultProductType.intraday && instrument.allowedProducts.contains(TradeProduct.intraday) ? TradeProduct.intraday : instrument.allowedProducts.first,
          orderType: previousType != null && instrument.allowedOrderTypes.contains(previousType) ? previousType : _settings.defaultOrderType == DefaultOrderType.limit ? TradeOrderType.limit : TradeOrderType.market,
          availableFunds: await _repository.getAvailableFunds(),
          validity: previousValidity ?? (DemoMarketRules.canSubmit('DAY', DateTime.now()) ? OrderValidity.day : OrderValidity.amo),
          limitPrice: previous?.limitPrice ?? instrument.ltp,
          triggerPrice: previous?.triggerPrice ?? instrument.ltp,
          availableSellQuantity: 0,
        );
      if (recovery != null) {
        final savedType = TradeOrderType.values.byName(recovery['orderType'] as String);
        final savedProduct = TradeProduct.values.byName(recovery['product'] as String);
        final savedQuantity = recovery['quantity'] as int;
        if (instrument.allowedOrderTypes.contains(savedType) && instrument.allowedProducts.contains(savedProduct) && savedQuantity > 0 && savedQuantity % instrument.quantityStep == 0) {
          _requestId = recovery['requestId'] as String?;
          if (_requestId != null && (_requestId!.isEmpty || exchange.name != recovery['exchange'])) {
            throw const FormatException('Unfinished order request cannot be safely restored.');
          }
          ready = ready.copyWith(
            status: _requestId == null ? OrderPlacementStatus.ready : OrderPlacementStatus.review,
            recoveringRequest: _requestId != null,
            side: OrderSide.values.byName(recovery['side'] as String),
            quantity: savedQuantity,
            orderType: savedType,
            product: savedProduct,
            validity: OrderValidity.values.byName(recovery['validity'] as String),
            limitPrice: (recovery['limitPrice'] as num?)?.toDouble(),
            triggerPrice: (recovery['triggerPrice'] as num?)?.toDouble(),
            clearLimitPrice: recovery['limitPrice'] == null,
            clearTriggerPrice: recovery['triggerPrice'] == null,
          );
        } else if (recovery['requestId'] != null) {
          throw const FormatException('Unfinished order request no longer matches the catalogue.');
        }
      }
      final available = await _repository.getAvailableSellQuantity(
          fundId: instrument.id, exchange: exchange, product: ready.product.name);
      emit(ready.copyWith(availableSellQuantity: available));
    } on Object {
      emit(
        OrderPlacementState(
          status: OrderPlacementStatus.error,
          errorMessage: 'Unable to load instrument or saved request. Existing recovery data has not been overwritten.',
        ),
      );
    }
  }

  void _exchangeChanged(
    OrderExchangeChanged event,
    Emitter<OrderPlacementState> emit,
  ) {
    if (state.recoveringRequest || state.isPlacingOrder || state.isAddingFunds) return;
    if (state.instrument?.availableExchanges.contains(event.exchange) ??
        false) {
      var instrument = state.instrument!.forExchange(event.exchange);
      final cached = _livePrices?.latestFor(instrument.marketKey);
      if (cached != null) instrument = instrument.withLivePrice(cached);
      _edit(
        emit,
        state.copyWith(
          exchange: event.exchange,
          instrument: instrument,
          liveTick: cached,
          clearLiveTick: cached == null,
          availableSellQuantity: 0,
        ),
      );
      _watch(instrument);
      add(const OrderPositionAvailabilityChanged());
    }
  }

  void _productChanged(
    OrderProductChanged event,
    Emitter<OrderPlacementState> emit,
  ) {
    if (state.instrument?.allowedProducts.contains(event.product) ?? false) {
      if (state.product == event.product) return;
      _edit(emit, state.copyWith(product: event.product, availableSellQuantity: 0));
      add(const OrderPositionAvailabilityChanged());
    }
  }

  void _changeQuantity(Emitter<OrderPlacementState> emit, int quantity) {
    _edit(emit, state.copyWith(quantity: quantity));
  }

  String? _requestId;

  void _edit(Emitter<OrderPlacementState> emit, OrderPlacementState next) {
    if (state.isPlacingOrder || state.isAddingFunds || state.recoveringRequest) return;
    _requestId = null;
    final draft = next.draft;
    if (draft != null) {
      unawaited(_saveRecovery(draft).catchError((Object error, StackTrace stack) {
        AppErrorReporter.report('orders.draftStorage', error, stack);
      }));
    }
    emit(
      next.copyWith(
        status: OrderPlacementStatus.ready,
        clearFieldErrors: true,
        clearError: true,
      ),
    );
  }

  void _review(OrderReviewRequested event, Emitter<OrderPlacementState> emit) {
    if (state.status != OrderPlacementStatus.ready) return;
    final errors = _validate(state);
    if (errors.isNotEmpty) {
      emit(
        state.copyWith(status: OrderPlacementStatus.ready, fieldErrors: errors),
      );
      return;
    }
    emit(state.copyWith(status: OrderPlacementStatus.review, clearError: true));
    if (!state.reviewBeforeSubmit) add(const OrderPlacementConfirmed());
  }

  Future<void> _confirm(
    OrderPlacementEvent event,
    Emitter<OrderPlacementState> emit,
  ) async {
    if (state.isPlacingOrder || state.isAddingFunds ||
        (state.status != OrderPlacementStatus.review &&
            state.status != OrderPlacementStatus.error &&
            state.status != OrderPlacementStatus.failed)) {
      return;
    }
    final wasRecovering = state.recoveringRequest;
    final initialDraft = state.draft;
    final latest = _livePrices?.latestFor(initialDraft?.instrument.marketKey ?? '');
    final refreshed = latest == null || initialDraft == null ? state : state.copyWith(
      instrument: initialDraft.instrument.withLivePrice(latest), liveTick: latest);
    // A committed receipt must be recoverable even if the session or quote changed.
    final errors = state.recoveringRequest ? <String, String>{} : _validate(refreshed);
    if (initialDraft == null || errors.isNotEmpty) {
      emit(
        state.copyWith(status: OrderPlacementStatus.ready, fieldErrors: errors),
      );
      return;
    }
    final draft = OrderDraft(
      clientRequestId: _requestId ??= const Uuid().v4(),
      instrument: latest == null ? initialDraft.instrument : initialDraft.instrument.withLivePrice(latest),
      side: initialDraft.side,
      exchange: initialDraft.exchange,
      quantity: initialDraft.quantity,
      orderType: initialDraft.orderType,
      product: initialDraft.product,
      validity: initialDraft.validity,
      limitPrice: initialDraft.limitPrice,
      triggerPrice: initialDraft.triggerPrice,
    );
    emit(
      refreshed.copyWith(status: OrderPlacementStatus.placing, recoveringRequest: true, clearError: true),
    );
    try {
      // The authoritative serialized repository validates funds and holdings.
      // A separate preflight could incorrectly reject a retry of a committed ID.
      if (_draftStorage == null) {
        throw const OrderPlacementException('Durable order storage is unavailable.');
      }
      await _saveRecovery(draft);
      final placed = await _repository.placeOrder(draft);
      // A failed cleanup is safe: replay uses the same persistent request ID.
      try { await _queueStorage(() async { await _draftStorage?.remove(_draftKey(draft.instrument.id)); }); } catch (_) {}
      emit(
        state.copyWith(
          status: OrderPlacementStatus.success,
          recoveringRequest: false,
          placedOrder: placed,
        ),
      );
    } on OrderPlacementException catch (error) {
      emit(wasRecovering ? state.copyWith(status: OrderPlacementStatus.error, recoveringRequest: true, errorMessage: error.message) : state.copyWith(status: OrderPlacementStatus.ready, recoveringRequest: false, fieldErrors: {'form': error.message}));
    } on AccountFundsException catch (error) {
      if (wasRecovering) { emit(state.copyWith(status: OrderPlacementStatus.error, recoveringRequest: true, errorMessage: error.message)); return; }
      final available = await _repository.getAvailableFunds();
      emit(state.copyWith(status: OrderPlacementStatus.failed, recoveringRequest: false, errorMessage: error.message,
        availableFunds: available, requiredFunds: _bufferedBuyFunds(draft)));
    } on InsufficientPositionException catch (error) {
      if (wasRecovering) { emit(state.copyWith(status: OrderPlacementStatus.error, recoveringRequest: true, errorMessage: error.message)); return; }
      emit(
        state.copyWith(
          status: OrderPlacementStatus.failed,
          recoveringRequest: false,
          availableSellQuantity: error.availableQuantity,
          errorMessage: error.message,
        ),
      );
      add(const OrderPositionAvailabilityChanged());
    } on Object {
      emit(
        state.copyWith(
          status: OrderPlacementStatus.error,
          recoveringRequest: true,
          errorMessage: 'Order acknowledgment is uncertain. Retry the original request; do not submit a replacement.',
        ),
      );
    }
  }

  Future<void> _addFundsAndRetry(
    OrderFundsAddedAndRetryRequested event,
    Emitter<OrderPlacementState> emit,
  ) async {
    if (state.status != OrderPlacementStatus.failed ||
        state.side != OrderSide.buy ||
        state.isAddingFunds) {
      return;
    }
    if (!event.amount.isFinite || event.amount <= 0) {
      emit(state.copyWith(addFundsError: 'Enter an amount greater than ₹0.'));
      return;
    }
    emit(state.copyWith(isAddingFunds: true, clearAddFundsError: true));
    try {
      var instrument = state.instrument!;
      final latest = _livePrices?.latestFor(instrument.marketKey);
      if (latest != null) instrument = instrument.withLivePrice(latest);
      final availableBeforeAdd = await _repository.getAvailableFunds();
      final requiredFunds = _bufferedBuyFunds(state.copyWith(instrument: instrument).draft!);
      final amountToAdd = event.amount;
      final available = amountToAdd == 0
          ? availableBeforeAdd
          : await _repository.addFunds(amountToAdd);
      emit(
        state.copyWith(
          status: OrderPlacementStatus.review,
          instrument: instrument,
          availableFunds: available,
          requiredFunds: requiredFunds,
          isAddingFunds: false,
          clearError: true,
          clearAddFundsError: true,
        ),
      );
      add(const OrderPlacementConfirmed());
    } on Object {
      emit(
        state.copyWith(
          isAddingFunds: false,
          addFundsError: 'Unable to add funds. Try again.',
        ),
      );
    }
  }

  void _sellAvailable(
    OrderSellAvailableRequested event,
    Emitter<OrderPlacementState> emit,
  ) {
    final available = state.availableSellQuantity;
    if (state.status != OrderPlacementStatus.failed ||
        state.side != OrderSide.sell ||
        available <= 0 ||
        available >= state.quantity) {
      return;
    }
    _requestId = null;
    emit(
      state.copyWith(
        status: OrderPlacementStatus.review,
        quantity: available,
        clearError: true,
      ),
    );
    add(const OrderPlacementConfirmed());
  }

  Map<String, String> _validate(OrderPlacementState value) {
    final errors = <String, String>{};
    final instrument = value.instrument;
    if (instrument == null) {
      return {'form': 'Instrument is unavailable.'};
    }
    if (!(switch (instrument.instrumentType) { OrderInstrumentType.equity => _settings.equityEnabled, OrderInstrumentType.future => _settings.futuresEnabled, OrderInstrumentType.option => _settings.optionsEnabled })) {
      errors['form'] = 'This trading segment is disabled in Profile.';
    }
    if (value.exchange == null ||
        !instrument.availableExchanges.contains(value.exchange)) {
      errors['exchange'] = 'Select a valid exchange.';
    }
    if (value.quantity <= 0) {
      errors['quantity'] = 'Quantity must be greater than 0.';
    } else if (instrument.isDerivative &&
        !DemoMarketRules.validQuantity(value.quantity, instrument.lotSize)) {
      errors['quantity'] =
          'Quantity must be in multiples of ${instrument.lotSize}.';
    }
    if (!instrument.allowedProducts.contains(value.product)) {
      errors['product'] = 'Select a valid product.';
    }
    if (!instrument.allowedOrderTypes.contains(value.orderType)) {
      errors['orderType'] = 'Select a valid order type.';
    }
    if (value.showsLimitPrice) {
      _validatePrice(
        'limitPrice',
        'Limit price',
        value.limitPrice,
        instrument.tickSize,
        errors,
      );
    }
    if (value.showsTriggerPrice) {
      _validatePrice(
        'triggerPrice',
        'Trigger price',
        value.triggerPrice,
        instrument.tickSize,
        errors,
      );
    }
    final circuitListing = instrument.marketByExchange[value.exchange];
    if (circuitListing != null && instrument.instrumentType == OrderInstrumentType.equity) {
      bool withinCircuit(double? price) => price != null && DemoMarketRules.withinCircuit(
          'EQUITY', price, circuitListing.previousClose, circuitListing.tickSize);
      if (value.showsLimitPrice && !errors.containsKey('limitPrice') && !withinCircuit(value.limitPrice)) {
        errors['limitPrice'] = 'Limit price is outside the simulated circuit band.';
      }
      if (value.showsTriggerPrice && !errors.containsKey('triggerPrice') && !withinCircuit(value.triggerPrice)) {
        errors['triggerPrice'] = 'Trigger price is outside the simulated circuit band.';
      }
    }
    if (!DemoMarketRules.canSubmit(value.validity.name, DateTime.now())) {
      errors['form'] = 'Selected validity is unavailable in this simulated session.';
    }
    final tick = value.liveTick;
    if (tick != null && (!DemoMarketRules.freshQuote(tick.timestamp, DateTime.now()) ||
        !DemoMarketRules.validQuotePrice(tick.ltp))) {
      errors['form'] = 'Live quote is stale or invalid. Wait for a fresh quote.';
    }
    if (value.validity == OrderValidity.ioc && value.showsTriggerPrice) {
      errors['form'] = 'IOC supports Market and Limit orders only.';
    }
    if (value.validity == OrderValidity.gtt && !value.showsTriggerPrice) {
      errors['form'] = 'GTT requires SL or SL-M.';
    }
    if (errors.isEmpty && value.showsTriggerPrice) {
      final trigger = value.triggerPrice!;
      if (value.side == OrderSide.buy && trigger <= instrument.ltp) {
        errors['triggerPrice'] = 'Buy trigger must be above LTP.';
      }
      if (value.side == OrderSide.sell && trigger >= instrument.ltp) {
        errors['triggerPrice'] = 'Sell trigger must be below LTP.';
      }
      if (value.orderType == TradeOrderType.stopLoss) {
        final limit = value.limitPrice!;
        if (value.side == OrderSide.buy && limit < trigger) {
          errors['limitPrice'] = 'Buy limit must be at or above trigger.';
        }
        if (value.side == OrderSide.sell && limit > trigger) {
          errors['limitPrice'] = 'Sell limit must be at or below trigger.';
        }
      }
    }
    return errors;
  }

  int _availabilityRevision = 0;

  Future<void> _refreshAvailability(
    OrderPositionAvailabilityChanged event,
    Emitter<OrderPlacementState> emit,
  ) async {
    final instrument = state.instrument;
    final exchange = state.exchange;
    final product = state.product;
    if (instrument == null || exchange == null) return;
    final revision = ++_availabilityRevision;
    bool current() => revision == _availabilityRevision &&
        state.instrument?.id == instrument.id && state.exchange == exchange && state.product == product;
    try {
      final available = await _repository.getAvailableSellQuantity(
        fundId: instrument.id, exchange: exchange, product: product.name,
      );
      final funds = await _repository.getAvailableFunds();
      if (!current() || emit.isDone) return;
      emit(state.copyWith(availableSellQuantity: available, availableFunds: funds));
    } on Object {
      if (current() && !emit.isDone) {
        emit(state.copyWith(availableSellQuantity: 0, availableFunds: 0));
      }
    }
  }

  void _validatePrice(
    String key,
    String label,
    double? value,
    double tick,
    Map<String, String> errors,
  ) {
    if (value == null || !value.isFinite || value <= 0) {
      errors[key] = '$label must be greater than 0.';
      return;
    }
    if (!DemoMarketRules.validPrice(value, tick)) {
      errors[key] = '$label must follow the ${FinancialFormatter.decimals(tick)} tick size.';
    }
  }

  void _watch(OrderInstrument instrument) {
    final manager = _livePrices;
    if (manager == null) return;
    final seed = LiveInstrumentSeed.fromPrices(
      marketKey: instrument.marketKey,
      fundId: instrument.id,
      exchange: instrument.exchange,
      assetType: switch (instrument.instrumentType) {
        OrderInstrumentType.equity => LiveMarketAssetType.equity,
        OrderInstrumentType.future => LiveMarketAssetType.future,
        OrderInstrumentType.option => LiveMarketAssetType.option,
      },
      symbol: instrument.symbol,
      ltp: instrument.ltp,
      previousClose: instrument.previousClose,
      tickSize: instrument.tickSize,
    );
    final lease = _lease;
    if (lease == null) {
      final acquired = manager.acquire(instruments: [seed]);
      _lease = acquired;
      _liveSubscription = acquired.stream.listen(
        (batch) => add(OrderLivePricesReceived(batch)),
      );
    } else {
      unawaited(lease.update([seed]));
    }
  }

  void _onLivePrices(
    OrderLivePricesReceived event,
    Emitter<OrderPlacementState> emit,
  ) {
    final instrument = state.instrument;
    if (instrument == null) return;
    for (final tick in event.batch.updates) {
      if (tick.instrumentId == instrument.marketKey) {
        final updated = instrument.withLivePrice(tick);
        emit(
          state.copyWith(
            instrument: updated,
            liveTick: tick,
            requiredFunds:
                state.status == OrderPlacementStatus.failed &&
                    state.side == OrderSide.buy
                ? _bufferedBuyFunds(state.copyWith(instrument: updated).draft!)
                : null,
          ),
        );
        return;
      }
    }
  }

  double _bufferedBuyFunds(OrderDraft draft) {
    return draft.requiredCash;
  }
}
