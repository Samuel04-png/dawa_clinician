import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/catch_up_plan.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/presentation/child_health_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _schedule = [
  VaccineScheduleEntry(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG', ageInDays: 0, displayOrder: 10),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 1, doseLabel: 'OPV 1', ageInDays: 42, displayOrder: 30),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 2, doseLabel: 'OPV 2', ageInDays: 70, displayOrder: 50),
];

class _Booking {
  _Booking(this.date, this.time, this.doses);
  final DateTime date;
  final String time;
  final List<String> doses;
}

class _Repo extends ChildHealthRepository {
  final doses = <String>[];
  final bookings = <_Booking>[];

  @override
  Future<String> recordImmunization({
    required String childId,
    required VaccineScheduleEntry dose,
    required DateTime dateGiven,
    String? batchNumber,
  }) async {
    doses.add(dose.doseLabel);
    return 'id';
  }

  @override
  Future<void> bookChildVisit({
    required ChildProfile child,
    required DateTime date,
    required String startTime,
    required List<String> doses,
  }) async =>
      bookings.add(_Booking(date, startTime, doses));
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  // Six weeks old, BCG given at birth: OPV 1 is due today, OPV 2 four weeks on.
  final child = ChildProfile(
    id: 'c', motherId: 'm', name: 'Mwila', sex: ChildSex.female,
    dateOfBirth: today.subtract(const Duration(days: 42)),
  );
  final record = ChildHealthRecord(
    child: child,
    schedule: _schedule,
    immunizations: [
      ImmunizationRecord(id: 'b', childId: 'c', vaccineCode: 'BCG', doseNumber: 1, dateGiven: child.dateOfBirth),
    ],
    measurements: const [],
  );
  final plan = CatchUpPlan.of(record.card(today));

  Future<VisitSaved?> open(WidgetTester tester, _Repo repo) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    VisitSaved? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result = await showRecordVisitDialog(context,
                repository: repo, child: child, plan: plan, reference: null),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('saving the visit books the next one by default', (tester) async {
    expect(plan.giveToday.map((d) => d.entry.doseLabel), ['OPV 1']);
    expect(plan.nextVisitDate, isNotNull);
    final repo = _Repo();
    await open(tester, repo);
    expect(find.text('Book the next visit'), findsOneWidget);
    expect(find.textContaining('For OPV 2'), findsOneWidget);

    await tester.ensureVisible(find.text('Save visit'));
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();

    expect(repo.doses, ['OPV 1']);
    expect(repo.bookings, hasLength(1));
    expect(repo.bookings.single.date, plan.nextVisitDate);
    expect(repo.bookings.single.time, '08:00');
    expect(repo.bookings.single.doses, ['OPV 2']);
    expect(find.text('Record today’s visit'), findsNothing);
  });

  testWidgets('unticking booking saves the visit without an appointment', (tester) async {
    final repo = _Repo();
    await open(tester, repo);
    await tester.ensureVisible(find.byKey(const ValueKey('visit-book-next')));
    await tester.tap(find.byKey(const ValueKey('visit-book-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visit-next-date')), findsNothing);
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();
    expect(repo.doses, ['OPV 1']);
    expect(repo.bookings, isEmpty);
  });

  test('the booked visit summary names the day', () {
    final saved = VisitSaved(doses: const ['OPV 1'], measured: false, nextVisit: DateTime(2027, 1, 4), booked: true);
    expect(saved.summary, '1 vaccine recorded. Next visit booked for Mon 4 Jan 2027.');
  });
}
