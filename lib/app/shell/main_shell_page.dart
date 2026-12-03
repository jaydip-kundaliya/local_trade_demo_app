import 'package:auto_route/auto_route.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../preferences/app_preferences_bloc.dart';
import '../router/app_router.dart';

@RoutePage()
class MainShellPage extends StatefulWidget {
  const MainShellPage({super.key});
  @override State<MainShellPage> createState() => _MainShellPageState();
}
class _MainShellPageState extends State<MainShellPage> {
  bool _landingApplied = false;
  @override Widget build(BuildContext context) {
    final state = context.watch<AppPreferencesBloc>().state;
    if (!_landingApplied && state.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return AutoTabsScaffold(
      routes: const [DashboardRoute(), WatchlistRoute(), OrderBookRoute(), PortfolioRoute(), ProfileRoute()],
      lazyLoad: true,
      bottomNavigationBuilder: (context, tabsRouter) {
        if (!_landingApplied) {
          _landingApplied = true;
          final target = state.preferences.landingTab.index;
          // An explicit non-default child route takes precedence over the preference.
          if (tabsRouter.activeIndex == 0 && target != 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && tabsRouter.activeIndex == 0) tabsRouter.setActiveIndex(target);
            });
          }
        }
        return NavigationBar(
          selectedIndex: tabsRouter.activeIndex,
          onDestinationSelected: (index) {
            if (tabsRouter.activeIndex == index) return;
            if (context.read<AppPreferencesBloc>().state.preferences.haptics) HapticFeedback.selectionClick();
            tabsRouter.setActiveIndex(index);
          },
          destinations: const [
            NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Dashboard'),
            NavigationDestination(icon: Icon(Icons.bookmark_outline), selectedIcon: Icon(Icons.bookmark), label: 'Watchlist'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Orders'),
            NavigationDestination(icon: Icon(Icons.pie_chart_outline), selectedIcon: Icon(Icons.pie_chart), label: 'Portfolio'),
            NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
          ],
        );
      },
    );
  }
}
