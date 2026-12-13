import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/child_vaccine_card.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:clinician/features/child_health/presentation/child_health_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _schedule = [
  VaccineScheduleEntry(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG', ageInDays: 0, displayOrder: 10),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'Polio (OPV)', doseNumber: 0, doseLabel: 'OPV 0', ageInDays: 0, displayOrder: 20),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'Polio (OPV)', doseNumber: 1, doseLabel: 'OPV 1', ageInDays: 42, displayOrder: 30),
  VaccineScheduleEntry(vaccineCode: 'PENTA', vaccineName: 'Pentavalent', doseNumber: 1, doseLabel: 'Penta 1', ageInDays: 42, displayOrder: 40),
];

class _FakeRepository extends ChildHealthRepository {
  _FakeRepository(this.record);

  final ChildHealthRecord record;

  @override
  Future<ChildHealthRecord> loadChild(String childId) async => record;
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  final reference = WhoGrowthReference.fromJson(
    jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync())
        as Map<String, dynamic>,
  );

  group('measurement validation', () {
    final dob = DateTime(2026, 1, 10);
    final now = DateTime(2026, 11, 30);
    MeasurementDraft draft({DateTime? on, double? w, double? l, double? muac, double? head}) =>
        MeasurementDraft(
          measuredOn: on ?? DateTime(2026, 11, 1),
          position: MeasurementPosition.lying,
          weightKg: w,
          lengthHeightCm: l,
          muacCm: muac,
          headCircumferenceCm: head,
        );

    test('accepts values inside the plausible ranges', () {
      expect(draft(w: 0.5, l: 30, muac: 5).validate(dateOfBirth: dob, now: now), isNull);
      expect(draft(w: 30, l: 125, muac: 25).validate(dateOfBirth: dob, now: now), isNull);
    });

    test('rejects out-of-range values and impossible dates', () {
      expect(draft(w: 0.4).validate(dateOfBirth: dob, now: now), contains('Weight'));
      expect(draft(w: 30.1).validate(dateOfBirth: dob, now: now), contains('Weight'));
      expect(draft(l: 29.9).validate(dateOfBirth: dob, now: now), contains('Length'));
      expect(draft(l: 125.1).validate(dateOfBirth: dob, now: now), contains('Length'));
      expect(draft(muac: 4.9).validate(dateOfBirth: dob, now: now), contains('MUAC'));
      expect(draft(muac: 25.1).validate(dateOfBirth: dob, now: now), contains('MUAC'));
      expect(draft(head: 19.9).validate(dateOfBirth: dob, now: now), contains('Head'));
      expect(draft(head: 60.1).validate(dateOfBirth: dob, now: now), contains('Head'));
      expect(draft(head: 42).validate(dateOfBirth: dob, now: now), isNull);
      expect(draft().validate(dateOfBirth: dob, now: now), contains('at least one'));
      expect(draft(w: 5, on: DateTime(2026, 12, 1)).validate(dateOfBirth: dob, now: now),
          contains('future'));
      expect(draft(w: 5, on: DateTime(2026, 1, 9)).validate(dateOfBirth: dob, now: now),
          contains('before the date of birth'));
    });

    test('position defaults to lying under 24 months and standing after', () {
      expect(MeasurementDraft.defaultPosition(dob, DateTime(2028, 1, 9)), MeasurementPosition.lying);
      expect(MeasurementDraft.defaultPosition(dob, DateTime(2028, 1, 10)), MeasurementPosition.standing);
    });
  });

  testWidgets('shows due doses, growth flags and voided history', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1600);
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final dob = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 230));
    final child = ChildProfile(
      id: 'child-1',
      motherId: 'mother-1',
      name: 'Synthetic Baby',
      sex: ChildSex.male,
      dateOfBirth: dob,
      birthWeightKg: 2.3,
      fromDawaMom: true,
    );
    final measuredOn = dob.add(const Duration(days: 200));
    final wfa = reference.lms(GrowthIndicator.weightForAge, ChildSex.male, 200)!;
    final lhfa = reference.lms(GrowthIndicator.lengthHeightForAge, ChildSex.male, 200)!;
    final record = ChildHealthRecord(
      child: child,
      schedule: _schedule,
      immunizations: [
        ImmunizationRecord(
          id: 'd1', childId: 'child-1', vaccineCode: 'BCG', doseNumber: 1,
          dateGiven: dob, facilityName: 'Synthetic Health Post', recordedByName: 'Synthetic Nurse',
        ),
      ],
      measurements: [
        GrowthMeasurement(
          id: 'g1', childId: 'child-1', measuredOn: measuredOn,
          weightKg: double.parse(wfa.valueAt(-2.4).toStringAsFixed(2)),
          lengthHeightCm: double.parse(lhfa.valueAt(-1).toStringAsFixed(1)),
          position: MeasurementPosition.lying, muacCm: 11.2,
          headCircumferenceCm: 43.0,
        ),
        GrowthMeasurement(
          id: 'g0', childId: 'child-1', measuredOn: measuredOn,
          weightKg: 9, voided: VoidInfo(at: now, reason: 'Wrong child', byName: 'Synthetic Nurse'),
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChildHealthWidget(
          childId: 'child-1',
          repository: _FakeRepository(record),
          reference: reference,
          wrapInShell: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Synthetic Baby'), findsOneWidget);
    expect(find.text('Low birth weight'), findsOneWidget);
    expect(find.byKey(const ValueKey('child-due-list')), findsOneWidget);
    // BCG is given. OPV 0 was never given and the baby is past 14 days, so
    // its birth window has passed (Dr Kalisto, 13 Dec 2026): not late, no
    // Record button. Penta 1 at 6 weeks is late and can be recorded.
    expect(find.byKey(const ValueKey('record-PENTA#1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('visit-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('record-OPV#0')), findsNothing);
    expect(find.text('Birth dose window passed'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('visit-42')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visit-42')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('record-PENTA#1')), findsOneWidget);
    expect(find.text('Given'), findsOneWidget);
    expect(find.byKey(const ValueKey('child-print-card')), findsOneWidget);

    await tester.tap(find.text('Growth').last);
    await tester.pumpAndSettle();
    expect(find.text('Underweight'), findsWidgets); // summary chip and latest measurement
    expect(find.text('MUAC red zone'), findsOneWidget);
    expect(find.byKey(const ValueKey('child-growth-chart-weightForAge')), findsOneWidget);
    expect(find.byKey(const ValueKey('child-voided-entries')), findsOneWidget);
    expect(find.text('HCZ'), findsOneWidget);
    expect(find.text('BAZ'), findsOneWidget);

    // Every chart opens; weight-for-length is charted by length.
    for (final (label, key) in const [
      ('Weight for length', 'child-growth-chart-weightForLength'),
      ('Head', 'child-growth-chart-headCircumferenceForAge'),
      ('BMI', 'child-growth-chart-bmiForAge'),
      ('Length', 'child-growth-chart-lengthHeightForAge'),
    ]) {
      final segment = find.descendant(
          of: find.byKey(const ValueKey('child-growth-chart-picker')),
          matching: find.text(label));
      await tester.ensureVisible(segment);
      await tester.pumpAndSettle();
      await tester.tap(segment);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  test('vaccine rules match DawaMom: overdue the day after the due date', () {
    final child = ChildProfile(
      id: 'c', motherId: 'm', name: 'S', sex: ChildSex.female, dateOfBirth: DateTime(2026, 10, 1));
    final card = ChildVaccineCard.build(
      child: child, schedule: _schedule, records: const [], today: DateTime(2026, 11, 13));
    expect(card.overdue.map((d) => d.entry.doseLabel), containsAll(['OPV 1', 'Penta 1']));
  });

  test('birth doses are due, not late, for the first 14 days', () {
    final child = ChildProfile(
      id: 'c', motherId: 'm', name: 'S', sex: ChildSex.female, dateOfBirth: DateTime(2026, 10, 1));
    ChildVaccineCard at(DateTime day) =>
        ChildVaccineCard.build(child: child, schedule: _schedule, records: const [], today: day);
    final day3 = at(DateTime(2026, 10, 4));
    expect(day3.overdue, isEmpty);
    expect(day3.dueToday.map((d) => d.entry.doseLabel), ['BCG', 'OPV 0']);
    expect(at(DateTime(2026, 10, 15)).overdue, isEmpty);
    // Day 15: BCG is late; OPV 0's birth window has passed (not late).
    final day15 = at(DateTime(2026, 10, 16));
    expect(day15.overdue.map((d) => d.entry.doseLabel), ['BCG']);
    expect(day15.doses.singleWhere((d) => d.entry.doseLabel == 'OPV 0').status,
        VaccineDoseStatus.windowPassed);
  });
}
