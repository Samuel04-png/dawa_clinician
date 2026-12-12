import 'dart:math' as math;

import 'package:flutter/material.dart';

import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/who_growth.dart';

// Shared chart: keep identical in DawaMom and DawaClinician apart from the
// palette each app passes in from its own design tokens.

@immutable
class GrowthChartPalette {
  const GrowthChartPalette({
    required this.median,
    required this.reference,
    required this.severe,
    required this.band,
    required this.point,
    required this.grid,
    required this.label,
    required this.surface,
  });

  final Color median;
  final Color reference;
  final Color severe;
  final Color band;
  final Color point;
  final Color grid;
  final Color label;
  final Color surface;
}

/// One child's values against the WHO reference: median, ±2 SD and −3 SD,
/// with the healthy band (−2 to +2 SD) lightly shaded.
///
/// Age-based indicators chart by age in months; weight-for-length and
/// weight-for-height chart by length or height in cm.
class GrowthChart extends StatelessWidget {
  const GrowthChart({
    super.key,
    required this.reference,
    required this.sex,
    required this.indicator,
    required this.points,
    required this.palette,
    required this.semanticLabel,
    this.height = 220,
  });

  final WhoGrowthReference reference;
  final ChildSex sex;
  final GrowthIndicator indicator;

  /// (x, value) pairs, oldest first. x is age in days, or length/height in cm
  /// for [GrowthIndicator.weightForLength] and [GrowthIndicator.weightForHeight].
  final List<(double, double)> points;
  final GrowthChartPalette palette;
  final String semanticLabel;
  final double height;

  @override
  Widget build(BuildContext context) {
    final axis = indicator.byLength ? _lengthAxis() : _ageAxis();
    List<(double, double)> line(double z) => reference.curve(indicator, sex, z,
        fromX: axis.min, toX: axis.max, step: axis.step);
    final textScale = MediaQuery.textScalerOf(context);
    return Semantics(
      label: semanticLabel,
      image: true,
      child: ExcludeSemantics(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(
            painter: _GrowthChartPainter(
              median: line(0),
              sd2: line(2),
              sd2neg: line(-2),
              sd3neg: line(-3),
              points: points,
              axis: axis,
              palette: palette,
              unit: indicator.unit,
              labelSize: textScale.scale(10).clamp(10, 14).toDouble(),
              fontFamily: DefaultTextStyle.of(context).style.fontFamily,
            ),
          ),
        ),
      ),
    );
  }

  _ChartAxis _ageAxis() {
    const daysPerMonth = 30.4375;
    final lastAge =
        points.isEmpty ? 0.0 : points.map((p) => p.$1).reduce(math.max);
    // Show the child's span with some room ahead, in whole quarters, max 60 months.
    final monthsShown =
        (((lastAge / daysPerMonth) + 3) / 3).ceil().clamp(2, 20) * 3;
    final maxDays = math.min(1856.0, monthsShown * daysPerMonth);
    final monthStep = monthsShown <= 12
        ? 3
        : monthsShown <= 24
            ? 6
            : 12;
    return _ChartAxis(
      min: 0,
      max: maxDays,
      step: maxDays <= 400 ? 7 : 30,
      ticks: [
        for (var month = 0; month <= monthsShown; month += monthStep)
          (month * daysPerMonth, '$month'),
      ],
      title: 'age in months',
    );
  }

  _ChartAxis _lengthAxis() {
    final (tableMin, tableMax) = reference.range(indicator, sex);
    var low = tableMin;
    var high = tableMax;
    if (points.isNotEmpty) {
      final xs = points.map((p) => p.$1);
      // About 10 cm either side of the child's measurements, on 5 cm lines.
      low = math.max(tableMin, ((xs.reduce(math.min) - 10) / 5).floor() * 5.0);
      high = math.min(tableMax, ((xs.reduce(math.max) + 10) / 5).ceil() * 5.0);
      if (high - low < 20) high = math.min(tableMax, low + 20);
    }
    final tickStep = high - low <= 40 ? 5.0 : 10.0;
    final firstTick = (low / tickStep).ceil() * tickStep;
    return _ChartAxis(
      min: low,
      max: high,
      step: 0.5,
      ticks: [
        for (var x = firstTick; x <= high + 1e-9; x += tickStep)
          (x, x.toStringAsFixed(0)),
      ],
      title: indicator == GrowthIndicator.weightForHeight
          ? 'height in cm'
          : 'length in cm',
    );
  }
}

