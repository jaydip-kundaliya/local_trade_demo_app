import 'dart:io';

import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'package:local_trade_demo_app/app/router/app_router.dart';

void main() {
  test('search request and result preserve exchange and watchlist identity', () {
    final request = SearchRequest(mode: SearchMode.selectInstruments, watchlistId: 'list-1');
    expect(request.mode, SearchMode.selectInstruments);
    expect(request.watchlistId, 'list-1');
    const instrument = SearchInstrumentResult(fundId: 'fund-1', exchange: TradeExchange.bse);
    expect(instrument.fundId, 'fund-1');
    expect(instrument.exchange, TradeExchange.bse);
    final ids = ['fund-1', 'fund-2'];
    final result = SearchSelectionResult(watchlistId: 'list-1', fundIds: ids);
    ids.clear();
    expect(result.fundIds, ['fund-1', 'fund-2']);
    expect(result.watchlistId, 'list-1');
  });

  test('root router registers five child tabs and independent search/licence routes', () {
    final routes = AppRouter().routes;
    final shell = routes.singleWhere((route) => route.path == '/');
    expect((shell.children ?? []).map((route) => route.path), ['dashboard', 'watchlist', 'orders', 'portfolio', 'profile']);
    expect(routes.map((route) => route.path), containsAll(['/search', '/licence']));
    final args = SearchRoute(request: const SearchRequest(mode: SearchMode.selectInstruments, watchlistId: 'list-1')).args;
    expect(args?.request.watchlistId, 'list-1');
  });

  test('feature packages do not import or depend on sibling features or root app', () {
    final features = Directory('packages/features').listSync().whereType<Directory>().toList();
    final names = features.map((d) => d.path.split(Platform.pathSeparator).last).toSet();
    for (final feature in features) {
      final name = feature.path.split(Platform.pathSeparator).last;
      final forbidden = {...names.where((n) => n != name), 'local_trade_demo_app'};
      final manifest = File('${feature.path}/pubspec.yaml').readAsStringSync();
      for (final other in forbidden) {
        expect(RegExp('^  $other:', multiLine: true).hasMatch(manifest), isFalse, reason: '$name depends on $other');
      }
      for (final file in Directory('${feature.path}/lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final source = file.readAsStringSync();
        for (final other in forbidden) {
          expect(source.contains('package:$other/'), isFalse, reason: '${file.path} imports $other');
        }
      }
    }
  });
}
