part of 'fund_live_chart.dart';

const _comparisonColors = <Color>[Color(0xFF29A8D1), Color(0xFFE0A23D), Color(0xFF9178DB), Color(0xFF18A979)];

class _ComparisonPicker extends StatefulWidget {
  const _ComparisonPicker({required this.funds, required this.primaryId,
    required this.primaryExchange, required this.initial});
  final List<FundDto> funds;
  final String? primaryId;
  final TradeExchange primaryExchange;
  final List<({String id, TradeExchange exchange})> initial;
  @override
  State<_ComparisonPicker> createState() => _ComparisonPickerState();
}

class _ComparisonPickerState extends State<_ComparisonPicker> {
  late final Set<({String id, TradeExchange exchange})> _selected=widget.initial.toSet();
  String _query='';
  @override
  Widget build(BuildContext context) {
    final listings = [
      for (final fund in widget.funds.where((f) =>
          '${f.symbol} ${f.companyName}'.toLowerCase().contains(_query)))
        for (final exchange in fund.availableExchanges)
          if (fund.id != widget.primaryId || exchange != widget.primaryExchange)
            (fund: fund, exchange: exchange),
    ];
    return AlertDialog(
      title: const Text('Compare up to 3 listings'),
      scrollable: false,
      content: SizedBox(
        width: 420,
        height: math.min(360.0, MediaQuery.sizeOf(context).height * .42),
        child: Column(children: [
          TextField(
            decoration: const InputDecoration(hintText: 'Search instrument'),
            onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
          ),
          Expanded(child: ListView.builder(
            itemCount: listings.length,
            itemBuilder: (context, index) {
              final listing = listings[index];
              final key = (id: listing.fund.id, exchange: listing.exchange);
              return CheckboxListTile(
                key: ValueKey(key),
                title: Text('${listing.fund.symbol} · ${listing.exchange.code}'),
                value: _selected.contains(key),
                onChanged: !_selected.contains(key) && _selected.length >= 3
                    ? null
                    : (value) => setState(() {
                        if (value == true) { _selected.add(key); }
                        else { _selected.remove(key); }
                      }),
              );
            },
          )),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, _selected.toList()), child: const Text('Apply')),
      ],
    );
  }
}
