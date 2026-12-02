import 'dart:convert';

import 'app_preferences.dart';

final class AppPreferencesDto {
  const AppPreferencesDto(this.preferences);

  final AppPreferences preferences;

  factory AppPreferencesDto.fromJsonString(String source) {
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Preferences must be a JSON object.');
    }
    return AppPreferencesDto(
      AppPreferences(
        orderNotifications: value['orderNotifications'] is bool ? value['orderNotifications'] as bool : true,
        priceAlertNotifications: value['priceAlertNotifications'] is bool ? value['priceAlertNotifications'] as bool : true,
        marketNotifications: value['marketNotifications'] is bool ? value['marketNotifications'] as bool : true,
        haptics: value['haptics'] is bool ? value['haptics'] as bool : true,
        compactDensity: value['compactDensity'] is bool ? value['compactDensity'] as bool : false,
        highContrast: value['highContrast'] is bool ? value['highContrast'] as bool : false,
        textScale: (value['textScale'] is num ? (value['textScale'] as num).toDouble().clamp(0.9, 1.3).toDouble() : 1.0),
        accent: _enumValue(AppAccent.values, value['accent'], AppAccent.pulse),
        landingTab: _enumValue(AppLandingTab.values, value['landingTab'], AppLandingTab.dashboard),
        defaultOrderSide: _enumValue(DefaultOrderSide.values, value['defaultOrderSide'], DefaultOrderSide.buy),
        defaultOrderType: _enumValue(DefaultOrderType.values, value['defaultOrderType'], DefaultOrderType.market),
        defaultProductType: _enumValue(DefaultProductType.values, value['defaultProductType'], DefaultProductType.delivery),
        equityEnabled: value['equityEnabled'] is bool ? value['equityEnabled'] as bool : true,
        futuresEnabled: value['futuresEnabled'] is bool ? value['futuresEnabled'] as bool : true,
        optionsEnabled: value['optionsEnabled'] is bool ? value['optionsEnabled'] as bool : true,
        themeMode: _enumValue(
          AppThemeMode.values,
          value['themeMode'],
          AppThemeMode.dark,
        ),
        privacyMode: value['privacyMode'] as bool? ?? false,
        notificationsEnabled: value['notificationsEnabled'] as bool? ?? true,
        priceDisplayMode: _enumValue(
          PriceDisplayMode.values,
          value['priceDisplayMode'],
          PriceDisplayMode.absoluteAndPercent,
        ),
      ),
    );
  }

  String toJsonString() => jsonEncode({
    'orderNotifications': preferences.orderNotifications,
    'priceAlertNotifications': preferences.priceAlertNotifications,
    'marketNotifications': preferences.marketNotifications,
    'haptics': preferences.haptics,
    'compactDensity': preferences.compactDensity,
    'highContrast': preferences.highContrast,
    'textScale': preferences.textScale,
    'accent': preferences.accent.name,
    'landingTab': preferences.landingTab.name,
    'defaultOrderSide': preferences.defaultOrderSide.name,
    'defaultOrderType': preferences.defaultOrderType.name,
    'defaultProductType': preferences.defaultProductType.name,
    'equityEnabled': preferences.equityEnabled,
    'futuresEnabled': preferences.futuresEnabled,
    'optionsEnabled': preferences.optionsEnabled,
    'themeMode': preferences.themeMode.name,
    'privacyMode': preferences.privacyMode,
    'notificationsEnabled': preferences.notificationsEnabled,
    'priceDisplayMode': preferences.priceDisplayMode.name,
  });

  static T _enumValue<T extends Enum>(
    List<T> values,
    Object? name,
    T fallback,
  ) {
    if (name is! String) return fallback;
    return values.where((value) => value.name == name).firstOrNull ?? fallback;
  }
}
