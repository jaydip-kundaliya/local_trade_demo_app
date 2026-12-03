import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/entities/fund_details.dart';
import '../../domain/repositories/fund_repository.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'fund_format.dart';

/// Derivatives for the same underlying, on the selected exchange where listed.
List<FundDto> relatedContracts(FundDetails fund, List<FundDto> catalogue, DateTime now) {
  final underlying = (fund.underlyingSymbol ?? fund.symbol).toUpperCase();
  final result = catalogue.where((item) =>
    (item.instrumentType == 'FUTURE' || item.instrumentType == 'OPTION') &&
    item.underlyingSymbol?.toUpperCase() == underlying &&
    !DemoMarketRules.contractExpired(item.expiryDate, now) &&
    item.availableExchanges.isNotEmpty).map((item) {
      final exchange = item.availableExchanges.contains(fund.exchange) ? fund.exchange : item.availableExchanges.first;
      return item.forExchange(exchange);
    }).toList();
  result.sort((a,b) {
    final type = (a.instrumentType == 'FUTURE' ? 0 : 1).compareTo(b.instrumentType == 'FUTURE' ? 0 : 1);
    if (type != 0) return type;
    final expiry = (a.expiryDate ?? DateTime(9999)).compareTo(b.expiryDate ?? DateTime(9999));
    if (expiry != 0) return expiry;
    final strike = (a.strikePrice ?? 0).compareTo(b.strikePrice ?? 0);
    return strike != 0 ? strike : a.symbol.compareTo(b.symbol);
  });
  return List.unmodifiable(result);
}

String _key(FundDto fund) => MarketInstrumentKey(fundId: fund.id, exchange: TradeExchange.parse(fund.exchange)).value;

class _RelatedQuotesCubit extends Cubit<Map<String, LivePriceTick>> {
  _RelatedQuotesCubit(this.manager, List<FundDto> contracts) : super({
    for(final contract in contracts) if(manager.latestFor(_key(contract)) != null) _key(contract): manager.latestFor(_key(contract))!,
  }) {
    _lease = manager.acquire(instruments: contracts.map((f)=>LiveInstrumentSeed.fromPrices(
      marketKey: _key(f), fundId: f.id, exchange: TradeExchange.parse(f.exchange),
      assetType: f.instrumentType == 'FUTURE' ? LiveMarketAssetType.future : LiveMarketAssetType.option,
      symbol: f.symbol, ltp: f.ltp, previousClose: f.previousClose, tickSize: f.tickSize,
    )));
    _sub = _lease.stream.listen((batch) {
      if (!isClosed) emit(LivePriceTick.merge(state, batch.updates));
    }, onError: (Object _) {});
  }
  final LivePriceStreamManager manager;
  late final LivePriceLease _lease;
  late final StreamSubscription<LivePriceBatch> _sub;
  @override Future<void> close() async { await _sub.cancel(); await _lease.dispose(); return super.close(); }
}

class RelatedContractList extends StatelessWidget {
  const RelatedContractList({required this.contracts, required this.onOpenFund, this.scrollable = false, super.key});
  final List<FundDto> contracts;
  final void Function(String, TradeExchange) onOpenFund;
  final bool scrollable;
  @override Widget build(BuildContext context) {
    if (contracts.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('No active contracts available')));
    return BlocProvider(create: (_) => _RelatedQuotesCubit(GetIt.instance<LivePriceStreamManager>(), contracts),
      child: scrollable ? ListView.separated(itemCount: contracts.length, separatorBuilder: (_, _) => const AppDivider(), itemBuilder: (_, i) => _tile(contracts[i]))
        : Column(children: [for(final contract in contracts) _tile(contract)]));
  }
  Widget _tile(FundDto f) => ListTile(contentPadding: EdgeInsets.zero,
    title: Text(f.symbol),
    subtitle: Text('${f.exchange} · ${FundFormat.date(f.expiryDate)}${f.strikePrice == null ? '' : ' · ${FundFormat.money(f.strikePrice)} ${f.optionType ?? ''}'}'),
    trailing: BlocSelector<_RelatedQuotesCubit, Map<String,LivePriceTick>, LivePriceTick?>(
      selector: (state)=>state[_key(f)],
      builder: (context,tick)=>Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.end,children:[
        SensitiveValueText(FundFormat.money(tick?.ltp ?? f.ltp),type:SensitiveValueType.currency,isMasked:false),
        SensitiveValueText(FundFormat.percent(tick?.changePercent ?? f.changePercent),type:SensitiveValueType.percentage,isMasked:false),
      ])),
    onTap: ()=>onOpenFund(f.id, TradeExchange.parse(f.exchange)));
}

