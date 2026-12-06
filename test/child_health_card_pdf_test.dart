import 'dart:io';
import 'dart:typed_data';

import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/child_vaccine_card.dart';
import 'package:clinician/features/child_health/presentation/child_health_card_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

// Shared test: keep identical (except the package import) in both apps.
// Writes a synthetic sample to docs/qa/child-health-card/sample.pdf for review
// when DAWA_WRITE_CARD_SAMPLE=1.

const _schedule = [
  ('BCG', 1, 'BCG', 0, ChildScheduleCategory.vaccine),
  ('OPV', 0, 'OPV 0', 0, ChildScheduleCategory.vaccine),
  ('OPV', 1, 'OPV 1', 42, ChildScheduleCategory.vaccine),
  ('PENTA', 1, 'Penta 1', 42, ChildScheduleCategory.vaccine),
  ('PCV', 1, 'PCV 1', 42, ChildScheduleCategory.vaccine),
  ('ROTA', 1, 'Rota 1', 42, ChildScheduleCategory.vaccine),
  ('OPV', 2, 'OPV 2', 70, ChildScheduleCategory.vaccine),
  ('PENTA', 2, 'Penta 2', 70, ChildScheduleCategory.vaccine),
  ('MR', 1, 'MR 1', 274, ChildScheduleCategory.vaccine),
  ('VITA', 1, 'Vitamin A 1', 182, ChildScheduleCategory.vitaminA),
];

ChildHealthCardPdfData sample({bool empty = false}) {
  final dob = DateTime(2026, 3, 2);
  final child = ChildProfile(
    id: 'c', motherId: 'm', name: 'Mwila Banda', sex: ChildSex.female, dateOfBirth: dob,
    childHealthId: 'DWC-7KQM-X3PA', birthWeightKg: 2.4, placeOfBirth: 'Chawama Health Post');
  final schedule = [
    for (final (i, (code, dose, label, age, category)) in _schedule.indexed)
      VaccineScheduleEntry(vaccineCode: code, vaccineName: code, doseNumber: dose,
          doseLabel: label, ageInDays: age, displayOrder: i * 10, category: category),
  ];
  ImmunizationRecord given(String code, int dose, int day) => ImmunizationRecord(
      id: '$code$dose', childId: 'c', vaccineCode: code, doseNumber: dose,
      dateGiven: dob.add(Duration(days: day)), facilityName: 'Chawama Health Post',
      batchNumber: 'LOT-$code$dose');
  return ChildHealthCardPdfData(
    childName: child.name,
    sex: child.sex,
    dateOfBirth: dob,
    childHealthId: empty ? null : child.childHealthId,
    birthWeightKg: empty ? null : 2.4,
    placeOfBirth: empty ? null : child.placeOfBirth,
    card: ChildVaccineCard.build(
      child: child,
      schedule: schedule,
      records: empty
          ? const []
          : [given('BCG', 1, 0), given('OPV', 0, 0), for (final c in ['OPV', 'PENTA', 'PCV', 'ROTA']) given(c, 1, 44)],
      today: DateTime(2026, 12, 6),
      categories: ChildScheduleCategory.values.toSet(),
    ),
    measurements: empty
        ? const []
        : [
            (on: dob, weightKg: 2.4, lengthCm: 47.5, muacCm: null),
            (on: dob.add(const Duration(days: 44)), weightKg: 4.1, lengthCm: 54.0, muacCm: null),
            (on: dob.add(const Duration(days: 200)), weightKg: 6.9, lengthCm: 64.8, muacCm: 12.9),
          ],
    generatedOn: DateTime(2026, 12, 6),
    generatedFrom: 'DawaClinician',
  );
}

void main() {
  final fonts = ChildHealthCardFonts(
    regular: ByteData.sublistView(File('assets/fonts/Poppins-Regular.ttf').readAsBytesSync()),
    bold: ByteData.sublistView(File('assets/fonts/Poppins-SemiBold.ttf').readAsBytesSync()),
  );

  test('builds a PDF for a child with doses and growth', () async {
    final bytes = await buildChildHealthCardPdf(sample(), fonts);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(5000));
    if (Platform.environment['DAWA_WRITE_CARD_SAMPLE'] == '1') {
      File('docs/qa/child-health-card/sample.pdf').writeAsBytesSync(bytes);
    }
  });

  test('builds a PDF for a new child with nothing recorded', () async {
    final bytes = await buildChildHealthCardPdf(sample(empty: true), fonts);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  test('plain-language labels', () {
    expect(cardAge(0), 'Birth');
    expect(cardAge(42), '6 weeks');
    expect(cardAge(274), '9 months');
    expect(cardAge(730), '2 years');
    expect(cardDate(DateTime(2026, 3, 2)), '2 Mar 2026');
  });
}
