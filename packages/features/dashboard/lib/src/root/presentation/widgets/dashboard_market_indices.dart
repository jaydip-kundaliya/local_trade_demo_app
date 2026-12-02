import 'dart:async';

import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get_it/get_it.dart';

class DashboardMarketIndices extends StatefulWidget {
  const DashboardMarketIndices({super.key});

  @override
  State<DashboardMarketIndices> createState() => _DashboardMarketIndicesState();
}

class _DashboardMarketIndicesState extends State<DashboardMarketIndices> {
  final Map<String, ValueNotifier<LivePriceTick?>> _ticks = {};
  final Map<String, List<double>> _history = {};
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
      for (final index in indices) {
        _ticks[index.id] = ValueNotifier(manager.latestFor(index.id));
        _history[index.id] = [index.previousClose, index.ltp];
      }
      setState(() => _indices = indices);
      final lease = manager.acquire(instruments: indices.map(_seed));
      _lease = lease;
      _subscription = lease.stream.listen(_onBatch, onError: (Object error) { /* Retain last quote. */ });
    } on Object {
      // Keep the last static/live values when the platform feed is unavailable.
    }
  }

  void _onBatch(LivePriceBatch batch) {
    if (!mounted) return;
    for (final tick in batch.updates) {
      final notifier = _ticks[tick.instrumentId];
      if (notifier == null || notifier.value == tick) continue;
      final history = _history[tick.instrumentId]!;
      history.add(tick.ltp);
      if (history.length > 40) history.removeAt(0);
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
    child: _indices.isEmpty ? const Center(child: Text('Index quotes unavailable')) : ListView.separated(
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
            SizedBox(width: MarketIndexChip.width - 16, height: 26, child: CustomPaint(painter: _Sparkline(List.of(_history[item.id]!), context.appColors.primary))),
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
  final change = value - index.previousClose;
  final percent = index.previousClose == 0
      ? 0.0
      : change / index.previousClose * 100;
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

class _Sparkline extends CustomPainter {
  const _Sparkline(this.values, this.color);
  final List<double> values;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final lo = values.reduce((a,b)=>a<b?a:b);
    final hi = values.reduce((a,b)=>a>b?a:b);
    final path = Path();
    for (var i=0;i<values.length;i++) {
      final x=i*size.width/(values.length-1);
      final y=hi==lo?size.height/2:size.height-2-(values[i]-lo)/(hi-lo)*(size.height-4);
      if(i==0){path.moveTo(x,y);}else{path.lineTo(x,y);}
    }
    canvas.drawPath(path, Paint()..color=color..strokeWidth=1.6..style=PaintingStyle.stroke);
  }
  @override bool shouldRepaint(covariant _Sparkline oldDelegate)=>oldDelegate.values!=values||oldDelegate.color!=color;
}