/// The root router supplies the instrument identity and navigation contract.
class RelatedInstrumentsScreen extends StatefulWidget {
  const RelatedInstrumentsScreen({required this.fundId, required this.exchange, required this.navigator, super.key});
  final String fundId;
  final TradeExchange exchange;
  final AppNavigator navigator;
  @override State<RelatedInstrumentsScreen> createState()=>_RelatedInstrumentsScreenState();
}
class _RelatedInstrumentsScreenState extends State<RelatedInstrumentsScreen> {
  late Future<(String, List<FundDto>)> _data = _load();
  Future<(String, List<FundDto>)> _load() async {
    final fund = await GetIt.instance<FundRepository>().getFundById(widget.fundId, exchange:widget.exchange);
    final catalogue = await GetIt.instance<TradingLocalApi>().getFunds();
    return (fund.underlyingSymbol ?? fund.symbol, relatedContracts(fund,catalogue,DateTime.now()));
  }
  @override Widget build(BuildContext context)=>FutureBuilder<(String,List<FundDto>)>(future:_data,builder:(context,snapshot){
    if (snapshot.hasData) return RelatedInstrumentsPage(underlying:snapshot.data!.$1,contracts:snapshot.data!.$2,onOpenFund:(id,ex)=>widget.navigator.openFund(fundId:id,exchange:ex,fullScreen:true),onClose:()=>widget.navigator.pop());
    return Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(children:[
      AppSectionHeader(title:'Related instruments',level:AppSectionHeaderLevel.page,trailing:IconButton(onPressed:()=>widget.navigator.pop(),icon:const Icon(Icons.close,size:20))),
      Expanded(child:Center(child:snapshot.hasError ? TextButton(onPressed:()=>setState(()=>_data=_load()),child:const Text('Retry loading contracts')) : const CircularProgressIndicator())),
    ]))));
  });
}

class RelatedInstrumentsPage extends StatelessWidget {
  const RelatedInstrumentsPage({required this.underlying, required this.contracts, required this.onOpenFund, required this.onClose, super.key});
  final VoidCallback onClose;
  final String underlying;
  final List<FundDto> contracts;
  final void Function(String, TradeExchange) onOpenFund;
  @override Widget build(BuildContext context) => DefaultTabController(length:2, child: Scaffold(body:SafeArea(child:Padding(padding:AppSpacing.screenPadding,child:Column(children:[
    AppSectionHeader(title:'Related instruments',subtitle:underlying,level:AppSectionHeaderLevel.page,trailing:IconButton(tooltip:'Close',onPressed:onClose,icon:const Icon(Icons.close,size:20))),
    const TabBar(tabs:[Tab(text:'Futures'),Tab(text:'Options')]),
    Expanded(child:TabBarView(children:[
      RelatedContractList(contracts:contracts.where((f)=>f.instrumentType=='FUTURE').toList(),onOpenFund:onOpenFund,scrollable:true),
      RelatedContractList(contracts:contracts.where((f)=>f.instrumentType=='OPTION').toList(),onOpenFund:onOpenFund,scrollable:true),
    ])),
  ])))));
}
