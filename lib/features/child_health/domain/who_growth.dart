import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'child_records.dart';

// Shared growth rules: keep identical in DawaMom and DawaClinician
// (lib/features/child_health/domain/who_growth.dart).
//
// Reference data: WHO Child Growth Standards (2006), z-score expanded tables,
// downloaded from cdn.who.int on 2026-11-30 and bundled as
// assets/who_growth/who_growth_lms.json (see docs for source checksums).

enum GrowthIndicator {
  /// Weight-for-age (WAZ), by age in days, 0 to 1856 days.
  weightForAge,

  /// Length/height-for-age (HAZ), by age in days. The table itself switches
  /// from recumbent length to standing height at 731 days.
  lengthHeightForAge,

  /// Weight-for-length (WHZ under 24 months), 45 to 110 cm, lying.
  weightForLength,

  /// Weight-for-height (WHZ from 24 months), 65 to 120 cm, standing.
  weightForHeight,

  /// Head circumference-for-age (HCZ), by age in days, 0 to 1856 days.
  headCircumferenceForAge,

  /// BMI-for-age (BAZ), by age in days, 0 to 1856 days. WHO computes BMI
  /// from recumbent length before 731 days and standing height after.
  bmiForAge,
}

extension GrowthIndicatorInfo on GrowthIndicator {
  /// Charted against length or height (cm) rather than age.
  bool get byLength =>
      this == GrowthIndicator.weightForLength ||
      this == GrowthIndicator.weightForHeight;

  /// Weight-based indicators use WHO's restricted application beyond ±3 SD.
  bool get weightBased =>
      this != GrowthIndicator.lengthHeightForAge &&
      this != GrowthIndicator.headCircumferenceForAge;

  String get unit => switch (this) {
        GrowthIndicator.weightForAge ||
        GrowthIndicator.weightForLength ||
        GrowthIndicator.weightForHeight =>
          'kg',
        GrowthIndicator.bmiForAge => 'kg/m²',
        _ => 'cm',
      };
}

/// Thresholds used for flags and plain-language status. Kept as configuration.
/// MUAC zones MUST be verified against Zambia IMAM guidance before release.
abstract final class GrowthThresholds {
  static const below = -2.0;
  static const severe = -3.0;
  static const muacRedBelowCm = 11.5;
  static const muacYellowBelowCm = 12.5;

  /// WHO: above +2 SD weight-for-length/height or BMI-for-age is overweight,
  /// above +3 SD obese.
  static const above = 2.0;
  static const severeAbove = 3.0;

  /// MUAC screening applies from 6 to 59 months.
  static const muacFromMonths = 6;
  static const muacUntilMonths = 60;

  /// WHO: under 24 months length is measured lying; from 24 months, standing.
  static const lengthToHeightAgeDays = 731;

  /// WHO adjustment between recumbent length and standing height.
  static const lyingStandingDifferenceCm = 0.7;
}

@immutable
class LmsPoint {
  const LmsPoint(this.l, this.m, this.s);

  final double l;
  final double m;
  final double s;

  double zFor(double value) {
    if (l.abs() < 1e-9) return math.log(value / m) / s;
    return (math.pow(value / m, l) - 1) / (l * s);
  }

  double valueAt(double z) {
    if (l.abs() < 1e-9) return m * math.exp(s * z);
    return m * math.pow(1 + l * s * z, 1 / l).toDouble();
  }
}

/// The bundled WHO LMS tables and the z-score method used by WHO Anthro.
class WhoGrowthReference {
  WhoGrowthReference._(this._tables, this.version);

  static const assetPath = 'assets/who_growth/who_growth_lms.json';
  static Future<WhoGrowthReference>? _cached;

  /// Loads once per app session from the asset bundle.
  static Future<WhoGrowthReference> load([AssetBundle? bundle]) =>
      _cached ??= (bundle ?? rootBundle).loadString(assetPath).then((text) =>
          WhoGrowthReference.fromJson(
              jsonDecode(text) as Map<String, dynamic>));

  factory WhoGrowthReference.fromJson(Map<String, dynamic> json) {
    const keys = {
      'wfa': GrowthIndicator.weightForAge,
      'lhfa': GrowthIndicator.lengthHeightForAge,
      'wfl': GrowthIndicator.weightForLength,
      'wfh': GrowthIndicator.weightForHeight,
      'hcfa': GrowthIndicator.headCircumferenceForAge,
      'bfa': GrowthIndicator.bmiForAge,
    };
    final tables = <GrowthIndicator, Map<ChildSex, Map<int, LmsPoint>>>{};
    final raw = json['tables'] as Map<String, dynamic>;
    for (final entry in keys.entries) {
      final bySex = raw[entry.key] as Map<String, dynamic>;
      tables[entry.value] = {
        for (final sex in ChildSex.values)
          sex: {
            for (final row in (bySex[sex.name] as List).cast<List>())
              _key(entry.value, (row[0] as num).toDouble()): LmsPoint(
                (row[1] as num).toDouble(),
                (row[2] as num).toDouble(),
                (row[3] as num).toDouble(),
              ),
          },
      };
    }
    return WhoGrowthReference._(tables, json['version']?.toString() ?? '');
  }

