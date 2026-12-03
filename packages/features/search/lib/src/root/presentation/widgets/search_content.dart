import 'package:navigation_contract/navigation_contract.dart';
import 'dart:async';
import 'dart:convert';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import '../../../fund_search/domain/entities/searchable_fund.dart';
import '../../../fund_search/presentation/bloc/search_bloc.dart';
import '../../../fund_search/presentation/bloc/search_event.dart';
import '../../../fund_search/presentation/bloc/search_state.dart';
import '../../../fund_search/presentation/widgets/fund_category_filter.dart';
import '../../../fund_search/presentation/widgets/search_fund_tile.dart';
import 'search_skeleton.dart';

class SearchContent extends StatefulWidget {
  const SearchContent({required this.request, required this.navigator, super.key});
  final SearchRequest request;
  final AppNavigator navigator;
  @override State<SearchContent> createState() => _SearchContentState();
}

class _SearchContentState extends State<SearchContent> {
  final _controller = TextEditingController();
  final _storage = GetIt.instance<KeyValueStorage>();
  final _api = GetIt.instance<WatchlistLocalApi>();
  static const _historyKey = 'search.recent.v1';
  Timer? _debounce;
  Future<void> _historyWrites = Future<void>.value();
  List<String> _recent = [];
  List<WatchlistDto> _lists = [];
  StreamSubscription<void>? _changes;
  final _chosen = <String>{};
  String? _target;
  TradeExchange? _exchange;
  String? _sector;
  DateTime? _expiry;
  double? _strike;
  bool _saving = false;
  bool get _bulk => widget.request.mode == SearchMode.selectInstruments && widget.request.watchlists.isNotEmpty;
  SearchBloc get _bloc => context.read<SearchBloc>();
  @override void initState() {
    super.initState();
    _lists = widget.request.watchlists;
    if (_bulk) _target = widget.request.watchlists.any((w) => w.id == widget.request.watchlistId) ? widget.request.watchlistId : widget.request.watchlists.first.id;
    _restore();
    if (!_bulk) { _refresh(); _changes = _api.watchlistChanges.listen((_) => _refresh()); }
  }
  Future<void> _restore() async {
    try { final raw = await _storage.getString(_historyKey); if (raw != null && mounted) setState(() => _recent = (jsonDecode(raw) as List).whereType<String>().take(8).toList()); } catch (_) { /* Invalid history uses defaults. */ }
  }
  Future<void> _refresh() async {
    try { final lists = await _api.getWatchlists(); if (mounted) setState(() => _lists = lists); } catch (_) { /* Bookmark retries read the API again. */ }
  }
  void _remember(String value) {
    final q = value.trim(); if (q.isEmpty) return;
    setState(() => _recent = [q, ..._recent.where((v) => v.toLowerCase() != q.toLowerCase())].take(8).toList());
    _persistHistory();
  }
  void _persistHistory() {
    final encoded = jsonEncode(_recent);
    _historyWrites = _historyWrites.then((_) => _storage.setString(_historyKey, encoded)).catchError((Object _) { });
  }
  void _query(String value, {bool immediate = false}) {
    _debounce?.cancel();
    if (immediate) { _bloc.add(SearchQueryChanged(query: value)); return; }
    _debounce = Timer(const Duration(milliseconds: 180), () { if (mounted) _bloc.add(SearchQueryChanged(query: value)); });
    setState(() {});
  }
  void _select(SearchableFund f) {
    _remember(_controller.text.trim().isEmpty ? f.symbol : _controller.text);
    widget.navigator.pop(SearchInstrumentResult(fundId: f.id, exchange: f.exchange));
  }
  void _message(String value) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value))); }
  Future<void> _bookmark(SearchableFund f) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final lists = await _api.getWatchlists(); if (!mounted) return;
      final id = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(title: const Text('Select watchlist'), children: [for (final w in lists) SimpleDialogOption(onPressed: w.fundIds.contains(f.id) ? null : () => Navigator.pop(ctx, w.id), child: Text(w.fundIds.contains(f.id) ? '${w.name} (added)' : w.name))]));
      if (id == null || !mounted) return;
      final latest = await _api.getWatchlists();
      if (!latest.any((w) => w.id == id)) throw StateError('Watchlist no longer exists');
      await _api.saveWatchlists([for (final w in latest) if (w.id == id) WatchlistDto(id: w.id, name: w.name, fundIds: {...w.fundIds, f.id}.toList(), createdAt: w.createdAt, updatedAt: DateTime.now()) else w]);
      await _refresh(); if (mounted) { _remember(_controller.text.trim().isEmpty ? f.symbol : _controller.text); _message('Added to watchlist'); }
    } catch (_) { _message('Unable to add instrument. Please retry.'); } finally { if (mounted) setState(() => _saving = false); }
  }
  Future<void> _filters(SearchState state) async {
    final funds = state.allFunds;
    final sectors = funds.map((f) => f.sector).toSet().toList()..sort();
    final expiries = funds.map((f) => f.expiryDate).whereType<DateTime>().toSet().toList()..sort();
    final strikes = funds.map((f) => f.strikePrice).whereType<double>().toSet().toList()..sort();
    var exchange = _exchange; var sector = _sector; var expiry = _expiry; var strike = _strike;
    final apply = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (ctx) => StatefulBuilder(builder: (context, update) => SafeArea(child: SingleChildScrollView(padding: AppSpacing.screenPadding, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppSectionHeader(title: 'Search filters', trailing: IconButton(icon: const Icon(Icons.close, size: 20), onPressed: () => Navigator.pop(ctx))),
      const SizedBox(height: AppSpacing.md),
      _dropdown<TradeExchange>('Exchange', exchange, TradeExchange.values, (v) => v.code, (v) => update(() => exchange = v)),
      _dropdown<String>('Sector', sector, sectors, (v) => v, (v) => update(() => sector = v)),
      _dropdown<DateTime>('Expiry', expiry, expiries, (v) => _date(v), (v) => update(() => expiry = v)),
      _dropdown<double>('Strike price', strike, strikes, (v) => v.toStringAsFixed(2), (v) => update(() => strike = v)),
      const SizedBox(height: AppSpacing.md),
      TextButton(onPressed: () => update(() { exchange = null; sector = null; expiry = null; strike = null; }), child: const Text('Reset filters')),
      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply filters')),
    ])))));
    if (apply == true && mounted) setState(() { _exchange = exchange; _sector = sector; _expiry = expiry; _strike = strike; });
  }
  static String _date(DateTime date) => date.toIso8601String().split('T').first;
  Widget _dropdown<T>(String label, T? value, List<T> options, String Function(T) display, ValueChanged<T?> change) => Padding(padding: const EdgeInsets.only(bottom: AppSpacing.md), child: DropdownButtonFormField<T>(isExpanded: true, value: value, decoration: InputDecoration(labelText: label), items: [const DropdownMenuItem(value: null, child: Text('All')), for (final option in options) DropdownMenuItem(value: option, child: Text(display(option)))], onChanged: change));
  bool get _hasFilters => _exchange != null || _sector != null || _expiry != null || _strike != null;
  @override void dispose() { _debounce?.cancel(); _changes?.cancel(); _controller.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Padding(padding: AppSpacing.screenPadding, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    AppSectionHeader(title: _bulk ? 'Add instruments' : 'Search', level: AppSectionHeaderLevel.page, trailing: IconButton(tooltip: 'Close', iconSize: 20, color: context.appColors.textSecondary, onPressed: () => widget.navigator.pop(), icon: const Icon(Icons.close))),
    const SizedBox(height: AppSpacing.md),
    TextField(controller: _controller, autofocus: true, textInputAction: TextInputAction.search, decoration: InputDecoration(hintText: 'Search symbol or company', prefixIcon: const Icon(Icons.search, size: 20), suffixIcon: _controller.text.isEmpty ? null : IconButton(tooltip: 'Clear search', onPressed: () { _controller.clear(); _query('', immediate: true); setState(() {}); }, icon: const Icon(Icons.close, size: 18))), onChanged: _query, onSubmitted: (value) { _query(value, immediate: true); _remember(value); }),
    const SizedBox(height: AppSpacing.md),
    if (_bulk) DropdownButton<String>(isExpanded: true, value: _target, items: [for (final w in _lists) DropdownMenuItem(value: w.id, child: Text(w.name))], onChanged: (v) => setState(() { _target = v; _chosen.clear(); })),
    Expanded(child: BlocBuilder<SearchBloc, SearchState>(builder: (context, state) {
      if (state.status == SearchStatus.initial || state.status == SearchStatus.loading) return const SearchSkeleton();
      if (state.status == SearchStatus.error) return AppErrorState(title: 'Unable to load instruments', description: 'Please retry the local market request.', onRetry: () => _bloc.add(const SearchRetryRequested()));
      final items = state.visibleFunds.where((f) => (_exchange == null || f.exchange == _exchange) && (_sector == null || f.sector == _sector) && (_expiry == null || f.expiryDate == _expiry) && (_strike == null || f.strikePrice == _strike)).toList();
      final existing = _bulk ? _lists.firstWhere((w) => w.id == _target).fundIds : const <String>[];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Expanded(child: FundCategoryFilter()), IconButton(tooltip: 'Search filters', onPressed: () => _filters(state), icon: Icon(Icons.tune, color: _hasFilters ? context.appColors.positiveStrong : null))]),
        if (_hasFilters) TextButton(onPressed: () => setState(() { _exchange = null; _sector = null; _expiry = null; _strike = null; }), child: const Text('Clear advanced filters')),
        if (state.query.trim().isEmpty && _recent.isNotEmpty) ...[
          Row(children: [const Expanded(child: AppSectionHeader(title: 'Recent searches')), TextButton(onPressed: () { setState(() => _recent = []); _persistHistory(); }, child: const Text('Clear'))]),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [for (final q in _recent) Padding(padding: const EdgeInsets.only(right: AppSpacing.sm), child: AppChip(label: q, selected: false, onSelected: (_) { _controller.text = q; _query(q, immediate: true); setState(() {}); }))])),
        ],
        const SizedBox(height: AppSpacing.md),
        Text(state.query.trim().isEmpty ? 'POPULAR & ALL INSTRUMENTS • ${items.length}' : 'RESULTS • ${items.length}', style: context.appTextStyles.sectionTitle),
        if (state.query.trim().isNotEmpty && !state.isSearchActive) const Text('Enter at least 3 characters to search'),
        const SizedBox(height: AppSpacing.sm),
        Expanded(child: items.isEmpty ? const AppEmptyState(title: 'No instruments found', description: 'Try another symbol or change filters.', icon: Icons.search_off) : ListView.separated(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, itemCount: items.length, separatorBuilder: (_, _) => const AppDivider(), itemBuilder: (context, i) {
          final f = items[i]; final added = _bulk ? existing.contains(f.id) : _lists.any((w) => w.fundIds.contains(f.id));
          return Row(children: [Expanded(child: SearchFundTile(fund: f, onTap: _bulk ? (added ? null : () => setState(() { if (!_chosen.add(f.id)) _chosen.remove(f.id); })) : () => _select(f))), if (_bulk) Checkbox(value: added || _chosen.contains(f.id), onChanged: added ? null : (v) => setState(() { if (v == true) { _chosen.add(f.id); } else { _chosen.remove(f.id); } })) else ...[IconButton(tooltip: 'Trade', icon: const Icon(Icons.swap_vert, size: 20), onPressed: () => widget.navigator.openOrders(fundId: f.id, exchange: f.exchange)), IconButton(tooltip: added ? 'Manage bookmark' : 'Add to watchlist', onPressed: _saving ? null : () => _bookmark(f), icon: Icon(added ? Icons.bookmark : Icons.bookmark_add_outlined, size: 20))]]);
        })),
      ]);
    })),
    if (_bulk) SizedBox(width: double.infinity, child: FilledButton(onPressed: _chosen.isEmpty ? null : () { _remember(_controller.text); widget.navigator.pop(SearchSelectionResult(watchlistId: _target!, fundIds: _chosen.toList())); }, child: Text('Add ${_chosen.length} instruments'))),
  ]))));
}
