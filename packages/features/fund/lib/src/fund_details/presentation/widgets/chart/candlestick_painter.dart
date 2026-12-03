part of 'fund_live_chart.dart';

class _CandlestickPainter extends CustomPainter {
  _CandlestickPainter(this._frames) : super(repaint: _frames);

  final ValueNotifier<_ChartPaintFrame?> _frames;
  final Paint _gridPaint = Paint()..strokeWidth = 1;
  final Paint _wickPaint = Paint()..strokeWidth = 1;
  final Paint _bodyPaint = Paint();
  final Paint _overlayPaint = Paint();
  final List<TextPainter> _yLabels = [];
  final List<TextPainter> _xLabels = [];
  TextPainter? _ltpLabel;
  IncrementalChartIndicators? _indicatorCache;
  ChartIndicator? _cachedIndicator;
  int? _cachedPeriod;

  (int,int,int)? _cachedMacd;
  final _smaCache=IncrementalChartIndicators(ChartIndicator.sma);
  final _emaCache=IncrementalChartIndicators(ChartIndicator.ema);
  List<double?> _smaOverlay=const [], _emaOverlay=const [];

  List<List<double?>> _lines(_ChartPaintFrame frame) {
    if (frame.private) return const [];
    if (_indicatorCache==null || _cachedIndicator != frame.indicator || _cachedPeriod != frame.indicatorPeriod || _cachedMacd!=(frame.macdFast,frame.macdSlow,frame.macdSignal)) {
      _indicatorCache=IncrementalChartIndicators(frame.indicator,period:frame.indicatorPeriod,fast:frame.macdFast,slow:frame.macdSlow,signal:frame.macdSignal);
      _cachedMacd=(frame.macdFast,frame.macdSlow,frame.macdSignal);
      _cachedIndicator=frame.indicator;
      _cachedPeriod=frame.indicatorPeriod;
    }
    return _indicatorCache!.update(frame.historical);
  }

