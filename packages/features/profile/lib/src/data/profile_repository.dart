import 'dart:convert';
import 'dart:io';
import 'package:core_data/core_data.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

final class TraderProfile {
  const TraderProfile({this.name = 'Demo Trader', this.email = 'trader@example.invalid', this.phone = '', this.imagePath});
  final String name, email, phone;
  final String? imagePath;
  String get initials => name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).take(2).map((s) => s.substring(0,1).toUpperCase()).join();
  Map<String, Object?> toJson() => {'name': name, 'email': email, 'phone': phone, 'imagePath': imagePath};
  factory TraderProfile.fromJson(Map<String, dynamic> json) => TraderProfile(name: json['name'] as String? ?? 'Demo Trader', email: json['email'] as String? ?? '', phone: json['phone'] as String? ?? '', imagePath: json['imagePath'] as String?);
}
final class ProfileRepository {
  ProfileRepository(this.storage);
  final KeyValueStorage storage;
  static const key = 'local_trader_profile_v1';
  Future<TraderProfile> load() async {
    final raw = await storage.getString(key);
    if (raw == null) return const TraderProfile();
    final data = TraderProfile.fromJson(jsonDecode(raw) as Map<String,dynamic>);
    if (data.imagePath == null) return data;
    final dir = await getApplicationDocumentsDirectory();
    return TraderProfile(name:data.name,email:data.email,phone:data.phone,imagePath:'${dir.path}/${data.imagePath!.split('/').last}');
  }
  Future<void> save(TraderProfile value) => storage.setString(key,jsonEncode(value.toJson()));
  Future<String?> pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery,maxWidth:512,maxHeight:512,imageQuality:80);
    if (picked == null) return null;
    if (await picked.length() > 2*1024*1024) throw StateError('Image must be smaller than 2 MB.');
    final dir = await getApplicationDocumentsDirectory();
    final path = '${dir.path}/trader_avatar_${DateTime.now().microsecondsSinceEpoch}.jpg';
    await File(path).writeAsBytes(await picked.readAsBytes(),flush:true);
    return path;
  }
  Future<void> removeImage(String? path) async {
    if(path == null) return;
    final dir = await getApplicationDocumentsDirectory();
    if (!path.startsWith('${dir.path}/trader_avatar_')) return;
    final file = File(path);
    if(await file.exists()) await file.delete();
  }
}
