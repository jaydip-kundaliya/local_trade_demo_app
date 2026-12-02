import 'package:navigation_contract/navigation_contract.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'profile_cubit.dart';
import 'widgets/profile_content.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.onNotificationsChanged,
    required this.notificationPermissionBlocked, this.navigator});

  final AppNavigator? navigator;
  final ValueChanged<bool> onNotificationsChanged;
  final bool notificationPermissionBlocked;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => GetIt.instance<ProfileCubit>()..load(),
    child: ProfileContent(navigator: navigator, onNotificationsChanged: onNotificationsChanged,
      notificationPermissionBlocked: notificationPermissionBlocked),
  );
}
