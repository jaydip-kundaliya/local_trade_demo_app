part of 'watchlist_content.dart';

class _Sparkline extends CustomPainter {
 const _Sparkline(this.values,this.color);final List<double> values;final Color color;
 @override void paint(Canvas canvas,Size size){if(values.length<2)return;final min=values.reduce((a,b)=>a<b?a:b),max=values.reduce((a,b)=>a>b?a:b);final span=max-min;final path=Path();for(var i=0;i<values.length;i++){final x=i*size.width/(values.length-1);final y=span==0?size.height/2:size.height-2-(values[i]-min)/span*(size.height-4);if(i==0){path.moveTo(x,y);}else{path.lineTo(x,y);}}canvas.drawPath(path,Paint()..color=color..strokeWidth=1.5..style=PaintingStyle.stroke);}
 @override bool shouldRepaint(covariant _Sparkline oldDelegate)=> oldDelegate.color != color || !listEquals(oldDelegate.values, values);
}
