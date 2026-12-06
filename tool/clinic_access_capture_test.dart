// Review captures for the clinic access admin screen (synthetic data only).
//   flutter test --update-goldens tool/clinic_access_capture_test.dart
// Output: docs/qa/clinic-access/*.png
import 'package:clinician/features/clinic_access/data/clinic_access_repository.dart';
import 'package:clinician/features/clinic_access/presentation/clinic_access_admin_widget.dart';
import 'package:clinician/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/clinician_navigation_test.dart' show loadNavigationFonts;

class _Repo extends ClinicAccessRepository {
  @override
  Future<bool> isAdmin() async => true;
  @override
  Future<ClinicAccessOverview> load() async => const ClinicAccessOverview(
        clinics: [
          ClinicEntry(id: 'A', name: 'Chawama Health Post', district: 'Lusaka'),
          ClinicEntry(id: 'B', name: 'Kanyama Clinic', district: 'Lusaka'),
          ClinicEntry(id: 'C', name: 'Chimwemwe Clinic'),
        ],
        officers: [DistrictOfficer(email: 'dho.lusaka@example.invalid', district: 'Lusaka')],
        unassigned: [
          UnassignedClinician(id: 'D1', name: 'Nurse Mwale', title: 'Midwife', phone: '+260 97 000 0000'),
          UnassignedClinician(id: 'D2'),
        ],
      );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await FlutterFlowTheme.initialize();
    await loadNavigationFonts();
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700]) {
      GoogleFonts.dmSans(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  Future<void> capture(WidgetTester tester, String name, Size size, {Future<void> Function()? before}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(textTheme: GoogleFonts.dmSansTextTheme(), colorScheme: const ColorScheme.light(primary: Color(0xFF1E3A8A))),
      home: Scaffold(backgroundColor: const Color(0xFFF8FAFC), body: ClinicAccessAdminWidget(repository: _Repo(), wrapInShell: false)),
    ));
    await tester.pumpAndSettle();
    if (before != null) await before();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/qa/clinic-access/$name.png'));
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('overview mobile', (tester) async => capture(tester, 'clinic-access-mobile', const Size(360, 1250)));
  testWidgets('assign clinic sheet', (tester) async => capture(tester, 'assign-clinic-sheet-mobile', const Size(360, 780),
      before: () async {
        await tester.tap(find.text('Nurse Mwale'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Chawama Health Post').last);
        await tester.pumpAndSettle();
      }));
  testWidgets('officer sheet', (tester) async => capture(tester, 'add-officer-sheet-mobile', const Size(360, 780),
      before: () async {
        await tester.ensureVisible(find.byKey(const ValueKey('access-add-officer')));
        await tester.tap(find.byKey(const ValueKey('access-add-officer')));
        await tester.pumpAndSettle();
      }));
}
