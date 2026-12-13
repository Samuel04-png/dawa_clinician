import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/domain/child_health_report.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:flutter_test/flutter_test.dart';

const _rows = [
  ('BCG', 1, 'BCG', 0), ('OPV', 0, 'OPV 0', 0),
  ('PENTA', 1, 'Penta 1', 42), ('PENTA', 2, 'Penta 2', 70), ('PENTA', 3, 'Penta 3', 98),
  ('MR', 1, 'MR 1', 274), ('MR', 2, 'MR 2', 548),
];

List<VaccineScheduleEntry> _schedule() => [
      for (final (i, (c, d, l, a)) in _rows.indexed)
        VaccineScheduleEntry(vaccineCode: c, vaccineName: c, doseNumber: d, doseLabel: l, ageInDays: a, displayOrder: i),
      const VaccineScheduleEntry(vaccineCode: 'VITA', vaccineName: 'Vitamin A', doseNumber: 1, doseLabel: 'Vitamin A 1',
          ageInDays: 183, displayOrder: 300, category: ChildScheduleCategory.vitaminA),
    ];

ChildProfile _child(String id, DateTime dob, {String mother = 'm1', double? weight}) => ChildProfile(
    id: id, motherId: mother, name: 'Child $id', sex: ChildSex.female, dateOfBirth: dob, birthWeightKg: weight);

ImmunizationRecord _dose(String child, String code, int n, DateTime on, {bool voided = false}) => ImmunizationRecord(
      id: '$child$code$n',
      childId: child,
      vaccineCode: code,
      doseNumber: n,
      dateGiven: on,
      voided: voided ? VoidInfo(at: on, reason: 'Entered in error') : null,
    );

void main() {
  final today = DateTime(2026, 11, 30);
  final reference = WhoGrowthReference.fromJson(
      jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync()) as Map<String, dynamic>);

  ChildHealthReport build(ChildReportInput input) => ChildHealthReport.build(
        input: input,
        from: DateTime(2026, 11, 1),
        to: today,
        today: today,
        reference: reference,
      );

  test('fully immunised under 1 counts doses given before the first birthday', () {
    final dob = DateTime(2025, 6, 1); // 17 months
    final complete = [
      for (final (c, d, _, a) in _rows.where((r) => r.$4 < 365))
        _dose('a', c, d, dob.add(Duration(days: a))),
    ];
    final late = [
      for (final (c, d, _, a) in _rows.where((r) => r.$4 < 365))
        _dose('b', c, d, c == 'MR' ? dob.add(const Duration(days: 400)) : dob.add(Duration(days: a))),
    ];
    final report = build(ChildReportInput(
      children: [_child('a', dob), _child('b', dob)],
      schedule: _schedule(),
      immunizations: [...complete, ...late],
      measurements: const [],
    ));
    expect(report.eligibleUnder1, 2);
    expect(report.fullyImmunisedUnder1, 1);
  });

  test('Penta dropout, zero-dose and voided entries', () {
    final dob = DateTime(2026, 7, 1);
    final report = build(ChildReportInput(
      children: [_child('a', dob), _child('b', dob), _child('c', dob)],
      schedule: _schedule(),
      immunizations: [
        _dose('a', 'PENTA', 1, DateTime(2026, 11, 5)),
        _dose('b', 'PENTA', 1, DateTime(2026, 11, 5)),
        _dose('a', 'PENTA', 3, DateTime(2026, 11, 20)),
        _dose('c', 'PENTA', 1, DateTime(2026, 11, 6), voided: true),
      ],
      measurements: const [],
    ));
    expect(report.penta1, 2);
    expect(report.penta3, 1);
    expect(report.pentaDropoutPercent, 50);
    expect(report.zeroDose.map((c) => c.id), ['c']);
    expect(report.dosesByLabel['Penta 1'], 2);
  });

  test('follow-up lists overdue children with mother contact and missed visits', () {
    final report = build(ChildReportInput(
      children: [_child('a', DateTime(2026, 9, 1)), _child('b', DateTime(2026, 11, 30), mother: 'm2')],
      schedule: _schedule(),
      immunizations: const [],
      measurements: const [],
      mothers: const {'m1': ('Synthetic Mother', '+260970000001'), 'm2': ('Second Mother', null)},
      visits: [ReportVisit(motherId: 'm2', date: DateTime(2026, 11, 25), status: 'confirmed')],
    ));
    final first = report.followUp.first;
    expect(first.child.id, 'a');
    expect(first.overdue, containsAll(['BCG', 'Penta 1', 'Penta 2']));
    // OPV 0 is only given in the first 14 days (Dr Kalisto, 13 Dec 2026):
    // a 3-month-old without it is "window passed", not overdue.
    expect(first.overdue, isNot(contains('OPV 0')));
    expect(first.guardianPhone, '+260970000001');
    final second = report.followUp.firstWhere((f) => f.child.id == 'b');
    expect(second.missedVisit, DateTime(2026, 11, 25));
    final csv = report.toCsv((d) => d.toIso8601String().substring(0, 10));
    expect(csv, contains('Synthetic Mother,+260970000001'));
    expect(csv, contains('"BCG; Penta 1; Penta 2"'.replaceAll('"', '')));
  });

  test('growth flags use each child’s latest measurement; vitamin A coverage', () {
    final dob = DateTime(2025, 11, 30);
    final age = today.difference(dob).inDays.toDouble();
    final low = reference.lms(GrowthIndicator.weightForAge, ChildSex.female, age)!.valueAt(-2.5);
    final report = build(ChildReportInput(
      children: [_child('a', dob, weight: 2.2), _child('b', dob)],
      schedule: _schedule(),
      immunizations: [_dose('b', 'VITA', 1, DateTime(2026, 9, 1))],
      measurements: [
        GrowthMeasurement(id: 'g0', childId: 'a', measuredOn: DateTime(2026, 6, 1), weightKg: 9),
        GrowthMeasurement(id: 'g1', childId: 'a', measuredOn: today, weightKg: double.parse(low.toStringAsFixed(2)), muacCm: 11.2),
      ],
    ));
    expect(report.growthAssessed, 1);
    expect(report.flagCounts['Underweight'], 1);
    expect(report.muacCounts[MuacZone.red], 1);
    expect(report.lowBirthWeight, 1);
    expect(report.vitaminAEligible, 2);
    expect(report.vitaminACovered, 1);
  });
}
