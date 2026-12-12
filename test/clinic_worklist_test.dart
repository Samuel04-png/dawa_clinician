import 'dart:convert';
import 'dart:io';

import 'package:clinician/application/home/widgets/home_child_worklist.dart';
import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_health_report.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/clinic_worklist.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _schedule = [
  VaccineScheduleEntry(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG', ageInDays: 0, displayOrder: 10),
  VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 1, doseLabel: 'OPV 1', ageInDays: 42, displayOrder: 30),
  VaccineScheduleEntry(vaccineCode: 'PENTA', vaccineName: 'Penta', doseNumber: 1, doseLabel: 'Penta 1', ageInDays: 42, displayOrder: 40),
  VaccineScheduleEntry(vaccineCode: 'MR', vaccineName: 'MR', doseNumber: 1, doseLabel: 'MR 1', ageInDays: 274, displayOrder: 60),
];

ChildProfile _child(String id, DateTime dob, {String mother = 'm1', double? weight}) => ChildProfile(
    id: id, motherId: mother, name: 'Child $id', sex: ChildSex.female, dateOfBirth: dob, birthWeightKg: weight);

ImmunizationRecord _dose(String child, String code, int n, DateTime on) =>
    ImmunizationRecord(id: '$child$code$n', childId: child, vaccineCode: code, doseNumber: n, dateGiven: on);

class _Repo extends ChildHealthRepository {
  _Repo(this.input);
  final ChildReportInput input;
  @override
  Future<ChildReportInput> loadReportInput({bool clinicOnly = false}) async => input;
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  final today = DateTime(2026, 12, 7);
  final reference = WhoGrowthReference.fromJson(
      jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync()) as Map<String, dynamic>);

  // a: 12 months, nothing given → late. b: 40 days, BCG given → OPV 1/Penta 1
  // due in 2 days. c: up to date at 5 months → not listed. d: missed visit.
  // e: 4 months, weighed twice with no gain → growth.
  final input = ChildReportInput(
    children: [
      _child('a', DateTime(2025, 12, 7)),
      _child('b', DateTime(2026, 10, 30), mother: 'm2'),
      _child('c', DateTime(2026, 7, 7), mother: 'm3'),
      _child('d', DateTime(2026, 11, 30), mother: 'm4'),
      _child('e', DateTime(2026, 8, 7), mother: 'm5', weight: 3.2),
    ],
    schedule: _schedule,
    immunizations: [
      _dose('b', 'BCG', 1, DateTime(2026, 10, 30)),
      _dose('c', 'BCG', 1, DateTime(2026, 7, 7)),
      _dose('c', 'OPV', 1, DateTime(2026, 8, 18)),
      _dose('c', 'PENTA', 1, DateTime(2026, 8, 18)),
      _dose('d', 'BCG', 1, DateTime(2026, 11, 30)),
      _dose('e', 'BCG', 1, DateTime(2026, 8, 7)),
      _dose('e', 'OPV', 1, DateTime(2026, 9, 18)),
      _dose('e', 'PENTA', 1, DateTime(2026, 9, 18)),
    ],
    measurements: [
      GrowthMeasurement(id: 'e1', childId: 'e', measuredOn: DateTime(2026, 11, 7), weightKg: 5.6, lengthHeightCm: 60),
      GrowthMeasurement(id: 'e2', childId: 'e', measuredOn: DateTime(2026, 12, 5), weightKg: 5.6, lengthHeightCm: 61),
    ],
    mothers: {
      'm1': ('Mother One', '+260 97 000 0001'),
      'm2': ('Mother Two', null),
      'm3': ('Mother Three', '0970000003'),
      'm4': ('Mother Four', '0970000004'),
      'm5': ('Mother Five', '0970000005'),
    },
    visits: [ReportVisit(motherId: 'm4', date: DateTime(2026, 12, 1), status: 'pending')],
  );

  test('lists late, due-this-week, missed and growth children, most urgent first', () {
    final list = ClinicWorklist.build(input: input, today: today, reference: reference);
    expect(list.map((e) => e.child.id), ['a', 'd', 'e', 'b']);
    expect(list[0].reasons, {WorklistReason.late});
    expect(list[0].doseLabels, containsAll(['BCG', 'OPV 1', 'Penta 1']));
    expect(list[1].reasons, contains(WorklistReason.missedVisit));
    expect(list[2].reasons, {WorklistReason.growth});
    expect(list[2].growthNote, contains('Not gaining weight'));
    expect(list[3].reasons, {WorklistReason.dueThisWeek});
    expect(list[3].plan.nextVisitDate, DateTime(2026, 12, 11));
    expect(list[3].motherPhone, isNull);
  });

  test('a missed visit older than the lookback is left to the report', () {
    final old = ChildReportInput(
      children: [_child('d', DateTime(2026, 11, 30), mother: 'm4')],
      schedule: _schedule,
      immunizations: [_dose('d', 'BCG', 1, DateTime(2026, 11, 30))],
      measurements: const [],
      visits: [ReportVisit(motherId: 'm4', date: DateTime(2026, 9, 1), status: 'missed')],
    );
    expect(ClinicWorklist.build(input: old, today: today), isEmpty);
  });

  testWidgets('filters, call button and opening a child', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: HomeChildWorklist(
            repository: _Repo(input),
            reference: reference,
            today: today,
            onOpenChild: opened.add,
            onCall: calls.add,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Child clinic follow-up'), findsOneWidget);
    for (final id in ['a', 'b', 'd', 'e']) {
      expect(find.byKey(ValueKey('worklist-row-$id')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('worklist-row-c')), findsNothing);
    // No phone for b's mother: no call button.
    expect(find.byKey(const ValueKey('worklist-call-b')), findsNothing);
    expect(find.textContaining('no phone recorded'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('worklist-filter-late')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('worklist-row-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('worklist-row-b')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('worklist-call-a')));
    expect(calls, ['+260 97 000 0001']);

    // The filter row scrolls sideways on a phone.
    await tester.ensureVisible(find.byKey(const ValueKey('worklist-filter-growth')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('worklist-filter-growth')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not gaining weight'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('worklist-row-e')));
    expect(opened, ['e']);
  });

  test('a booked visit is shown on the row, only for the child it names', () {
    final booked = ChildReportInput(
      children: [_child('a', DateTime(2025, 12, 7)), _child('f', DateTime(2025, 12, 7))],
      schedule: _schedule,
      immunizations: const [],
      measurements: const [],
      visits: [
        ReportVisit(motherId: 'm1', date: DateTime(2026, 12, 14), status: 'confirmed', reason: 'Child clinic: Child a · BCG'),
        ReportVisit(motherId: 'm1', date: DateTime(2026, 12, 9), status: 'completed', reason: 'Child clinic: Child a'),
      ],
    );
    final list = ClinicWorklist.build(input: booked, today: today);
    expect(list.firstWhere((e) => e.child.id == 'a').bookedVisit, DateTime(2026, 12, 14));
    expect(list.firstWhere((e) => e.child.id == 'f').bookedVisit, isNull);
  });
}
