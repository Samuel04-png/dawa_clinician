import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/child_vaccine_card.dart';
import 'package:clinician/features/child_health/presentation/child_health_book.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _dob = DateTime(2026, 3, 2);
const _rows = [
  ('BCG', 1, 'BCG', 0, ChildScheduleCategory.vaccine),
  ('OPV', 0, 'OPV 0', 0, ChildScheduleCategory.vaccine),
  ('OPV', 1, 'OPV 1', 42, ChildScheduleCategory.vaccine),
  ('PENTA', 1, 'Penta 1', 42, ChildScheduleCategory.vaccine),
  ('MR', 1, 'MR 1', 274, ChildScheduleCategory.vaccine),
  ('VITA', 1, 'Vitamin A 1', 182, ChildScheduleCategory.vitaminA),
];

ChildHealthRecord record() => ChildHealthRecord(
      child: ChildProfile(
          id: 'c', motherId: 'm', name: 'Mwila Banda', sex: ChildSex.female,
          dateOfBirth: _dob, childHealthId: 'DWC-7KQM-X3PA', birthWeightKg: 2.4,
          placeOfBirth: 'Chawama Health Post'),
      schedule: [
        for (final (i, (code, dose, label, age, cat)) in _rows.indexed)
          VaccineScheduleEntry(vaccineCode: code, vaccineName: code, doseNumber: dose,
              doseLabel: label, ageInDays: age, displayOrder: i * 10, category: cat),
      ],
      immunizations: [
        ImmunizationRecord(id: 'b', childId: 'c', vaccineCode: 'BCG', doseNumber: 1,
            dateGiven: _dob, facilityName: 'Chawama Health Post', batchNumber: 'LOT-B1',
            recordedByName: 'Nurse Phiri'),
      ],
      measurements: [
        GrowthMeasurement(id: 'g', childId: 'c', measuredOn: _dob.add(const Duration(days: 44)),
            weightKg: 4.1, lengthHeightCm: 54),
      ],
    );

void main() {
  for (final width in [360.0, 1024.0]) {
    testWidgets('the health book reads like a record at ${width.toInt()} px', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 2400);
      addTearDown(tester.view.reset);
      VaccineDoseView? recorded;
      var visit = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChildHealthBook(
              record: record(),
              today: DateTime(2026, 12, 6),
              motherName: 'Grace Banda',
              onRecordVisit: () => visit++,
              onRecordDose: (d) => recorded = d,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('book-qr')), findsOneWidget);
      expect(find.text('DWC-7KQM-X3PA'), findsOneWidget);
      expect(find.text('Mother: Grace Banda'), findsOneWidget);
      expect(find.text('GIVEN 2 MAR 2026'), findsOneWidget);
      expect(find.textContaining('Nurse Phiri'), findsOneWidget);
      expect(find.textContaining('low birth weight'), findsOneWidget);
      expect(find.text('Late'), findsWidgets);
      // OPV 0's birth window has passed (Dr Kalisto, 13 Dec 2026). It reads
      // neutrally, and a dose given at birth elsewhere can still be recorded.
      expect(find.descendant(
          of: find.byKey(const ValueKey('book-vaccine-OPV-0')),
          matching: find.text('Birth dose window passed')), findsOneWidget);
      final opv0Record = find.descendant(
          of: find.byKey(const ValueKey('book-vaccine-OPV-0')), matching: find.text('Record'));
      await tester.ensureVisible(opv0Record);
      await tester.pumpAndSettle();
      await tester.tap(opv0Record);
      expect(recorded?.entry.doseLabel, 'OPV 0');
      await tester.tap(find.byKey(const ValueKey('book-record-visit')));
      expect(visit, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
