import 'package:auto_route/auto_route.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:core_data/core_data.dart';
import 'package:dashboard/dashboard.dart';
import '../preferences/app_preferences_bloc.dart';

@RoutePage()
class MainShellPage extends StatelessWidget {
  const MainShellPage({super.key});
  @override
  Widget build(BuildContext context) => DashboardPage(
    onToggleTheme: () => context.read<AppPreferencesBloc>().add(
      AppThemeModeChanged(Theme.of(context).brightness == Brightness.dark
          ? AppThemeMode.light : AppThemeMode.dark),
    ),
  );
}
