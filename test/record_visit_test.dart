import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:clinician/features/child_health/presentation/child_health_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _schedule = [
  VaccineScheduleEntry(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG', ageInDays: 0, displayOrder: 10),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 0, doseLabel: 'OPV 0', ageInDays: 0, displayOrder: 20, maxAgeInDays: 14),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 1, doseLabel: 'OPV 1', ageInDays: 42, displayOrder: 30),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 2, doseLabel: 'OPV 2', ageInDays: 70, displayOrder: 31),
  VaccineScheduleEntry(vaccineCode: 'PENTA', vaccineName: 'Penta', doseNumber: 1, doseLabel: 'Penta 1', ageInDays: 42, displayOrder: 40),
];

class _Repo extends ChildHealthRepository {
  _Repo(this.record, {this.failOn});
  final ChildHealthRecord record;
  final String? failOn;
  final doses = <String>[];
  final measurements = <MeasurementDraft>[];

  @override
  Future<ChildHealthRecord> loadChild(String childId) async => record;

  @override
  Future<String> recordImmunization({
    required String childId,
    required VaccineScheduleEntry dose,
    required DateTime dateGiven,
    String? batchNumber,
  }) async {
    if (dose.doseLabel == failOn && !doses.contains('fail')) {
      doses.add('fail');
      throw const ChildHealthException('Not saved. Check your connection.');
    }
    doses.add('${dose.doseLabel}${batchNumber == null ? '' : ' $batchNumber'}');
    return 'id';
  }

  @override
  Future<String> recordMeasurement({required String childId, required MeasurementDraft draft}) async {
    measurements.add(draft);
    return 'id';
  }

  @override
  Future<List<OpenChildVisit>> loadOpenChildVisits(String motherId) async => const [];

  /// The dialog now offers to book the next visit after saving doses.
  final bookings = <DateTime>[];

  @override
  Future<void> bookChildVisit({
    required ChildProfile child,
    required DateTime date,
    required String startTime,
    required List<String> doses,
  }) async =>
      bookings.add(date);

  @override
  Future<List<BirthCorrection>> loadBirthCorrections(String childId) async =>
      const [];

  @override
  Future<void> markVisitAttended(String appointmentId) async {}
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  final reference = WhoGrowthReference.fromJson(
    jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync()) as Map<String, dynamic>,
  );
  final now = DateTime.now();
  final dob = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 120));
  ChildHealthRecord record() => ChildHealthRecord(
        child: ChildProfile(id: 'c', motherId: 'm', name: 'Synthetic Baby', sex: ChildSex.female, dateOfBirth: dob, birthWeightKg: 3.1),
        schedule: _schedule,
        immunizations: const [],
        measurements: const [],
      );

  Future<void> pump(WidgetTester tester, _Repo repo) async {
    tester.view.physicalSize = const Size(1280, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChildHealthWidget(childId: 'c', repository: repo, reference: reference, wrapInShell: false)),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('the plan shows what to give today and closed windows', (tester) async {
    await pump(tester, _Repo(record()));
    expect(find.text('Catch-up plan'), findsOneWidget);
    expect(find.text('BCG, OPV 1, Penta 1'), findsOneWidget);
    expect(find.textContaining('OPV 0 · too old to give now'), findsOneWidget);
    expect(find.textContaining('OPV 2'), findsWidgets);
  });

  testWidgets('one visit records every ticked dose and the measurement', (tester) async {
    final repo = _Repo(record());
    await pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('plan-record-visit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visit-dose-PENTA#1')));
    await tester.tap(find.byKey(const ValueKey('visit-add-batches')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'BCG batch'), 'LOT-7');
    await tester.enterText(find.byKey(const ValueKey('visit-weight')), '5.4');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visit-live-assessment')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('child-form-save')));
    await tester.pumpAndSettle();
    expect(repo.doses, ['BCG LOT-7', 'OPV 1']);
    expect(repo.measurements.single.weightKg, 5.4);
    expect(find.textContaining('2 vaccines recorded, measurement recorded'), findsOneWidget);
  });

  testWidgets('a failed dose keeps the dialog open and does not resend saved doses', (tester) async {
    final repo = _Repo(record(), failOn: 'OPV 1');
    await pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('plan-record-visit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('child-form-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved so far: BCG.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('child-form-save')));
    await tester.pumpAndSettle();
    expect(repo.doses, ['BCG', 'fail', 'OPV 1', 'Penta 1']);
  });
}
