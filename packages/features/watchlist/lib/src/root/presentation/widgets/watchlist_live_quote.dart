part of 'watchlist_content.dart';

class _WatchlistLiveQuote extends StatelessWidget {
  const _WatchlistLiveQuote({required this.fund});

  final WatchlistFund fund;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<WatchlistBloc, WatchlistState, MarketQuoteViewData>(
        selector: (state) {
          final tick = state.livePrices[fund.marketKey];
          return MarketQuoteViewData(
            ltp: tick?.ltp ?? fund.ltp,
            change: tick?.change ?? fund.change,
            changePercent: tick?.changePercent ?? fund.changePercent,
            liveDirection: switch (tick?.direction) {
              LivePriceDirection.up => LiveValueDirection.up,
              LivePriceDirection.down => LiveValueDirection.down,
              _ => LiveValueDirection.flat,
            },
            liveUpdateId: tick?.sequence,
          );
        },
        builder: (context, quote) => MarketQuote(
          ltp: quote.ltp,
          change: quote.change,
          changePercent: quote.changePercent,
          liveDirection: quote.liveDirection,
          liveUpdateId: quote.liveUpdateId,
        ),
      );
}
