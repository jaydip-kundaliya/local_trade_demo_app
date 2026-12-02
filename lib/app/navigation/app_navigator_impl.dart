import 'package:auto_route/auto_route.dart';

final class AppNavigatorImpl {
  AppNavigatorImpl(this.router);
  final StackRouter router;
  Future<T?> push<T extends Object?>(PageRouteInfo route) => router.push<T>(route);
  Future<void> navigate(PageRouteInfo route) async { await router.navigate(route); }
  Future<bool> pop<T extends Object?>([T? result]) => router.maybePop(result);
}
