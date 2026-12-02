enum AppThemeMode { system, light, dark }

enum PriceDisplayMode { absoluteAndPercent, percentOnly, absoluteOnly }

enum AppAccent { pulse, violet, amber }
enum AppLandingTab { dashboard, watchlist, orders, portfolio, profile }
enum DefaultOrderSide { buy, sell }
enum DefaultOrderType { market, limit }
enum DefaultProductType { delivery, intraday }

final class AppPreferences {
  const AppPreferences({
    this.orderNotifications = true,
    this.priceAlertNotifications = true,
    this.marketNotifications = true,
    this.haptics = true,
    this.compactDensity = false,
    this.highContrast = false,
    this.textScale = 1.0,
    this.accent = AppAccent.pulse,
    this.landingTab = AppLandingTab.dashboard,
    this.defaultOrderSide = DefaultOrderSide.buy,
    this.defaultOrderType = DefaultOrderType.market,
    this.defaultProductType = DefaultProductType.delivery,
    this.equityEnabled = true,
    this.futuresEnabled = true,
    this.optionsEnabled = true,
    this.themeMode = AppThemeMode.dark,
    this.privacyMode = false,
    this.notificationsEnabled = true,
    this.priceDisplayMode = PriceDisplayMode.absoluteAndPercent,
  });

  final bool orderNotifications;
  final bool priceAlertNotifications;
  final bool marketNotifications;
  final bool haptics;
  final bool compactDensity;
  final bool highContrast;
  final double textScale;
  final AppAccent accent;
  final AppLandingTab landingTab;
  final DefaultOrderSide defaultOrderSide;
  final DefaultOrderType defaultOrderType;
  final DefaultProductType defaultProductType;
  final bool equityEnabled;
  final bool futuresEnabled;
  final bool optionsEnabled;
  final AppThemeMode themeMode;
  final bool privacyMode;
  final bool notificationsEnabled;
  final PriceDisplayMode priceDisplayMode;

  AppPreferences copyWith({
    bool? orderNotifications,
    bool? priceAlertNotifications,
    bool? marketNotifications,
    bool? haptics,
    bool? compactDensity,
    bool? highContrast,
    double? textScale,
    AppAccent? accent,
    AppLandingTab? landingTab,
    DefaultOrderSide? defaultOrderSide,
    DefaultOrderType? defaultOrderType,
    DefaultProductType? defaultProductType,
    bool? equityEnabled,
    bool? futuresEnabled,
    bool? optionsEnabled,
    AppThemeMode? themeMode,
    bool? privacyMode,
    bool? notificationsEnabled,
    PriceDisplayMode? priceDisplayMode,
  }) => AppPreferences(
    orderNotifications: orderNotifications ?? this.orderNotifications,
    priceAlertNotifications: priceAlertNotifications ?? this.priceAlertNotifications,
    marketNotifications: marketNotifications ?? this.marketNotifications,
    haptics: haptics ?? this.haptics,
    compactDensity: compactDensity ?? this.compactDensity,
    highContrast: highContrast ?? this.highContrast,
    textScale: textScale ?? this.textScale,
    accent: accent ?? this.accent,
    landingTab: landingTab ?? this.landingTab,
    defaultOrderSide: defaultOrderSide ?? this.defaultOrderSide,
    defaultOrderType: defaultOrderType ?? this.defaultOrderType,
    defaultProductType: defaultProductType ?? this.defaultProductType,
    equityEnabled: equityEnabled ?? this.equityEnabled,
    futuresEnabled: futuresEnabled ?? this.futuresEnabled,
    optionsEnabled: optionsEnabled ?? this.optionsEnabled,
    themeMode: themeMode ?? this.themeMode,
    privacyMode: privacyMode ?? this.privacyMode,
    notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
    priceDisplayMode: priceDisplayMode ?? this.priceDisplayMode,
  );
}
