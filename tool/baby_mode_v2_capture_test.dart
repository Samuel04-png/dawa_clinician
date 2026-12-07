// Review captures for the v2 child record (synthetic data only).
//   flutter test --update-goldens tool/baby_mode_v2_capture_test.dart
// Output: docs/qa/baby-mode-v2/*.png. The "late" child matches the case in
// Samuel's 7 Dec review: 12 months old, no vaccines recorded, no measurement.
import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:clinician/features/child_health/presentation/child_health_widget.dart';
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

// Zambia EPI-like schedule with give-by ages for OPV 0, Rota and BCG.
const _schedule = [
  ('BCG', 1, 'BCG', 0, 365),
  ('OPV', 0, 'OPV 0', 0, 14),
  ('OPV', 1, 'OPV 1', 42, null),
  ('PENTA', 1, 'Penta 1', 42, null),
  ('PCV', 1, 'PCV 1', 42, null),
  ('ROTA', 1, 'Rota 1', 42, 105),
  ('OPV', 2, 'OPV 2', 70, null),
  ('PENTA', 2, 'Penta 2', 70, null),
  ('PCV', 2, 'PCV 2', 70, null),
  ('ROTA', 2, 'Rota 2', 70, 240),
  ('OPV', 3, 'OPV 3', 98, null),
  ('PENTA', 3, 'Penta 3', 98, null),
  ('PCV', 3, 'PCV 3', 98, null),
  ('IPV', 1, 'IPV 1', 98, null),
  ('MR', 1, 'MR 1', 274, null),
  ('MR', 2, 'MR 2', 548, null),
];

List<VaccineScheduleEntry> get schedule => [
      for (final (i, (c, d, l, a, max)) in _schedule.indexed)
        VaccineScheduleEntry(
            vaccineCode: c,
            vaccineName: c,
            doseNumber: d,
            doseLabel: l,
            ageInDays: a,
            displayOrder: i * 10,
            maxAgeInDays: max),
    ];

class _Repo extends ChildHealthRepository {
  _Repo(this.record);
  final ChildHealthRecord record;
  @override
  Future<ChildHealthRecord> loadChild(String childId) async => record;
}

ChildHealthRecord _late() {
  final dob = DateTime(_today().year - 1, _today().month, _today().day);
  return ChildHealthRecord(
    child: ChildProfile(
        id: 'c1',
        motherId: 'm1',
        name: 'Child 1',
        sex: ChildSex.female,
        dateOfBirth: dob,
        birthWeightKg: 3.1,
        birthLengthCm: 49,
        childHealthId: 'ZM-7Q4K-2M9P'),
    schedule: schedule,
    immunizations: const [],
    measurements: const [],
  );
}

ChildHealthRecord _onTrack(WhoGrowthReference reference) {
  final dob = _today().subtract(const Duration(days: 110));
  ImmunizationRecord dose(String c, int d, int day) => ImmunizationRecord(
      id: '$c$d',
      childId: 'c2',
      vaccineCode: c,
      doseNumber: d,
      dateGiven: dob.add(Duration(days: day)),
      facilityName: 'Chawama Health Post',
      recordedByName: 'Nurse Mwale');
  GrowthMeasurement m(int day, double wz, double hz) {
    final w = reference
        .lms(GrowthIndicator.weightForAge, ChildSex.male, day.toDouble())!
        .valueAt(wz);
    final l = reference
        .lms(GrowthIndicator.lengthHeightForAge, ChildSex.male, day.toDouble())!
        .valueAt(hz);
    return GrowthMeasurement(
        id: 'g$day',
        childId: 'c2',
        measuredOn: dob.add(Duration(days: day)),
        weightKg: double.parse(w.toStringAsFixed(2)),
        lengthHeightCm: double.parse(l.toStringAsFixed(1)),
        position: MeasurementPosition.lying);
  }

  return ChildHealthRecord(
    child: ChildProfile(
        id: 'c2',
        motherId: 'm1',
        name: 'Chanda Phiri',
        sex: ChildSex.male,
        dateOfBirth: dob,
        birthWeightKg: 3.3,
        birthLengthCm: 50,
        placeOfBirth: 'Chawama Health Post'),
    schedule: schedule,
    immunizations: [
      dose('BCG', 1, 0),
      dose('OPV', 0, 0),
      for (final c in ['OPV', 'PENTA', 'PCV', 'ROTA']) dose(c, 1, 43),
      for (final c in ['OPV', 'PENTA', 'PCV', 'ROTA']) dose(c, 2, 72),
    ],
    // Weight stalls between the last two visits: the trend card shows.
    measurements: [m(43, -0.4, -0.3), m(72, -0.6, -0.4), m(100, -1.3, -0.5)],
  );
}

void main() {
  late WhoGrowthReference reference;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await FlutterFlowTheme.initialize();
    await loadNavigationFonts();
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in [
      FontWeight.w400,
      FontWeight.w500,
      FontWeight.w600,
      FontWeight.w700
    ]) {
      GoogleFonts.dmSans(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
    reference = WhoGrowthReference.fromJson(jsonDecode(
            File('assets/who_growth/who_growth_lms.json').readAsStringSync())
        as Map<String, dynamic>);
  });

  Future<void> capture(
      WidgetTester tester, String name, Size size, ChildHealthRecord record,
      {Future<void> Function()? before}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          textTheme: GoogleFonts.dmSansTextTheme(),
          colorScheme: const ColorScheme.light(primary: Color(0xFF1E3A8A))),
      home: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        body: ChildHealthWidget(
            childId: record.child.id,
            repository: _Repo(record),
            reference: reference,
            wrapInShell: false),
      ),
    ));
    await tester.pumpAndSettle();
    if (before != null) await before();
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../docs/qa/baby-mode-v2/$name.png'));
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Future<void> growth(WidgetTester tester) async {
    await tester.tap(find.text('Growth').last);
    await tester.pumpAndSettle();
  }

  testWidgets(
      'late child web',
      (t) async => capture(
          t, 'late-immunisation-1280', const Size(1280, 1400), _late()));
  testWidgets(
      'late child mobile',
      (t) async =>
          capture(t, 'late-immunisation-360', const Size(360, 1700), _late()));
  testWidgets(
      'late child growth web',
      (t) async => capture(
          t, 'late-growth-1280', const Size(1280, 1100), _late(),
          before: () => growth(t)));
  testWidgets(
      'visit dialog mobile',
      (t) async =>
          capture(t, 'record-visit-360', const Size(360, 1300), _late(),
              before: () async {
            await t.tap(find.byKey(const ValueKey('plan-record-visit')));
            await t.pumpAndSettle();
            await t.enterText(
                find.byKey(const ValueKey('visit-weight')), '7.2');
            await t.enterText(find.byKey(const ValueKey('visit-length')), '71');
            await t.pumpAndSettle();
          }));
  testWidgets(
      'on track web',
      (t) async => capture(t, 'on-track-immunisation-1280',
          const Size(1280, 1100), _onTrack(reference)));
  testWidgets(
      'on track growth web',
      (t) async => capture(t, 'on-track-growth-1280', const Size(1280, 1500),
          _onTrack(reference),
          before: () => growth(t)));
}
