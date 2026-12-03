part of 'fund_live_chart.dart';

class _ComparisonPainter extends CustomPainter {
  _ComparisonPainter(this.values,this.axis,this.inspected);
  final List<List<double?>> values;
  final Color axis;
  final int? inspected;
  @override
  void paint(Canvas canvas,Size size) {
    if(values.isEmpty || values.first.isEmpty || size.width<=52 || size.height<=12)return;
    final plot=Rect.fromLTWH(0,6,size.width-52,size.height-12);
    final data=values.expand((v)=>v).whereType<double>().where((v)=>v.isFinite);
    var lo=data.fold<double>(0,math.min), hi=data.fold<double>(0,math.max);
    if(hi-lo<0.5){final center=(hi+lo)/2;lo=center-.25;hi=center+.25;}
    final padding=(hi-lo)*.1;lo-=padding;hi+=padding;
    final count=values.first.length;
    double x(int i)=>AdvancedChart.candleCenter(i,count,plot.width);
    double y(double v)=>plot.top+(hi-v)/(hi-lo)*plot.height;
    for(final v in [hi,0.0,lo].toSet()) {
      canvas.drawLine(Offset(0,y(v)),Offset(plot.right,y(v)),Paint()..color=axis.withAlpha(60));
      final label=TextPainter(text:TextSpan(text:'${v.toStringAsFixed(1)}%',style:TextStyle(fontSize:10,color:axis)),textDirection:ui.TextDirection.ltr)..layout(maxWidth:50);
      label.paint(canvas,Offset(plot.right+3,(y(v)-5).clamp(0.0,size.height-12).toDouble())); label.dispose();
    }
    canvas.save();canvas.clipRect(plot);
    for(var j=0;j<values.length;j++) {
      final path=Path();var started=false;
      final pen=Paint()..color=_comparisonColors[j]..strokeWidth=1.5..style=PaintingStyle.stroke;
      for(var i=0;i<count;i++) {
        final v=values[j][i];
        if(v==null || !v.isFinite){started=false;continue;}
        if(started){path.lineTo(x(i),y(v));}else{path.moveTo(x(i),y(v));canvas.drawCircle(Offset(x(i),y(v)),1.5,pen);started=true;}
      }
      canvas.drawPath(path,pen);
    }
    final selected=inspected;
    if(selected!=null && selected>=0 && selected<count)canvas.drawLine(Offset(x(selected),plot.top),Offset(x(selected),plot.bottom),Paint()..color=axis);
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _ComparisonPainter oldDelegate) {
    if (oldDelegate.axis != axis || oldDelegate.inspected != inspected ||
        oldDelegate.values.length != values.length) return true;
    for (var i = 0; i < values.length; i++) {
      if (!listEquals(oldDelegate.values[i], values[i])) return true;
    }
    return false;
  }
}
