import 'dart:async';

import 'package:core_data/core_data.dart';

import '../../theme/extensions/theme_context_extension.dart';
import '../../theme/tokens/app_spacing.dart';
import 'market_index_chip.dart';
import 'market_index_view_data.dart';
import 'live_value_flash.dart';
import 'market_sparkline_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get_it/get_it.dart';

class LiveMarketIndices extends StatefulWidget {
  const LiveMarketIndices({super.key});

  @override
  State<LiveMarketIndices> createState() => _LiveMarketIndicesState();
}

class _LiveMarketIndicesState extends State<LiveMarketIndices> {
  final Map<String, ValueNotifier<LivePriceTick?>> _ticks = {};
  LivePriceStreamManager? _manager;
  bool _loading = true;
  List<MarketIndexDto> _indices = const [];
  LivePriceLease? _lease;
  StreamSubscription<LivePriceBatch>? _subscription;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final indices = await GetIt.instance<TradingLocalApi>()
          .getMarketIndices();
      if (!mounted) return;
      final manager = GetIt.instance<LivePriceStreamManager>();
      await manager.restoreQuotes();
      if (!mounted) return;
      _manager = manager;
      for (final index in indices) {
        _ticks[index.id] = ValueNotifier(manager.latestFor(index.id));
      }
      setState(() {
        _indices = indices;
        _loading = false;
      });
      final lease = manager.acquire(instruments: indices.map(_seed));
      _lease = lease;
      _subscription = lease.stream.listen(_onBatch, onError: (Object error, StackTrace stack) {
        AppErrorReporter.report('market.indices.stream', error, stack);
      });
    } catch (error, stack) {
      AppErrorReporter.report('market.indices', error, stack);
      if (mounted) setState(() => _loading = false);
      // Keep the last static/live values when the platform feed is unavailable.
    }
  }

  void _onBatch(LivePriceBatch batch) {
    if (!mounted) return;
    for (final tick in batch.updates) {
      final notifier = _ticks[tick.instrumentId];
      if (notifier == null || notifier.value == tick) continue;
      notifier.value = tick;
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_lease?.dispose());
    for (final notifier in _ticks.values) {
      notifier.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MarketIndexChip.height + 40,
    child: _indices.isEmpty ? Center(child: Text(_loading ? 'Loading indices…' : 'Index quotes unavailable')) : ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _indices.length,
      separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.md),
      itemBuilder: (context, index) {
        final item = _indices[index];
        return ValueListenableBuilder<LivePriceTick?>(
          valueListenable: _ticks[item.id]!,
          builder: (context, tick, _) => Column(children: [
            MarketIndexChip(item: _view(item, tick)),
            const SizedBox(height: 4),
            SizedBox(width: MarketIndexChip.width - 16, height: 26, child: RepaintBoundary(child: CustomPaint(painter: MarketSparklinePainter(_manager?.recentPrices(item.id) ?? const [], item.tickSize, context.appColors.primary)))),
          ]),
        );
      },
    ),
  );
}

LiveInstrumentSeed _seed(MarketIndexDto index) => LiveInstrumentSeed.fromPrices(
  marketKey: index.id,
  fundId: index.id,
  exchange: index.exchange,
  assetType: LiveMarketAssetType.marketIndex,
  symbol: index.symbol,
  ltp: index.ltp,
  previousClose: index.previousClose,
  tickSize: index.tickSize,
);

MarketIndexViewData _view(MarketIndexDto index, LivePriceTick? tick) {
  final value = tick?.ltp ?? index.ltp;
  final previousClose = tick?.previousClose ?? index.previousClose;
  final change = value - previousClose;
  final percent = previousClose == 0
      ? 0.0
      : change / previousClose * 100;
  return MarketIndexViewData(
    id: index.id,
    name: index.symbol,
    ltp: value,
    change: change,
    changePercent: percent,
    liveDirection: _liveDirection(tick),
    liveUpdateId: tick?.sequence,
  );
}

LiveValueDirection _liveDirection(LivePriceTick? tick) =>
    switch (tick?.direction) {
      LivePriceDirection.up => LiveValueDirection.up,
      LivePriceDirection.down => LiveValueDirection.down,
      LivePriceDirection.flat || null => LiveValueDirection.flat,
    };

