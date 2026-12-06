import 'package:clinician/features/clinic_access/data/clinic_access_repository.dart';
import 'package:clinician/features/clinic_access/presentation/clinic_access_admin_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeRepository extends ClinicAccessRepository {
  _FakeRepository({this.admin = true, this.failOfficer});
  final bool admin;
  final String? failOfficer;
  final calls = <String>[];

  List<ClinicEntry> clinics = const [
    ClinicEntry(id: 'A', name: 'Chawama Health Post', district: 'Lusaka'),
    ClinicEntry(id: 'B', name: 'Kanyama Clinic'),
  ];
  List<DistrictOfficer> officers = const [];
  List<UnassignedClinician> unassigned = const [
    UnassignedClinician(id: 'D1', name: 'Nurse Banda', phone: '+260 97 000 0000'),
  ];

  @override
  Future<bool> isAdmin() async => admin;

  @override
  Future<ClinicAccessOverview> load() async =>
      ClinicAccessOverview(clinics: clinics, officers: officers, unassigned: unassigned);

  @override
  Future<void> setClinicDistrict(String clinicId, String? district) async {
    calls.add('district $clinicId ${district ?? ''}'.trim());
    clinics = [
      for (final c in clinics) c.id == clinicId ? ClinicEntry(id: c.id, name: c.name, district: district) : c,
    ];
  }

  @override
  Future<void> setDistrictOfficer(String email, String? district) async {
    if (failOfficer != null) throw ClinicAccessException(failOfficer!);
    calls.add('officer $email ${district ?? ''}'.trim());
    officers = [
      ...officers.where((o) => o.email != email),
      if (district != null) DistrictOfficer(email: email, district: district),
    ];
  }

  @override
  Future<void> setClinicianClinic(String doctorId, String clinicId) async {
    calls.add('clinic $doctorId $clinicId');
    unassigned = unassigned.where((u) => u.id != doctorId).toList();
  }
}

Future<void> _pump(WidgetTester tester, _FakeRepository repo) async {
  tester.view.physicalSize = const Size(360, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: ClinicAccessAdminWidget(repository: repo, wrapInShell: false)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('shows clinics, districts and clinicians without a clinic', (tester) async {
    await _pump(tester, _FakeRepository());
    expect(find.text('District: Lusaka'), findsOneWidget);
    expect(find.text('No district set'), findsOneWidget);
    expect(find.text('Clinicians not in a clinic'), findsOneWidget);
    expect(find.text('Nurse Banda'), findsOneWidget);
  });

  testWidgets('setting a district with a suggestion', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('access-clinic-B')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Lusaka'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('access-sheet-save')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['district B Lusaka']);
    expect(find.text('District: Lusaka'), findsNWidgets(2));
  });

  testWidgets('adding a clinician to a clinic removes them from the list', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('access-unassigned-D1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('access-sheet-save')));
    await tester.pumpAndSettle();
    expect(find.text('Choose a clinic.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('clinic-choice-A')));
    await tester.tap(find.byKey(const ValueKey('access-sheet-save')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['clinic D1 A']);
    expect(find.text('Clinicians not in a clinic'), findsNothing);
  });

  testWidgets('district officers are added with validation and can be removed', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, repo);
    await tester.ensureVisible(find.byKey(const ValueKey('access-add-officer')));
    await tester.tap(find.byKey(const ValueKey('access-add-officer')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('officer-email')), 'not-an-email');
    await tester.tap(find.byKey(const ValueKey('access-sheet-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter the email'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('officer-email')), 'dho@example.invalid');
    await tester.enterText(find.byKey(const ValueKey('officer-district')), 'Lusaka');
    await tester.tap(find.byKey(const ValueKey('access-sheet-save')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['officer dho@example.invalid Lusaka']);
    expect(find.text('dho@example.invalid'), findsOneWidget);

    await tester.ensureVisible(find.text('dho@example.invalid'));
    await tester.tap(find.text('dho@example.invalid'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'officer dho@example.invalid');
    expect(find.text('dho@example.invalid'), findsNothing);
  });

  testWidgets('a server message stays in the sheet', (tester) async {
    await _pump(tester, _FakeRepository(failOfficer: 'No account uses this email'));
    await tester.ensureVisible(find.byKey(const ValueKey('access-add-officer')));
    await tester.tap(find.byKey(const ValueKey('access-add-officer')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('officer-email')), 'nobody@example.invalid');
    await tester.enterText(find.byKey(const ValueKey('officer-district')), 'Lusaka');
    await tester.tap(find.byKey(const ValueKey('access-sheet-save')));
    await tester.pumpAndSettle();
    expect(find.text('No account uses this email'), findsOneWidget);
  });

  testWidgets('non-admins see an explanation', (tester) async {
    await _pump(tester, _FakeRepository(admin: false));
    expect(find.text('Admins only'), findsOneWidget);
    expect(find.byKey(const ValueKey('access-clinics')), findsNothing);
  });
}
