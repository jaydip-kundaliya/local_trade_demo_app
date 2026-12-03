import 'dart:async';

import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';

import '../../domain/entities/searchable_fund.dart';
import '../../domain/repositories/search_repository.dart';
import 'search_event.dart';
import 'search_state.dart';

@injectable
class SearchBloc extends Bloc<SearchEvent, SearchState> {
  SearchBloc(this._repository, this._livePrices) : super(const SearchState()) {
    on<SearchStarted>(_load);
    on<SearchRetryRequested>(_load);
    on<SearchQueryChanged>(_changeQuery);
    on<SearchCategoryChanged>(_changeCategory);
    on<SearchLivePricesReceived>(_applyLivePrices);
  }

  final SearchRepository _repository;
  final LivePriceStreamManager _livePrices;
  LivePriceLease? _lease;
  StreamSubscription<LivePriceBatch>? _liveSubscription;
  Future<List<SearchableFund>>? _loadFuture;
  bool _closing = false;

  @override
  Future<void> close() async {
    _closing = true;
    try {
      await _liveSubscription?.cancel();
      await _lease?.dispose();
    } catch (error, stack) {
      AppErrorReporter.report('search.dispose', error, stack);
    } finally {
      await super.close();
    }
  }

  Future<void> _load(SearchEvent event, Emitter<SearchState> emit) async {
    if (state.status == SearchStatus.loading) return;
    emit(state.copyWith(status: SearchStatus.loading, clearError: true));
    try {
      final loaded = await (_loadFuture ??= _repository.getFunds());
      if (_closing || emit.isDone) return;
      final livePrices = <String, LivePriceTick>{};
      for (final fund in loaded) {
        final cached = _livePrices.latestFor(fund.marketKey);
        if (cached != null) livePrices[fund.marketKey] = cached;
      }
      final funds = List<SearchableFund>.unmodifiable(loaded);
      final visible = _filter(funds, state.query, state.selectedCategory);
      emit(
        state.copyWith(
          status: SearchStatus.loaded,
          allFunds: funds,
          visibleFunds: visible,
          livePrices: Map<String, LivePriceTick>.unmodifiable(livePrices),
        ),
      );
      _watch(visible);
    } on Object catch (error, stack) {
      AppErrorReporter.report('search.load', error, stack);
      if (_closing || emit.isDone) return;
      _loadFuture = null;
      emit(
        state.copyWith(
          status: SearchStatus.error,
          errorMessage: 'Unable to load instruments. Please retry.',
        ),
      );
    }
  }

  void _changeQuery(SearchQueryChanged event, Emitter<SearchState> emit) {
    if (_closing || state.status != SearchStatus.loaded || event.query == state.query) return;
    final visible = _filter(
      state.allFunds,
      event.query,
      state.selectedCategory,
    );
    emit(state.copyWith(query: event.query, visibleFunds: visible));
    _watch(visible);
  }

  void _changeCategory(SearchCategoryChanged event, Emitter<SearchState> emit) {
    if (state.status != SearchStatus.loaded ||
        event.category == state.selectedCategory) {
      return;
    }
    final visible = _filter(state.allFunds, state.query, event.category);
    emit(
      state.copyWith(selectedCategory: event.category, visibleFunds: visible),
    );
    _watch(visible);
  }

  void _watch(List<SearchableFund> funds) {
    if (_closing) return;
    final seeds = funds.map(
      (fund) => LiveInstrumentSeed.fromPrices(
        marketKey: fund.marketKey,
        fundId: fund.id,
        exchange: fund.exchange,
        assetType: switch (fund.category) {
          SearchCategory.equity => LiveMarketAssetType.equity,
          SearchCategory.future => LiveMarketAssetType.future,
          SearchCategory.options => LiveMarketAssetType.option,
          SearchCategory.all => LiveMarketAssetType.equity,
        },
        symbol: fund.symbol,
        ltp: fund.ltp,
        previousClose: fund.previousClose,
        tickSize: fund.tickSize,
      ),
    );
    final lease = _lease;
    if (lease == null) {
      final acquired = _livePrices.acquire(instruments: seeds);
      _lease = acquired;
      _liveSubscription = acquired.stream.listen(
        (batch) { if (!_closing && !isClosed) add(SearchLivePricesReceived(batch)); },
        onError: (Object error, StackTrace stack) {
          AppErrorReporter.report('search.liveStream', error, stack);
        },
      );
    } else {
      unawaited(lease.update(seeds).catchError((Object error, StackTrace stack) {
        AppErrorReporter.report('search.updateLease', error, stack);
      }));
    }
  }

  void _applyLivePrices(
    SearchLivePricesReceived event,
    Emitter<SearchState> emit,
  ) {
    if (state.status != SearchStatus.loaded) return;
    final next = LivePriceTick.merge(state.livePrices, event.batch.updates);
    if (identical(next, state.livePrices)) return;
    emit(state.copyWith(livePrices: next));
  }

  static bool _fuzzy(SearchableFund fund, String query) {
    if (query.length < 4) return false;
    final tokens = [fund.symbol.toLowerCase(), ...fund.companyName.toLowerCase().split(RegExp(r'\s+'))];
    return tokens.any((token) {
      if ((token.length - query.length).abs() > 1) return false;
      var i = 0, j = 0, edits = 0;
      while (i < token.length && j < query.length) {
        if (token[i] == query[j]) { i++; j++; continue; }
        if (++edits > 1) return false;
        if (token.length >= query.length) i++;
        if (query.length >= token.length) j++;
      }
      return edits + token.length - i + query.length - j <= 1;
    });
  }

  static List<SearchableFund> _filter(
    List<SearchableFund> funds,
    String query,
    SearchCategory category,
  ) {
    final normalized = query.trim().toLowerCase();
    final categoryFunds = funds
        .where(
          (fund) => category == SearchCategory.all || fund.category == category,
        )
        .toList(growable: false);
    if (normalized.isEmpty) {
      final ranked = [...categoryFunds]..sort((a,b) => b.volume.compareTo(a.volume));
      return List<SearchableFund>.unmodifiable(ranked);
    }
    if (normalized.length < 3) {
      if (category == SearchCategory.all) {
        final mixed =
            const [
              SearchCategory.equity,
              SearchCategory.future,
              SearchCategory.options,
            ].expand(
              (value) =>
                  categoryFunds.where((fund) => fund.category == value).take(1),
            );
        return List<SearchableFund>.unmodifiable(mixed);
      }
      return List<SearchableFund>.unmodifiable(categoryFunds.take(3));
    }

    int relevance(SearchableFund fund) {
      final symbol = fund.symbol.toLowerCase();
      final company = fund.companyName.toLowerCase();
      if (symbol == normalized) return 0;
      if (symbol.startsWith(normalized)) return 1;
      if (company.startsWith(normalized)) return 2;
      if (symbol.contains(normalized)) return 3;
      if (company.contains(normalized)) return 4;
      return 5;
    }

    final matches =
        categoryFunds
            .where(
              (fund) =>
                  fund.symbol.toLowerCase().contains(normalized) ||
                  fund.companyName.toLowerCase().contains(normalized) ||
                  _fuzzy(fund, normalized),
            )
            .toList(growable: true)
          ..sort((a, b) {
            final rank = relevance(a).compareTo(relevance(b));
            if (rank != 0) return rank;
            final symbol = a.symbol.compareTo(b.symbol);
            if (symbol != 0) return symbol;
            return a.marketKey.compareTo(b.marketKey);
          });
    return List<SearchableFund>.unmodifiable(matches);
  }
}
