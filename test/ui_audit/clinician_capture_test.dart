// UI audit captures (not a golden test). Writes PNGs to
// ../ui_audit_compare/<phase>/ when run with
//   flutter test test/ui_audit --dart-define=UI_AUDIT_PHASE=before
// Without the define it renders the screens and writes nothing.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:clinician/app_state.dart';
import 'package:clinician/application/home/data/home_dashboard_repository.dart';
import 'package:clinician/application/home/widgets/home_dashboard_content.dart';
import 'package:clinician/auth/admin_create_account/admin_create_account_widget.dart';
import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/catch_up_plan.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/presentation/child_health_book.dart';
import 'package:clinician/features/child_health/presentation/child_health_dialogs.dart';
import 'package:clinician/features/child_health/presentation/child_lookup_widget.dart';
import 'package:clinician/features/hiv_followup/data/hiv_followup_repository.dart';
import 'package:clinician/features/hiv_followup/domain/hiv_followup.dart';
import 'package:clinician/features/hiv_followup/presentation/hiv_followup_card.dart';
import 'package:clinician/features/patient_record/patient_scans.dart';
import 'package:clinician/theme/clinician_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../child_health_book_test.dart' as book;

const _phase = String.fromEnvironment('UI_AUDIT_PHASE');
final _sizes = {'phone': const Size(390, 844), 'tablet': const Size(1024, 1366)};

Future<void> _shot(WidgetTester tester, String name) async {
  if (_phase.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('ui-audit-root')));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('../ui_audit_compare/$_phase/clinician_$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(WidgetTester tester, Widget home, Size size) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(
    key: const ValueKey('ui-audit-root'),
    child: MaterialApp(debugShowCheckedModeBanner: false, theme: clinicianTheme(), home: home),
  ));
  await tester.pumpAndSettle();
}

class _Lookup extends ChildHealthRepository {
  _Lookup({this.noClinic = false});
  final bool noClinic;
  @override
  Future<ChildLookupResult?> findByHealthId(String id) async {
    if (noClinic) {
      throw const ChildHealthException('Your account is not linked to a clinic. Ask an admin to add you to one.');
    }
    return ChildLookupResult(childId: 'c1', name: 'Mwila Banda', dateOfBirth: DateTime(2026, 9, 1), motherName: 'Chipo Banda');
  }
}

