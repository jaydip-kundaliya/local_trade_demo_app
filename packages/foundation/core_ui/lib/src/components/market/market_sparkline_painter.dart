import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class MarketSparklinePainter extends CustomPainter {
  const MarketSparklinePainter(this.values, this.tickSize, this.color);
  final List<double> values;
  final double tickSize;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.height <= 4) return;
    final rawLo = values.reduce((a,b)=>a<b?a:b);
    final rawHi = values.reduce((a,b)=>a>b?a:b);
    final center = (rawLo + rawHi) / 2;
    final span = (rawHi - rawLo).clamp((tickSize > 0 ? tickSize : 0.05) * 4, double.infinity) * 1.2;
    final lo = center - span / 2;
    final hi = center + span / 2;
    final path = Path();
    for (var i=0;i<values.length;i++) {
      final x=i*size.width/(values.length-1);
      final y=hi==lo?size.height/2:size.height-2-(values[i]-lo)/(hi-lo)*(size.height-4);
      if(i==0){path.moveTo(x,y);}else{path.lineTo(x,y);}
    }
    canvas.drawPath(path, Paint()..color=color..strokeWidth=1.6..style=PaintingStyle.stroke);
  }
  @override bool shouldRepaint(covariant MarketSparklinePainter oldDelegate)=>!listEquals(oldDelegate.values, values) || oldDelegate.tickSize != tickSize || oldDelegate.color != color;
}
