import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get_it/get_it.dart';
import '../../data/repositories/demo_fundamentals.dart';
import '../../domain/entities/fund_details.dart';
import '../../domain/entities/fund_history_metrics.dart';
import '../../domain/entities/price_candle.dart';
import '../bloc/fund_chart/fund_chart_bloc.dart';
import '../bloc/fund_chart/fund_chart_state.dart';
import '../bloc/fund_details_bloc.dart';
import '../bloc/fund_details_state.dart';

String _number(num? v, {String suffix = '', String prefix = ''}) => v == null || !v.isFinite ? 'N/A' : '$prefix${v.toStringAsFixed(2)}$suffix';
String _money(num? v) => _number(v, prefix: '₹');
String _crore(num? v) => _number(v, prefix: '₹', suffix: ' Cr');
Widget _row(BuildContext context, String label, String value, {Color? color}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
  child: Row(children: [Expanded(child: Text(label, style: context.appTextStyles.bodySecondary)), const SizedBox(width: AppSpacing.sm), Flexible(child: Text(value, textAlign: TextAlign.end, style: context.textTheme.bodyMedium?.copyWith(color: color)))]),
);
Widget _card(String title, List<Widget> children, {String? subtitle}) => AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [AppSectionHeader(title: title, subtitle: subtitle), const SizedBox(height: AppSpacing.md), ...children]));
Widget _gap() => const SizedBox(height: AppSpacing.lg);

class FundRangeAndPerformance extends StatelessWidget {
  const FundRangeAndPerformance({required this.fund, super.key});
  final FundDetails fund;
  @override Widget build(BuildContext context) => BlocBuilder<FundDetailsBloc, FundDetailsState>(
    buildWhen: (a,b) => a.marketSnapshot != b.marketSnapshot || a.liveTick != b.liveTick,
    builder: (context, details) => BlocBuilder<FundChartBloc, FundChartState>(
      buildWhen: (a,b) => a.dailyActive != b.dailyActive || a.dailyHistorical != b.dailyHistorical || a.status != b.status,
      builder: (context, chart) {
        final market = details.marketSnapshot;
        final price = market?.ltp ?? details.liveTick?.ltp ?? fund.ltp;
        final now = DateTime.now();
        final candles = FundHistoryMetrics.ordered([...chart.dailyHistorical, if(chart.dailyActive != null) chart.dailyActive!], now);
        final latest = candles.lastOrNull;
        final date = ChartMarketClock.sessionDate(now);
        final cutoff = date.subtract(const Duration(days: 364));
        final range = FundHistoryMetrics.range(candles, cutoff);
        final full = candles.isNotEmpty && !ChartMarketClock.sessionDate(candles.first.startedAt).isAfter(cutoff);
        final band = fund.instrumentType == FundInstrumentType.equity ? FundHistoryMetrics.indicativeBand(fund.previousClose, fund.tickSize) : null;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _card('Price range', [
            _RangeBar(label: 'Day range', low: market?.low ?? fund.low, high: market?.high ?? fund.high, price: price),
            if (range != null) _RangeBar(label: '52-week range${full ? '' : ' (partial coverage)'}', low: range.$1, high: range.$2, price: price) else const Text('52-week range unavailable'),
            if(band != null) ...[_row(context,'Simulated lower circuit',_money(band.$1)),_row(context,'Simulated upper circuit',_money(band.$2)),const Text('Simulated ±10% equity band, enforced using the fixed catalogue reference close; not an official exchange circuit.')],
          ], subtitle:'Simulated prices'), _gap(),
          _card('Historical performance', [
            if(latest == null) Text(chart.status == FundChartStatus.loading ? 'Loading history…' : 'History unavailable') else ...[
              Text('Price return · through ${ChartMarketClock.sessionDate(latest.startedAt).toIso8601String().substring(0,10)}'),
              for(final (label, anchor) in [('1W',ChartMarketClock.sessionDate(latest.startedAt).subtract(const Duration(days:7))), for(final (label,months) in [('1M',1),('3M',3),('6M',6),('1Y',12),('2Y',24)]) (label,FundHistoryMetrics.monthsBefore(ChartMarketClock.sessionDate(latest.startedAt),months))])
                _ReturnRow(label:label,value:FundHistoryMetrics.priceReturn(candles,anchor,latest.close)),
            ], const Text('Bundled and observed simulation candles; excludes dividends.'),
          ]),
        ]);
      },
    ),
  );
}
class _ReturnRow extends StatelessWidget {
  const _ReturnRow({required this.label,required this.value});
  final String label; final double? value;
  @override Widget build(BuildContext context) => _row(context,label,_number(value,prefix: (value ?? 0)>0?'+':'',suffix:'%'),color:value == null || value == 0 ? null : value! > 0 ? context.appColors.buy : context.appColors.sell);
}
class _RangeBar extends StatelessWidget {
  const _RangeBar({required this.label,required this.low,required this.high,required this.price});
  final String label; final double low,high,price;
  @override Widget build(BuildContext context) => Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(label), _row(context,_money(low),_money(high)),
    if(high > low) LayoutBuilder(builder:(context,c)=>SizedBox(height:14,child:Stack(alignment:Alignment.centerLeft,children:[
      Container(height:4,color:context.appColors.textTertiary),
      Positioned(left:((price-low)/(high-low)).clamp(0.0,1.0).toDouble()*(c.maxWidth-8).clamp(0.0,double.infinity).toDouble(),child:Container(width:8,height:14,color:context.appColors.textPrimary)),
    ]))),
    Text('LTP ${_money(price)}${price < low || price > high ? ' (outside range)' : ''}',style:context.appTextStyles.bodySecondary),_gap(),
  ]);
}

