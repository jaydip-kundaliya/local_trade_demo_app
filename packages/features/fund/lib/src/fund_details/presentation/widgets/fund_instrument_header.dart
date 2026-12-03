part of 'fund_sections.dart';

class _InstrumentHeader extends StatelessWidget {
  const _InstrumentHeader({required this.fund, required this.state});
  final FundDetails fund;
  final FundDetailsState state;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fund.symbol,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.appTextStyles.marketSymbol,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      fund.companyName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              const _FundLiveQuote(),
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: state.isFundInWatchlist
                    ? 'Remove from Watchlist'
                    : 'Add to Watchlist',
                onPressed: state.isAddingToWatchlist
                    ? null
                    : () => context.read<FundDetailsBloc>().add(
                        state.isFundInWatchlist
                            ? const FundRemoveFromWatchlistRequested()
                            : const FundAddToWatchlistOpened(),
                      ),
                icon: Icon(
                  state.isFundInWatchlist
                      ? Icons.bookmark
                      : Icons.bookmark_outline,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              _SmallTagChip(label: fund.exchange.code),
              _SmallTagChip(label: fund.category),
              for (final tag in fund.tags) _SmallTagChip(label: tag),
            ],
          ),
          if (state.isWatchlistPickerOpen) ...[
            const SizedBox(height: AppSpacing.md),
            const AppDivider(),
            const SizedBox(height: AppSpacing.md),
            _WatchlistPicker(state: state),
          ],
        ],
      ),
    );
  }
}

class _FundLiveQuote extends StatelessWidget {
  const _FundLiveQuote();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      FundDetailsBloc,
      FundDetailsState,
      MarketQuoteViewData?
    >(
      selector: (state) {
        final fund = state.fund;
        if (fund == null) return null;
        final tick = state.liveTick;
        return MarketQuoteViewData(
          ltp: tick?.ltp ?? fund.ltp,
          change: tick?.change ?? fund.change,
          changePercent: tick?.changePercent ?? fund.changePercent,
          liveDirection: _liveDirection(tick),
          liveUpdateId: tick?.sequence,
        );
      },
      builder: (context, quote) {
        if (quote == null) return const SizedBox.shrink();
        return MarketQuote(
          ltp: quote.ltp,
          change: quote.change,
          changePercent: quote.changePercent,
          liveDirection: quote.liveDirection,
          liveUpdateId: quote.liveUpdateId,
        );
      },
    );
  }
}

LiveValueDirection _liveDirection(LivePriceTick? tick) =>
    switch (tick?.direction) {
      LivePriceDirection.up => LiveValueDirection.up,
      LivePriceDirection.down => LiveValueDirection.down,
      LivePriceDirection.flat || null => LiveValueDirection.flat,
    };

class _SmallTagChip extends StatelessWidget {
  const _SmallTagChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.sm,
      vertical: AppSpacing.xs,
    ),
    decoration: BoxDecoration(
      color: context.appColors.surfaceContainer,
      border: Border.all(color: context.appColors.borderSubtle),
      borderRadius: AppRadius.pillBorderRadius,
    ),
    child: Text(
      label,
      style: context.textTheme.labelSmall?.copyWith(
        color: context.appColors.textSecondary,
      ),
    ),
  );
}

class _WatchlistPicker extends StatelessWidget {
  const _WatchlistPicker({required this.state});
  final FundDetailsState state;

  @override
  Widget build(BuildContext context) => state.availableWatchlists.isEmpty
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('No watchlists available'),
            const SizedBox(height: AppSpacing.md),
            TextButton(
              onPressed: () => context.read<FundDetailsBloc>().add(
                const FundAddToWatchlistDismissed(),
              ),
              child: const Text('Close'),
            ),
          ],
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('ADD TO WATCHLIST', style: context.appTextStyles.tableHeader),
            const SizedBox(height: AppSpacing.md),
            AppDropdown<String>(
              label: 'Choose Watchlist',
              initialValue: state.selectedWatchlistId,
              items: state.availableWatchlists
                  .map(
                    (watchlist) => DropdownMenuItem(
                      value: watchlist.id,
                      child: Text(
                        '${watchlist.name}${watchlist.containsFund(state.fund!.id) ? '  • Added' : ''}',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: state.isAddingToWatchlist
                  ? null
                  : (id) {
                      if (id != null) {
                        context.read<FundDetailsBloc>().add(
                          FundWatchlistSelected(watchlistId: id),
                        );
                      }
                    },
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: state.isAddingToWatchlist
                      ? null
                      : () => context.read<FundDetailsBloc>().add(
                          const FundAddToWatchlistDismissed(),
                        ),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: AppSpacing.sm),
                AppButton(
                  label: _alreadySelected(state)
                      ? 'Already Added'
                      : state.isAddingToWatchlist
                      ? 'Adding…'
                      : 'Add',
                  onPressed:
                      state.isAddingToWatchlist || _alreadySelected(state)
                      ? null
                      : () => context.read<FundDetailsBloc>().add(
                          const FundAddToWatchlistRequested(),
                        ),
                ),
              ],
            ),
          ],
        );

  bool _alreadySelected(FundDetailsState state) =>
      state.availableWatchlists.any(
        (item) =>
            item.id == state.selectedWatchlistId &&
            item.containsFund(state.fund!.id),
      );
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AppCard(child: child);
}

/*
 * The watchlist picker intentionally remains inside the compact header card,
 * so opening it does not introduce a second disconnected section.
 */
class FundTradeActions extends StatelessWidget {
  const FundTradeActions({required this.onBuy, required this.onSell});
  final VoidCallback onBuy;
  final VoidCallback onSell;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: context.appColors.buy),
          onPressed: onBuy,
          child: const Text('BUY'),
        ),
      ),
      const SizedBox(width: AppSpacing.md),
      Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: context.appColors.sell,
          ),
          onPressed: onSell,
          child: const Text('SELL'),
        ),
      ),
    ],
  );
}

