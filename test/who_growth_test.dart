import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:flutter_test/flutter_test.dart';

// Shared test: keep identical (except the package import) in both apps.

void main() {
  final reference = WhoGrowthReference.fromJson(
    jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync())
        as Map<String, dynamic>,
  );
  final vectors = (jsonDecode(
    File('test/fixtures/who_growth_reference_vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>)['vectors'] as List;

  const indicators = {
    'wfa': GrowthIndicator.weightForAge,
    'lhfa': GrowthIndicator.lengthHeightForAge,
    'wfl': GrowthIndicator.weightForLength,
    'wfh': GrowthIndicator.weightForHeight,
    'hcfa': GrowthIndicator.headCircumferenceForAge,
    'bfa': GrowthIndicator.bmiForAge,
  };

  test('bundles the full WHO tables for both sexes', () {
    for (final sex in ChildSex.values) {
      expect(reference.range(GrowthIndicator.weightForAge, sex), (0.0, 1856.0));
      expect(reference.range(GrowthIndicator.lengthHeightForAge, sex), (0.0, 1856.0));
      expect(reference.range(GrowthIndicator.weightForLength, sex), (45.0, 110.0));
      expect(reference.range(GrowthIndicator.weightForHeight, sex), (65.0, 120.0));
      expect(reference.range(GrowthIndicator.headCircumferenceForAge, sex), (0.0, 1856.0));
      expect(reference.range(GrowthIndicator.bmiForAge, sex), (0.0, 1856.0));
    }
  });

  test('reproduces WHO published SD values (WAZ, HAZ, WFL, WFH, HCZ, BAZ)', () {
    expect(vectors.length, greaterThan(250));
    expect(vectors.map((v) => (v as Map)['indicator']).toSet(), indicators.keys.toSet());
    for (final raw in vectors) {
      final v = raw as Map<String, dynamic>;
      final indicator = indicators[v['indicator']]!;
      final sex = v['sex'] == 'male' ? ChildSex.male : ChildSex.female;
      final x = (v['x'] as num).toDouble();
      for (final (key, expected) in const [
        ('sd3neg', -3.0),
        ('sd2neg', -2.0),
        ('sd0', 0.0),
        ('sd2', 2.0),
        ('sd3', 3.0),
      ]) {
        final z = reference.zScore(indicator, sex, x, (v[key] as num).toDouble());
        // WHO publishes SD values to 3 decimals, hence the tolerance.
        expect(z, closeTo(expected, 0.02),
            reason: '${v['indicator']} ${v['sex']} x=$x $key');
      }
    }
  });

  test('known WHO points: boys at birth and girls at 12 months', () {
    // Boys, day 0: WFA median 3.3464 kg, −2 SD 2.459 kg.
    expect(reference.zScore(GrowthIndicator.weightForAge, ChildSex.male, 0, 3.3464),
        closeTo(0, 1e-6));
    expect(reference.zScore(GrowthIndicator.weightForAge, ChildSex.male, 0, 2.459),
        closeTo(-2, 0.01));
    // Girls, day 365: LHFA median about 74.0 cm.
    final median = reference
        .lms(GrowthIndicator.lengthHeightForAge, ChildSex.female, 365)!
        .m;
    expect(median, closeTo(74.0, 0.2));
    // Boys, day 0: head circumference median 34.4618 cm, −2 SD 31.921 cm.
    expect(
        reference.zScore(GrowthIndicator.headCircumferenceForAge, ChildSex.male, 0, 34.4618),
        closeTo(0, 1e-6));
    expect(
        reference.zScore(GrowthIndicator.headCircumferenceForAge, ChildSex.male, 0, 31.921),
        closeTo(-2, 0.01));
  });

  test('head circumference is not weight-based; BMI-for-age is', () {
    expect(GrowthIndicator.headCircumferenceForAge.weightBased, isFalse);
    expect(GrowthIndicator.lengthHeightForAge.weightBased, isFalse);
    expect(GrowthIndicator.bmiForAge.weightBased, isTrue);
    expect(GrowthIndicator.weightForLength.byLength, isTrue);
    expect(GrowthIndicator.bmiForAge.byLength, isFalse);
    expect(GrowthIndicator.bmiForAge.unit, 'kg/m²');
    // Beyond +3 SD, BMI-for-age uses the restricted application.
    final point = reference.lms(GrowthIndicator.bmiForAge, ChildSex.female, 400)!;
    final sd3 = point.valueAt(3);
    final value = sd3 + (sd3 - point.valueAt(2));
    expect(reference.zScore(GrowthIndicator.bmiForAge, ChildSex.female, 400, value),
        closeTo(4, 1e-9));
  });

  test('weight z-scores beyond ±3 SD use WHO restricted application', () {
    final point = reference.lms(GrowthIndicator.weightForAge, ChildSex.male, 180)!;
    final sd3neg = point.valueAt(-3);
    final sd2neg = point.valueAt(-2);
    final value = sd3neg - (sd2neg - sd3neg);
    expect(reference.zScore(GrowthIndicator.weightForAge, ChildSex.male, 180, value),
        closeTo(-4, 1e-9));
  });

  group('assessment', () {
    ChildProfile child(DateTime dob, ChildSex sex) => ChildProfile(
          id: 'c',
          motherId: 'm',
          name: 'Synthetic',
          sex: sex,
          dateOfBirth: dob,
        );
    GrowthMeasurement m(DateTime on,
            {double? weight,
            double? length,
            MeasurementPosition? position,
            double? muac,
            double? head}) =>
        GrowthMeasurement(
          id: 'g',
          childId: 'c',
          measuredOn: on,
          weightKg: weight,
          lengthHeightCm: length,
          position: position,
          muacCm: muac,
          headCircumferenceCm: head,
        );

    test('WHZ uses weight-for-length under 24 months and weight-for-height after', () {
      final dob = DateTime(2024, 1, 1);
      final under = GrowthAssessment.of(
        child: child(dob, ChildSex.female),
        measurement: m(DateTime(2025, 12, 1), weight: 10, length: 80),
        reference: reference,
      );
      final over = GrowthAssessment.of(
        child: child(dob, ChildSex.female),
        measurement: m(DateTime(2026, 2, 1), weight: 10, length: 80),
        reference: reference,
      );
      expect(under.whzIndicator, GrowthIndicator.weightForLength);
      expect(over.whzIndicator, GrowthIndicator.weightForHeight);
      expect(under.whz, closeTo(
          reference.zScore(GrowthIndicator.weightForLength, ChildSex.female, 80, 10)!, 1e-9));
      expect(over.whz, closeTo(
          reference.zScore(GrowthIndicator.weightForHeight, ChildSex.female, 80, 10)!, 1e-9));
    });

    test('applies the 0.7 cm lying/standing adjustment', () {
      final dob = DateTime(2024, 1, 1);
      final standingUnderTwo = GrowthAssessment.of(
        child: child(dob, ChildSex.male),
        measurement: m(DateTime(2025, 6, 1),
            length: 78, position: MeasurementPosition.standing),
        reference: reference,
      );
      final lyingOverTwo = GrowthAssessment.of(
        child: child(dob, ChildSex.male),
        measurement: m(DateTime(2026, 6, 1), length: 90, position: MeasurementPosition.lying),
        reference: reference,
      );
      expect(standingUnderTwo.adjustedLengthCm, closeTo(78.7, 1e-9));
      expect(lyingOverTwo.adjustedLengthCm, closeTo(89.3, 1e-9));
    });

    test('below −2 SD flags underweight and stunting; below −3 is severe', () {
      final dob = DateTime(2026, 1, 1);
      final day = DateTime(2026, 7, 1);
      final ageDays = day.difference(dob).inDays.toDouble();
      final wfa = reference.lms(GrowthIndicator.weightForAge, ChildSex.male, ageDays)!;
      final lhfa = reference.lms(GrowthIndicator.lengthHeightForAge, ChildSex.male, ageDays)!;
      final assessment = GrowthAssessment.of(
        child: child(dob, ChildSex.male),
        measurement: m(day, weight: wfa.valueAt(-2.5), length: lhfa.valueAt(-3.2)),
        reference: reference,
      );
      expect(assessment.flags.map((f) => f.label),
          containsAll(['Underweight', 'Severely stunted']));
      expect(motherGrowthStatus(assessment), MotherGrowthStatus.wellBelowRange);
    });

    test('a median child is within the reference range', () {
      final dob = DateTime(2026, 1, 1);
      final day = DateTime(2026, 4, 1);
      final ageDays = day.difference(dob).inDays.toDouble();
      final assessment = GrowthAssessment.of(
        child: child(dob, ChildSex.female),
        measurement: m(day,
            weight: reference.lms(GrowthIndicator.weightForAge, ChildSex.female, ageDays)!.m,
            length: reference
                .lms(GrowthIndicator.lengthHeightForAge, ChildSex.female, ageDays)!
                .m),
        reference: reference,
      );
      expect(assessment.flags, isEmpty);
      expect(assessment.withinReference, isTrue);
      expect(motherGrowthStatus(assessment), MotherGrowthStatus.growingWell);
    });

    test('WHZ below −2 flags wasting', () {
      final dob = DateTime(2025, 1, 1);
      final point = reference.lms(GrowthIndicator.weightForLength, ChildSex.female, 75)!;
      final assessment = GrowthAssessment.of(
        child: child(dob, ChildSex.female),
        measurement: m(DateTime(2026, 1, 1), weight: point.valueAt(-2.2), length: 75),
        reference: reference,
      );
      expect(assessment.flags.map((f) => f.label), contains('Wasted'));
    });

    test('head circumference gives HCZ and flags outside ±2 SD for health workers only', () {
      final dob = DateTime(2026, 1, 1);
      final day = DateTime(2026, 4, 1);
      final ageDays = day.difference(dob).inDays.toDouble();
      final hc = reference.lms(GrowthIndicator.headCircumferenceForAge, ChildSex.female, ageDays)!;
      final wfa = reference.lms(GrowthIndicator.weightForAge, ChildSex.female, ageDays)!;
      final small = GrowthAssessment.of(
        child: child(dob, ChildSex.female),
        measurement: m(day, weight: wfa.m, head: hc.valueAt(-2.4)),
        reference: reference,
      );
      expect(small.hcz, closeTo(-2.4, 1e-6));
      expect(small.flags.map((f) => f.label), ['Head circumference below −2 SD']);
      expect(small.withinReference, isFalse);
      // The mother's calm status is about weight and length only.
      expect(motherGrowthStatus(small), MotherGrowthStatus.growingWell);

      final large = GrowthAssessment.of(
        child: child(dob, ChildSex.female),
        measurement: m(day, head: hc.valueAt(3.4)),
        reference: reference,
      );
      expect(large.flags.single.label, 'Head circumference above +3 SD');
      expect(large.flags.single.severe, isTrue);
    });

    test('BMI uses the adjusted length and gives BAZ', () {
      final dob = DateTime(2025, 1, 1);
      final day = DateTime(2025, 10, 1);
      final assessment = GrowthAssessment.of(
        child: child(dob, ChildSex.male),
        measurement: m(day, weight: 9, length: 72, position: MeasurementPosition.standing),
        reference: reference,
      );
      // Standing under 24 months adds 0.7 cm: 9 / 0.727² = 17.03.
      expect(assessment.bmi, closeTo(9 / (0.727 * 0.727), 1e-9));
      expect(
          assessment.baz,
          closeTo(
              reference.zScore(GrowthIndicator.bmiForAge, ChildSex.male,
                  assessment.ageDays.toDouble(), assessment.bmi!)!,
              1e-9));
      expect(GrowthAssessment.of(
        child: child(dob, ChildSex.male),
        measurement: m(day, weight: 9),
        reference: reference,
      ).baz, isNull);
    });

    test('WHZ above +2 flags overweight; above +3 obese', () {
      final dob = DateTime(2025, 1, 1);
      final point = reference.lms(GrowthIndicator.weightForLength, ChildSex.male, 75)!;
      GrowthAssessment at(double z) => GrowthAssessment.of(
            child: child(dob, ChildSex.male),
            measurement: m(DateTime(2026, 1, 1), weight: point.valueAt(z), length: 75),
            reference: reference,
          );
      expect(at(2.3).flags.map((f) => f.label), contains('Overweight'));
      expect(at(3.3).flags.map((f) => f.label), contains('Obese'));
      expect(at(1.5).flags.where((f) => f.kind == GrowthFlagKind.overweight), isEmpty);
    });
  });

  test('MUAC zones from 6 to 59 months', () {
    expect(muacZone(11.2, 12), MuacZone.red);
    expect(muacZone(11.5, 12), MuacZone.yellow);
    expect(muacZone(12.4, 12), MuacZone.yellow);
    expect(muacZone(12.5, 12), MuacZone.green);
    expect(muacZone(11.2, 5), isNull);
    expect(muacZone(11.2, 60), isNull);
  });
}