class FundFundamentals extends StatelessWidget {
  const FundFundamentals({required this.fund,super.key});
  final FundDetails fund;
  @override Widget build(BuildContext context) {
    final d = DemoFundamentals.catalog[fund.id];
    if(d == null) return _card('Fundamentals',[const Text('Equity disclosures unavailable for this instrument.')]);
    return BlocSelector<FundDetailsBloc,FundDetailsState,double>(selector:(s)=>s.marketSnapshot?.ltp ?? s.liveTick?.ltp ?? fund.ltp,builder:(context,price){
      final metrics = [('Market cap',_crore(price*d.shares)),('P/E',_number(DemoFundamentals.ratio(price,d.eps),suffix:'×')),('P/B',_number(DemoFundamentals.ratio(price,d.bookValue),suffix:'×')),('TTM EPS',_money(d.eps)),('ROE',_number(d.roe,suffix:'%')),('ROCE',_number(d.roce,suffix:'%')),('Dividend yield',_number(DemoFundamentals.ratio(d.dividendPerShare*100,price),suffix:'%')),('Debt / equity',_number(d.debtEquity,suffix:'×'))];
      return _card('Fundamentals',[
        for(var i=0;i<metrics.length;i+=2) Padding(padding:const EdgeInsets.only(bottom:AppSpacing.md),child:Row(children:[for(final m in metrics.skip(i).take(2)) Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(m.$1,style:context.appTextStyles.bodySecondary),Text(m.$2,style:context.textTheme.titleMedium)]))])),
        if(d.sector=='Banking')const Text('ROCE and debt/equity not comparable for banks.'),
        const Text('ROCE = EBIT / average equity plus debt. Price ratios update from the shared quote.'),
      ],subtitle:'Fictional fixture v1 · TTM ended ${DemoFundamentals.asOf}');
    });
  }
}

