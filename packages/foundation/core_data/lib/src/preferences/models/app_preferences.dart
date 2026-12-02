enum AppThemeMode { system, light, dark }

enum PriceDisplayMode { absoluteAndPercent, percentOnly, absoluteOnly }

final class AppPreferences {
  const AppPreferences({
    this.themeMode = AppThemeMode.dark,
    this.privacyMode = false,
    this.notificationsEnabled = true,
    this.priceDisplayMode = PriceDisplayMode.absoluteAndPercent,
  });

  final AppThemeMode themeMode;
  final bool privacyMode;
  final bool notificationsEnabled;
  final PriceDisplayMode priceDisplayMode;

  AppPreferences copyWith({
    AppThemeMode? themeMode,
    bool? privacyMode,
    bool? notificationsEnabled,
    PriceDisplayMode? priceDisplayMode,
  }) => AppPreferences(
    themeMode: themeMode ?? this.themeMode,
    privacyMode: privacyMode ?? this.privacyMode,
    notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
    priceDisplayMode: priceDisplayMode ?? this.priceDisplayMode,
  );
}
