import 'package:auto_route/auto_route.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import 'package:dashboard/dashboard.dart';
import 'package:watchlist/watchlist.dart';
import 'package:profile/profile.dart';

import '../preferences/app_preferences_bloc.dart';

@RoutePage()
class MainShellPage extends StatefulWidget {
  const MainShellPage({super.key});
  @override
  State<MainShellPage> createState() => _MainShellPageState();
}

class _MainShellPageState extends State<MainShellPage> {
  int index = 0;
  bool initialized = false;
  final visited = <int>{};
  void select(int value) {
    if (index == value) return;
    final prefs = context.read<AppPreferencesBloc>().state.preferences;
    if (prefs.haptics) HapticFeedback.selectionClick();
    setState(() {
      index = value;
      visited.add(value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppPreferencesBloc>().state;
    if (!initialized) {
      if (state.isLoading)
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      index = state.preferences.landingTab.index;
      visited.add(index);
      initialized = true;
    }
    return Scaffold(
      body: IndexedStack(
        index: index,
        children: [
          if (visited.contains(0))
            DashboardPage(
              onOrders: () => select(2),
              onPortfolio: () => select(3),
              onToggleTheme: () => context.read<AppPreferencesBloc>().add(
                AppThemeModeChanged(
                  Theme.of(context).brightness == Brightness.dark
                      ? AppThemeMode.light
                      : AppThemeMode.dark,
                ),
              ),
            )
          else
            const SizedBox.shrink(),
          if (visited.contains(1))
            const WatchlistPage()
          else
            const SizedBox.shrink(),
          const _PlaceholderTab(title: 'Orders'),
          const _PlaceholderTab(title: 'Portfolio'),
          if (visited.contains(4))
            ProfilePage(
              onNotificationsChanged: (v) => context
                  .read<AppPreferencesBloc>()
                  .add(AppNotificationsChanged(v)),
              notificationPermissionBlocked:
                  state.notificationPermission !=
                  NotificationPermissionStatus.authorized,
            )
          else
            const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: select,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmark_outline),
            selectedIcon: Icon(Icons.bookmark),
            label: 'Watchlist',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Orders',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline),
            selectedIcon: Icon(Icons.pie_chart),
            label: 'Portfolio',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

class _PlaceholderTab extends StatelessWidget {
  const _PlaceholderTab({required this.title});
  final String title;
  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(title)));
}
