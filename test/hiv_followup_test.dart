import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:clinician/features/hiv_followup/data/hiv_followup_repository.dart';
import 'package:clinician/features/hiv_followup/domain/hiv_followup.dart';
import 'package:clinician/features/hiv_followup/presentation/hiv_followup_card.dart';

const _schedule = [
  {'key': 'pcr_birth', 'label': 'Birth DNA PCR', 'kind': 'test', 'age_days': 0, 'guidance': 'At birth.'},
  {'key': 'pcr_6w', 'label': '6-week DNA PCR', 'kind': 'test', 'age_days': 42, 'guidance': 'DBS.'},
  {'key': 'pcr_6m', 'label': '6-month DNA PCR', 'kind': 'test', 'age_days': 182, 'guidance': 'Repeat.'},
  {'key': 'final_after_bf', 'label': 'Final test', 'kind': 'test', 'after_breastfeeding_days': 42, 'guidance': 'Final.'},
];

Map<String, dynamic> _record({bool enrolled = true, String? stopped}) => {
      'mother': {'status': 'positive', 'on_art': true, 'source': 'clinician'},
      'schedule': _schedule,
      'children': [
        {
          'child_id': 'c1',
          'name': 'Synthetic Baby',
          'date_of_birth': '2026-10-01',
          'exposure': enrolled
              ? {'risk_group': 'high', 'feeding': 'exclusive_breastfeeding', 'breastfeeding_stopped_on': stopped}
              : null,
          'events': [
            {'id': 'e1', 'kind': 'pcr', 'event_date': '2026-10-01', 'schedule_key': 'pcr_birth', 'result': 'negative'},
          ],
        },
      ],
    };

class _FakeRepository extends HivFollowupRepository {
  _FakeRepository({required this.isAvailable, Map<String, dynamic>? record})
      : record = record ?? _record();

  final bool isAvailable;
  final Map<String, dynamic> record;
  int loads = 0;
  final recorded = <String>[];

  @override
  Future<bool> available() async => isAvailable;

  @override
  Future<HivFollowupRecord> load(String motherId) async {
    loads++;
    return HivFollowupRecord.fromMap(record);
  }

  @override
  Future<void> recordEvent({
    required String childId,
    required String kind,
    required DateTime eventDate,
    String? result,
    DateTime? resultDate,
    String? scheduleKey,
  }) async =>
      recorded.add('$childId/$kind/$scheduleKey/$result');
}

Widget _host(HivFollowupRepository repo) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: HivFollowupCard(
            motherId: 'TEST_MOM',
            repository: repo,
            today: () => DateTime(2026, 11, 20),
          ),
        ),
      ),
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('schedule', () {
    final record = HivFollowupRecord.fromMap(_record());
    final child = record.children.single;

    test('marks done, overdue, due soon, upcoming and waiting', () {
      final steps = child.steps(record.schedule, DateTime(2026, 11, 20));
      expect([for (final s in steps) s.state], [
        HeiStepState.done, // birth PCR recorded
        HeiStepState.overdue, // 6-week PCR was due 12 Nov
        HeiStepState.upcoming, // 6-month PCR in April
        HeiStepState.waiting, // final test: breastfeeding not stopped
      ]);
      expect(steps[1].dueOn, DateTime(2026, 11, 12));
    });

    test('6-week PCR is due soon in the two weeks before', () {
      final steps = child.steps(record.schedule, DateTime(2026, 11, 1));
      expect(steps[1].state, HeiStepState.dueSoon);
    });

    test('final test is dated from when breastfeeding stopped', () {
      final stopped =
          HivFollowupRecord.fromMap(_record(stopped: '2027-06-01'));
      final steps = stopped.children.single
          .steps(stopped.schedule, DateTime(2026, 11, 20));
      expect(steps.last.dueOn, DateTime(2027, 7, 13));
      expect(steps.last.state, HeiStepState.upcoming);
    });
  });

  testWidgets('renders nothing when the feature is off or not permitted',
      (tester) async {
    final repo = _FakeRepository(isAvailable: false);
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hiv-followup-card')), findsNothing);
    expect(find.textContaining('HIV'), findsNothing);
    expect(repo.loads, 0);
  });

  testWidgets('stays closed until opened, then shows the schedule',
      (tester) async {
    final repo = _FakeRepository(isAvailable: true);
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    expect(find.text('Confidential follow-up'), findsOneWidget);
    expect(find.text('Synthetic Baby'), findsNothing);
    expect(repo.loads, 0, reason: 'nothing is fetched (or logged) until opened');

    await tester.tap(find.byKey(const ValueKey('hiv-followup-toggle')));
    await tester.pumpAndSettle();
    expect(repo.loads, 1);
    expect(find.text('Living with HIV'), findsOneWidget);
    expect(find.text('Synthetic Baby'), findsOneWidget);
    expect(find.text('Overdue'), findsOneWidget);
    expect(find.text('Done · Negative'), findsOneWidget);
  });

  testWidgets('records a test result against the schedule step',
      (tester) async {
    final repo = _FakeRepository(isAvailable: true);
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hiv-followup-toggle')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('hiv-record-pcr_6w')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hiv-event-result')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Negative').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hiv-event-save')));
    await tester.pumpAndSettle();

    expect(repo.recorded, ['c1/pcr/pcr_6w/negative']);
    expect(repo.loads, 2, reason: 'reloads after saving');
  });

  testWidgets('a child not yet enrolled offers enrolment only',
      (tester) async {
    final repo =
        _FakeRepository(isAvailable: true, record: _record(enrolled: false));
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hiv-followup-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Not enrolled as HIV-exposed'), findsOneWidget);
    expect(find.byKey(const ValueKey('hiv-enrol-c1')), findsOneWidget);
    expect(find.text('Overdue'), findsNothing);
  });
}