class FundDisclosures extends StatefulWidget {
  const FundDisclosures({required this.fund,required this.onOpenFund,super.key});
  final FundDetails fund;
  final void Function(String,TradeExchange) onOpenFund;
  @override State<FundDisclosures> createState()=>_FundDisclosuresState();
}
class _FundDisclosuresState extends State<FundDisclosures> {
  late final Future<List<FundDto>> _catalog = GetIt.instance<TradingLocalApi>().getFunds();
  int _statement=0;
  bool _expandedResults=false;
  bool _newsExpanded=false;
  @override Widget build(BuildContext context) {
    final d=DemoFundamentals.catalog[widget.fund.id];
    if(d==null)return const SizedBox.shrink();
    final rows = switch(_statement){
      0 => [('Revenue',d.ttmRevenue),('Operating costs',d.ttmRevenue-d.ttmEbit),('EBIT',d.ttmEbit),('Interest and tax',d.ttmEbit-d.ttmProfit),('Net profit',d.ttmProfit)],
      1 => [('Cash',d.closingCash),('Other assets',d.assets-d.closingCash),('Total assets',d.assets),('Equity',d.equity),('Debt',d.debt),('Other liabilities',d.currentLiabilities),('Equity + liabilities',d.equity+d.debt+d.currentLiabilities)],
      _ => [('Opening cash',d.openingCash),('Operating cash flow',d.operatingCash),('Investing cash flow',d.investingCash),('Financing cash flow',d.financingCash),('Closing cash',d.closingCash)],
    };
    const owners=[('Promoter',45.0),('FII',22.0),('DII',18.0),('Public',14.0),('Other',1.0)];
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      _card('Quarterly results',[
        for(final i in [6,7]) ...[
          _row(context,'${DemoFundamentals.periods[i]} revenue',_crore(d.revenue(i))),
          LinearProgressIndicator(value:d.revenue(i)/d.revenue(7),color:context.appColors.textSecondary),
          _row(context,'Net profit',_crore(d.profit(i))),
          LinearProgressIndicator(value:d.profit(i)/d.revenue(7),color:context.appColors.buy),
        ],
        TextButton(onPressed:()=>setState(()=>_expandedResults=!_expandedResults),child:Text(_expandedResults?'Hide quarterly table':'View quarterly table')),
        if(_expandedResults) SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(columns:const [DataColumn(label:Text('Quarter')),DataColumn(label:Text('Revenue Cr')),DataColumn(label:Text('EBIT Cr')),DataColumn(label:Text('Profit Cr')),DataColumn(label:Text('EPS ₹')),DataColumn(label:Text('QoQ revenue')),DataColumn(label:Text('YoY revenue'))],rows:[for(var i=7;i>=0;i--) DataRow(cells:[DataCell(Text(DemoFundamentals.periods[i])),DataCell(Text(_number(d.revenue(i)))),DataCell(Text(_number(d.ebit(i)))),DataCell(Text(_number(d.profit(i)))),DataCell(Text(_number(d.profit(i)/d.shares))),DataCell(Text(i>0?_number((d.revenue(i)/d.revenue(i-1)-1)*100,suffix:'%'):'N/A')),DataCell(Text(i>=4?_number((d.revenue(i)/d.revenue(i-4)-1)*100,suffix:'%'):'N/A'))])])),
      ],subtitle:'Fictional quarterly figures · ₹ crore except EPS'),_gap(),
      _card('Financial statements',[
        Wrap(spacing:AppSpacing.sm,children:[for(final (i,label) in [(0,'Income'),(1,'Balance sheet'),(2,'Cash flow')]) TextButton(onPressed:()=>setState(()=>_statement=i),child:Text('${_statement==i?'✓ ':''}$label'))]),
        for(final r in rows)_row(context,r.$1,_crore(r.$2)),
      ],subtitle:'Fictional TTM / balance sheet at ${DemoFundamentals.asOf}'),_gap(),
      _card('Shareholding pattern',[
        Row(children:[for(final (i,o) in owners.indexed) Expanded(flex:o.$2.toInt(),child:Container(height:12,color:[context.appColors.buy,context.appColors.sell,context.appColors.textPrimary,context.appColors.textSecondary,context.appColors.textTertiary][i]))]),
        for(final o in owners)_row(context,o.$1,_number(o.$2,suffix:'%')),
      ],subtitle:'Fictional ownership · ${DemoFundamentals.asOf}'),_gap(),
      _card('Corporate actions',[
        _row(context,'Dividend · 30 Sep 2026', '${_money(d.dividendPerShare)} / share'),
        const Text('Completed fictional disclosure; no cash credited.'),
        for(final (kind, date, terms) in [('Split',DateTime.utc(2027,3,15),'2:1'),('Bonus',DateTime.utc(2027,6,15),'1:5'),('Rights',DateTime.utc(2027,9,15),'1:10')]) ...[
          const AppDivider(),
          _row(context,'$kind · ${date.toIso8601String().substring(0,10)}',terms),
          Text(ChartMarketClock.sessionDate(DateTime.now()).isBefore(date) ? 'Upcoming fictional event' : 'Past fictional event · not applied'),
        ],
      ],subtitle:'Informational only · simulation'),_gap(),
      _card('Company news',[
        Text('${widget.fund.symbol} — fictional quarterly scenario published'),
        const Text('30 Sep 2026 · Demo news'),
        TextButton(onPressed:()=>setState(()=>_newsExpanded=!_newsExpanded),child:Text(_newsExpanded?'Hide story':'Read story')),
        if(_newsExpanded)Text('In this simulated scenario, quarterly revenue is ${_crore(d.revenue(7))} and net profit is ${_crore(d.profit(7))}. This is not a real company announcement.'),
      ]),_gap(),
      _card('Peer comparison',[
        FutureBuilder<List<FundDto>>(future:_catalog,builder:(context,snapshot){
          if(snapshot.hasError)return const Text('Peer catalogue unavailable');
          if(!snapshot.hasData)return const LinearProgressIndicator();
          final peers=snapshot.data!.where((p)=>p.id!=widget.fund.id && DemoFundamentals.catalog[p.id]?.sector==d.sector && p.listingFor(widget.fund.exchange)!=null).toList();
          if(peers.isEmpty)return const Text('No same-sector peer in this exchange catalogue.');
          return Column(children:[for(final p in peers) ListTile(contentPadding:EdgeInsets.zero,title:Text(p.symbol),subtitle:Text('TTM EPS ${_money(DemoFundamentals.catalog[p.id]!.eps)} · ROE ${_number(DemoFundamentals.catalog[p.id]!.roe,suffix:'%')}'),trailing:const Icon(Icons.chevron_right),onTap:()=>widget.onOpenFund(p.id,widget.fund.exchange))]);
        }),
      ],subtitle:'Same-sector fictional metrics · ${DemoFundamentals.asOf}'),
    ]);
  }
}
