import 'package:flutter/foundation.dart' show listEquals;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import '../../../domain/entities/chart_tools.dart';
import '../../../domain/repositories/fund_chart_repository.dart';
import '../../../domain/entities/advanced_chart.dart';
import '../../../domain/entities/incremental_chart_indicators.dart';

import '../../../domain/entities/price_candle.dart';
import '../../bloc/fund_chart/fund_chart_bloc.dart';
import '../../bloc/fund_chart/fund_chart_state.dart';
import '../fund_format.dart';

part 'chart_ohlc_header.dart';
part 'chart_paint_frame.dart';
part 'candlestick_painter.dart';
part 'chart_comparison_picker.dart';
part 'comparison_painter.dart';

class FundLiveChart extends StatelessWidget {
  const FundLiveChart({super.key, this.onBuy, this.onSell});
  final VoidCallback? onBuy, onSell;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<FundChartBloc, FundChartState>(
        buildWhen: (previous, current) => previous.status != current.status,
        builder: (context, state) => switch (state.status) {
          FundChartStatus.initial || FundChartStatus.loading =>
            const FundChartSkeleton(),
          FundChartStatus.error => AppErrorState(
            title: 'Unable to load chart',
            description: state.errorMessage,
            onRetry: () => context.read<FundChartBloc>().add(
              const FundChartRetryRequested(),
            ),
            compact: true,
          ),
          FundChartStatus.loaded => _LiveChartBody(onBuy: onBuy, onSell: onSell),
        },
      );
}

class FundChartSkeleton extends StatelessWidget {
  const FundChartSkeleton({super.key});

  @override
  Widget build(BuildContext context) => AppShimmer(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SkeletonLine(width: 72, height: 14),
        const SizedBox(height: AppSpacing.sm),
        const Row(
          children: [
            SkeletonBox(width: 36, height: 28),
            SizedBox(width: AppSpacing.xs),
            SkeletonBox(width: 36, height: 28),
            SizedBox(width: AppSpacing.xs),
            SkeletonBox(width: 36, height: 28),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        const SkeletonLine(widthFactor: .7, height: 12),
        const SizedBox(height: AppSpacing.sm),
        SkeletonBox(height: 220, borderRadius: AppRadius.mdBorderRadius),
      ],
    ),
  );
}

class _LiveChartBody extends StatefulWidget {
  const _LiveChartBody({this.expanded = false, this.onBuy, this.onSell, this.initialView, this.onViewChanged});
  final bool expanded;
  final _ChartView? initialView;
  final ValueChanged<_ChartView>? onViewChanged;
  final VoidCallback? onBuy, onSell;

  @override
  State<_LiveChartBody> createState() => _LiveChartBodyState();
}

typedef _RangeView = ({double zoom, bool follow, DateTime? inspected, DateTime? rightAnchor});

typedef _ChartView = ({Map<FundChartPeriod, _RangeView> ranges, double pan, double zoom, bool follow, DateTime? inspected, DateTime? rightAnchor, ChartStyle style, ChartIndicator indicator, int interval, int? period, bool volume, bool markers, bool crosshair, bool fit, bool extraSma, bool extraEma, int fast, int slow, int signal, List<ChartDrawing> drawings, int? level, List<FundChartSnapshot> comparisons});

class _LiveChartBodyState extends State<_LiveChartBody> {
  final _paint = ValueNotifier<_ChartPaintFrame?>(null);
  final _ohlc = ValueNotifier<PriceCandle?>(null);
  final _followLive = ValueNotifier<bool>(true);

