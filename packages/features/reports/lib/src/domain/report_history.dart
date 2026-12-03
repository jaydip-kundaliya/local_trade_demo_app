import 'dart:convert';

/// Account-wide recorded observations, not reconstructed end-of-day prices.
class ReportObservation {
  ReportObservation(Map<String,Object?> row)
      : day = DateTime.parse(row['session_date'] as String),
        equity = row['equity_paise'] as int?,
        payload = Map<String,dynamic>.from(jsonDecode(row['payload'] as String) as Map);
  final DateTime day;
  final int? equity;
  final Map<String,dynamic> payload;
  int get cost => (payload['positions'] as Map).values.fold<int>(0,(n,v)=>n+((v as List)[1] as int));
  int get reserved => payload['reserved'] as int;
  int get flows => payload['externalFlows'] as int;
  int get resetCount => payload['resetCount'] as int;
  int? get exposure => equity == null ? null : equity! - (payload['settled'] as int) + (payload['liabilities'] as int);
  int? get unrealised => exposure == null ? null : exposure! - cost;
  double? get utilisation => equity == null || equity! <= 0 ? null : (cost+reserved)/equity!*100;
}

/// Without intraperiod valuations, exact TWR across external flows is unknown.
/// Only uninterrupted, positive, flow-free observations are chained.
class ReportHistory {
  ReportHistory(Iterable<Map<String,Object?>> rows): observations = (rows.map(ReportObservation.new).toList()..sort((a,b)=>a.day.compareTo(b.day)));
  final List<ReportObservation> observations;
  bool get complete => observations.length >= 2 && observations.every((o)=>o.equity != null && o.equity! > 0 && o.flows == observations.first.flows && o.resetCount == observations.first.resetCount);
  double? get observedReturn => !complete ? null : (observations.last.equity!/observations.first.equity!-1)*100;
  double? get drawdown {
    if(!complete)return null;
    var peak=observations.first.equity!;
    var worst=0.0;
    for(final o in observations){final e=o.equity!;if(e>peak)peak=e;final loss=(peak-e)/peak*100;if(loss>worst)worst=loss;}
    return worst;
  }
}
