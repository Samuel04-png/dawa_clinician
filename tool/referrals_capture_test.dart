// Review captures for referrals between clinics (synthetic data only).
//   flutter test --update-goldens tool/referrals_capture_test.dart
// Output: docs/qa/referrals/*.png
import 'package:clinician/features/referrals/data/referral_repository.dart';
import 'package:clinician/features/referrals/presentation/refer_child_sheet.dart';
import 'package:clinician/features/referrals/presentation/referrals_widget.dart';
import 'package:clinician/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/clinician_navigation_test.dart' show loadNavigationFonts;

Referral _r(String id, String child, bool incoming, ReferralStatus status,
        ReferralUrgency urgency, String reason,
        {String? note}) =>
    Referral(
      id: id,
      childId: 'c-$id',
      childName: child,
      childDateOfBirth: DateTime(2026, 5, 1),
      fromClinic: incoming ? 'Chawama Health Post' : 'Levy Mwanawasa Hospital',
      toClinic: incoming ? 'Levy Mwanawasa Hospital' : 'Kanyama Clinic',
      urgency: urgency,
      reason: reason,
      status: status,
      createdAt: DateTime(2026, 12, 6, 9, 30),
      incoming: incoming,
      createdByName: 'Nurse Mwale',
      respondedByName: note == null ? null : 'Dr Phiri',
      respondedAt: note == null ? null : DateTime(2026, 12, 6, 14),
      responseNote: note,
    );

class _Repo extends ReferralRepository {
  @override
  Future<String?> myClinicId() async => 'B';
  @override
  Future<List<ReferralClinic>> clinics() async => const [
        ReferralClinic(
            id: 'A', name: 'Chawama Health Post', district: 'Lusaka'),
        ReferralClinic(
            id: 'B', name: 'Levy Mwanawasa Hospital', district: 'Lusaka'),
        ReferralClinic(id: 'C', name: 'Kanyama Clinic', district: 'Lusaka'),
        ReferralClinic(
            id: 'D', name: 'Chongwe District Hospital', district: 'Chongwe'),
      ];
  @override
  Future<ReferralInbox> inbox() async =>
      ReferralInbox(myClinicId: 'B', referrals: [
        _r(
            '1',
            'Mwila Banda',
            true,
            ReferralStatus.sent,
            ReferralUrgency.emergency,
            'Not feeding, very sleepy, fast breathing. Needs admission today.'),
        _r(
            '2',
            'Chanda Tembo',
            true,
            ReferralStatus.accepted,
            ReferralUrgency.urgent,
            'Weight-for-length below -3 SD; needs inpatient feeding'),
        _r('3', 'Bwalya Zulu', true, ReferralStatus.completed,
            ReferralUrgency.routine, 'Heart murmur heard at 6-week visit',
            note: 'Echo normal. Follow up at home clinic.'),
        _r('4', 'Natasha Mulenga', false, ReferralStatus.declined,
            ReferralUrgency.routine, 'Closer to home for growth monitoring',
            note: 'Mother is registered at Matero.'),
      ]);
}

void main() {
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
  });

  Future<void> capture(WidgetTester tester, String name, Size size, Widget body,
      {Future<void> Function()? before}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          textTheme: GoogleFonts.dmSansTextTheme(),
          colorScheme: const ColorScheme.light(primary: Color(0xFF1E3A8A))),
      home: Scaffold(backgroundColor: const Color(0xFFF8FAFC), body: body),
    ));
    await tester.pumpAndSettle();
    if (before != null) await before();
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../docs/qa/referrals/$name.png'));
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Widget inbox() => ReferralsWidget(repository: _Repo(), wrapInShell: false);

  testWidgets(
      'incoming',
      (tester) async => capture(
          tester, 'referrals-incoming-mobile', const Size(360, 780), inbox()));
  testWidgets(
      'sent',
      (tester) async => capture(
              tester, 'referrals-sent-mobile', const Size(360, 780), inbox(),
              before: () async {
            await tester.tap(find.text('Sent'));
            await tester.pumpAndSettle();
          }));
  testWidgets(
      'detail',
      (tester) async => capture(
              tester, 'referral-detail-mobile', const Size(360, 780), inbox(),
              before: () async {
            await tester.tap(find.byKey(const ValueKey('referral-1')));
            await tester.pumpAndSettle();
          }));
  testWidgets(
      'decline',
      (tester) async => capture(
              tester, 'referral-decline-mobile', const Size(360, 780), inbox(),
              before: () async {
            await tester.tap(find.byKey(const ValueKey('referral-1')));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const ValueKey('referral-decline')));
            await tester.pumpAndSettle();
          }));
  testWidgets(
      'refer sheet',
      (tester) async => capture(
            tester,
            'refer-child-sheet-mobile',
            const Size(360, 900),
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showReferChildSheet(context,
                      childId: 'c1',
                      childName: 'Mwila Banda',
                      repository: _Repo()),
                  child: const Text('open'),
                ),
              ),
            ),
            before: () async {
              await tester.tap(find.text('open'));
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(const ValueKey('refer-clinic-D')));
              await tester.tap(find.text('Emergency'));
              await tester.pumpAndSettle();
            },
          ));
}
