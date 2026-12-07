// Review captures for the child health record (synthetic data only).
//   flutter test --update-goldens tool/child_health_capture_test.dart
// Output: docs/qa/child-health/*.png. Compare with the existing patient record
// captures in docs/qa/patient-audit/.
import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/child_vaccine_card.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:clinician/features/child_health/presentation/child_health_widget.dart';
import 'package:clinician/features/child_health/presentation/patient_children_card.dart';
import 'package:clinician/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/clinician_navigation_test.dart' show loadNavigationFonts;

DateTime _today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

const _schedule = [
  ('BCG', 1, 'BCG', 0), ('OPV', 0, 'OPV 0', 0),
  ('OPV', 1, 'OPV 1', 42), ('PENTA', 1, 'Penta 1', 42), ('PCV', 1, 'PCV 1', 42), ('ROTA', 1, 'Rota 1', 42),
  ('OPV', 2, 'OPV 2', 70), ('PENTA', 2, 'Penta 2', 70), ('PCV', 2, 'PCV 2', 70), ('ROTA', 2, 'Rota 2', 70),
  ('OPV', 3, 'OPV 3', 98), ('PENTA', 3, 'Penta 3', 98), ('PCV', 3, 'PCV 3', 98), ('ROTA', 3, 'Rota 3', 98),
  ('IPV', 1, 'IPV 1', 98), ('MR', 1, 'MR 1', 274), ('MR', 2, 'MR 2', 548),
];

class _Repo extends ChildHealthRepository {
  _Repo(this.reference);
  final WhoGrowthReference reference;

  List<VaccineScheduleEntry> get schedule => [
        for (final (i, (c, d, l, a)) in _schedule.indexed)
          VaccineScheduleEntry(vaccineCode: c, vaccineName: c, doseNumber: d, doseLabel: l, ageInDays: a, displayOrder: i * 10),
      ];

  ChildHealthRecord get record {
    final dob = _today().subtract(const Duration(days: 300));
    final child = ChildProfile(id: 'c1', motherId: 'm1', name: 'Mwila Banda', sex: ChildSex.female,
        dateOfBirth: dob, birthWeightKg: 2.4, placeOfBirth: 'Chawama Health Post', fromDawaMom: true);
    ImmunizationRecord dose(String c, int d, int day) => ImmunizationRecord(id: '$c$d', childId: 'c1', vaccineCode: c,
        doseNumber: d, dateGiven: dob.add(Duration(days: day)), facilityName: 'Chawama Health Post',
        batchNumber: 'LOT-${c.length}$d', recordedByName: 'Nurse Mwale');
    GrowthMeasurement m(int day, double wz, double hz, {double? muac}) {
      final w = reference.lms(GrowthIndicator.weightForAge, ChildSex.female, day.toDouble())!.valueAt(wz);
      final l = reference.lms(GrowthIndicator.lengthHeightForAge, ChildSex.female, day.toDouble())!.valueAt(hz);
      return GrowthMeasurement(id: 'g$day', childId: 'c1', measuredOn: dob.add(Duration(days: day)),
          weightKg: double.parse(w.toStringAsFixed(2)), lengthHeightCm: double.parse(l.toStringAsFixed(1)),
          position: MeasurementPosition.lying, muacCm: muac, recordedByName: 'Nurse Mwale',
          headCircumferenceCm: double.parse(reference
              .lms(GrowthIndicator.headCircumferenceForAge, ChildSex.female, day.toDouble())!
              .valueAt(-0.6)
              .toStringAsFixed(1)));
    }
    return ChildHealthRecord(
      child: child,
      schedule: schedule,
      immunizations: [
        dose('BCG', 1, 0), dose('OPV', 0, 0),
        for (final c in ['OPV', 'PENTA', 'PCV', 'ROTA']) dose(c, 1, 44),
        for (final c in ['OPV', 'PENTA', 'PCV', 'ROTA']) dose(c, 2, 75),
        for (final c in ['OPV', 'PENTA', 'PCV']) dose(c, 3, 103),
        ImmunizationRecord(id: 'void', childId: 'c1', vaccineCode: 'ROTA', doseNumber: 3,
            dateGiven: dob.add(const Duration(days: 103)), recordedByName: 'Nurse Mwale',
            voided: VoidInfo(at: _today().subtract(const Duration(days: 2)), reason: 'Recorded for the wrong child', byName: 'Nurse Mwale')),
      ],
      measurements: [m(0, -1.6, -1.0), m(44, -1.8, -1.4), m(103, -2.1, -1.9), m(200, -2.4, -2.2, muac: 11.8), m(290, -2.6, -2.5, muac: 11.2)],
    );
  }

