import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get_it/get_it.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'package:uuid/uuid.dart';
import '../../domain/entities/basket_draft.dart';
import '../../domain/entities/order_draft.dart';
import '../../domain/entities/order_instrument.dart';
import '../../domain/enums/order_enums.dart';
import '../../domain/repositories/order_placement_repository.dart';

/// One persisted basket per installation. Submission is sequential, not atomic.
class BasketOrderPage extends StatefulWidget {
  const BasketOrderPage({required this.navigator, super.key});
  final AppNavigator navigator;
  static bool _open = false;
  static Future<void> show(BuildContext context, AppNavigator navigator) async {
    if (_open) return;
    _open = true;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => BasketOrderPage(navigator: navigator)));
    } finally { _open = false; }
  }
  @override
  State<BasketOrderPage> createState() => _BasketOrderPageState();
}

class _BasketOrderPageState extends State<BasketOrderPage> {
  static const _key = 'order_basket_draft_v1';
  final _repo = GetIt.I<OrderPlacementRepository>();
  final _storage = GetIt.I<KeyValueStorage>();
  final _wallet = GetIt.I<AccountFundsLocalApi>();
  final _prices = GetIt.I<LivePriceStreamManager>();
  final _store = GetIt.I<OrderStore>();
  final _catalogue = GetIt.I<TradingLocalApi>();
  BasketDraft? _basket;
  bool _busy = true;
  String? _error;
  int? _cash, _required, _reserved, _margin, _deficit;
  bool _reviewed = false;
  final _instruments = <String, OrderInstrument>{};
  final _orders = <String, OrderDto>{};
  final _legErrors = <String, String>{};
  LivePriceLease? _lease;
  StreamSubscription<LivePriceBatch>? _subscription;
  @override
  void dispose() {
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    unawaited(_lease?.dispose() ?? Future<void>.value());
    super.dispose();
  }
  Future<void> _watch() async {
    if (!mounted) return;
    final seeds = <String, LiveInstrumentSeed>{};
    for (final leg in _basket!.legs) {
      final i = _instruments[leg.id];
      if (i == null) continue;
      seeds[i.marketKey] = LiveInstrumentSeed.fromPrices(marketKey: i.marketKey,
        fundId: i.id, exchange: i.exchange, symbol: i.symbol, ltp: i.ltp,
        previousClose: i.previousClose, tickSize: i.tickSize,
        assetType: switch (i.instrumentType) {
          OrderInstrumentType.equity => LiveMarketAssetType.equity,
          OrderInstrumentType.future => LiveMarketAssetType.future,
          OrderInstrumentType.option => LiveMarketAssetType.option,
        });
    }
    if (_lease == null && seeds.isNotEmpty) {
      final lease = _prices.acquire(instruments: seeds.values);
      _lease = lease;
      _subscription = lease.stream.listen((_) {}, onError: (Object _) {});
    } else { await _lease?.update(seeds.values); }
  }
  @override
  void initState() { super.initState(); unawaited(_load()); }
  Future<void> _load() => _run(() async {
    final raw = await _storage.getString(_key);
    _basket = raw == null ? BasketDraft(id: const Uuid().v4(), legs: []) : BasketDraft.decode(raw);
    await _refresh();
  });
  Future<void> _run(Future<void> Function() action) async {
    if (mounted) setState(() { _busy = true; _error = null; });
    try { await action(); } catch (_) {
      _error = 'Operation could not finish. Saved request IDs are retained. Refresh or retry; check Orders before replacing a request.';
    } finally { if (mounted) setState(() { _busy = false; }); }
  }
  Future<void> _save(BasketDraft value) async {
    await _storage.setString(_key, value.encode());
    _basket = value;
  }
  Future<OrderDraft> _draft(BasketLegDraft leg) async {
    final base = await _repo.getInstrument(leg.fundId);
    if (!base.availableExchanges.contains(leg.exchange) ||
        !base.allowedProducts.contains(leg.product)) throw StateError('Invalid listing or product');
    final selected = base.forExchange(leg.exchange);
    final tick = _prices.latestFor(selected.marketKey);
    final now = DateTime.now();
    final quote = DemoMarketRules.placementQuote(cataloguePrice: selected.ltp,
      livePrice: tick?.ltp, liveTimestamp: tick?.timestamp, now: now);
    // Recovery may retrieve a committed receipt even when the quote is stale.
    final instrument = tick == null || quote == null ? selected : selected.withLivePrice(tick);
    return OrderDraft(clientRequestId: _basket!.requestId(leg), instrument: instrument,
      side: leg.side, exchange: leg.exchange, quantity: leg.quantity,
      orderType: leg.orderType, product: leg.product, validity: OrderValidity.day,
      limitPrice: leg.limitPrice);
  }
  Future<void> _refresh() async {
    _reviewed = false;
    _cash = _required = _reserved = _margin = _deficit = null;
    _legErrors.clear();
    final basket = _basket!;
    final funds = await const DemoMarginPolicy().readAvailable(_wallet);
    _cash = funds.availablePaise;
    _reserved = funds.reservedCashPaise;
    _deficit = funds.deficitPaise;
    _orders.clear();
    for (final o in await _store.getOrders()) { _orders[o.id] = o; }
    final catalogue = await _catalogue.getFunds();
    final sellRemaining = <String, int>{};
    var required = BigInt.zero;
    var margin = BigInt.zero;
    for (final leg in basket.legs) {
      try {
        final d = await _draft(leg);
        _instruments[leg.id] = d.instrument;
        if (leg.acknowledged || _orders.containsKey('order_${basket.requestId(leg)}')) continue;
        final fund = catalogue.firstWhere((f) => f.id == leg.fundId);
        final now = DateTime.now();
        final tick = _prices.latestFor(d.instrument.marketKey);
        if (DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, now) ||
            !DemoMarketRules.canSubmit('day', now) ||
            (leg.product == TradeProduct.intraday && leg.side == OrderSide.buy &&
              (!DemoMarketRules.regularSession(now) || DemoMarketRules.squareOffDue(now))) ||
            DemoMarketRules.placementQuote(cataloguePrice: d.instrument.ltp, livePrice: tick?.ltp, liveTimestamp: tick?.timestamp, now: now) == null ||
            !DemoMarketRules.validQuantity(leg.quantity, d.instrument.quantityStep) ||
            d.indicativeGrossPaise == null ||
            !DemoMarketRules.withinCircuit(fund.instrumentType,
                d.indicativeExecutionPrice!, d.instrument.previousClose, d.instrument.tickSize)) {
          throw StateError('Invalid price, quantity, contract or session');
        }
        if (leg.side == OrderSide.buy) {
          final preview = const DemoMarginPolicy().previewLongEntry(
            instrumentType: fund.instrumentType, product: leg.product.name,
            quantity: leg.quantity, pricePaise: d.estimatedUnitPaise,
            lotSize: d.instrument.quantityStep, availableCashPaise: 0);
          if (preview == null) throw StateError('Unsupported funding policy');
          required += BigInt.from(preview.fullCashRequiredPaise);
          margin += BigInt.from(preview.requirement.initialPaise);
        } else {
          // Conservative across products: no assumed proceeds or cross-leg buys.
          final key = d.instrument.marketKey;
          final available = await _repo.getAvailableSellQuantity(fundId: leg.fundId,
            exchange: leg.exchange, product: leg.product.name);
          final remaining = sellRemaining[key];
          final usable = remaining == null || available < remaining ? available : remaining;
          if (leg.quantity > usable) throw StateError('Insufficient sell inventory');
          sellRemaining[key] = usable - leg.quantity;
        }
      } catch (_) { _legErrors[leg.id] = 'Review instrument, product, session, quote, quantity and available inventory.'; }
    }
    _required = OrderCashLedger.checkedPaise(required);
    _margin = OrderCashLedger.checkedPaise(margin);
    await _watch();
    _reviewed = basket.legs.isNotEmpty && _legErrors.isEmpty && funds.deficitPaise == 0 && _required! <= funds.availablePaise;
  }
  Future<void> _edit([BasketLegDraft? existing]) => _run(() async {
    final basket = _basket!;
    if (basket.started || (existing == null && basket.legs.length >= 8)) return;
    final funds = existing == null ? await _catalogue.getFunds() : <FundDto>[];
    if (!mounted) return;
    final result = existing == null ? await showDialog<SearchInstrumentResult>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Choose instrument and exchange'),
      content: SizedBox(width: 420, height: 400, child: ListView(children: [
        for (final fund in funds) for (final exchange in fund.availableExchanges)
          ListTile(title: Text(fund.symbol), subtitle: Text('${fund.instrumentType} · ${exchange.code}'),
            onTap: () => Navigator.pop(ctx, SearchInstrumentResult(fundId: fund.id, exchange: exchange))),
      ])), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
    )) : null;
    if (existing == null && result is! SearchInstrumentResult) return;
    final fundId = existing?.fundId ?? (result as SearchInstrumentResult).fundId;
    final exchange = existing?.exchange ?? (result as SearchInstrumentResult).exchange;
    final instrument = (await _repo.getInstrument(fundId)).forExchange(exchange);
    if (existing != null && !instrument.allowedProducts.contains(existing.product)) throw StateError('Product unavailable');
    if (!mounted) return;
    final leg = await showDialog<BasketLegDraft>(context: context, builder: (_) =>
      _LegEditor(instrument: instrument, existing: existing));
    if (leg == null) return;
    final legs = [...basket.legs];
    if (existing == null) { legs.add(leg); } else { legs[legs.indexOf(existing)] = leg; }
    await _save(BasketDraft(id: basket.id, legs: legs));
    await _refresh();
  });
  Future<void> _submit() => _run(() async {
    var basket = _basket!;
    if (!basket.started) {
      await _refresh();
      if (!_reviewed) { _error = 'Basket validation failed. No legs were submitted.'; return; }
      if (!mounted) return;
      final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Submit basket?'), content: const Text('Legs execute sequentially, not atomically. Some may fill while others fail. Prices and funding can change. No rollback of committed legs.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Submit'))]));
      if (confirmed != true) return;
      await _refresh();
      if (!_reviewed) { _error = 'Quote or funding changed. Review again.'; return; }
      basket = basket.begin();
      await _save(basket); // Before any financial operation.
    }
    for (final leg in basket.legs) {
      if (leg.acknowledged) continue;
      try {
        final placed = await _repo.placeOrder(await _draft(leg));
        if (placed.id != 'order_${basket.requestId(leg)}') throw StateError('Unexpected receipt ID');
        await _save(_basket!.acknowledge(leg.id));
      } catch (_) {
        _error = 'Stopped at an unresolved leg. Retry uses its original ID; earlier committed legs are not repeated.';
        break;
      }
    }
    await _refresh();
  });
  Future<void> _reset() => _run(() async {
    if (_basket!.started && !_basket!.complete) return;
    await _save(BasketDraft(id: const Uuid().v4(), legs: []));
    await _refresh();
  });
  Widget _money(String label, int? paise, {bool? isMasked}) => ListTile(dense: true,
    title: Text(label), trailing: paise == null ? const Text('Unavailable') :
      SensitiveValueText(FinancialFormatter.price(paise / 100), isMasked: isMasked, type: SensitiveValueType.currency));
  @override
  Widget build(BuildContext context) {
    final basket = _basket;
    return PopScope(canPop: !_busy, child: Scaffold(
      appBar: AppBar(title: const Text('Basket orders'), actions: [IconButton(
        tooltip: 'Refresh review', onPressed: _busy ? null : basket == null ? _load : () => _run(_refresh), icon: const Icon(Icons.refresh))]),
      body: SafeArea(child: ListView(padding: AppSpacing.screenPadding, children: [
        const Text('Simulated cash-funded orders. DAY market and limit legs only. No simultaneous execution or hedge offsets.'),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (basket != null) ...[
          if (basket.started) const Text('Submission locked. Retry unresolved legs with the original request IDs.'),
          for (final leg in basket.legs) AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_instruments[leg.id]?.symbol ?? leg.fundId} · ${leg.exchange.name.toUpperCase()}'),
            Text('${leg.side.name.toUpperCase()} · ${leg.product.name} · ${leg.orderType.name}'),
            if (_instruments[leg.id] != null) SensitiveValueText(FinancialFormatter.price(_instruments[leg.id]!.ltp), isMasked: false, type: SensitiveValueType.currency),
            if (_orders['order_${basket.requestId(leg)}'] != null) SensitiveValueText('${_orders['order_${basket.requestId(leg)}']!.filledQuantity}/${_orders['order_${basket.requestId(leg)}']!.quantity} filled', type: SensitiveValueType.quantity),
            SensitiveValueText('${leg.quantity}', type: SensitiveValueType.quantity),
            if (leg.limitPrice != null) SensitiveValueText(FinancialFormatter.price(leg.limitPrice!), isMasked: false, type: SensitiveValueType.currency),
            Text(_orders['order_${basket.requestId(leg)}']?.status ?? (leg.acknowledged ? 'Acknowledged (history unavailable)' : basket.started ? 'Unresolved / not submitted' : 'Draft')),
            if (_legErrors[leg.id] != null) Text(_legErrors[leg.id]!),
            if (!basket.started) Row(children: [
              TextButton(onPressed: _busy ? null : () => _edit(leg), child: const Text('Edit')),
              TextButton(onPressed: _busy ? null : () => _run(() async {
                await _save(BasketDraft(id: basket.id, legs: basket.legs.where((l) => l.id != leg.id))); await _refresh();
              }), child: const Text('Remove')),
              IconButton(tooltip: 'Move up', icon: const Icon(Icons.arrow_upward), onPressed: _busy || basket.legs.first == leg ? null : () => _run(() async {
                final legs = [...basket.legs]; final i = legs.indexOf(leg); legs.removeAt(i); legs.insert(i - 1, leg);
                await _save(BasketDraft(id: basket.id, legs: legs)); await _refresh();
              })),
            ]),
          ])),
          if (!basket.started && basket.legs.length < 8) OutlinedButton(onPressed: _busy ? null : () => _edit(), child: const Text('Add instrument')),
          _money('Available cash', _cash), _money('Reserved cash', _reserved), _money('Existing deficit', _deficit),
          _money('Remaining legs: estimated full cash', _required, isMasked: false), _money('Hypothetical initial margin (not executable)', _margin, isMasked: false),
          if (!basket.complete) FilledButton(onPressed: _busy || (!basket.started && !_reviewed) ? null : _submit,
            child: Text(basket.started ? 'Retry unresolved legs' : 'Review and submit')),
          if (basket.complete || !basket.started) TextButton(onPressed: _busy ? null : _reset, child: Text(basket.complete ? 'Start new basket' : 'Clear draft')),
        ],
      ])),
    ));
  }
}

