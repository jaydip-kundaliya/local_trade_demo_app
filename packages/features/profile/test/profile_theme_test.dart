import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:profile/profile.dart';
import 'profile_preferences_test.dart' show MemoryStorage;

void main() {
  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    testWidgets('Profile inherits shared theme: $mode', (tester) async {
      final locator = GetIt.instance;
      await locator.reset();
      final storage = MemoryStorage();
      locator.registerSingleton<KeyValueStorage>(storage);
      locator.registerSingleton<AppPreferencesRepository>(
        AppPreferencesRepository(AppPreferencesLocalApiImpl(storage)),
      );
      registerProfileDependencies(locator);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        home: ProfilePage(onNotificationsChanged: (_) {},
          notificationPermissionBlocked: false),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final header = find.widgetWithText(AppSectionHeader, 'Profile');
      expect(header, findsOneWidget);
      final ctx = tester.element(header);
      expect(Theme.of(ctx).brightness,
        mode == ThemeMode.dark ? Brightness.dark : Brightness.light);
      expect(Theme.of(ctx).scaffoldBackgroundColor,
        (mode == ThemeMode.dark ? AppTheme.dark : AppTheme.light).scaffoldBackgroundColor);
      expect(ctx.appColors.background, Theme.of(ctx).scaffoldBackgroundColor);
      expect(find.text('Order Book'), findsNothing);
      await tester.ensureVisible(find.text('Personal Details'));
      await tester.tap(find.text('Personal Details'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final edit = find.widgetWithText(AppSectionHeader, 'Personal Details');
      expect(edit, findsOneWidget);
      expect(Theme.of(tester.element(edit)).brightness,
        mode == ThemeMode.dark ? Brightness.dark : Brightness.light);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await locator.reset();
    });
  }
}
