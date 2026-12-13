import 'package:clinician/features/child_health/domain/catch_up_plan.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/child_vaccine_card.dart';
import 'package:flutter_test/flutter_test.dart';

/// OPV 0 is only given in the first 14 days of life (Dr Kalisto, 13 Dec 2026).
/// The schedule rows here deliberately have no max_age_in_days: the rule must
/// hold from code alone.
void main() {
  final dob = DateTime(2026, 9, 1);
  final child = ChildProfile(id: 'c', motherId: 'm', name: 'Baby', sex: ChildSex.female, dateOfBirth: dob);
  const schedule = [
    VaccineScheduleEntry(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG', ageInDays: 0, displayOrder: 10),
    VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 0, doseLabel: 'OPV 0', ageInDays: 0, displayOrder: 20),
    VaccineScheduleEntry(vaccineCode: 'OPV', vaccineName: 'OPV', doseNumber: 1, doseLabel: 'OPV 1', ageInDays: 42, displayOrder: 30),
  ];

  ChildVaccineCard cardAt(int days, {int grace = ChildVaccineRules.clinicianOverdueGraceDays}) =>
      ChildVaccineCard.build(
        child: child,
        schedule: schedule,
        records: const [],
        today: dob.add(Duration(days: days)),
        overdueGraceDays: grace,
      );

  VaccineDoseView opv0(ChildVaccineCard card) =>
      card.doses.singleWhere((d) => ChildVaccineRules.isOpv0(d.entry));

  for (final grace in [ChildVaccineRules.clinicianOverdueGraceDays, ChildVaccineRules.motherOverdueGraceDays]) {
    group('grace $grace days', () {
      test('day 3: OPV 0 is due now, not late', () {
        final card = cardAt(3, grace: grace);
        expect(opv0(card).status, VaccineDoseStatus.dueToday);
        expect(card.dueToday.map((d) => d.entry.doseLabel), contains('OPV 0'));
      });

      test('day 14: still due (last day of the window)', () {
        final card = cardAt(14, grace: grace);
        expect(opv0(card).status, VaccineDoseStatus.dueToday);
        expect(card.overdue.map((d) => d.entry.doseLabel), isNot(contains('OPV 0')));
      });

      test('day 15: window passed, not due and not late', () {
        final card = cardAt(15, grace: grace);
        expect(opv0(card).status, VaccineDoseStatus.windowPassed);
        expect([...card.overdue, ...card.dueToday].map((d) => d.entry.doseLabel), isNot(contains('OPV 0')));
        expect(windowPassedLabel(opv0(card).entry), 'Birth dose window passed');
      });

      test('12 weeks: window passed; not in catch-up; next visit is not OPV 0', () {
        final card = cardAt(84, grace: grace);
        expect(opv0(card).status, VaccineDoseStatus.windowPassed);
        expect(card.overdue.map((d) => d.entry.doseLabel), isNot(contains('OPV 0')));
        expect(card.next?.entry.doseLabel, isNot('OPV 0'));
        final plan = CatchUpPlan.of(card);
        String label(VaccineDoseView d) => d.entry.doseLabel;
        expect([...plan.giveToday, ...plan.waiting, ...plan.nextVisitDoses].map(label), isNot(contains('OPV 0')));
        expect(plan.windowClosed.map(label), contains('OPV 0'));
      });
    });
  }

  test('BCG keeps its own longer window (not affected by the OPV 0 rule)', () {
    final card = cardAt(84);
    final bcg = card.doses.singleWhere((d) => d.entry.vaccineCode == 'BCG');
    expect(bcg.status, VaccineDoseStatus.overdue);
    expect(windowPassedLabel(bcg.entry), 'Window passed');
  });
}
