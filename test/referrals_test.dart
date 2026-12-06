import 'package:clinician/features/referrals/data/referral_repository.dart';
import 'package:clinician/features/referrals/presentation/refer_child_sheet.dart';
import 'package:clinician/features/referrals/presentation/referrals_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

Referral _referral({
  String id = 'r1',
  bool incoming = true,
  ReferralStatus status = ReferralStatus.sent,
  ReferralUrgency urgency = ReferralUrgency.urgent,
}) =>
    Referral(
      id: id,
      childId: 'c1',
      childName: 'Mwila Banda',
      childDateOfBirth: DateTime(2026, 5, 1),
      fromClinic: 'Chawama Health Post',
      toClinic: 'Levy Mwanawasa Hospital',
      urgency: urgency,
      reason: 'Weight-for-length below -3 SD; needs inpatient feeding',
      status: status,
      createdAt: DateTime(2026, 12, 6, 9, 30),
      incoming: incoming,
      createdByName: 'Nurse Mwale',
    );

class _FakeRepository extends ReferralRepository {
  _FakeRepository(
      {List<Referral>? referrals, this.myClinic = 'A', this.failUpdate})
      : referrals = referrals ??
            [
              _referral(),
              _referral(
                  id: 'r2',
                  incoming: false,
                  status: ReferralStatus.completed,
                  urgency: ReferralUrgency.routine)
            ];

  List<Referral> referrals;
  final String? myClinic;
  final String? failUpdate;
  final updates = <String>[];
  final created = <String>[];

  @override
  Future<String?> myClinicId() async => myClinic;

  @override
  Future<List<ReferralClinic>> clinics() async => const [
        ReferralClinic(id: 'A', name: 'Chawama Health Post'),
        ReferralClinic(
            id: 'B', name: 'Levy Mwanawasa Hospital', district: 'Lusaka'),
      ];

  @override
  Future<ReferralInbox> inbox() async =>
      ReferralInbox(myClinicId: myClinic, referrals: referrals);

  @override
  Future<void> update(String referralId, ReferralAction action,
      {String? note}) async {
    if (failUpdate != null) throw ReferralException(failUpdate!);
    updates.add('$referralId ${action.name} ${note ?? ''}'.trim());
    referrals = [
      for (final r in referrals)
        r.id == referralId
            ? Referral(
                id: r.id,
                childId: r.childId,
                childName: r.childName,
                fromClinic: r.fromClinic,
                toClinic: r.toClinic,
                urgency: r.urgency,
                reason: r.reason,
                createdAt: r.createdAt,
                incoming: r.incoming,
                status: switch (action) {
                  ReferralAction.accept => ReferralStatus.accepted,
                  ReferralAction.decline => ReferralStatus.declined,
                  ReferralAction.complete => ReferralStatus.completed,
                  ReferralAction.cancel => ReferralStatus.cancelled,
                })
            : r,
    ];
  }

  @override
  Future<void> create({
    required String childId,
    required String toClinicId,
    required ReferralUrgency urgency,
    required String reason,
  }) async =>
      created.add('$childId $toClinicId ${urgency.name} $reason');
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(360, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await tester.pumpAndSettle();
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('incoming and sent tabs with urgency and status', (tester) async {
    await _pump(tester,
        ReferralsWidget(repository: _FakeRepository(), wrapInShell: false));
    expect(find.text('From Chawama Health Post · 6 Dec'), findsOneWidget);
    expect(find.text('Urgent'), findsOneWidget);
    expect(find.text('Waiting for reply'), findsOneWidget);
    await tester.tap(find.text('Sent'));
    await tester.pumpAndSettle();
    expect(find.text('To Levy Mwanawasa Hospital · 6 Dec'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
  });

  testWidgets('accepting then completing an incoming referral', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, ReferralsWidget(repository: repo, wrapInShell: false));
    await tester.tap(find.byKey(const ValueKey('referral-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('referral-accept')));
    await tester.pumpAndSettle();
    expect(repo.updates, ['r1 accept']);
    expect(find.text('Referral accepted.'), findsOneWidget);
    expect(find.text('Accepted'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('referral-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('referral-complete')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('referral-note')),
        'Admitted and discharged on RUTF');
    await tester.tap(find.byKey(const ValueKey('referral-complete')));
    await tester.pumpAndSettle();
    expect(repo.updates.last, 'r1 complete Admitted and discharged on RUTF');
  });

  testWidgets('declining needs a reason', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, ReferralsWidget(repository: repo, wrapInShell: false));
    await tester.tap(find.byKey(const ValueKey('referral-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('referral-decline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('referral-accept')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('referral-decline')));
    await tester.pumpAndSettle();
    expect(find.text('Say why, in at least 5 characters.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('referral-note')),
        'No paediatric ward beds this week');
    await tester.tap(find.byKey(const ValueKey('referral-decline')));
    await tester.pumpAndSettle();
    expect(repo.updates, ['r1 decline No paediatric ward beds this week']);
  });

  testWidgets('a failed update keeps the sheet open with the reason',
      (tester) async {
    final repo =
        _FakeRepository(failUpdate: 'This referral cannot be changed that way');
    await _pump(tester, ReferralsWidget(repository: repo, wrapInShell: false));
    await tester.tap(find.byKey(const ValueKey('referral-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('referral-accept')));
    await tester.pumpAndSettle();
    expect(
        find.text('This referral cannot be changed that way'), findsOneWidget);
    expect(find.byKey(const ValueKey('referral-accept')), findsOneWidget);
  });

  testWidgets('a clinician with no clinic is told why', (tester) async {
    await _pump(
        tester,
        ReferralsWidget(
            repository: _FakeRepository(myClinic: null, referrals: []),
            wrapInShell: false));
    expect(find.text('No clinic on your account'), findsOneWidget);
  });

  testWidgets('open child health record from a referral', (tester) async {
    String? opened;
    await _pump(
        tester,
        ReferralsWidget(
            repository: _FakeRepository(),
            wrapInShell: false,
            onOpenChild: (_, id) => opened = id));
    await tester.tap(find.byKey(const ValueKey('referral-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('referral-open-child')));
    await tester.pumpAndSettle();
    expect(opened, 'c1');
  });

  testWidgets('refer sheet lists other clinics and validates', (tester) async {
    final repo = _FakeRepository();
    String? result;
    await _pump(
      tester,
      Builder(
        builder: (context) => FilledButton(
          onPressed: () async => result = await showReferChildSheet(context,
              childId: 'c1', childName: 'Mwila', repository: repo),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Refer Mwila'), findsOneWidget);
    expect(find.byKey(const ValueKey('refer-clinic-A')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('refer-send')));
    await tester.pumpAndSettle();
    expect(find.text('Choose the clinic to refer to.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('refer-clinic-B')));
    await tester.tap(find.text('Emergency'));
    await tester.pumpAndSettle();
    expect(find.textContaining('also phone the clinic'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('refer-reason')),
        'Severe dehydration, not drinking');
    await tester.ensureVisible(find.byKey(const ValueKey('refer-send')));
    await tester.tap(find.byKey(const ValueKey('refer-send')));
    await tester.pumpAndSettle();
    expect(repo.created, ['c1 B emergency Severe dehydration, not drinking']);
    expect(result, 'Levy Mwanawasa Hospital');
  });
}