  final Map<GrowthIndicator, Map<ChildSex, Map<int, LmsPoint>>> _tables;
  final String version;

  static bool _byLength(GrowthIndicator indicator) => indicator.byLength;

  /// Age tables are keyed by whole days, length tables by tenths of a cm.
  static int _key(GrowthIndicator indicator, double x) =>
      _byLength(indicator) ? (x * 10).round() : x.round();

  (double, double) range(GrowthIndicator indicator, ChildSex sex) {
    final keys = _tables[indicator]![sex]!.keys;
    final scale = _byLength(indicator) ? 10.0 : 1.0;
    return (keys.reduce(math.min) / scale, keys.reduce(math.max) / scale);
  }

  /// LMS at an age (days) or a length/height (cm). Lengths between the 0.1 cm
  /// rows are interpolated linearly, as WHO Anthro does.
  LmsPoint? lms(GrowthIndicator indicator, ChildSex sex, double x) {
    final table = _tables[indicator]![sex]!;
    if (!_byLength(indicator)) return table[x.round()];
    final tenths = x * 10;
    final low = tenths.floor();
    final high = tenths.ceil();
    final a = table[low];
    final b = table[high];
    if (a == null || b == null) return null;
    if (low == high) return a;
    final t = tenths - low;
    return LmsPoint(
      a.l + (b.l - a.l) * t,
      a.m + (b.m - a.m) * t,
      a.s + (b.s - a.s) * t,
    );
  }

  /// WHO z-score. Weight-based indicators use WHO's restricted application
  /// beyond ±3 SD, where the distance between SD lines is held constant.
  double? zScore(
      GrowthIndicator indicator, ChildSex sex, double x, double value) {
    final point = lms(indicator, sex, x);
    if (point == null || value <= 0) return null;
    final z = point.zFor(value);
    if (!indicator.weightBased || z.abs() <= 3) return z;
    if (z > 3) {
      final sd3 = point.valueAt(3);
      final sd23 = sd3 - point.valueAt(2);
      return 3 + (value - sd3) / sd23;
    }
    final sd3neg = point.valueAt(-3);
    final sd23neg = point.valueAt(-2) - sd3neg;
    return -3 + (value - sd3neg) / sd23neg;
  }

  /// A reference curve (for example the median or −2 SD) for charting.
  List<(double, double)> curve(
    GrowthIndicator indicator,
    ChildSex sex,
    double z, {
    required double fromX,
    required double toX,
    double step = 7,
  }) {
    final points = <(double, double)>[];
    for (var x = fromX; x <= toX + 1e-9; x += step) {
      final point = lms(indicator, sex, x);
      if (point != null) points.add((x, point.valueAt(z)));
    }
    return points;
  }
}

enum MuacZone { red, yellow, green }

MuacZone? muacZone(double? muacCm, int ageMonths) {
  if (muacCm == null) return null;
  if (ageMonths < GrowthThresholds.muacFromMonths ||
      ageMonths >= GrowthThresholds.muacUntilMonths) {
    return null;
  }
  if (muacCm < GrowthThresholds.muacRedBelowCm) return MuacZone.red;
  if (muacCm < GrowthThresholds.muacYellowBelowCm) return MuacZone.yellow;
  return MuacZone.green;
}

enum GrowthFlagKind {
  underweight,
  stunted,
  wasted,
  overweight,
  headSmall,
  headLarge
}

@immutable
class GrowthFlag {
  const GrowthFlag(this.kind, {required this.severe});

  final GrowthFlagKind kind;
  final bool severe;

  String get label => switch (kind) {
        GrowthFlagKind.underweight =>
          severe ? 'Severely underweight' : 'Underweight',
        GrowthFlagKind.stunted => severe ? 'Severely stunted' : 'Stunted',
        GrowthFlagKind.wasted => severe ? 'Severely wasted' : 'Wasted',
        GrowthFlagKind.overweight => severe ? 'Obese' : 'Overweight',
        GrowthFlagKind.headSmall => severe
            ? 'Head circumference below −3 SD'
            : 'Head circumference below −2 SD',
        GrowthFlagKind.headLarge => severe
            ? 'Head circumference above +3 SD'
            : 'Head circumference above +2 SD',
      };
}

/// Everything derived from one measurement. It does not diagnose; it compares
/// against the WHO reference.
@immutable
class GrowthAssessment {
  const GrowthAssessment({
    required this.ageDays,
    this.waz,
    this.haz,
    this.whz,
    this.whzIndicator,
    this.hcz,
    this.baz,
    this.bmi,
    this.adjustedLengthCm,
    this.muac,
  });

  final int ageDays;
  final double? waz;
  final double? haz;
  final double? whz;
  final GrowthIndicator? whzIndicator;

  /// Head circumference-for-age.
  final double? hcz;

  /// BMI-for-age, and the BMI (kg/m²) it was computed from.
  final double? baz;
  final double? bmi;

