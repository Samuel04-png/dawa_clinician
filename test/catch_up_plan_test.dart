import 'package:clinician/features/child_health/domain/catch_up_plan.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/child_vaccine_card.dart';
import 'package:flutter_test/flutter_test.dart';

const _schedule = [
  VaccineScheduleEntry(
      vaccineCode: 'BCG',
      vaccineName: 'BCG',
      doseNumber: 1,
      doseLabel: 'BCG',
      ageInDays: 0,
      displayOrder: 10,
      maxAgeInDays: 365),
  VaccineScheduleEntry(
      vaccineCode: 'OPV',
      vaccineName: 'OPV',
      doseNumber: 0,
      doseLabel: 'OPV 0',
      ageInDays: 0,
      displayOrder: 20,
      maxAgeInDays: 14),
  VaccineScheduleEntry(
      vaccineCode: 'OPV',
      vaccineName: 'OPV',
      doseNumber: 1,
      doseLabel: 'OPV 1',
      ageInDays: 42,
      displayOrder: 30),
  VaccineScheduleEntry(
      vaccineCode: 'OPV',
      vaccineName: 'OPV',
      doseNumber: 2,
      doseLabel: 'OPV 2',
      ageInDays: 70,
      displayOrder: 31),
  VaccineScheduleEntry(
      vaccineCode: 'OPV',
      vaccineName: 'OPV',
      doseNumber: 3,
      doseLabel: 'OPV 3',
      ageInDays: 98,
      displayOrder: 32),
  VaccineScheduleEntry(
      vaccineCode: 'ROTA',
      vaccineName: 'Rota',
      doseNumber: 1,
      doseLabel: 'Rota 1',
      ageInDays: 42,
      displayOrder: 40,
      maxAgeInDays: 105),
  VaccineScheduleEntry(
      vaccineCode: 'MR',
      vaccineName: 'MR',
      doseNumber: 1,
      doseLabel: 'MR 1',
      ageInDays: 274,
      displayOrder: 50),
  VaccineScheduleEntry(
      vaccineCode: 'VITA',
      vaccineName: 'Vitamin A',
      doseNumber: 1,
      doseLabel: 'Vitamin A',
      ageInDays: 182,
      displayOrder: 60,
      category: ChildScheduleCategory.vitaminA),
];

ChildProfile _child(DateTime dob) => ChildProfile(
    id: 'c',
    motherId: 'm',
    name: 'Test',
    sex: ChildSex.female,
    dateOfBirth: dob);

ImmunizationRecord _given(String code, int dose, DateTime on) =>
    ImmunizationRecord(
        id: '$code$dose',
        childId: 'c',
        vaccineCode: code,
        doseNumber: dose,
        dateGiven: on);

CatchUpPlan _plan(DateTime dob, DateTime today,
        [List<ImmunizationRecord> records = const []]) =>
    CatchUpPlan.of(
      ChildVaccineCard.build(
        child: _child(dob),
        schedule: _schedule,
        records: records,
        today: today,
        categories: ChildScheduleCategory.values.toSet(),
      ),
    );

List<String> _labels(List<VaccineDoseView> doses) =>
    [for (final d in doses) d.entry.doseLabel];

void main() {
  test('a 12-month-old with nothing given gets one dose per series today', () {
    final plan = _plan(DateTime(2025, 12, 7), DateTime(2026, 12, 7));
    expect(plan.standing, ImmunisationStanding.catchingUp);
    // BCG closed at 12 months exactly? 365 days -> still open today.
    expect(_labels(plan.giveToday), ['BCG', 'OPV 1', 'MR 1']);
    expect(_labels(plan.windowClosed), ['OPV 0', 'Rota 1']);
    expect(plan.nextVisitDate, DateTime(2027, 1, 4));
    expect(_labels(plan.nextVisitDoses), ['OPV 2']);
    expect(_labels(plan.waiting), ['OPV 2', 'OPV 3']);
    // Late doses that can still be given; closed windows and supplements excluded.
    expect(plan.lateCount, 5);
    expect(plan.headline, '5 doses late');
  });

  test('the next dose in a series waits four weeks after the last one', () {
    final plan = _plan(DateTime(2026, 1, 1), DateTime(2026, 6, 1), [
      _given('BCG', 1, DateTime(2026, 1, 1)),
      _given('OPV', 0, DateTime(2026, 1, 1)),
      _given('OPV', 1, DateTime(2026, 5, 20)),
      _given('ROTA', 1, DateTime(2026, 2, 12)),
    ]);
    expect(plan.giveToday, isEmpty);
    expect(plan.nextVisitDate, DateTime(2026, 6, 17));
    expect(_labels(plan.nextVisitDoses), ['OPV 2']);
    expect(plan.standing, ImmunisationStanding.catchingUp);
  });

  test('on track and due today', () {
    final dob = DateTime(2026, 1, 1);
    final birth = [_given('BCG', 1, dob), _given('OPV', 0, dob)];
    final before = _plan(dob, DateTime(2026, 2, 1), birth);
    expect(before.standing, ImmunisationStanding.onTrack);
    expect(before.headline, 'On track');
    expect(before.nextVisitDate, DateTime(2026, 2, 12));
    expect(_labels(before.nextVisitDoses), ['OPV 1', 'Rota 1']);

    final due = _plan(dob, DateTime(2026, 2, 12), birth);
    expect(due.standing, ImmunisationStanding.dueToday);
    expect(_labels(due.giveToday), ['OPV 1', 'Rota 1']);
    expect(due.headline, '2 doses due today');
  });
}