class _LegEditor extends StatefulWidget {
  const _LegEditor({required this.instrument, this.existing});
  final OrderInstrument instrument;
  final BasketLegDraft? existing;
  @override State<_LegEditor> createState() => _LegEditorState();
}
class _LegEditorState extends State<_LegEditor> {
  late final TextEditingController _qty, _price;
  late TradeProduct _product;
  late OrderSide _side;
  late TradeOrderType _type;
  String? _error;
  @override void initState() {
    super.initState();
    final e = widget.existing;
    _qty = TextEditingController(text: '${e?.quantity ?? widget.instrument.quantityStep}');
    _price = TextEditingController(text: '${e?.limitPrice ?? widget.instrument.ltp}');
    _product = e?.product ?? widget.instrument.allowedProducts.first;
    _side = e?.side ?? OrderSide.buy; _type = e?.orderType ?? TradeOrderType.market;
  }
  @override void dispose() { _qty.dispose(); _price.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => AlertDialog(title: Text(widget.instrument.symbol),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      DropdownButton<OrderSide>(value: _side, items: OrderSide.values.map((v) => DropdownMenuItem(value: v, child: Text(v.name))).toList(), onChanged: (v) => setState(() => _side = v!)),
      DropdownButton<TradeProduct>(value: _product, items: widget.instrument.allowedProducts.map((v) => DropdownMenuItem(value: v, child: Text(v.name))).toList(), onChanged: (v) => setState(() => _product = v!)),
      DropdownButton<TradeOrderType>(value: _type, items: const [DropdownMenuItem(value: TradeOrderType.market, child: Text('Market')), DropdownMenuItem(value: TradeOrderType.limit, child: Text('Limit'))], onChanged: (v) => setState(() => _type = v!)),
      TextField(controller: _qty, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
      if (_type == TradeOrderType.limit) TextField(controller: _price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Limit price')),
      if (_error != null) Text(_error!),
    ])), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () {
        final qty = int.tryParse(_qty.text) ?? 0;
        final price = _type == TradeOrderType.limit ? double.tryParse(_price.text) : null;
        if (!DemoMarketRules.validQuantity(qty, widget.instrument.quantityStep) ||
            (_type == TradeOrderType.limit && !DemoMarketRules.validPrice(price, widget.instrument.tickSize))) {
          setState(() => _error = 'Invalid lot quantity or tick price.'); return;
        }
        Navigator.pop(context, BasketLegDraft(id: widget.existing?.id ?? const Uuid().v4(), fundId: widget.instrument.id,
          exchange: widget.instrument.exchange, product: _product, side: _side, orderType: _type, quantity: qty, limitPrice: price));
      }, child: const Text('Save leg'))]);
}
