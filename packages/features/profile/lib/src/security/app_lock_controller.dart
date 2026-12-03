import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:core_data/core_data.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:local_auth/local_auth.dart';

// PBKDF2-HMAC-SHA256, one 32-byte block, executed off the UI isolate.
String _derivePin((String, String) input) {
  final mac = Hmac(sha256, utf8.encode(input.$1));
  var u = mac.convert([...base64Decode(input.$2),0,0,0,1]).bytes;
  final result = List<int>.from(u);
  for (var i = 1; i < 120000; i++) {
    u = mac.convert(u).bytes;
    for (var j = 0; j < result.length; j++) { result[j] ^= u[j]; }
  }
  return base64Encode(result);
}

bool _equal(String a,String b) {
  if(a.length!=b.length) return false;
  var difference=0;
  for(var i=0;i<a.length;i++) { difference |= a.codeUnitAt(i)^b.codeUnitAt(i); }
  return difference==0;
}

final class AppLockState {
  const AppLockState({this.ready=false,this.enabled=false,this.locked=false,this.biometric=false,this.timeoutSeconds=60,this.busy=false,this.error});
  final bool ready,enabled,locked,biometric,busy;
  final int timeoutSeconds;
  final String? error;
  AppLockState copyWith({bool? ready,bool? enabled,bool? locked,bool? biometric,int? timeoutSeconds,bool? busy,String? error}) => AppLockState(ready:ready??this.ready,enabled:enabled??this.enabled,locked:locked??this.locked,biometric:biometric??this.biometric,timeoutSeconds:timeoutSeconds??this.timeoutSeconds,busy:busy??this.busy,error:error);
}

