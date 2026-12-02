import 'package:auto_route/auto_route.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import 'package:dashboard/dashboard.dart';
import 'package:watchlist/watchlist.dart';
import '../preferences/app_preferences_bloc.dart';

@RoutePage()
class MainShellPage extends StatefulWidget {
  const MainShellPage({super.key});
  @override State<MainShellPage> createState() => _MainShellPageState();
}
class _MainShellPageState extends State<MainShellPage> {
  int index = 0;
  final visited = <int>{0};
  @override Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(index: index, children: [
      DashboardPage(onToggleTheme: () => context.read<AppPreferencesBloc>().add(
        AppThemeModeChanged(Theme.of(context).brightness == Brightness.dark ? AppThemeMode.light : AppThemeMode.dark))),
      if (visited.contains(1)) const WatchlistPage() else const SizedBox.shrink(),
      const Center(child: Text('Portfolio')),
      const Center(child: Text('Profile')),
    ]),
    bottomNavigationBar: NavigationBar(selectedIndex: index,
      onDestinationSelected: (value) => setState(() { index = value; visited.add(value); }),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Dashboard'),
        NavigationDestination(icon: Icon(Icons.bookmark_outline), selectedIcon: Icon(Icons.bookmark), label: 'Watchlist'),
        NavigationDestination(icon: Icon(Icons.pie_chart_outline), selectedIcon: Icon(Icons.pie_chart), label: 'Portfolio'),
        NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
      ]),
  );
}
