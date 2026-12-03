/// Routes are local by default. Opt in to ConnectivityGuard for network-only pages.
abstract final class ConnectivityPolicy {
  static const Set<String> internetRequired = {};
  static bool requiresInternet(String routeName) => internetRequired.contains(routeName);
}