@immutable
class _ChartAxis {
  const _ChartAxis({
    required this.min,
    required this.max,
    required this.step,
    required this.ticks,
    required this.title,
  });

  final double min;
  final double max;

  /// Spacing of the reference-curve samples.
  final double step;
  final List<(double, String)> ticks;
  final String title;
}

class _GrowthChartPainter extends CustomPainter {
  _GrowthChartPainter({
    required this.median,
    required this.sd2,
    required this.sd2neg,
    required this.sd3neg,
    required this.points,
    required this.axis,
    required this.palette,
    required this.unit,
    required this.labelSize,
    this.fontFamily,
  });

  final String? fontFamily;
  final List<(double, double)> median, sd2, sd2neg, sd3neg, points;
  final _ChartAxis axis;
  final GrowthChartPalette palette;
  final String unit;
  final double labelSize;

  @override
  void paint(Canvas canvas, Size size) {
    if (median.isEmpty) return;
    final left = labelSize * 3.2;
    final bottom = labelSize * 3.6;
    final plot = Rect.fromLTRB(
        left, labelSize * 2, size.width - 8, size.height - bottom);
    final values = [
      ...sd3neg.map((p) => p.$2),
      ...sd2.map((p) => p.$2),
      ...points.map((p) => p.$2),
    ];
    var minY = values.reduce(math.min);
    var maxY = values.reduce(math.max);
    final pad = (maxY - minY) * .06;
    minY = math.max(0, minY - pad);
    maxY += pad;

    Offset at(double x, double y) => Offset(
          plot.left + (x - axis.min) / (axis.max - axis.min) * plot.width,
          plot.bottom - (y - minY) / (maxY - minY) * plot.height,
        );

    // Grid and axis labels.
    final grid = Paint()
      ..color = palette.grid
      ..strokeWidth = 1;
    final ySteps = 4;
    for (var i = 0; i <= ySteps; i++) {
      final y = minY + (maxY - minY) * i / ySteps;
      final p = at(0, y);
      canvas.drawLine(Offset(plot.left, p.dy), Offset(plot.right, p.dy), grid);
      _text(canvas, y.toStringAsFixed(maxY - minY < 10 ? 1 : 0),
          Offset(plot.left - 6, p.dy),
          align: TextAlign.right);
    }
    for (final (x, label) in axis.ticks) {
      final p = at(x, minY);
      canvas.drawLine(Offset(p.dx, plot.top), Offset(p.dx, plot.bottom), grid);
      _text(canvas, label, Offset(p.dx, plot.bottom + labelSize * .9),
          align: TextAlign.center);
    }
    _text(canvas, axis.title, Offset(plot.right, plot.bottom + labelSize * 2.5),
        align: TextAlign.right);
    _text(canvas, unit, Offset(plot.left - 6, plot.top - labelSize * 1.2),
        align: TextAlign.right);

    // Healthy band between −2 and +2 SD.
    final band = Path()
      ..moveTo(
          at(sd2.first.$1, sd2.first.$2).dx, at(sd2.first.$1, sd2.first.$2).dy);
    for (final p in sd2) {
      final o = at(p.$1, p.$2);
      band.lineTo(o.dx, o.dy);
    }
    for (final p in sd2neg.reversed) {
      final o = at(p.$1, p.$2);
      band.lineTo(o.dx, o.dy);
    }
    band.close();
    canvas.save();
    canvas.clipRect(plot);
    canvas.drawPath(band, Paint()..color = palette.band);

    void curve(List<(double, double)> line, Color color, double width,
        {bool dashed = false}) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = width
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final path = Path();
      for (var i = 0; i < line.length; i++) {
        final o = at(line[i].$1, line[i].$2);
        if (i == 0) {
          path.moveTo(o.dx, o.dy);
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      if (!dashed) {
        canvas.drawPath(path, paint);
        return;
      }
      for (final metric in path.computeMetrics()) {
        for (var d = 0.0; d < metric.length; d += 9) {
          canvas.drawPath(
              metric.extractPath(d, math.min(d + 5, metric.length)), paint);
        }
      }
    }

    curve(sd3neg, palette.severe, 1.4, dashed: true);
    curve(sd2neg, palette.reference, 1.4);
    curve(sd2, palette.reference.withValues(alpha: .55), 1.2);
    curve(median, palette.median, 2);

    if (points.isNotEmpty) {
      final childLine = Paint()
        ..color = palette.point
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var i = 0; i < points.length; i++) {
        final o = at(points[i].$1, points[i].$2);
        if (i == 0) {
          path.moveTo(o.dx, o.dy);
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      canvas.drawPath(path, childLine);
      for (final p in points) {
        final o = at(p.$1, p.$2);
        canvas.drawCircle(o, 5, Paint()..color = palette.surface);
        canvas.drawCircle(o, 3.6, Paint()..color = palette.point);
      }
    }
    canvas.restore();
  }

  void _text(Canvas canvas, String text, Offset anchor,
      {TextAlign align = TextAlign.left}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: palette.label,
          fontSize: labelSize,
          fontFamily: fontFamily,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = switch (align) {
      TextAlign.right => anchor.dx - painter.width,
      TextAlign.center => anchor.dx - painter.width / 2,
      _ => anchor.dx,
    };
    painter.paint(canvas, Offset(dx, anchor.dy - painter.height / 2));
  }

  @override
  bool shouldRepaint(_GrowthChartPainter old) =>
      old.points != points ||
      old.axis.min != axis.min ||
      old.axis.max != axis.max ||
      old.median != median ||
      old.palette != palette;
}

/// A short legend row used under the chart in both apps.
class GrowthChartLegend extends StatelessWidget {
  const GrowthChartLegend(
      {super.key, required this.palette, required this.style});

  final GrowthChartPalette palette;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 14,
        runSpacing: 6,
        children: [
          _item(palette.point, 'Your child', dot: true),
          _item(palette.median, 'Median'),
          _item(palette.reference, '−2 SD'),
          _item(palette.severe, '−3 SD'),
        ],
      );

  Widget _item(Color color, String label, {bool dot = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: dot ? 9 : 16,
            height: dot ? 9 : 3,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(dot ? 5 : 2),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: style),
        ],
      );
}