  @override
  Future<ChildHealthRecord> loadChild(String childId) async => record;

  @override
  Future<List<ChildSummary>> loadForMother(String motherId) async {
    final r = record;
    final other = ChildProfile(id: 'c2', motherId: 'm1', name: 'Chanda Banda', sex: ChildSex.male,
        dateOfBirth: _today().subtract(const Duration(days: 1500)), birthWeightKg: 3.3);
    return [
      ChildSummary(child: r.child, card: r.card(_today())),
      ChildSummary(child: other, card: ChildVaccineCard.build(child: other, schedule: schedule,
          records: [for (final e in schedule) ImmunizationRecord(id: e.key, childId: 'c2', vaccineCode: e.vaccineCode,
              doseNumber: e.doseNumber, dateGiven: other.dateOfBirth.add(Duration(days: e.ageInDays)))], today: _today())),
    ];
  }
}

void main() {
  late WhoGrowthReference reference;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await FlutterFlowTheme.initialize();
    await loadNavigationFonts();
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700]) {
      GoogleFonts.dmSans(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
    reference = WhoGrowthReference.fromJson(
        jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync()) as Map<String, dynamic>);
  });

  Future<void> capture(WidgetTester tester, String name, Size size, Widget child, {Future<void> Function()? before}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(textTheme: GoogleFonts.dmSansTextTheme(), colorScheme: const ColorScheme.light(primary: Color(0xFF1E3A8A))),
      home: Scaffold(backgroundColor: const Color(0xFFF8FAFC), body: child),
    ));
    await tester.pumpAndSettle();
    if (before != null) await before();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/qa/child-health/$name.png'));
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('patient record children card', (tester) async {
    await capture(tester, 'patient-children-card', const Size(320, 560),
        Padding(padding: const EdgeInsets.all(16), child: PatientChildrenCard(motherId: 'm1', repository: _Repo(reference))));
  });
  for (final (label, size) in [('desktop', const Size(1280, 1500)), ('mobile', const Size(390, 2600))]) {
    testWidgets('immunisation tab $label', (tester) async {
      await capture(tester, 'child-immunisation-$label', size,
          ChildHealthWidget(childId: 'c1', repository: _Repo(reference), reference: reference, wrapInShell: false));
    });
    testWidgets('growth tab $label', (tester) async {
      await capture(tester, 'child-growth-$label', size,
          ChildHealthWidget(childId: 'c1', repository: _Repo(reference), reference: reference, wrapInShell: false),
          before: () async {
        await tester.tap(find.text('Growth'));
        await tester.pumpAndSettle();
      });
    });
  }

  // Extra growth charts (feature/growth-charts-extra): docs/qa/growth-charts/.
  for (final (segment, file) in const [
    ('Weight for length', 'after-weight-for-length-mobile'),
    ('Head', 'after-head-circumference-mobile'),
    ('BMI', 'after-bmi-for-age-mobile'),
  ]) {
    testWidgets('growth chart $segment', (tester) async {
      await capture(tester, '../growth-charts/$file', const Size(390, 1400),
          ChildHealthWidget(childId: 'c1', repository: _Repo(reference), reference: reference, wrapInShell: false),
          before: () async {
        await tester.tap(find.text('Growth'));
        await tester.pumpAndSettle();
        final picker = find.byKey(const ValueKey('child-growth-chart-picker'));
        final target = find.descendant(of: picker, matching: find.text(segment));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        // Bring the chart card under the latest-measurement card into view.
        await tester.ensureVisible(picker);
        await tester.pumpAndSettle();
      });
    });
  }
  testWidgets('record measurement dialog', (tester) async {
    await capture(tester, '../growth-charts/after-record-measurement-dialog-mobile', const Size(390, 900),
        ChildHealthWidget(childId: 'c1', repository: _Repo(reference), reference: reference, wrapInShell: false),
        before: () async {
      await tester.tap(find.text('Growth'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record measurement').first);
      await tester.pumpAndSettle();
    });
  });
}
