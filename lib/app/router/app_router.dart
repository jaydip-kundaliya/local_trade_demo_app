import 'package:auto_route/auto_route.dart';
import '../shell/main_shell_page.dart';
part 'app_router.gr.dart';

@AutoRouterConfig()
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [AutoRoute(page: MainShellRoute.page, path: '/', initial: true)];
}