/// Plain name of a growth chart.
String growthChartTitle(GrowthIndicator indicator) => switch (indicator) {
      GrowthIndicator.weightForAge => 'Weight-for-age',
      GrowthIndicator.lengthHeightForAge => 'Length/height-for-age',
      GrowthIndicator.weightForLength => 'Weight-for-length',
      GrowthIndicator.weightForHeight => 'Weight-for-height',
      GrowthIndicator.headCircumferenceForAge => 'Head circumference-for-age',
      GrowthIndicator.bmiForAge => 'BMI-for-age',
    };

/// The point one measurement adds to a chart, or null when it has no value
/// for it. Weight-for-length takes only measurements under 24 months and
/// weight-for-height only those from 24 months, as WHO charts them.
(double, double)? growthChartPoint(
  GrowthIndicator indicator,
  GrowthMeasurement measurement,
  GrowthAssessment assessment,
) {
  final age = assessment.ageDays.toDouble();
  final length = assessment.adjustedLengthCm;
  final weight = measurement.weightKg;
  return switch (indicator) {
    GrowthIndicator.weightForAge => weight == null ? null : (age, weight),
    GrowthIndicator.lengthHeightForAge => length == null ? null : (age, length),
    GrowthIndicator.headCircumferenceForAge =>
      measurement.headCircumferenceCm == null
          ? null
          : (age, measurement.headCircumferenceCm!),
    GrowthIndicator.bmiForAge =>
      assessment.bmi == null ? null : (age, assessment.bmi!),
    GrowthIndicator.weightForLength ||
    GrowthIndicator.weightForHeight =>
      weight == null || length == null || assessment.whzIndicator != indicator
          ? null
          : (length, weight),
  };
}
