import 'dart:async';
import 'package:core_data/core_data.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../data/profile_repository.dart';

final class ProfileState {
  const ProfileState({this.profile = const TraderProfile(),this.preferences = const AppPreferences(),this.loading = true,this.saving = false,this.error});
  final TraderProfile profile;
  final AppPreferences preferences;
  final bool loading,saving;
  final String? error;
}
final class ProfileCubit extends Cubit<ProfileState> {
  ProfileCubit(this.repository,this.preferencesRepository):super(const ProfileState()) {
    subscription=preferencesRepository.changes.listen((value){if(!isClosed) emit(ProfileState(profile:state.profile,preferences:value,loading:state.loading,saving:state.saving));});
  }
  final ProfileRepository repository;
  final AppPreferencesRepository preferencesRepository;
  late final StreamSubscription<AppPreferences> subscription;
  Future<void> load() async {
    emit(ProfileState(profile:state.profile,preferences:state.preferences));
    try {
      final profile=await repository.load();
      final prefs=await preferencesRepository.getPreferences();
      if(!isClosed) emit(ProfileState(profile:profile,preferences:preferencesRepository.current ?? prefs,loading:false));
    } catch (_) { if(!isClosed) emit(ProfileState(profile:state.profile,preferences:state.preferences,loading:false,error:'Could not load profile.')); }
  }
  Future<void> update(AppPreferences Function(AppPreferences) change) async {
    if(state.saving || state.loading) return;
    emit(ProfileState(profile:state.profile,preferences:state.preferences,loading:false,saving:true));
    try { final prefs=await preferencesRepository.update(change); if(!isClosed) emit(ProfileState(profile:state.profile,preferences:prefs,loading:false)); }
    catch (_) { if(!isClosed) emit(ProfileState(profile:state.profile,preferences:state.preferences,loading:false,error:'Could not save preference.')); }
  }
  Future<void> saveProfile(TraderProfile profile) async {
    if(state.saving || state.loading) return;
    final previous=state.profile;
    emit(ProfileState(profile:previous,preferences:state.preferences,loading:false,saving:true));
    try { await repository.save(profile); if(!isClosed) emit(ProfileState(profile:profile,preferences:state.preferences,loading:false)); }
    catch (_) { if(!isClosed) emit(ProfileState(profile:previous,preferences:state.preferences,loading:false,error:'Could not save profile.')); return; }
    if(previous.imagePath != profile.imagePath) { try { await repository.removeImage(previous.imagePath); } catch (_) {} }
  }
  Future<void> pickImage() async {
    if(state.saving || state.loading) return;
    try { final path=await repository.pickImage(); if(path!=null && !isClosed) { final p=state.profile; await saveProfile(TraderProfile(name:p.name,email:p.email,phone:p.phone,imagePath:path)); } }
    catch (_) { if(!isClosed) emit(ProfileState(profile:state.profile,preferences:state.preferences,loading:false,error:'Could not select photo.')); }
  }
  @override Future<void> close() async {await subscription.cancel();return super.close();}
}