class _Hiv extends HivFollowupRepository {
  @override
  Future<bool> available() async => true;
  @override
  Future<HivFollowupRecord> load(String motherId) async => HivFollowupRecord.fromMap({
        'mother': {'status': 'positive', 'on_art': true, 'source': 'clinician'},
        'schedule': [
          {'key': 'pcr_birth', 'label': 'Birth DNA PCR', 'kind': 'test', 'age_days': 0, 'guidance': 'Dried blood spot at birth.'},
          {'key': 'pcr_6w', 'label': '6-week DNA PCR', 'kind': 'test', 'age_days': 42, 'guidance': 'Dried blood spot; start co-trimoxazole.'},
          {'key': 'pcr_6m', 'label': '6-month DNA PCR', 'kind': 'test', 'age_days': 182, 'guidance': 'Repeat DNA PCR.'},
          {'key': 'final_after_bf', 'label': 'Final test', 'kind': 'test', 'after_breastfeeding_days': 42, 'guidance': 'Six weeks after breastfeeding stops.'},
        ],
        'children': [
          {
            'child_id': 'c1',
            'name': 'Synthetic Baby',
            'date_of_birth': '2026-10-01',
            'exposure': {'risk_group': 'high', 'feeding': 'exclusive_breastfeeding'},
            'events': [
              {'id': 'e1', 'kind': 'pcr', 'event_date': '2026-10-01', 'schedule_key': 'pcr_birth', 'result': 'negative'},
            ],
          },
        ],
      });
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final (variant, file) in [('regular', 'Regular'), ('500', 'Medium'), ('600', 'SemiBold'), ('700', 'Bold'), ('800', 'ExtraBold')]) {
      for (final family in ['DMSans_$variant', if (variant == 'regular') 'Roboto']) {
        await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/DMSans-$file.ttf'))).load();
      }
    }
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    for (final (family, asset) in [('PhosphorRegular', 'Phosphor.ttf'), ('PhosphorBold', 'Phosphor-Bold.ttf')]) {
      await (FontLoader('packages/phosphoricons_flutter/$family')
            ..addFont(rootBundle.load('packages/phosphoricons_flutter/lib/fonts/$asset')))
          .load();
    }
  });

  final scan = PatientScan.ultrasound({
    'id': 'us-1', 'patient_id': 'mother-row', 'user_id': 'nurse-a', 'created_at': '2026-11-20T09:00:00Z',
    'workflow': 'manual_scan', 'analysis_provider': 'edgeDevice', 'overall_assessment': 'Single live fetus, normal growth',
    'overall_level': 'normal', 'estimated_gestational_age': 24, 'measurements': {'fetal_heart_rate': 148},
    'recommendation': 'Routine ANC follow-up.',
  })!;
  final anemia = PatientScan.anemia({
    'id': 'an-1', 'patient_id': 'CL-1042', 'user_id': 'nurse-b', 'created_at': '2026-12-01T10:00:00Z',
    'model_id': 'anemia', 'review_status': 'reviewed', 'review_notes': 'Pale conjunctiva; refer for Hb test.',
    'result': {'classification': 'moderate', 'confidence': .81, 'analysis_provider': 'edgeDevice'},
  });

  for (final size in _sizes.entries) {
    final tag = size.key;
    testWidgets('scans $tag', (tester) async {
      await _pump(tester, Scaffold(body: Builder(builder: (context) => ListView(padding: const EdgeInsets.all(16), children: [
            for (final s in [if (anemia != null) anemia, scan])
              PatientScanTile(scan: s, currentUserId: 'nurse-a',
                  onOpen: () => showPatientScanDetails(context, s, currentUserId: 'nurse-a')),
          ]))), size.value);
      await _shot(tester, 'scans_$tag');
      await tester.tap(find.byKey(const ValueKey('scan-tile-ultrasound-us-1')));
      await tester.pumpAndSettle();
      await _shot(tester, 'scan_detail_$tag');
    });
    testWidgets('health book $tag', (tester) async {
      await _pump(tester, Scaffold(body: SingleChildScrollView(child: ChildHealthBook(
          record: book.record(), today: DateTime(2026, 12, 6), motherName: 'Grace Banda',
          onRecordVisit: () {}, onRecordDose: (_) {}))), size.value);
      await _shot(tester, 'health_book_$tag');
    });
    for (final noClinic in [false, true]) {
      testWidgets('lookup ${noClinic ? 'no clinic' : 'found'} $tag', (tester) async {
        await _pump(tester, Scaffold(body: ChildLookupWidget(repository: _Lookup(noClinic: noClinic), wrapInShell: false)), size.value);
        if (!noClinic) await _shot(tester, 'lookup_empty_$tag');
        await tester.enterText(find.byKey(const ValueKey('child-lookup-input')), 'DWC-7KQM-X3PA');
        await tester.tap(find.byKey(const ValueKey('child-lookup-find')));
        await tester.pumpAndSettle();
        await _shot(tester, noClinic ? 'lookup_no_clinic_$tag' : 'lookup_found_$tag');
      });
    }
    testWidgets('visit booking $tag', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final child = ChildProfile(id: 'c', motherId: 'm', name: 'Mwila', sex: ChildSex.female,
          dateOfBirth: today.subtract(const Duration(days: 42)));
      const schedule = [
        VaccineScheduleEntry(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG', ageInDays: 0, displayOrder: 10),
        VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 1, doseLabel: 'OPV 1', ageInDays: 42, displayOrder: 30),
        VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 2, doseLabel: 'OPV 2', ageInDays: 70, displayOrder: 50),
      ];
      final record = ChildHealthRecord(child: child, schedule: schedule, immunizations: [
        ImmunizationRecord(id: 'b', childId: 'c', vaccineCode: 'BCG', doseNumber: 1, dateGiven: child.dateOfBirth),
      ], measurements: const []);
      await _pump(tester, Builder(builder: (context) => Scaffold(body: Center(child: TextButton(
          onPressed: () => showRecordVisitDialog(context, repository: ChildHealthRepository(), child: child,
              plan: CatchUpPlan.of(record.card(today)), reference: null),
          child: const Text('open'))))), size.value);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await _shot(tester, 'visit_booking_$tag');
    });
    testWidgets('recent patients $tag', (tester) async {
      final patients = [
        DashboardPatient(id: '1', name: 'Grace Banda', identifier: 'CL-1042', imported: true, activityAt: DateTime(2026, 12, 12)),
        DashboardPatient(id: '2', name: 'Chipo Mwale', identifier: 'CL-1043', activityAt: DateTime(2026, 12, 11)),
        DashboardPatient(id: '3', name: 'Natasha Phiri', missingFields: const ['phone'], activityAt: DateTime(2026, 12, 10)),
      ];
      await _pump(tester, Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [
            for (final p in patients) DashboardPatientRow(patient: p, onTap: () {}),
          ])), size.value);
      await _shot(tester, 'recent_patients_$tag');
    });
    testWidgets('hiv card $tag', (tester) async {
      await _pump(tester, Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: HivFollowupCard(
          motherId: 'TEST_MOM', repository: _Hiv(), today: () => DateTime(2026, 11, 20)))), size.value);
      await _shot(tester, 'hiv_closed_$tag');
      await tester.tap(find.byKey(const ValueKey('hiv-followup-toggle')));
      await tester.pumpAndSettle();
      await _shot(tester, 'hiv_open_$tag');
    });
    testWidgets('admin create $tag', (tester) async {
      for (final admin in [true, false]) {
        tester.view.physicalSize = size.value * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final router = GoRouter(initialLocation: '/a', routes: [
          GoRoute(path: '/a', builder: (_, __) => AdminCreateAccountWidget(isAdmin: () async => admin)),
        ]);
        addTearDown(router.dispose);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(RepaintBoundary(key: const ValueKey('ui-audit-root'),
            child: ChangeNotifierProvider.value(value: FFAppState(),
                child: MaterialApp.router(debugShowCheckedModeBanner: false, theme: clinicianTheme(), routerConfig: router))));
        await tester.pumpAndSettle();
        await _shot(tester, admin ? 'admin_create_$tag' : 'admin_locked_$tag');
      }
    });
  }
}