  /// Length/height after the WHO ±0.7 cm lying/standing adjustment.
  final double? adjustedLengthCm;
  final MuacZone? muac;

  List<GrowthFlag> get flags => [
        if (waz != null && waz! < GrowthThresholds.below)
          GrowthFlag(GrowthFlagKind.underweight,
              severe: waz! < GrowthThresholds.severe),
        if (haz != null && haz! < GrowthThresholds.below)
          GrowthFlag(GrowthFlagKind.stunted,
              severe: haz! < GrowthThresholds.severe),
        if (whz != null && whz! < GrowthThresholds.below)
          GrowthFlag(GrowthFlagKind.wasted,
              severe: whz! < GrowthThresholds.severe),
        if (_overweightZ != null && _overweightZ! > GrowthThresholds.above)
          GrowthFlag(GrowthFlagKind.overweight,
              severe: _overweightZ! > GrowthThresholds.severeAbove),
        if (hcz != null && hcz! < GrowthThresholds.below)
          GrowthFlag(GrowthFlagKind.headSmall,
              severe: hcz! < GrowthThresholds.severe),
        if (hcz != null && hcz! > GrowthThresholds.above)
          GrowthFlag(GrowthFlagKind.headLarge,
              severe: hcz! > GrowthThresholds.severeAbove),
      ];

  /// WHO uses weight-for-length/height for overweight; BMI-for-age when
  /// weight-for-length/height is out of table range.
  double? get _overweightZ => whz ?? baz;

  bool get withinReference =>
      flags.isEmpty && muac != MuacZone.red && muac != MuacZone.yellow;

  /// The lowest z-score, used for the mother's plain-language status.
  double? get lowest {
    final values = [waz, haz, whz].whereType<double>();
    return values.isEmpty ? null : values.reduce(math.min);
  }

  static GrowthAssessment of({
    required ChildProfile child,
    required GrowthMeasurement measurement,
    required WhoGrowthReference reference,
  }) {
    final dob = child.dateOfBirth;
    final ageDays = measurement.measuredOn
        .difference(
          DateTime(dob.year, dob.month, dob.day),
        )
        .inDays;
    final underTwo = ageDays < GrowthThresholds.lengthToHeightAgeDays;
    double? length = measurement.lengthHeightCm;
    if (length != null) {
      final position = measurement.position ??
          (underTwo ? MeasurementPosition.lying : MeasurementPosition.standing);
      if (underTwo && position == MeasurementPosition.standing) {
        length += GrowthThresholds.lyingStandingDifferenceCm;
      } else if (!underTwo && position == MeasurementPosition.lying) {
        length -= GrowthThresholds.lyingStandingDifferenceCm;
      }
    }
    final inRange = ageDays >= 0 && ageDays <= 1856;
    final weight = measurement.weightKg;
    final whzIndicator = underTwo
        ? GrowthIndicator.weightForLength
        : GrowthIndicator.weightForHeight;
    final months = _completedMonths(dob, measurement.measuredOn);
    final head = measurement.headCircumferenceCm;
    final bmi = weight != null && length != null && length > 0
        ? weight / ((length / 100) * (length / 100))
        : null;
    return GrowthAssessment(
      ageDays: ageDays,
      waz: inRange && weight != null
          ? reference.zScore(GrowthIndicator.weightForAge, child.sex,
              ageDays.toDouble(), weight)
          : null,
      haz: inRange && length != null
          ? reference.zScore(GrowthIndicator.lengthHeightForAge, child.sex,
              ageDays.toDouble(), length)
          : null,
      whz: inRange && weight != null && length != null
          ? reference.zScore(whzIndicator, child.sex, length, weight)
          : null,
      whzIndicator: length == null ? null : whzIndicator,
      hcz: inRange && head != null
          ? reference.zScore(GrowthIndicator.headCircumferenceForAge, child.sex,
              ageDays.toDouble(), head)
          : null,
      baz: inRange && bmi != null
          ? reference.zScore(
              GrowthIndicator.bmiForAge, child.sex, ageDays.toDouble(), bmi)
          : null,
      bmi: bmi,
      adjustedLengthCm: length,
      muac: muacZone(measurement.muacCm, months),
    );
  }

  static int _completedMonths(DateTime dob, DateTime on) {
    var months = (on.year - dob.year) * 12 + on.month - dob.month;
    if (on.day < dob.day) months -= 1;
    return months < 0 ? 0 : months;
  }
}

/// Calm wording for the mother. Never a diagnosis.
enum MotherGrowthStatus {
  growingWell,
  belowRange,
  wellBelowRange,
  notEnoughData
}

MotherGrowthStatus motherGrowthStatus(GrowthAssessment? assessment) {
  final lowest = assessment?.lowest;
  if (lowest == null) return MotherGrowthStatus.notEnoughData;
  if (lowest < GrowthThresholds.severe)
    return MotherGrowthStatus.wellBelowRange;
  if (lowest < GrowthThresholds.below) return MotherGrowthStatus.belowRange;
  return MotherGrowthStatus.growingWell;
}
