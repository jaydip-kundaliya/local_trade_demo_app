part of 'fund_sections.dart';

class _MarketStats extends StatelessWidget {
  const _MarketStats({required this.fund});
  final FundDetails fund;
  @override
  Widget build(BuildContext context) {
    return BlocSelector<FundDetailsBloc, FundDetailsState,
        (double, double, double, double, int, double?)>(
      selector: (state) {
        final market = state.marketSnapshot;
        return (market?.open ?? fund.open, market?.high ?? fund.high,
          market?.low ?? fund.low, market?.previousClose ?? fund.previousClose,
          market?.volume ?? fund.volume, market?.averagePrice);
      },
      builder: (context, values) => _TableRows(rows: [
        ('Open', _money(values.$1)),
        ('High', _money(values.$2)),
        ('Low', _money(values.$3)),
        ('Prev. Close', _money(values.$4)),
        ('Volume', _compact(values.$5)),
        ('Estimated ATP', _money(values.$6)),
      ]),
    );
  }
}

class _LiveMarketDepth extends StatelessWidget {
  const _LiveMarketDepth({required this.fund});
  final FundDetails fund;
  @override
  Widget build(BuildContext context) => BlocSelector<FundDetailsBloc, FundDetailsState, InstrumentMarketSnapshot?>(
    selector: (state) => state.marketSnapshot,
    builder: (context, snapshot) {
      List<FundDepthLevel> convert(List<MarketDepthLevelDto> levels) => levels.map((x) => FundDepthLevel(price: x.price, quantity: x.quantity, orderCount: x.orderCount)).toList();
      final bids = (snapshot == null ? fund.marketDepth.bids : convert(snapshot.bids)).take(5).toList();
      final asks = (snapshot == null ? fund.marketDepth.asks : convert(snapshot.asks)).take(5).toList();
      return _MarketDepth(depth: FundMarketDepth(bids: bids, asks: asks,
        totalBidQuantity: bids.where((x) => x.price > 0).fold<int>(0,(n,x)=>n+x.quantity),
        totalAskQuantity: asks.where((x) => x.price > 0).fold<int>(0,(n,x)=>n+x.quantity)));
    },
  );
}

class _MarketDepth extends StatelessWidget {
  const _MarketDepth({required this.depth});
  final FundMarketDepth depth;
  @override
  Widget build(BuildContext context) {
    const count = 5;
    const hidden = false;
    final maximum = math.max(1, [...depth.bids, ...depth.asks].fold<int>(0, (m, x) => math.max(m, x.quantity)));
    FundDepthLevel? level(List<FundDepthLevel> levels, int i) => i < levels.length && levels[i].price > 0 ? levels[i] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionHeader(title: 'MARKET DEPTH'),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: Text(
                'BUY / BID',
                style: context.appTextStyles.tableHeader.copyWith(
                  color: context.appColors.buy,
                ),
              ),
            ),
            Expanded(
              child: Text(
                'SELL / ASK',
                textAlign: TextAlign.end,
                style: context.appTextStyles.tableHeader.copyWith(
                  color: context.appColors.sell,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        _DepthRow(
          values: const ['Orders', 'Qty', 'Bid', 'Ask', 'Qty', 'Orders'],
          header: true,
        ),
        const AppDivider(),
        for (var i = 0; i < count; i++)
          _DepthRow(
            buyFraction: hidden ? 0 : (level(depth.bids,i)?.quantity ?? 0) / maximum,
            sellFraction: hidden ? 0 : (level(depth.asks,i)?.quantity ?? 0) / maximum,
            values: [
              level(depth.bids,i)?.orderCount.toString() ?? '—',
              FundFormat.integer(level(depth.bids,i)?.quantity),
              _money(level(depth.bids,i)?.price),
              _money(level(depth.asks,i)?.price),
              FundFormat.integer(level(depth.asks,i)?.quantity),
              level(depth.asks,i)?.orderCount.toString() ?? '—',
            ],
          ),
        const AppDivider(),
        const SizedBox(height: AppSpacing.md),
        if (level(depth.bids,0) != null && level(depth.asks,0) != null)
          _ValueRow(label: 'Bid-ask spread', value: _money(depth.asks.first.price - depth.bids.first.price)),
        const Text('Simulated five-level market depth'),
        _DepthImbalance(
          buyQuantity: depth.totalBidQuantity,
          sellQuantity: depth.totalAskQuantity,
        ),
      ],
    );
  }
}

