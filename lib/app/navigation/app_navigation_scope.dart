import 'package:flutter/widgets.dart';
import 'app_navigator_impl.dart';

class AppNavigationScope extends InheritedWidget {
  const AppNavigationScope({
    required this.navigator,
    required super.child,
    super.key,
  });

  final AppNavigatorImpl navigator;

  static AppNavigatorImpl of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<AppNavigationScope>();
    assert(scope != null, 'No AppNavigationScope found in the widget tree.');
    return scope!.navigator;
  }

  @override
  bool updateShouldNotify(AppNavigationScope oldWidget) {
    return navigator != oldWidget.navigator;
  }
}
