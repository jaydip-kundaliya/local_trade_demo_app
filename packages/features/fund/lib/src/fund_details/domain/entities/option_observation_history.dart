import 'dart:convert';
import 'package:core_data/core_data.dart';

class OptionObservation {
  const OptionObservation(this.time,this.oi,this.iv);
  final DateTime time;
  final int? oi;
  final double? iv;
  String get day=>DemoMarketRules.sessionDate(time).toIso8601String().substring(0,10);
  Map<String,Object?> toJson()=>{'time':time.toUtc().toIso8601String(),'oi':oi,'iv':iv};
  factory OptionObservation.fromJson(Map<String,dynamic> json)=>OptionObservation(DateTime.parse(json['time'] as String),json['oi'] as int?,(json['iv'] as num?)?.toDouble());
}

/// One latest observed sample per regular session; no synthetic backfill.
/// Serialize read/merge/write across simultaneous chain pages.
class OptionObservationHistory {
  OptionObservationHistory(this.storage);
  final KeyValueStorage storage;
  static Future<void> _tail=Future.value();
  String _key(String marketKey)=>'option_observations_v1_$marketKey';
  Future<List<OptionObservation>> read(String key) async {
    final raw=await storage.getString(_key(key));
    if(raw==null)return [];
    return (jsonDecode(raw) as List).map((e)=>OptionObservation.fromJson(Map<String,dynamic>.from(e as Map))).toList();
  }
  Future<List<OptionObservation>> record(String key,OptionObservation sample) async {
    final previous=_tail;
    final result=previous.then((_) async {
      final rows=await read(key);
      if(!DemoMarketRules.regularSession(sample.time)||sample.oi==null||sample.oi!<0||sample.time.isAfter(DateTime.now().toUtc()))return rows;
      final latest=rows.isEmpty?null:rows.last;
      if(latest!=null&&!sample.time.isAfter(latest.time))return rows;
      if(latest!=null&&latest.day==sample.day&&sample.time.difference(latest.time)<const Duration(minutes:1))return rows;
      final next=[...rows.where((r)=>r.day!=sample.day),sample];
      final bounded=next.length>90?next.sublist(next.length-90):next;
      await storage.setString(_key(key),jsonEncode(bounded.map((r)=>r.toJson()).toList()));
      return bounded;
    });
    _tail=result.then<void>((_) {},onError:(Object _,StackTrace __){});
    return result;
  }
  static OptionObservation? priorSession(List<OptionObservation> rows,DateTime now){
    var day=DemoMarketRules.sessionDate(now).subtract(const Duration(days:1));
    while(!DemoMarketRules.tradingDay(day)){day=day.subtract(const Duration(days:1));}
    final key=day.toIso8601String().substring(0,10);
    return rows.where((r)=>r.day==key).lastOrNull;
  }
}
