import 'package:core_ui/core_ui.dart';
import 'package:core_data/core_data.dart';
import 'package:get_it/get_it.dart';
import '../../domain/entities/order_execution_preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/order_placement_bloc.dart';
import '../bloc/order_placement_state.dart';
import '../../domain/enums/order_enums.dart';

class OrderSummary extends StatelessWidget {
  const OrderSummary({required this.state, super.key});
  final OrderPlacementState state;

  @override
  Widget build(BuildContext context) {
    final instrument = state.instrument!;
    final rows = <(String, String)>[
      ('Side', _title(state.side.name)),
      ('Exchange', state.exchange!.name.toUpperCase()),
      ('Product', _title(state.product.name)),
      ('Order Type', _orderType(state.orderType.name)),
      if (instrument.isDerivative)
        ('Lots', '${state.quantity ~/ instrument.lotSize}'),
      ('Quantity', '${state.quantity}'),
      ('Validity', state.validity.name.toUpperCase()),
      if (state.showsLimitPrice)
        ('Limit Price', FinancialFormatter.price(state.limitPrice ?? 0)),
      if (state.showsTriggerPrice)
        ('Trigger Price', FinancialFormatter.price(state.triggerPrice ?? 0)),
    ];
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ORDER SUMMARY', style: context.appTextStyles.tableHeader),
          const SizedBox(height: AppSpacing.md),
          ...rows.map(
            (row) => Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      row.$1,
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ),
                  if (_sensitiveLabels.contains(row.$1))
                    SensitiveValueText(
                      row.$2,
                      type: row.$1.contains('Price') || row.$1 == 'LTP'
                          ? SensitiveValueType.currency
                          : SensitiveValueType.quantity,
                      style: context.appTextStyles.tableValue,
                    )
                  else
                    Text(row.$2, style: context.appTextStyles.tableValue),
                ],
              ),
            ),
          ),
          const Text('Paper trading • Full cash funding; fictional fees deducted on fills.'),
          BlocBuilder<OrderPlacementBloc, OrderPlacementState>(builder: (context, current) {
            final draft = current.draft;
            final indicative = draft?.indicativeExecutionPrice;
            final gross = draft?.indicativeGrossPaise;
            final grossPaise = gross ?? 0;
            final value = grossPaise / 100;
            final tick = current.liveTick;
            final quoteStatus = tick == null ? 'Catalogue fallback (simulated)' :
                DemoMarketRules.freshQuote(tick.timestamp, DateTime.now()) ? 'Live simulated quote' : 'Stale quote — wait for refresh';
            final brokerage = OrderFill.brokerageFor(grossPaise, product: current.product.name) / 100;
            final tax = OrderFill.taxFor(grossPaise, product: current.product.name) / 100;
            final estimatedCharges = brokerage + tax;
            final cash = draft?.requiredCash ?? 0.0;
            DemoMarginPreview? marginPreview;
            if (draft != null && current.side == OrderSide.buy &&
                draft.quantity > 0 && draft.estimatedUnitPaise > 0 &&
                current.availableFunds.isFinite) {
              try {
                marginPreview = const DemoMarginPolicy().previewLongEntry(
                    instrumentType: draft.instrument.instrumentType.name,
                    product: draft.product.name, quantity: draft.quantity,
                    pricePaise: draft.estimatedUnitPaise,
                    lotSize: draft.instrument.quantityStep,
                    availableCashPaise: (current.availableFunds * 100).floor());
              } on RangeError {
                // Out-of-range values cannot produce a reliable preview.
              } on ArgumentError {
                // Invalid input is handled by the existing order validation.
              }
            }
            final preview = marginPreview;
            final di = GetIt.I;
            final manager = di.isRegistered<LivePriceStreamManager>() ? di<LivePriceStreamManager>() : null;
            final store = di.isRegistered<OrderStore>() ? di<OrderStore>() : null;
            final execution = draft == null || manager == null || store == null ? null :
              OrderExecutionPreview.calculate(draft, now: DateTime.now(),
                tick: manager.latestFor(draft.instrument.marketKey),
                depth: manager.marketSnapshotFor(draft.instrument.marketKey), orders: store.current);
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(quoteStatus),
              const _CommittedFundingSummary(),
              if (execution != null) ...[
                const Text('Estimated immediate fill quantity (before other orders)'),
                SensitiveValueText('${execution.executableUnits}', isMasked: false, type: SensitiveValueType.quantity),
                if (execution.displayedDepthUnits != null) ...[
                  const Text('Displayed opposite-side depth (informational)'),
                  SensitiveValueText('${execution.displayedDepthUnits}', isMasked: false, type: SensitiveValueType.quantity),
                ],
                if (execution.executableUnits > 0) ...[
                  const Text('Estimated immediate fill charges'),
                  SensitiveValueText(FinancialFormatter.price(execution.chargesPaise / 100), isMasked: false, type: SensitiveValueType.currency),
                ],
                const Text('Depth is illustrative; fills consume the shared simulated quote-bucket capacity.'),
              ],
              const Text('Indicative execution / limit value; not a guaranteed fill'),
              if (indicative != null && gross != null) SensitiveValueText(FinancialFormatter.price(indicative), isMasked: false, type: SensitiveValueType.currency) else const Text('Execution estimate unavailable'),
              Text('Available funds', style: context.textTheme.bodySmall),
              SensitiveValueText(FinancialFormatter.price(current.availableFunds), type: SensitiveValueType.currency),
              Text('Estimated cash requirement (${current.product.name})'),
              if (cash.isFinite) SensitiveValueText(FinancialFormatter.price(cash), isMasked: false, type: SensitiveValueType.currency) else const Text('Cash requirement exceeds supported range'),
              if (!current.availableFunds.isFinite) ...[
                const SizedBox(height: AppSpacing.sm),
                const Text('Funding verification unavailable. Review funds before submitting.'),
              ] else if (current.availableFunds < 0) ...[
                const SizedBox(height: AppSpacing.sm),
                Text('Existing cash deficit', style: context.appTextStyles.cardTitle),
                SensitiveValueText(FinancialFormatter.price(-current.availableFunds), type: SensitiveValueType.currency),
                const Text('Resolve the cash deficit before opening new positions.'),
              ],
              if (preview != null && preview.hasFundingWarning) ...[
                const SizedBox(height: AppSpacing.sm),
                Text('Full-cash funding warning', style: context.appTextStyles.cardTitle),
                const Text('Estimated funds are insufficient for this entry. Leverage is disabled.'),
                if (preview.existingCashDeficitPaise > 0) ...[
                  const Text('Estimated total cash needed, including existing deficit'),
                  SensitiveValueText(FinancialFormatter.price(preview.totalCashRecoveryRequiredPaise / 100), type: SensitiveValueType.currency),
                ] else ...[
                  const Text('Estimated additional cash needed'),
                  SensitiveValueText(FinancialFormatter.price(preview.fullCashShortfallPaise / 100), type: SensitiveValueType.currency),
                ],
              ],
              if (preview != null && preview.requirement.rates.initialBps < 10000) ...[
                const SizedBox(height: AppSpacing.sm),
                const Text('Hypothetical margin (not available for execution)'),
                SensitiveValueText(FinancialFormatter.price(preview.requirement.initialPaise / 100), isMasked: false, type: SensitiveValueType.currency),
                const Text('Hypothetical maintenance margin'),
                SensitiveValueText(FinancialFormatter.price(preview.requirement.maintenancePaise / 100), isMasked: false, type: SensitiveValueType.currency),
                const Text('Full cash remains required; leverage is disabled.'),
              ],
              if (gross == null) const Text('Fee estimate unavailable for invalid price or quantity'),
              const Text('Demo brokerage (single-fill estimate)'),
              if (gross != null) SensitiveValueText(FinancialFormatter.price(brokerage), isMasked: false, type: SensitiveValueType.currency),
              const Text('Demo tax (estimated)'),
              if (gross != null) SensitiveValueText(FinancialFormatter.price(tax), isMasked: false, type: SensitiveValueType.currency),
              const Text('Total estimated charges; partial fills may round separately'),
              if (gross != null) SensitiveValueText(FinancialFormatter.price(estimatedCharges), isMasked: false, type: SensitiveValueType.currency),
              if (gross != null && current.side == OrderSide.sell) ...[
                const Text('Estimated net sale proceeds'),
                SensitiveValueText(FinancialFormatter.price(value - estimatedCharges), isMasked: false, type: SensitiveValueType.currency),
              ],
              const SizedBox(height: AppSpacing.sm),
            ]);
          }),
          _LiveSummaryRow(label: 'LTP'),
          const AppDivider(),
          const SizedBox(height: AppSpacing.sm),
          BlocSelector<OrderPlacementBloc, OrderPlacementState, (bool, double)>(
            selector: (value) => (
              value.orderType.usesEstimatedMarketPrice,
              value.estimatedOrderValue,
            ),
            builder: (context, data) => Row(
              children: [
                Expanded(
                  child: Text(data.$1 ? 'Estimated Value' : 'Order Value'),
                ),
                SensitiveValueText(
                  FinancialFormatter.price(data.$2),
                  isMasked: false,
                  type: SensitiveValueType.currency,
                  style: context.appTextStyles.orderValue,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _title(String value) =>
      '${value[0].toUpperCase()}${value.substring(1)}';
  static String _orderType(String value) => switch (value) {
    'stopLoss' => 'SL',
    'stopLossMarket' => 'SL-M',
    _ => _title(value),
  };
}

class _LiveSummaryRow extends StatelessWidget {
  const _LiveSummaryRow({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
        BlocSelector<
          OrderPlacementBloc,
          OrderPlacementState,
          MarketQuoteViewData
        >(
          selector: (state) {
            final tick = state.liveTick;
            return MarketQuoteViewData(
              ltp: state.instrument?.ltp ?? 0,
              change: 0,
              changePercent: 0,
              liveDirection: _liveDirection(tick),
              liveUpdateId: tick?.sequence,
            );
          },
          builder: (context, quote) => LiveValueFlash(
            direction: quote.liveDirection,
            updateId: quote.liveUpdateId,
            normalColor:
                context.appTextStyles.tableValue.color ??
                DefaultTextStyle.of(context).style.color ??
                context.appColors.textPrimary,
            builder: (color) => SensitiveValueText(
              FinancialFormatter.price(quote.ltp),
              isMasked: false,
              type: SensitiveValueType.currency,
              style: context.appTextStyles.tableValue.copyWith(color: color),
            ),
          ),
        ),
      ],
    ),
  );
}

LiveValueDirection _liveDirection(LivePriceTick? tick) =>
    switch (tick?.direction) {
      LivePriceDirection.up => LiveValueDirection.up,
      LivePriceDirection.down => LiveValueDirection.down,
      LivePriceDirection.flat || null => LiveValueDirection.flat,
    };

const _sensitiveLabels = <String>{
  'Lots',
  'Quantity',
};

class _CommittedFundingSummary extends StatefulWidget {
  const _CommittedFundingSummary();
  @override State<_CommittedFundingSummary> createState() => _CommittedFundingSummaryState();
}
class _CommittedFundingSummaryState extends State<_CommittedFundingSummary> {
  Future<DemoAvailableMargin>? _funding;
  @override void initState() { super.initState(); _refresh(); }
  void _refresh() {
    final di = GetIt.I;
    _funding = di.isRegistered<AccountFundsLocalApi>()
      ? const DemoMarginPolicy().readAvailable(di<AccountFundsLocalApi>()) : null;
  }
  @override Widget build(BuildContext context) => FutureBuilder<DemoAvailableMargin>(
    future: _funding, builder: (context, snap) {
      final value = snap.data;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Expanded(child: Text('Committed funding snapshot')),
          IconButton(tooltip: 'Refresh funding', onPressed: () => setState(_refresh), icon: const Icon(Icons.refresh))]),
        if (snap.connectionState == ConnectionState.waiting) const LinearProgressIndicator()
        else if (value == null || snap.hasError) const Text('Funding breakdown unavailable')
        else ...[
          if (value.settledCashPaise != null) ...[
            const Text('Settled cash'), SensitiveValueText(FinancialFormatter.price(value.settledCashPaise! / 100), type: SensitiveValueType.currency),
          ],
          const Text('Reserved cash'), SensitiveValueText(FinancialFormatter.price(value.reservedCashPaise / 100), type: SensitiveValueType.currency),
          const Text('Spendable cash'), SensitiveValueText(FinancialFormatter.price(value.availablePaise / 100), type: SensitiveValueType.currency),
          if (value.deficitPaise > 0) ...[
            const Text('Existing deficit'), SensitiveValueText(FinancialFormatter.price(value.deficitPaise / 100), type: SensitiveValueType.currency),
          ],
        ],
      ]);
    });
}
