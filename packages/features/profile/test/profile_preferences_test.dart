import 'package:core_data/core_data.dart';
import 'package:core_data/src/preferences/models/app_preferences_dto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:profile/src/data/profile_repository.dart';
import 'package:profile/src/security/app_lock_controller.dart';

class MemoryStorage implements KeyValueStorage {
  final values = <String,String>{};
  @override Future<String?> getString(String key) async => values[key];
  @override Future<void> setString(String key,String value) async {values[key]=value;}
  @override Future<void> remove(String key) async {values.remove(key);}
  @override Future<void> clear() async {values.clear();}
}
void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('old preferences migrate with safe defaults',(){
    final p=AppPreferencesDto.fromJsonString('{"themeMode":"light","privacyMode":true}').preferences;
    expect(p.themeMode,AppThemeMode.light);expect(p.privacyMode,true);expect(p.landingTab,AppLandingTab.dashboard);expect(p.priceAlertNotifications,true);expect(p.accent,AppAccent.pulse);
  });
  test('new preferences survive round trip',(){
    final p=const AppPreferences().copyWith(landingTab:AppLandingTab.orders,accent:AppAccent.amber,highContrast:true,textScale:1.3,priceAlertNotifications:false,haptics:false,defaultOrderSide:DefaultOrderSide.sell,optionsEnabled:false);
    final restored=AppPreferencesDto.fromJsonString(AppPreferencesDto(p).toJsonString()).preferences;
    expect(restored.landingTab,AppLandingTab.orders);expect(restored.accent,AppAccent.amber);expect(restored.highContrast,true);expect(restored.textScale,1.3);expect(restored.priceAlertNotifications,false);expect(restored.haptics,false);expect(restored.defaultOrderSide,DefaultOrderSide.sell);expect(restored.optionsEnabled,false);
  });
  test('local profile saves and restores without plugin calls',()async{
    final repository=ProfileRepository(MemoryStorage());
    expect((await repository.load()).name,'Demo Trader');
    await repository.save(const TraderProfile(name:'Sample User',email:'sample@example.invalid',phone:'1234567890'));
    final p=await repository.load();expect(p.name,'Sample User');expect(p.initials,'SU');expect(p.email,'sample@example.invalid');
  });
  test('PIN is not stored in plaintext; app locks on restart; incorrect PIN fails',()async{
    final storage=MemoryStorage();final first=AppLockController(storage);await first.initialize();expect(first.state.enabled,false);
    await first.configurePin('123456');expect(first.state.enabled,true);expect(storage.values.values.single.contains('123456'),false);await first.close();
    final second=AppLockController(storage);await second.initialize();expect(second.state.locked,true);expect(await second.unlockPin('000000'),false);expect(second.state.locked,true);expect(await second.unlockPin('123456'),true);expect(second.state.locked,false);await second.disable('123456');expect(second.state.enabled,false);expect(storage.values,isEmpty);await second.close();
  });
}