class _DepthRow extends StatelessWidget {
  const _DepthRow({required this.values, this.header = false, this.buyFraction = 0, this.sellFraction = 0});
  final double buyFraction, sellFraction;
  final List<String> values;
  final bool header;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
    child: Stack(children: [
      if (!header) Positioned.fill(child: Row(children: [
        Expanded(child: _DepthBar(fraction: buyFraction, color: context.appColors.buy)),
        Expanded(child: _DepthBar(fraction: sellFraction, color: context.appColors.sell)),
      ])),
      Row(
      children: [
        for (var i = 0; i < values.length; i++)
          Expanded(
            flex: i == 2 || i == 3 ? 3 : 2,
            child: header
                ? Text(
                    values[i],
                    textAlign: i < 3 ? TextAlign.left : TextAlign.right,
                    maxLines: 1,
                    style: context.appTextStyles.tableHeader,
                  )
                : SensitiveValueText(
                    values[i],
                    isMasked: false,
                    type: i == 2 || i == 3
                        ? SensitiveValueType.currency
                        : SensitiveValueType.quantity,
                    textAlign: i < 3 ? TextAlign.left : TextAlign.right,
                    maxLines: 1,
                    style: context.appTextStyles.financialCaption.copyWith(color: i < 3 ? context.appColors.buy : context.appColors.sell),
                  ),
          ),
      ],
    ),]),
  );
}

class _DepthBar extends StatelessWidget {
  const _DepthBar({required this.fraction, required this.color});
  final double fraction;
  final Color color;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) => Align(
    alignment: Alignment.centerLeft,
    child: AnimatedContainer(duration: const Duration(milliseconds: 220),
      width: constraints.maxWidth * fraction.clamp(0.0,1.0).toDouble(), height: constraints.maxHeight,
      color: color.withAlpha(28)),
  ));
}

class _DepthImbalance extends StatelessWidget {
  const _DepthImbalance({
    required this.buyQuantity,
    required this.sellQuantity,
  });

  final int buyQuantity;
  final int sellQuantity;

  @override
  Widget build(BuildContext context) {
    final total = buyQuantity + sellQuantity;
    final buyPercent = total == 0 ? 0.0 : buyQuantity / total * 100;
    final sellPercent = total == 0 ? 0.0 : sellQuantity / total * 100;
    final buyFraction = total == 0 ? 0.5 : buyQuantity / total;

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Buy',
                    style: context.appTextStyles.tableHeader.copyWith(
                      color: context.appColors.buy,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SensitiveValueText(
                    total == 0 ? '— (0)' : '${buyPercent.toStringAsFixed(0)}% (${_integer(buyQuantity)})',
                    isMasked: false,
                    maskedValue:
                        '${PrivacyMask.percentage} (${PrivacyMask.quantity})',
                    style: context.appTextStyles.tableValue,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Sell',
                    style: context.appTextStyles.tableHeader.copyWith(
                      color: context.appColors.sell,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SensitiveValueText(
                    total == 0 ? '— (0)' : '${sellPercent.toStringAsFixed(0)}% (${_integer(sellQuantity)})',
                    isMasked: false,
                    maskedValue:
                        '${PrivacyMask.percentage} (${PrivacyMask.quantity})',
                    style: context.appTextStyles.tableValue,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ClipRRect(
          borderRadius: AppRadius.pillBorderRadius,
          child: SizedBox(
            height: AppSpacing.sm,
            child: LinearProgressIndicator(
              value: buyFraction,
              backgroundColor: context.appColors.sell,
              color: context.appColors.buy,
            ),
          ),
        ),
      ],
    );
  }
}

