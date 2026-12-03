import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:reports/src/domain/report_history.dart';
Map<String,Object?> observation(int day,int? equity,{int flows=0,int resets=0})=>{'session_date':'2026-12-0$day','equity_paise':equity,'payload':jsonEncode({'positions':{'x':[1,500]},'reserved':100,'settled':500,'liabilities':0,'externalFlows':flows,'resetCount':resets})};
void main(){
 test('Observed return and drawdown use ordered observations',(){final h=ReportHistory([observation(3,900),observation(1,1000),observation(2,1200)]);expect(h.observedReturn,closeTo(-10,0.0001));expect(h.drawdown,25);});
 test('External flows, resets and missing values invalidate return',(){for(final row in [observation(2,1100,flows:100),observation(2,null),observation(2,1100,resets:1)]){final h=ReportHistory([observation(1,1000),row]);expect(h.observedReturn,isNull);expect(h.drawdown,isNull);}});
 test('Historical exposure and utilisation',(){final o=ReportObservation(observation(1,1000));expect(o.exposure,500);expect(o.unrealised,0);expect(o.utilisation,60);});
}