  void dispose() {
    for (final label in _yLabels) {
      label.dispose();
    }
    for (final label in _xLabels) {
      label.dispose();
    }
    _ltpLabel?.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = _frames.value;
    if (frame == null || frame.length == 0) return;
    const right = 52.0;
    final oscillator = frame.indicator == ChartIndicator.rsi || frame.indicator == ChartIndicator.macd;
    final viewport = ChartViewport.forSeries(length: frame.length, zoom: frame.zoom,
      followLive: frame.followLive, pan: frame.pan);
    final start = viewport.start;
    final end = viewport.end;
    final volumeHeight = frame.showVolume && !frame.private &&
        frame.historical.skip(frame.historicalStart + start).take(end - start).any((c) => c.volume > 0) ? 38.0 : 0.0;
    final oscillatorHeight = oscillator && !frame.private ? 130.0 : 0.0;
    // Calculate over all available candles, then index into the visible range.
    final lines = _lines(frame);
    if(!frame.private && frame.extraSma) _smaOverlay=_smaCache.update(frame.historical).first;
    if(!frame.private && frame.extraEma) _emaOverlay=_emaCache.update(frame.historical).first;
    final overlays=<List<double?>>[if(!frame.private && frame.extraSma && frame.indicator!=ChartIndicator.sma) _smaOverlay, if(!frame.private && frame.extraEma && frame.indicator!=ChartIndicator.ema) _emaOverlay];
    final accent = frame.axis.computeLuminance() > .35 ? const Color(0xFF58C6EE) : const Color(0xFF007EAA);
    const gold = Color(0xFFCF932D);
    const violet = Color(0xFF9178DB);
    final bottom = 22.0 + volumeHeight + oscillatorHeight;
    final top = !frame.private && !oscillator && frame.indicator != ChartIndicator.none ? 22.0 : 8.0;
    final plot = Rect.fromLTWH(0, top, size.width - right, size.height - bottom - top);
    if (plot.width <= 0 || plot.height <= 0) return;
    var minP = frame.at(start).lowMinor;
    var maxP = frame.at(start).highMinor;
    for (var i = start; i < end; i++) {
      final candle = frame.at(i);
      minP = math.min(minP, candle.lowMinor);
      maxP = math.max(maxP, candle.highMinor);
    }
    final ltp = frame.latestLtpMinor;
    if (ltp != null) {
      minP = math.min(minP, ltp);
      maxP = math.max(maxP, ltp);
    }
    {
      for (final line in [...overlays, if(!oscillator) ...lines]) {
        for (var i = start; i < end; i++) {
          final v = line[frame.historicalStart + i];
          if (v == null || !v.isFinite) continue;
          minP = math.min(minP, v.floor());
          maxP = math.max(maxP, v.ceil());
        }
      }
    }
    final padding = math.max(1.0, math.max((maxP - minP).abs() * 0.10, ((maxP + minP) * .0025 - (maxP - minP)) / 2));
    minP = minP - padding.round();
    maxP = maxP + padding.round();
    final range = math.max(1, maxP - minP).toDouble();
    _gridPaint.color = frame.grid;
    for (var i = 0; i <= 4; i++) {
      final y = plot.top + plot.height * i / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), _gridPaint);
      final price = (maxP - range * i / 4) / 100;
      _paintCachedLabel(
        canvas,
        _yLabels,
        i,
        frame.private ? '••••' : price.toStringAsFixed(2),
        Offset(plot.right + 6, y - 6),
        frame.axisStyle,
      );
    }
    final slot = plot.width / viewport.count;
    _wickPaint.strokeWidth = math.min(1.0, slot * 0.8);
    final pricePath = Path();
    final areaPath = Path();
    final maxVolume = List.generate(end-start,(i)=>frame.at(start+i).volume).fold<int>(0,math.max);
    for (var i = start; i < end; i++) {
      final candle = frame.at(i);
      final x = plot.left + viewport.center(i, plot.width);
      final highY = plot.top + (maxP - candle.highMinor) / range * plot.height;
      final lowY = plot.top + (maxP - candle.lowMinor) / range * plot.height;
      final openY = plot.top + (maxP - candle.openMinor) / range * plot.height;
      final closeY = plot.top + (maxP - candle.closeMinor) / range * plot.height;
      final color = candle.isBullish ? frame.up : frame.down;
      _wickPaint.color = color;
      if (frame.style == ChartStyle.line || frame.style == ChartStyle.area) {
        if (i==start) {pricePath.moveTo(x,closeY);areaPath.moveTo(x,plot.bottom);areaPath.lineTo(x,closeY);}
        else {pricePath.lineTo(x,closeY);areaPath.lineTo(x,closeY);}
        if(i==end-1) {areaPath.lineTo(x,plot.bottom);areaPath.close();}
      } else {
      canvas.drawLine(Offset(x, highY), Offset(x, lowY), _wickPaint);
      if(frame.style==ChartStyle.ohlc){
        canvas.drawLine(Offset(x-slot*.3,openY),Offset(x,openY),_wickPaint);
        canvas.drawLine(Offset(x,closeY),Offset(x+slot*.3,closeY),_wickPaint);
      } else {
      final bodyTop = math.min(openY, closeY);
      final bodyHeight = math.max(1.0, (openY - closeY).abs());
      _bodyPaint.color = color;
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(x, bodyTop + bodyHeight / 2),
          width: math.min(12.0, slot * 0.70),
          height: bodyHeight,
        ),
        _bodyPaint,
      );
      }}
      if(volumeHeight>0 && maxVolume>0){
        final height=candle.volume/maxVolume*(volumeHeight-4);
        canvas.drawRect(Rect.fromLTWH(x-slot*.3,plot.bottom+volumeHeight-height,slot*.6,height),Paint()..color=color.withAlpha(120));
      }
    }
    if(frame.style==ChartStyle.area) canvas.drawPath(areaPath,Paint()..color=frame.up.withAlpha(35));
    if (frame.style == ChartStyle.line || frame.style == ChartStyle.area) {
      canvas.drawPath(pricePath, Paint()..color=frame.up..style=PaintingStyle.stroke..strokeWidth=1.5);
      if (viewport.count == 1) {
        final c = frame.at(start);
        canvas.drawCircle(Offset(plot.left + viewport.center(start, plot.width),
            plot.top + (maxP - c.closeMinor) / range * plot.height), 2.5,
          Paint()..color = frame.up);
      }
    }
    if (lines.isNotEmpty) {
      final region = oscillator
          ? Rect.fromLTWH(plot.left, plot.bottom + volumeHeight + 24,
              plot.width, oscillatorHeight - 30)
          : plot;
      final visible = lines.expand((line) => line.skip(frame.historicalStart + start)
          .take(end - start)).whereType<double>().where((v) => v.isFinite);
      final isRsi = frame.indicator == ChartIndicator.rsi;
      final magnitude = visible.fold<double>(1, (m, v) => math.max(m, v.abs())) * 1.1;
      final lo = oscillator ? (isRsi ? 0.0 : -magnitude) : minP.toDouble();
      final hi = oscillator ? (isRsi ? 100.0 : magnitude) : maxP.toDouble();
      double yFor(double v) => region.top + (hi - v) / math.max(1e-9, hi - lo) * region.height;
      double xFor(int i) => plot.left + viewport.center(i, plot.width);
      double? valueAt(int line, int i) => lines[line][frame.historicalStart + i];
      final selected = frame.inspectedIndex;
      final index = selected != null && selected >= start && selected < end ? selected : end - 1;
      String number(double? v) => v == null ? '—' : (isRsi ? v : v / 100).toStringAsFixed(2);
      final names = switch (frame.indicator) {
        ChartIndicator.sma => ['SMA (${frame.indicatorPeriod??20})'],
        ChartIndicator.ema => ['EMA (${frame.indicatorPeriod??20})'],
        ChartIndicator.bollinger => ['BB (${frame.indicatorPeriod??20}, 2) mid', 'U', 'L'],
        ChartIndicator.rsi => ['RSI (${frame.indicatorPeriod??14})'],
        ChartIndicator.macd => ['MACD (${frame.macdFast},${frame.macdSlow},${frame.macdSignal})', 'Signal', 'Hist'],
        _ => <String>[],
      };
      final colors = switch (frame.indicator) {
        ChartIndicator.sma => [gold],
        ChartIndicator.ema => [accent],
        ChartIndicator.bollinger => [gold, accent, accent],
        ChartIndicator.rsi => [violet],
        ChartIndicator.macd => [accent, gold, frame.axis],
        _ => <Color>[],
      };
      if (oscillator) {
        if (isRsi) {
          canvas.drawRect(Rect.fromLTRB(region.left, yFor(70), region.right, yFor(30)), Paint()..color = violet.withAlpha(20));
        }
        final levels = isRsi ? [100.0, 70.0, 50.0, 30.0, 0.0] : [hi, 0.0, lo];
        for (var i = 0; i < levels.length; i++) {
          final v = levels[i];
          final y = yFor(v);
          canvas.drawLine(Offset(region.left, y), Offset(region.right, y), Paint()..color = frame.grid..strokeWidth = 1);
          _paintCachedLabel(canvas, _yLabels, 5 + i, isRsi ? v.toStringAsFixed(0) : (v / 100).toStringAsFixed(2), Offset(region.right + 6, y - 5), frame.axisStyle);
        }
      }
      canvas.save();
      canvas.clipRect(region);
      if (frame.indicator == ChartIndicator.bollinger) {
        final indices = [for (var i = start; i < end; i++) if (valueAt(1,i) != null && valueAt(2,i) != null) i];
        if (indices.length > 1) {
          final band = Path()..moveTo(xFor(indices.first), yFor(valueAt(1, indices.first)!));
          for (final i in indices.skip(1)) { band.lineTo(xFor(i), yFor(valueAt(1,i)!)); }
          for (final i in indices.reversed) { band.lineTo(xFor(i), yFor(valueAt(2,i)!)); }
          band.close();
          canvas.drawPath(band, Paint()..color = accent.withAlpha(20));
        }
      }
      if (frame.indicator == ChartIndicator.macd) {
        for (var i = start; i < end; i++) {
          final v = valueAt(2,i);
          if (v == null) continue;
          canvas.drawRect(Rect.fromLTRB(xFor(i)-slot*.3, math.min(yFor(0), yFor(v)), xFor(i)+slot*.3, math.max(yFor(0), yFor(v))), Paint()..color = (v >= 0 ? frame.up : frame.down).withAlpha(120));
        }
      }
      final lineCount = frame.indicator == ChartIndicator.macd ? 2 : lines.length;
      for (var j = 0; j < lineCount; j++) {
        final path = Path();
        var started = false;
        for (var i = start; i < end; i++) {
          final v = valueAt(j,i);
          if (v == null || !v.isFinite) { started = false; continue; }
          if (started) { path.lineTo(xFor(i), yFor(v)); }
          else { path.moveTo(xFor(i), yFor(v)); started = true; }
        }
        canvas.drawPath(path, Paint()..color = colors[j]..strokeWidth = 1.5..style = PaintingStyle.stroke);
        final last = valueAt(j, end - 1);
        if (last != null && last.isFinite) {
          canvas.drawCircle(Offset(xFor(end - 1), yFor(last)), 2.0,
            Paint()..color = colors[j]);
        }
      }
      if (oscillator && selected != null && selected >= start && selected < end) {
        canvas.drawLine(Offset(xFor(selected), region.top), Offset(xFor(selected), region.bottom), Paint()..color = frame.axis.withAlpha(150));
      }
      canvas.restore();
      // Oscillator legend uses its own header; price overlays use a reserved header above the plot.
      final legend = TextPainter(text: TextSpan(children: [for (var j=0; j<names.length; j++) TextSpan(text: '${names[j]} ${number(valueAt(j,index))}  ', style: frame.axisStyle.copyWith(color: colors[j], fontSize: 9))]), textDirection: ui.TextDirection.ltr, maxLines: 1, ellipsis: '…')..layout(maxWidth: region.width);
      legend.paint(canvas, Offset(region.left, oscillator ? region.top - 19 : 0));
      legend.dispose();
    }
    if(!frame.private){
      canvas.save(); canvas.clipRect(plot);
      for(final line in overlays) {
        final path=Path(); var started=false;
        for(var i=start;i<end;i++) { final v=line[frame.historicalStart+i];
          if(v==null || !v.isFinite){started=false;continue;}
          final x=viewport.center(i,plot.width), y=plot.top+(maxP-v)/range*plot.height;
          if(started){path.lineTo(x,y);}else{path.moveTo(x,y);started=true;}
        }
        canvas.drawPath(path,Paint()..color=(identical(line,_smaOverlay)?gold:accent)..style=PaintingStyle.stroke..strokeWidth=1.3);
      }
      double? xForAnchor(ChartAnchor a) {
        final date=ChartMarketClock.sessionDate(a.time);
        for(var i=0;i<frame.length;i++) {
          final time=frame.at(i).startedAt;
          if(frame.isIntraday ? time==(frame.interval==1?a.time:ChartMarketClock.intervalStart(a.time,frame.interval)) : ChartMarketClock.sessionDate(time)==date) return viewport.center(i,plot.width);
        }
        return null;
      }
      double yForAnchor(ChartAnchor a)=>plot.top+(maxP-a.price)/range*plot.height;
      final pen=Paint()..color=violet..strokeWidth=1.4..style=PaintingStyle.stroke;
      for(final d in frame.drawings) {
        final x1=xForAnchor(d.first), x2=xForAnchor(d.second), y1=yForAnchor(d.first), y2=yForAnchor(d.second);
        switch(d.kind) {
          case ChartDrawingKind.horizontal: canvas.drawLine(Offset(0,y1),Offset(plot.right,y1),pen); break;
          case ChartDrawingKind.vertical: if(x1!=null)canvas.drawLine(Offset(x1,plot.top),Offset(x1,plot.bottom),pen); break;
          case ChartDrawingKind.trend: if(x1!=null && x2!=null)canvas.drawLine(Offset(x1,y1),Offset(x2,y2),pen); break;
          case ChartDrawingKind.rectangle: if(x1!=null && x2!=null)canvas.drawRect(Rect.fromPoints(Offset(x1,y1),Offset(x2,y2)),pen); break;
          case ChartDrawingKind.fibonacci: if(x1!=null && x2!=null) {for(final ratio in ChartDrawing.fibLevels){final y=y1+(y2-y1)*ratio;canvas.drawLine(Offset(math.min(x1,x2),y),Offset(math.max(x1,x2),y),pen);}} break;
        }
      }
      canvas.restore();
      final drawing=frame.drawing;
      if(drawing!=null && drawing>=minP && drawing<=maxP){
        final y=plot.top+(maxP-drawing)/range*plot.height;
        canvas.drawLine(Offset(plot.left,y),Offset(plot.right,y),Paint()..color=frame.axis..strokeWidth=1.5);
      }
      for(final marker in frame.markers){
        for(var i=start;i<end;i++){
          final candle=frame.at(i);
          final endTime=frame.isIntraday ? candle.startedAt.add(Duration(minutes:frame.interval)) : ChartMarketClock.dayStart(candle.startedAt).add(const Duration(days:1));
          if(marker.time.isBefore(candle.startedAt)||!marker.time.isBefore(endTime))continue;
          // Mark the actual execution price only when it is within the visible scale.
          if(marker.price<minP||marker.price>maxP)break;
          final x=plot.left+viewport.center(i, plot.width),y=plot.top+(maxP-marker.price)/range*plot.height;
          final path=Path()..moveTo(x,y+(marker.buy?-5:5))..lineTo(x-4,y+(marker.buy?4:-4))..lineTo(x+4,y+(marker.buy?4:-4))..close();
          canvas.drawPath(path,Paint()..color=marker.buy?frame.up:frame.down);
          break;
        }
      }
    }
    if (ltp != null) {
      final y = plot.top + (maxP - ltp) / range * plot.height;
      _overlayPaint.color = frame.lastPrice;
      var x = plot.left;
      while (x < plot.right) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 4, plot.right), y),
          _overlayPaint,
        );
        x += 8;
      }
      final label = frame.private ? '••••' : (ltp / 100).toStringAsFixed(2);
      _ltpLabel?.dispose();
      _ltpLabel = TextPainter(
        text: TextSpan(
          text: label,
          style: frame.axisStyle.copyWith(color: Colors.white),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(plot.right + 2, y - 8, _ltpLabel!.width + 8, 16),
        const Radius.circular(3),
      );
      canvas.drawRRect(box, _overlayPaint);
      _ltpLabel!.paint(canvas, Offset(plot.right + 6, y - 7));
    }
    // Include both endpoints so a new live session cannot be hidden behind
    // the previous date label. Positions still share candle slot centres.
    final labelCount = math.min(5, end - start);
    for (var j = 0; j < labelCount; j++) {
      final i = labelCount == 1 ? end - 1 :
          start + ((end - start - 1) * j / (labelCount - 1)).round();
      final candle = frame.at(i);
      final localTime = ChartMarketClock.ist(candle.startedAt);
      final x = plot.left + viewport.center(i, plot.width);
      final offsetX = (x - 18).clamp(plot.left, math.max(plot.left, plot.right - 38)).toDouble();
      _paintCachedLabel(canvas, _xLabels, j,
        frame.isIntraday ? FundFormat.time(localTime) : FundFormat.axisDate(localTime),
        Offset(offsetX, plot.bottom + volumeHeight + oscillatorHeight + 4), frame.axisStyle);
    }
    final inspected = frame.inspectedIndex;
    if (inspected != null) {
      final local = inspected - start;
      if (local >= 0 && local < end - start) {
        final x = plot.left + viewport.center(inspected, plot.width);
        _overlayPaint.color = frame.axis;
        canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), _overlayPaint);
        final y=plot.top+(maxP-frame.at(inspected).closeMinor)/range*plot.height;
        canvas.drawLine(Offset(plot.left,y),Offset(plot.right,y),_overlayPaint);
      }
    }
  }

  void _paintCachedLabel(
    Canvas canvas,
    List<TextPainter> cache,
    int index,
    String text,
    Offset offset,
    TextStyle style,
  ) {
    while (cache.length <= index) {
      cache.add(
        TextPainter(textDirection: ui.TextDirection.ltr),
      );
    }
    final painter = cache[index];
    final current = painter.text;
    if (current is! TextSpan || current.text != text || current.style != style) {
      painter.text = TextSpan(text: text, style: style);
      painter.layout();
    }
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

