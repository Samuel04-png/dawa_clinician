import 'package:clinician/features/patient_record/patient_scans.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final rows = <String, List<Map<String, dynamic>>>{
    'ultrasound_scan_records': [
      {
        'id': 'us-1',
        'patient_id': 'mother-row',
        'user_id': 'nurse-a',
        'created_at': '2026-11-20T09:00:00Z',
        'workflow': 'manual_scan',
        'analysis_provider': 'edgeDevice',
        'overall_assessment': 'Single live fetus, normal growth',
        'overall_level': 'normal',
        'estimated_gestational_age': 24,
        'measurements': {'fetal_heart_rate': 148},
        'recommendation': 'Routine ANC follow-up.',
      }
    ],
    'anemia_screening_records': [
      {
        'id': 'an-1',
        'patient_id': 'CL-1042',
        'user_id': 'nurse-b',
        'created_at': '2026-12-01T10:00:00Z',
        'model_id': 'anemia',
        'review_status': 'reviewed',
        'review_notes': 'Pale conjunctiva; refer for Hb test.',
        'result': {'classification': 'moderate', 'confidence': .81, 'analysis_provider': 'edgeDevice'},
      }
    ],
  };

  test('loads every scan type for both of the mother\'s ids, newest first', () async {
    final asked = <String, List<String>>{};
    final repo = PatientScansRepository(loadRows: (table, ids) async {
      asked[table] = ids;
      return rows[table] ?? const [];
    });
    final result = await repo.load(['CL-1042', 'mother-row']);
    expect(asked['ultrasound_scan_records'], ['CL-1042', 'mother-row']);
    expect(result.scans.map((s) => s.kind),
        [PatientScanKind.anemia, PatientScanKind.ultrasound]);
    final us = result.scans.last;
    expect(us.headline, 'Single live fetus, normal growth');
    expect(us.tone, PatientScanTone.good);
    expect(us.source, 'Dawa device');
    expect(us.details, contains(('Gestational age', '24 weeks')));
    final an = result.scans.first;
    expect(an.headline, 'Moderate');
    expect(an.status, 'Reviewed');
    expect(an.tone, PatientScanTone.watch);
    expect(an.details, contains(('Confidence', '81%')));
  });

  test('a failing table is reported, not shown as "no scans"', () async {
    final repo = PatientScansRepository(loadRows: (table, ids) async {
      if (table == 'anemia_screening_records') throw StateError('offline');
      return rows[table] ?? const [];
    });
    final result = await repo.load(['CL-1042']);
    expect(result.unavailable, {PatientScanKind.anemia});
    expect(result.scans, hasLength(1));
  });

  testWidgets('a scan row opens its detail and says who recorded it',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final scan = PatientScan.ultrasound(rows['ultrasound_scan_records']!.first)!;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => PatientScanTile(
            scan: scan,
            currentUserId: 'nurse-a',
            onOpen: () => showPatientScanDetails(context, scan, currentUserId: 'nurse-a'),
          ),
        ),
      ),
    ));
    expect(find.text('ULTRASOUND'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('scan-tile-ultrasound-us-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-detail')), findsOneWidget);
    expect(find.text('Routine ANC follow-up.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