final class AppLockController extends Cubit<AppLockState> {
  AppLockController(this.storage):super(const AppLockState());
  final KeyValueStorage storage;
  final _auth=LocalAuthentication();
  static const key='local_app_lock_v1';
  Map<String,dynamic>? _record;
  Timer? _timer;
  DateTime? _backgroundAt;
  DateTime? _blockedUntil;
  int _failed=0;
  bool _loading=false;
  Future<void> initialize() async {
    if(_loading || state.ready) return;
    _loading=true;
    try {
      final raw=await storage.getString(key);
      _record=raw==null?null:jsonDecode(raw) as Map<String,dynamic>;
      final record=_record;
      if(record!=null && (record['hash'] is! String || record['salt'] is! String)) {throw const FormatException('Invalid lock record');}
      final timeout=record?['timeout'];
      if(!isClosed) emit(AppLockState(ready:true,enabled:record!=null,locked:record!=null,biometric:record?['biometric']==true,timeoutSeconds:timeout is int && [30,60,300,900].contains(timeout)?timeout:60));
    } catch (_) { if(!isClosed) emit(const AppLockState(error:'Could not read local app lock. Retry to continue.')); }
    finally {_loading=false;}
  }
  void activity() {
    if(!state.enabled || state.locked || state.busy || _backgroundAt!=null) return;
    _timer?.cancel();
    _timer=Timer(Duration(seconds:state.timeoutSeconds),lock);
  }
  void background() { _backgroundAt??=DateTime.now(); _timer?.cancel(); }
  void foreground() {
    final start=_backgroundAt;_backgroundAt=null;
    if(start!=null && DateTime.now().difference(start)>=Duration(seconds:state.timeoutSeconds)) lock();
    activity();
  }
  void lock() { if(state.enabled && !state.locked && !state.busy){_timer?.cancel();emit(state.copyWith(locked:true));} }
  Future<bool> _matches(String pin) async {
    final record=_record;
    if(record==null || !RegExp(r'^\d{6}$').hasMatch(pin)) return false;
    final hash=await compute(_derivePin,(pin,record['salt'] as String));
    return _equal(hash,record['hash'] as String);
  }
  bool get _blocked => _blockedUntil!=null && DateTime.now().isBefore(_blockedUntil!);
  void _failedAttempt(){_failed++; if(_failed>=5){_blockedUntil=DateTime.now().add(const Duration(seconds:30));_failed=0;}}
  Future<bool> unlockPin(String pin) async {
    if(state.busy || !state.locked) return false;
    if(_blocked){emit(state.copyWith(error:'Too many attempts. Try again in 30 seconds.'));return false;}
    emit(state.copyWith(busy:true));
    try {
      if(await _matches(pin)){_failed=0;_blockedUntil=null;emit(state.copyWith(locked:false,busy:false));activity();return true;}
      _failedAttempt();emit(state.copyWith(busy:false,error:'Incorrect PIN.'));
    }catch(_){emit(state.copyWith(busy:false,error:'Unable to verify PIN.'));}
    return false;
  }
  Future<bool> _biometricAuth() async {
    try {
      if(!await _auth.canCheckBiometrics || (await _auth.getAvailableBiometrics()).isEmpty) return false;
      return await _auth.authenticate(localizedReason:'Verify your identity for Local Trade',biometricOnly:true,persistAcrossBackgrounding:true);
    }catch(_){return false;}
  }
  Future<void> unlockBiometric() async {
    if(state.busy || !state.locked || !state.biometric)return;
    emit(state.copyWith(busy:true));
    final ok=await _biometricAuth();
    if(isClosed)return;
    emit(state.copyWith(busy:false,locked:!ok,error:ok?null:'Biometric authentication unavailable or cancelled. Use PIN.'));
    if(ok) activity();
  }
  Future<void> configurePin(String pin,{String? currentPin}) async {
    if(state.busy || state.locked || !state.ready) return;
    if(!RegExp(r'^\d{6}$').hasMatch(pin)) throw StateError('Enter a six-digit PIN.');
    emit(state.copyWith(busy:true));
    try {
      if(state.enabled){if(_blocked)throw StateError('Too many attempts. Try again later.');if(!await _matches(currentPin??'')){_failedAttempt();throw StateError('Incorrect current PIN.');}}
      final random=Random.secure();
      final salt=base64Encode(List.generate(24,(_)=>random.nextInt(256)));
      final hash=await compute(_derivePin,(pin,salt));
      final record=<String,dynamic>{'salt':salt,'hash':hash,'biometric':state.biometric,'timeout':state.timeoutSeconds};
      await storage.setString(key,jsonEncode(record));_record=record;_failed=0;_blockedUntil=null;
      emit(state.copyWith(enabled:true,busy:false));activity();
    } catch(e){emit(state.copyWith(busy:false));activity();rethrow;}
  }
  Future<void> disable(String pin) async {
    if(state.busy || state.locked || !state.enabled)return;
    emit(state.copyWith(busy:true));
    try {if(_blocked)throw StateError('Too many attempts. Try again later.');if(!await _matches(pin)){_failedAttempt();throw StateError('Incorrect PIN.');}await storage.remove(key);_record=null;_timer?.cancel();emit(const AppLockState(ready:true));}
    catch(e){emit(state.copyWith(busy:false));activity();rethrow;}
  }
  Future<void> setBiometric(bool enabled) async {
    if(state.busy || state.locked || !state.enabled)return;
    emit(state.copyWith(busy:true));
    try {if(enabled && !await _biometricAuth())throw StateError('Biometric authentication unavailable or cancelled.');final record={..._record!,'biometric':enabled};await storage.setString(key,jsonEncode(record));_record=record;emit(state.copyWith(biometric:enabled,busy:false));activity();}
    catch(e){emit(state.copyWith(busy:false));activity();rethrow;}
  }
  Future<void> setTimeout(int seconds) async {
    if(state.busy || state.locked || !state.enabled || ![30,60,300,900].contains(seconds))return;
    emit(state.copyWith(busy:true));
    try{final record={..._record!,'timeout':seconds};await storage.setString(key,jsonEncode(record));_record=record;emit(state.copyWith(timeoutSeconds:seconds,busy:false));activity();}
    catch(e){emit(state.copyWith(busy:false));activity();rethrow;}
  }
  @override Future<void> close(){_timer?.cancel();return super.close();}
}