  StreamSubscription<FundChartState>? _subscription;
  late _CandlestickPainter _painter;
  bool _trackingLive = true;
  double _pan = 0;
  double _zoom = 1;
  int? _inspectedIndex;
  FundChartPeriod? _period;
  ChartStyle _style = ChartStyle.candle;
  ChartIndicator _indicator = ChartIndicator.none;
  int _interval = 1;
  bool _volume = true;
  double _gestureZoom = 1;
  List<OrderDto> _orders = const [];
  StreamSubscription<OrderBookChange>? _ordersSubscription;
  bool _markers = true;
  bool _crosshair = true;
  bool _showTools = false;
  bool _fitIndicator = false;
  int? _drawing;
  int? _indicatorPeriod;
  DateTime? _inspectedTime, _rightAnchor;
  bool _extraSma=false, _extraEma=false;
  int _macdFast=12, _macdSlow=26, _macdSignal=9;
  bool _landscape=false;
  final List<ChartDrawing> _drawings=[];
  final List<List<ChartDrawing>> _undo=[];
  ChartAnchor? _firstAnchor;
  final _rangeViews = <FundChartPeriod, _RangeView>{};
  final _expandedStorage = PageStorageBucket();
  bool _expanding = false;
  static Future<void> _orientationQueue = Future<void>.value();
  static Future<void> _setLandscape(bool landscape) {
    return _orientationQueue = _orientationQueue.then((_) async {
      try { await SystemChrome.setPreferredOrientations(landscape ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const <DeviceOrientation>[]); } catch (_) { /* Platform may not support rotation. */ }
    });
  }
  _RangeView get _rangeView => (zoom:_zoom,follow:_trackingLive,inspected:_inspectedTime,rightAnchor:_rightAnchor);
  _ChartView get _view => (ranges:Map.unmodifiable(_rangeViews), pan:_pan, zoom:_zoom, follow:_trackingLive,
    inspected:_inspectedTime, rightAnchor:_rightAnchor, style:_style, indicator:_indicator,
    interval:_interval, period:_indicatorPeriod, volume:_volume, markers:_markers,
    crosshair:_crosshair, fit:_fitIndicator, extraSma:_extraSma, extraEma:_extraEma,
    fast:_macdFast, slow:_macdSlow, signal:_macdSignal,
    drawings:List.unmodifiable(_drawings), level:_drawing, comparisons:_comparisons);
  void _applyView(_ChartView v) {
    _rangeViews..clear()..addAll(v.ranges);
    _pan=v.pan; _zoom=v.zoom; _trackingLive=v.follow; _inspectedTime=v.inspected;
    _rightAnchor=v.rightAnchor; _style=v.style; _indicator=v.indicator; _interval=v.interval;
    _indicatorPeriod=v.period; _volume=v.volume; _markers=v.markers; _crosshair=v.crosshair;
    _fitIndicator=v.fit; _extraSma=v.extraSma; _extraEma=v.extraEma;
    _macdFast=v.fast; _macdSlow=v.slow; _macdSignal=v.signal;
    _drawings..clear()..addAll(v.drawings); _drawing=v.level; _comparisons=v.comparisons;
  }
  String get _drawingsKey => '$_drawingKey.tools.v2';
  List<FundChartSnapshot> _comparisons=const [];
  bool _loadingComparison=false;
  List<FundChartSnapshot>? _comparisonCacheSource;
  int? _comparisonCacheInterval;
  List<List<PriceCandle>> _comparisonCache=const [];
  List<List<PriceCandle>> _comparisonSeries(bool intraday) {
    final interval=intraday?_interval:1440;
    if(!identical(_comparisonCacheSource,_comparisons) || _comparisonCacheInterval!=interval) {
      _comparisonCacheSource=_comparisons; _comparisonCacheInterval=interval;
      _comparisonCache=[for(final c in _comparisons) AdvancedChart.aggregate(intraday?c.intradayCandles:c.dailyCandles,intraday?_interval:1)];
    }
    return _comparisonCache;
  }
  List<PriceCandle>? _cachedHistory, _aggregated, _aggregatedHistory;
  PriceCandle? _cachedActive;
  int? _cachedInterval;
  List<PriceCandle> _series(FundChartState state) {
    final history=state.period.isIntraday ? state.minuteHistorical : state.dailyHistorical;
    final active=state.visibleActive;
    final interval=state.period.isIntraday ? _interval : 1;
    if (identical(history,_cachedHistory) && active==_cachedActive && interval==_cachedInterval && _aggregated!=null) return _aggregated!;
    if(!identical(history,_cachedHistory) || interval!=_cachedInterval || _aggregatedHistory==null) {
      _aggregatedHistory=AdvancedChart.aggregate(history,interval);
    }
    _cachedHistory=history; _cachedActive=active; _cachedInterval=interval;
    return _aggregated=AdvancedChart.appendActive(_aggregatedHistory!,active,interval);
  }
  Future<void> _chooseComparison() async {
    if (_loadingComparison) return;
    setState(() => _loadingComparison=true);
    try {
      final funds=await GetIt.I<TradingLocalApi>().getFunds();
      if (!mounted) return;
      final state=context.read<FundChartBloc>().state;
      final chosen=await showDialog<List<({String id, TradeExchange exchange})>>(context:context,
        builder: (context) => _ComparisonPicker(funds:funds, primaryId:state.fundId,
          primaryExchange:state.exchange, initial:[for(final c in _comparisons) (id:c.fundId, exchange:c.exchange)]));
      if (!mounted || chosen==null) return;
      final repository=GetIt.I<FundChartRepository>();
      final results=await Future.wait([for(final c in chosen) repository.getChartData(fundId:c.id,exchange:c.exchange)]);
      if (!mounted) return;
      setState(() => _comparisons=List.unmodifiable(results));
      widget.onViewChanged?.call(_view);
    } catch (_) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Comparison history unavailable.')));
    } finally { if(mounted) setState(() => _loadingComparison=false); }
  }
  void _rememberDrawings() {
    _undo.add(List.of(_drawings));
    if(_undo.length>20) _undo.removeAt(0);
  }
  Future<void> _persistDrawings() async {
    try { await GetIt.I<KeyValueStorage>().setString(_drawingsKey,jsonEncode([for(final d in _drawings) d.toJson()])); } catch (_) {}
  }
  ChartAnchor? get _anchor {
    final c=_ohlc.value;
    return c==null || c.closeMinor<=0 ? null : ChartAnchor(c.startedAt,c.closeMinor);
  }
  void _editDrawing(VoidCallback edit) {
    _rememberDrawings(); setState(edit); _publish(context.read<FundChartBloc>().state); unawaited(_persistDrawings());
  }
  void _addDrawing(ChartDrawingKind kind) {
    final anchor=_anchor;
    if(anchor==null || _drawings.length>=30) return;
    final single=kind==ChartDrawingKind.horizontal || kind==ChartDrawingKind.vertical;
    if(!single && _firstAnchor==null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Set the first anchor, then inspect a second candle.'))); return;
    }
    final first=single ? anchor : _firstAnchor!;
    _editDrawing(() { _drawings.add(ChartDrawing(kind,first,anchor)); _firstAnchor=null; });
  }
  Future<void> _manageDrawings() async {
    await showDialog<void>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(context,refresh)=>AlertDialog(
      title:const Text('Saved drawings'), content:SizedBox(width:320,height:math.min(320.0,MediaQuery.sizeOf(dialogContext).height*.42),child:ListView(children:[
        for(var i=0;i<_drawings.length;i++) ListTile(title:Text(_drawings[i].kind.name),
          subtitle:Text('Tap to move end to inspected candle · ${ChartMarketClock.ist(_drawings[i].first.time)} IST'),
          onTap:() { final anchor=_anchor; if(anchor==null)return; final d=_drawings[i];
            final single=d.kind==ChartDrawingKind.horizontal || d.kind==ChartDrawingKind.vertical;
            _editDrawing(()=>_drawings[i]=ChartDrawing(d.kind,single?anchor:d.first,anchor)); refresh((){}); },
          trailing:IconButton(tooltip:'Delete',icon:const Icon(Icons.delete_outline),onPressed:(){_editDrawing(()=>_drawings.removeAt(i));refresh((){});}))
      ])), actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('Close'))])));
  }

  String get _drawingKey {
    final state = context.read<FundChartBloc>().state;
    return 'fund.chart.level.v1.${state.fundId}.${state.exchange.code}';
  }
  Future<void> _loadOrders() async {
    try {
      final store=GetIt.I<OrderStore>();
      _ordersSubscription=store.changes.listen((event){
        if(!mounted)return;
        _orders=event.orders;
        _publish(context.read<FundChartBloc>().state,forceTheme:true);
      });
      final orders=await store.getOrders();
      if(!mounted)return;
      _orders=orders;
      _publish(context.read<FundChartBloc>().state,forceTheme:true);
    } catch (_) { /* chart does not depend on order history */ }
  }
  static const _prefsKey = 'fund.chart.preferences.v1';
  Future<void> _restore() async {
    try {
      final raw = await GetIt.I<KeyValueStorage>().getString(_prefsKey);
      final level = await GetIt.I<KeyValueStorage>().getString(_drawingKey);
      final drawings = await GetIt.I<KeyValueStorage>().getString(_drawingsKey);
      if (!mounted) return;
      _drawing = int.tryParse(level ?? '');
      if(drawings!=null) {
        try { _drawings..clear()..addAll((jsonDecode(drawings) as List).take(30).map((v)=>ChartDrawing.fromJson(Map<String,dynamic>.from(v as Map)))); } catch (_) { _drawings.clear(); }
      }
      if (raw == null) { setState((){}); _publish(context.read<FundChartBloc>().state); return; }
      final data = jsonDecode(raw) as Map<String,dynamic>;
      setState(() {
        _style = ChartStyle.values.byName(data['style'] as String);
        _indicator = ChartIndicator.values.byName(data['indicator'] as String);
        _interval = [1,5,15,30,60].contains(data['interval']) ? data['interval'] as int : 1;
        _volume = data['volume'] != false;
        _markers = data['markers'] != false;
        _crosshair = data['crosshair'] != false;
        _extraSma=data['extraSma']==true; _extraEma=data['extraEma']==true;
        final fast=data['macdFast'], slow=data['macdSlow'], signal=data['macdSignal'];
        if(fast is int && slow is int && signal is int && fast>=2 && slow>fast && slow<=200 && signal>=2 && signal<=200) { _macdFast=fast; _macdSlow=slow; _macdSignal=signal; }
        final p = data['indicatorPeriod'];
        _indicatorPeriod = p is int && p >= 2 && p <= 200 ? p : null;
      });
      final range = FundChartPeriod.values.byName(data['period'] as String);
      context.read<FundChartBloc>().add(FundChartPeriodChanged(range));
      _publish(context.read<FundChartBloc>().state);
    } catch (_) { /* invalid or unavailable local preferences */ }
  }
  Future<void> _save() async {
    try {
      await GetIt.I<KeyValueStorage>().setString(_prefsKey,jsonEncode({
        'style':_style.name,'indicator':_indicator.name,'interval':_interval,'volume':_volume,
        'period':context.read<FundChartBloc>().state.period.name,
        'markers':_markers,'crosshair':_crosshair,'indicatorPeriod':_indicatorPeriod,
        'extraSma':_extraSma,'extraEma':_extraEma,'macdFast':_macdFast,'macdSlow':_macdSlow,'macdSignal':_macdSignal,
      }));
    } catch (_) { /* chart remains usable without persistence */ }
  }
  Future<void> _saveLevel() async {
    try {
      final storage = GetIt.I<KeyValueStorage>();
      final key = _drawingKey;
      final level = _drawing;
      if (level == null) { await storage.remove(key); }
      else { await storage.setString(key, level.toString()); }
    } catch (_) { /* Drawing remains available in the current view. */ }
  }
  void _changed(VoidCallback action) {
    setState(action);
    _publish(context.read<FundChartBloc>().state);
    unawaited(_save());
  }
  Future<void> _expand() async {
    if (_expanding) return;
    _expanding = true;
    final bloc = context.read<FundChartBloc>();
    final initial = _view;
    var returned = initial;
    final oldPeriod=bloc.state.period;
    try { await Navigator.of(context).push(MaterialPageRoute<void>(builder: (routeContext) => BlocProvider.value(
      value: bloc, child: Scaffold(body: SafeArea(child: Padding(
        padding: AppSpacing.screenPadding, child: Column(children: [
          AppSectionHeader(title:'Advanced chart', subtitle:bloc.state.symbol, level:AppSectionHeaderLevel.page, trailing:IconButton(onPressed: () => Navigator.of(routeContext).pop(),icon:const Icon(Icons.close,size:20))),
          Expanded(child: PageStorage(bucket:_expandedStorage, child: SingleChildScrollView(key:const PageStorageKey<String>('expanded-chart-scroll'), child: _LiveChartBody(expanded:true,onBuy:widget.onBuy,onSell:widget.onSell,initialView:initial,onViewChanged:(v)=>returned=v)))),
        ]),
      ))),
    )));
    } finally {
      await _setLandscape(false);
      _expanding=false;
    }
    if(mounted) { setState(() { _applyView(returned); if(oldPeriod!=bloc.state.period) _period=bloc.state.period; }); _publish(bloc.state); }
  }

  @override
  void initState() {
    super.initState();
    _painter = _CandlestickPainter(_paint);
    if(widget.initialView != null) { _applyView(widget.initialView!); _period=context.read<FundChartBloc>().state.period; } else { unawaited(_restore()); }
    _loadOrders();
    _subscription = context.read<FundChartBloc>().stream.listen((state) {
      if (!mounted || _expanding) return;
      final changed = _period != state.period;
      _publish(state);
      if (changed) unawaited(_save());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _publish(context.read<FundChartBloc>().state, forceTheme: true);
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_ordersSubscription?.cancel());
    _paint.dispose();
    _ohlc.dispose();
    _followLive.dispose();
    _painter.dispose();
    super.dispose();
  }

  void _publish(FundChartState state, {bool forceTheme = false}) {
    if (state.status != FundChartStatus.loaded) return;
    if (_period != null && _period != state.period) {
      _rangeViews[_period!] = _rangeView;
      final previous = _rangeViews[state.period];
      _inspectedIndex = null;
      _inspectedTime = previous == null ? _inspectedTime : previous.inspected;
      _rightAnchor = previous == null ? _rightAnchor : previous.rightAnchor;
      _trackingLive = previous?.follow ?? _trackingLive;
      _pan = 0;
      _zoom = previous?.zoom ?? _zoom;
    }
    _period = state.period;
    final colors = context.appColors;
    final private = PrivacyModeScope.of(context);
    final candles = _series(state);
    final requestedStart = state.period.isIntraday
        ? AdvancedChart.intradayVisibleStart(candles)
        : AdvancedChart.dailyVisibleStart(candles.length, state.period.dailyHistoricalLookback);
    final historicalStart = _indicator==ChartIndicator.macd
        ? (_fitIndicator && !private && candles.length>_macdSlow+_macdSignal-2 ? math.max(requestedStart,_macdSlow+_macdSignal-2) : requestedStart) : AdvancedChart.visibleStart(
      requestedStart: requestedStart,
      candleCount: candles.length,
      indicator: _indicator,
      fitIndicator: _fitIndicator && !private,
      period: _indicatorPeriod,
    );
    int? locate(DateTime? time) {
      if(time==null)return null;
      final target=state.period.isIntraday ? (_interval==1?time:ChartMarketClock.intervalStart(time,_interval)) : ChartMarketClock.sessionDate(time);
      final index=candles.indexWhere((c)=>(state.period.isIntraday ? c.startedAt : ChartMarketClock.sessionDate(c.startedAt))==target);
      return index>=historicalStart ? index-historicalStart : null;
    }
    _inspectedIndex=locate(_inspectedTime);
    if(!_trackingLive && _rightAnchor!=null) {
      final right=locate(_rightAnchor);
      if(right!=null) {
        _pan=ChartViewport.panForRight(length:candles.length-historicalStart,zoom:_zoom,right:right);
      }
    }
    final viewport = ChartViewport.forSeries(length:candles.length-historicalStart,zoom:_zoom,followLive:_trackingLive,pan:_pan);
    if (_inspectedIndex != null && (_inspectedIndex! < viewport.start || _inspectedIndex! >= viewport.end)) {
      _inspectedIndex=null;
    }
    final inspected = _inspectedIndex;
    final absoluteIndex = inspected == null ? null : historicalStart + inspected;
    final ohlc = candles.isEmpty ? null : absoluteIndex != null && absoluteIndex < candles.length
        ? candles[absoluteIndex] : candles.last;
    final frame = _ChartPaintFrame(
      historical: candles,
      historicalStart: historicalStart,
      active: null,
      style: _style,
      indicator: _indicator,
      indicatorPeriod: _indicatorPeriod,
      interval:_interval, extraSma:_extraSma, extraEma:_extraEma, macdFast:_macdFast, macdSlow:_macdSlow, macdSignal:_macdSignal, drawings:List.unmodifiable(_drawings),
      showVolume: _volume,
      drawing: _drawing,
      markers: !_markers ? const [] : [for(final order in _orders)
        if(order.fundId==state.fundId && order.exchange.toUpperCase()==state.exchange.code)
          for(final fill in order.executionFills) (time:fill.executedAt, buy:order.side.toUpperCase()=='BUY', price:(fill.price*100).round())],
      latestLtpMinor: state.latestLtpMinor,
      direction: state.lastTickDirection,
      followLive: _trackingLive,
      pan: _pan,
      zoom: _zoom,
      inspectedIndex: _inspectedIndex,
      private: private,
      isIntraday: state.period.isIntraday,
      up: colors.priceUp,
      down: colors.priceDown,
      grid: colors.chartGrid,
      axis: colors.chartAxis,
      lastPrice: state.lastTickDirection == LivePriceDirection.down
          ? colors.priceDown
          : state.lastTickDirection == LivePriceDirection.up
          ? colors.priceUp
          : colors.chartAxis,
      axisStyle: context.appTextStyles.financialCaption.copyWith(
        color: colors.chartAxis,
        fontSize: 10,
      ),
    );
    widget.onViewChanged?.call(_view);
    if (forceTheme || _paint.value == null || !_paint.value!.samePaint(frame)) {
      _paint.value = frame;
    }
    if (!identical(_ohlc.value, ohlc) && _ohlc.value != ohlc) {
      _ohlc.value = ohlc;
    }
    if (_followLive.value != _trackingLive) {
      _followLive.value = _trackingLive;
    }
  }

  String _periodLabel(FundChartPeriod value) => switch (value) {
    FundChartPeriod.oneDay => '1D',
    FundChartPeriod.oneWeek => '1W',
    FundChartPeriod.oneMonth => '1M',
    FundChartPeriod.threeMonths => '3M',
    FundChartPeriod.sixMonths => '6M',
    FundChartPeriod.oneYear => '1Y',
    FundChartPeriod.all => 'All',
  };

  Widget _selector<T>({required T value, required List<T> values,
      required String Function(T) label, required ValueChanged<T>? onChanged}) {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: context.appColors.surfaceContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value, isExpanded: true, isDense: true,
          iconSize: 14,
          style: context.appTextStyles.financialCaption.copyWith(fontSize: 11),
          items: [for (final v in values) DropdownMenuItem<T>(value: v,
            child: Text(label(v), maxLines: 1, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged == null ? null : (v) { if (v != null) onChanged(v); },
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String tooltip, VoidCallback action, {bool selected = false}) =>
    Tooltip(message: tooltip, child: Semantics(button: true, selected: selected,
      child: InkWell(onTap: action, borderRadius: BorderRadius.circular(6),
        child: Container(width: 36, height: 36,
          decoration: BoxDecoration(
            color: selected ? context.appColors.selectionContainer : context.appColors.surfaceContainer,
            borderRadius: BorderRadius.circular(6)),
          child: Icon(icon, size: 17, color: selected ? context.appColors.primary : context.appColors.textSecondary)))));

  void _resetView() {
    _trackingLive = true;
    _pan = 0;
    _zoom = 1;
    _inspectedIndex = null; _inspectedTime=null; _rightAnchor=null;
    _publish(context.read<FundChartBloc>().state);
  }

  void _zoomBy(double factor) {
    _zoom = (_zoom * factor).clamp(1.0, 6.0);
    _publish(context.read<FundChartBloc>().state);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: Text('PRICE HISTORY', style: context.appTextStyles.sectionTitle)),
          ValueListenableBuilder<bool>(valueListenable: _followLive,
            builder: (context, followLive, _) => followLive
              ? BlocSelector<FundChartBloc, FundChartState, bool>(
                  selector: (s) => s.liveUnavailable,
                  builder: (context, unavailable) => Text(unavailable ? 'Last known' : 'Demo market',
                    style: context.appTextStyles.financialCaption))
              : TextButton(onPressed: _resetView, child: const Text('Go live'))),
          if(widget.expanded) IconButton(tooltip:'Toggle landscape',icon:const Icon(Icons.screen_rotation),onPressed:() async {
            setState(()=>_landscape=!_landscape);
            await _setLandscape(_landscape);
          }),
          if (!widget.expanded) IconButton(tooltip: 'Full screen', onPressed: _expand,
            icon: const Icon(Icons.fullscreen, size: 20)),
        ]),
        Divider(height: 12, color: context.appColors.divider),
        BlocSelector<FundChartBloc, FundChartState, FundChartPeriod>(
          selector: (s) => s.period,
          builder: (context, period) => Row(children: [
            Expanded(flex: 2, child: _selector<int>(
              value: period.isIntraday ? _interval : 1440,
              values: period.isIntraday ? const [1,5,15,30,60] : const [1440],
              label: (n) => n == 1440 ? '1D' : n == 60 ? '1h' : '${n}m',
              onChanged: period.isIntraday ? (v) => _changed(() { _interval=v; }) : null)),
            const SizedBox(width: 4),
            Expanded(flex: 3, child: _selector<ChartStyle>(value: _style, values: ChartStyle.values,
              label: (v) => switch(v) { ChartStyle.candle => 'Candles', ChartStyle.line => 'Line', ChartStyle.area => 'Area', ChartStyle.ohlc => 'OHLC' },
              onChanged: (v) => _changed(() => _style=v))),
            const SizedBox(width: 4),
            Expanded(flex: 4, child: _selector<ChartIndicator>(value: _indicator, values: ChartIndicator.values,
              label: (v) => v == ChartIndicator.none ? 'Indicators' : v == ChartIndicator.bollinger ? 'Bollinger' : v.name.toUpperCase(),
              onChanged: (v) => _changed(() { _indicator=v; }))),
            const SizedBox(width: 4),
            _tool(Icons.bar_chart, 'Volume', () => _changed(() => _volume=!_volume), selected: _volume),
            const SizedBox(width: 4),
            _tool(Icons.settings, 'Chart tools', () => setState(() => _showTools=!_showTools), selected: _showTools),
          ]),
        ),
        if (_showTools) Wrap(spacing: 4, runSpacing: 0, children: [
          FilterChip(label: const Text('Crosshair'), selected: _crosshair, onSelected: (v) {
            _changed(() { _crosshair=v; if (!v) { _inspectedIndex=null; _inspectedTime=null; } });
          }),
          FilterChip(label: const Text('Trades'), selected: _markers, onSelected: (v) {
            _changed(() => _markers=v); _publish(context.read<FundChartBloc>().state, forceTheme:true);
          }),
          FilterChip(label: const Text('Price level'), selected: _drawing != null, onSelected: (v) {
            setState(() => _drawing=v ? _ohlc.value?.closeMinor : null);
            _publish(context.read<FundChartBloc>().state);
            unawaited(_saveLevel());
          }),
          FilterChip(label: const Text('Fit indicator'), selected: _fitIndicator,
            onSelected: _indicator == ChartIndicator.none ? null : (v) {
              _changed(() { _fitIndicator=v; _inspectedIndex=null; _pan=0; _zoom=1; _trackingLive=true; });
            }),
          if (_indicator != ChartIndicator.none && _indicator != ChartIndicator.macd)
            PopupMenuButton<int>(tooltip: 'Indicator period',
              onSelected: (p) => _changed(() => _indicatorPeriod = p == 0 ? null : p),
              itemBuilder: (_) => [for (final p in [0, 5, 10, 14, 20, 30, 50, 100, 200])
                PopupMenuItem(value: p, child: Text(p == 0 ? 'Default period' : '$p candles'))],
              child: Padding(padding: const EdgeInsets.all(8), child: Text('Period: ${_indicatorPeriod ?? (_indicator == ChartIndicator.rsi ? 14 : 20)}'))),
          FilterChip(label:const Text('SMA 20 overlay'),selected:_extraSma,onSelected:(v)=>_changed(()=>_extraSma=v)),
          FilterChip(label:const Text('EMA 20 overlay'),selected:_extraEma,onSelected:(v)=>_changed(()=>_extraEma=v)),
          if(_indicator==ChartIndicator.macd) PopupMenuButton<int>(tooltip:'MACD configuration',
            onSelected:(v)=>_changed(() { if(v==0){_macdFast=12;_macdSlow=26;_macdSignal=9;} else if(v==1){_macdFast=6;_macdSlow=13;_macdSignal=5;} else {_macdFast=19;_macdSlow=39;_macdSignal=9;} }),
            itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('12 / 26 / 9')),PopupMenuItem(value:1,child:Text('6 / 13 / 5')),PopupMenuItem(value:2,child:Text('19 / 39 / 9'))],
            child:Padding(padding:const EdgeInsets.all(8),child:Text('MACD $_macdFast/$_macdSlow/$_macdSignal'))),
          if(!PrivacyModeScope.of(context)) ...[
            TextButton(onPressed:_loadingComparison?null:_chooseComparison,child:Text(_loadingComparison?'Loading…':'Compare (${_comparisons.length})')),
            if(widget.expanded) ...[
              TextButton(onPressed:()=>setState(()=>_firstAnchor=_anchor),child:Text(_firstAnchor==null?'Set first anchor':'First anchor set')),
              PopupMenuButton<ChartDrawingKind>(tooltip:'Add drawing at inspected candle',onSelected:_addDrawing,
                itemBuilder:(_)=>[for(final k in ChartDrawingKind.values) PopupMenuItem(value:k,child:Text(k.name))],child:const Padding(padding:EdgeInsets.all(8),child:Text('Add drawing'))),
              TextButton(onPressed:_manageDrawings,child:Text('Drawings (${_drawings.length})')),
              TextButton(onPressed:_undo.isEmpty?null:(){setState(()=>_drawings..clear()..addAll(_undo.removeLast()));_publish(context.read<FundChartBloc>().state);unawaited(_persistDrawings());},child:const Text('Undo')),
            ],
          ],
          TextButton(onPressed: _resetView, child: const Text('Reset zoom')),
        ]),
        const SizedBox(height: 8),
        ValueListenableBuilder<PriceCandle?>(
          valueListenable: _ohlc,
          builder: (context, candle, _) => _OhlcHeader(
            candle: candle,
            private: PrivacyModeScope.of(context),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: (widget.expanded ? (MediaQuery.sizeOf(context).height * .65).clamp(240.0, 650.0).toDouble() : 300.0) +
              (!PrivacyModeScope.of(context) && (_indicator == ChartIndicator.rsi || _indicator == ChartIndicator.macd) ? 130.0 : 0.0),
          width: double.infinity,
          child: LayoutBuilder(builder: (context, constraints) {
            _chartWidth = math.max(1.0, constraints.maxWidth - 52);
            return GestureDetector(
            onTapUp: (details) => _inspect(
              details.localPosition.dx,
              _chartWidth,
            ),
            onLongPressStart: (details) => _inspect(details.localPosition.dx, _chartWidth),
            onLongPressMoveUpdate: (details) => _inspect(
              details.localPosition.dx,
              _chartWidth,
            ),
            onDoubleTap: () {
              _trackingLive = true;
              _pan = 0;
              _zoom = 1;
              _inspectedIndex = null; _inspectedTime=null; _rightAnchor=null;
              _publish(context.read<FundChartBloc>().state);
            },
            onScaleStart: (_) => _gestureZoom = _zoom,
            onScaleUpdate: (details) {
              final oldFrame=_paint.value;
              _zoom = (_gestureZoom * details.scale).clamp(1.0, 6.0);
              final dragged = details.focalPointDelta.dx.abs() >= 0.8;
              if (dragged) {
                _rightAnchor=null;
                final oldViewport=oldFrame==null ? null : ChartViewport.forSeries(length:oldFrame.length,zoom:oldFrame.zoom,followLive:oldFrame.followLive,pan:oldFrame.pan);
                final slot=oldViewport==null || oldViewport.count==0 ? 8.0 : _chartWidth/oldViewport.count;
                _pan += details.focalPointDelta.dx / slot * 8.0;
                if(oldFrame!=null) _pan=_pan.clamp(0.0, math.max(0,oldFrame.length-1)*8.0).toDouble();
                _trackingLive = false;
              }
              _publish(context.read<FundChartBloc>().state);
              final frame=_paint.value;
              if(frame!=null && frame.length>0 && !_trackingLive) {
                final v=ChartViewport.forSeries(length:frame.length,zoom:frame.zoom,followLive:false,pan:frame.pan);
                _rightAnchor=frame.at(v.end-1).startedAt;
                widget.onViewChanged?.call(_view);
              }
            },
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _painter,
                child: const SizedBox.expand(),
              ),
            ),
          ); }),
        ),
        ValueListenableBuilder<_ChartPaintFrame?>(valueListenable: _paint,
          builder: (context, frame, _) {
            if (frame == null || frame.private) return const SizedBox.shrink();
            final required = frame.indicator==ChartIndicator.macd ? frame.macdSlow+frame.macdSignal-2 : AdvancedChart.firstCompleteIndex(frame.indicator, period: frame.indicatorPeriod);
            final missing = math.max(0, required - frame.historicalStart);
            final period = _period;
            final requestedStart = frame.isIntraday
                ? AdvancedChart.intradayVisibleStart(frame.historical)
                : AdvancedChart.dailyVisibleStart(frame.historical.length, period?.dailyHistoricalLookback ?? 1000000);
            final limited = period != null && !period.isIntraday && period != FundChartPeriod.all &&
                frame.length < period.dailyHistoricalLookback;
            final message = frame.indicator != ChartIndicator.none && frame.historical.length <= required
                ? 'Not enough candles for the complete indicator.'
                : frame.historicalStart > requestedStart
                    ? 'Fit indicator: earlier candles are hidden.'
                    : frame.indicator != ChartIndicator.none && missing > 0
                        ? 'Indicator warm-up: $missing earlier candle(s) unavailable.'
                        : limited ? 'Only ${frame.length} chartable daily observations available.' : '';
            return message.isEmpty ? const SizedBox.shrink() : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(message, style: context.appTextStyles.financialCaption),
            );
          }),
        if(_comparisons.isNotEmpty && !PrivacyModeScope.of(context))
          ValueListenableBuilder<_ChartPaintFrame?>(valueListenable:_paint,builder:(context,frame,_) {
            if(frame==null || frame.private || frame.length==0)return const SizedBox.shrink();
            final viewport=ChartViewport.forSeries(length:frame.length,zoom:frame.zoom,followLive:frame.followLive,pan:frame.pan);
            final primary=[for(var i=viewport.start;i<viewport.end;i++)frame.at(i)];
            final series=_comparisonSeries(frame.isIntraday);
            final values=ChartComparison.normalize(primary,series,intraday:frame.isIntraday);
            return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('Comparison · recorded history · % from common observation',style:context.appTextStyles.financialCaption),
              Wrap(spacing:8,children:[for(var i=0;i<values.length;i++) Text(i==0?'Primary': '${_comparisons[i-1].symbol} ${_comparisons[i-1].exchange.code}',style:TextStyle(color:_comparisonColors[i]))]),
              if(values.first.every((v)=>v==null)) const Text('No shared observation in visible range.') else
                SizedBox(height:150,width:double.infinity,child:LayoutBuilder(builder:(context,constraints)=>GestureDetector(onTapUp:(d)=>_inspect(d.localPosition.dx,math.max(1.0,constraints.maxWidth-52)),onLongPressStart:(d)=>_inspect(d.localPosition.dx,math.max(1.0,constraints.maxWidth-52)),onLongPressMoveUpdate:(d)=>_inspect(d.localPosition.dx,math.max(1.0,constraints.maxWidth-52)),child:CustomPaint(painter:_ComparisonPainter(values,frame.axis,frame.inspectedIndex==null?null:frame.inspectedIndex!-viewport.start),child:const SizedBox.expand())))),
            ]);
          }),
        Text(ObservedChartHistory.instance.recordingFailed
          ? 'History recording interrupted; observed data may have gaps.'
          : 'Simulated fixture + recorded ticks. Unobserved intervals are omitted; daily observations may be partial.',
          style: context.appTextStyles.financialCaption),
        Divider(height: 12, color: context.appColors.divider),
        BlocSelector<FundChartBloc, FundChartState, FundChartPeriod>(
          selector: (state) => state.period,
          builder: (context, period) => Row(children: [
            for (final value in FundChartPeriod.values) Expanded(
              child: Semantics(button: true, selected: period == value,
                child: InkWell(
                  onTap: () => context.read<FundChartBloc>().add(FundChartPeriodChanged(value)),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(height: 36, alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: period == value ? context.appColors.selectionContainer : null,
                      borderRadius: BorderRadius.circular(6)),
                    child: Text(_periodLabel(value), maxLines: 1,
                      style: context.appTextStyles.financialCaption.copyWith(
                        fontSize: 11, fontWeight: FontWeight.w600,
                        color: period == value ? context.appColors.primary : context.appColors.textSecondary)),
                  ),
                ),
              ),
            ),
          ]),
        ),
        Divider(height: 12, color: context.appColors.divider),
        Row(children: [
          Expanded(child: Text('Simulated market data', style: context.appTextStyles.financialCaption,
            maxLines: 1, overflow: TextOverflow.ellipsis)),
          _tool(Icons.remove, 'Zoom out', () => _zoomBy(1/1.25)),
          const SizedBox(width: 4),
          _tool(Icons.add, 'Zoom in', () => _zoomBy(1.25)),
          const SizedBox(width: 4),
          _tool(Icons.info_outline, 'Data information', () => showDialog<void>(context: context,
            builder: (dialogContext) => AlertDialog(title: const Text('Chart data'),
              content: const Text('Fictional OHLCV history, plus recorded observed live ticks. Earlier sessions and 33 initial daily observations are reserved for indicator warm-up. All shows chartable history, not the hidden seed bars. The 1D chart shows the latest IST session. Derivative ranges are limited by fictional listing and expiry dates. Volume includes simulated historical quantities and observed live trades.'),
              actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Close'))]))),
        ]),
        const SizedBox(height: 8),
        if(widget.expanded && (widget.onBuy != null || widget.onSell != null)) Row(children:[
          if(widget.onBuy != null) Expanded(child:AppButton(label:'Buy',onPressed:(){Navigator.of(context).pop();widget.onBuy!();})),
          if(widget.onSell != null) Expanded(child:AppButton(label:'Sell',onPressed:(){Navigator.of(context).pop();widget.onSell!();})),
        ]),
      ],
    );
  }

  double _chartWidth = 1;
  void _inspect(double x, double width) {
    if (!_crosshair) return;
    final frame = _paint.value;
    if (frame == null || frame.length == 0 || width <= 0) return;
    final viewport = ChartViewport.forSeries(length: frame.length, zoom: frame.zoom,
      followLive: frame.followLive, pan: frame.pan);
    _inspectedIndex = viewport.indexAt(x, width);
    _inspectedTime=frame.at(_inspectedIndex!).startedAt;
    _publish(context.read<FundChartBloc>().state);
  }
}

