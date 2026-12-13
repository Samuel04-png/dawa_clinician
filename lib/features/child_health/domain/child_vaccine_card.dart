import 'package:flutter/foundation.dart';

import 'child_records.dart';

// Shared rules: keep identical to DawaMom lib/features/child_health/domain/child_vaccine_card.dart.

enum VaccineDoseStatus {
  given,
  overdue,
  dueToday,
  upcoming,

  /// Supplements only: a round that was not given before the next round of
  /// the same product became due. It is history, not something to chase.
  missed,

  /// The dose can no longer be given at this age (for example OPV 0 after the
  /// first 14 days, or BCG after 12 months). Not counted as overdue; the
  /// family is asked to check with the clinic.
  windowPassed,
}

/// Clinical timing rules for the vaccine card. These values are deliberately
/// central so the clinical lead's answers change one place.
abstract final class ChildVaccineRules {
  /// Clinicians see a dose as overdue from the day after its due date.
  static const clinicianOverdueGraceDays = 0;

  /// Mothers see "Due" for 14 days after the due date, then "Overdue"
  /// (clinical default agreed 2026-12-01 pending Dr Kalisto's review).
  static const motherOverdueGraceDays = 14;

  /// Birth doses (BCG, OPV 0) are given at the first contact after birth, often
  /// days later. They read as "due now", not late, for the first 14 days (the
  /// OPV 0 window), for mothers and clinicians alike.
  static const birthDoseGraceDays = 14;

  /// Days ahead of the due date that a reminder is sent.
  static const reminderLeadDays = 3;

  /// OPV 0 is only given in the first 14 days of life (Dr Kalisto, 13 Dec
  /// 2026). After that, with none recorded, it is neither due nor late: it
  /// reads "Birth dose window passed", is left out of due/late counts and
  /// catch-up plans. Holds even if a schedule row lacks max_age_in_days.
  static const opv0WindowDays = 14;

  static bool isOpv0(VaccineScheduleEntry entry) =>
      entry.vaccineCode.toUpperCase() == 'OPV' && entry.doseNumber == 0;

  /// Oldest age (days) at which [entry] may still be given, or null.
  static int? lastAgeInDays(VaccineScheduleEntry entry) =>
      isOpv0(entry) ? opv0WindowDays : entry.maxAgeInDays;
}

/// The one label every screen shows for a dose whose window has passed.
String windowPassedLabel(VaccineScheduleEntry entry) =>
    ChildVaccineRules.isOpv0(entry) ? 'Birth dose window passed' : 'Window passed';

@immutable
class VaccineDoseView {
  const VaccineDoseView({
    required this.entry,
    required this.dueDate,
    required this.status,
    this.record,
  });

  final VaccineScheduleEntry entry;
  final DateTime dueDate;
  final VaccineDoseStatus status;
  final ImmunizationRecord? record;
}

@immutable
class VaccineAgeGroup {
  const VaccineAgeGroup({required this.ageInDays, required this.doses});

  final int ageInDays;
  final List<VaccineDoseView> doses;

  bool get allGiven => doses.every((dose) => dose.status == VaccineDoseStatus.given);

  bool get isPast => doses.every((dose) =>
      dose.status == VaccineDoseStatus.given || dose.status == VaccineDoseStatus.missed);
}

/// A read-only view of one child's card, derived from the active schedule and
/// the clinic's non-voided records. It never invents a dose or a date.
@immutable
class ChildVaccineCard {
  const ChildVaccineCard._(this.doses, this.today);

  factory ChildVaccineCard.build({
    required ChildProfile child,
    required List<VaccineScheduleEntry> schedule,
    required List<ImmunizationRecord> records,
    required DateTime today,
    Set<ChildScheduleCategory> categories = const {ChildScheduleCategory.vaccine},
    int overdueGraceDays = ChildVaccineRules.clinicianOverdueGraceDays,
  }) {
    final day = DateTime(today.year, today.month, today.day);
    final given = <String, ImmunizationRecord>{};
    for (final record in records) {
      if (record.childId != child.id || record.isVoided) continue;
      final existing = given[record.key];
      if (existing == null || record.dateGiven.isBefore(existing.dateGiven)) {
        given[record.key] = record;
      }
    }
    final ordered = schedule.where((e) => categories.contains(e.category)).toList()
      ..sort((a, b) {
        final age = a.ageInDays.compareTo(b.ageInDays);
        return age != 0 ? age : a.displayOrder.compareTo(b.displayOrder);
      });
    final doses = [
      for (final entry in ordered)
        _view(entry, child.dateOfBirth, given[entry.key], day, ordered, overdueGraceDays),
    ];
    return ChildVaccineCard._(List.unmodifiable(doses), day);
  }

  final List<VaccineDoseView> doses;

  /// The day the card was built for.
  final DateTime today;

  static VaccineDoseView _view(
    VaccineScheduleEntry entry,
    DateTime dob,
    ImmunizationRecord? record,
    DateTime today,
    List<VaccineScheduleEntry> all,
    int graceDays,
  ) {
    final due = DateTime(dob.year, dob.month, dob.day + entry.ageInDays);
    final VaccineDoseStatus status;
    final nextRoundDue = entry.isSupplement &&
        all.any((other) =>
            other.vaccineCode == entry.vaccineCode &&
            other.doseNumber > entry.doseNumber &&
            !today.isBefore(DateTime(dob.year, dob.month, dob.day + other.ageInDays)));
    if (record != null) {
      status = VaccineDoseStatus.given;
    } else if (nextRoundDue) {
      status = VaccineDoseStatus.missed;
    } else if (ChildVaccineRules.lastAgeInDays(entry) case final last?
        when today.isAfter(DateTime(dob.year, dob.month, dob.day + last))) {
      status = VaccineDoseStatus.windowPassed;
    } else if (today.isAfter(due.add(Duration(
        days: entry.ageInDays == 0 && graceDays < ChildVaccineRules.birthDoseGraceDays
            ? ChildVaccineRules.birthDoseGraceDays
            : graceDays)))) {
      status = VaccineDoseStatus.overdue;
    } else if (!today.isBefore(due)) {
      status = VaccineDoseStatus.dueToday;
    } else {
      status = VaccineDoseStatus.upcoming;
    }
    return VaccineDoseView(
      entry: entry,
      dueDate: due,
      status: status,
      record: record,
    );
  }

  bool get isEmpty => doses.isEmpty;

  /// Every active dose has been given (missed supplement rounds are history).
  /// Growth tracking continues afterwards.
  bool get isComplete =>
      doses.isNotEmpty &&
      doses.every((d) =>
          d.status == VaccineDoseStatus.given ||
          d.status == VaccineDoseStatus.missed ||
          d.status == VaccineDoseStatus.windowPassed);

  List<VaccineDoseView> get overdue =>
      doses.where((d) => d.status == VaccineDoseStatus.overdue).toList();

  List<VaccineDoseView> get dueToday =>
      doses.where((d) => d.status == VaccineDoseStatus.dueToday).toList();

  int get givenCount =>
      doses.where((d) => d.status == VaccineDoseStatus.given).length;

  /// The earliest dose that still needs to be given (overdue first).
  VaccineDoseView? get next {
    for (final dose in doses) {
      if (dose.status != VaccineDoseStatus.given &&
          dose.status != VaccineDoseStatus.missed &&
          dose.status != VaccineDoseStatus.windowPassed) {
        return dose;
      }
    }
    return null;
  }

  /// Doses that share the next due date (for example the 6-week visit).
  List<VaccineDoseView> get nextVisit {
    final first = next;
    if (first == null) return const [];
    return doses
        .where((d) =>
            d.status != VaccineDoseStatus.given &&
            d.status != VaccineDoseStatus.missed &&
            d.status != VaccineDoseStatus.windowPassed &&
            d.dueDate == first.dueDate)
        .toList();
  }

  List<VaccineAgeGroup> get groups {
    final byAge = <int, List<VaccineDoseView>>{};
    for (final dose in doses) {
      byAge.putIfAbsent(dose.entry.ageInDays, () => []).add(dose);
    }
    final ages = byAge.keys.toList()..sort();
    return [
      for (final age in ages) VaccineAgeGroup(ageInDays: age, doses: byAge[age]!),
    ];
  }
}

/// "At birth", "6 weeks", "9 months": the label used on Zambian under-five
/// cards for a schedule visit.
String vaccineVisitLabel(int ageInDays) {
  if (ageInDays == 0) return 'At birth';
  if (ageInDays % 7 == 0 && ageInDays < 120) return '${ageInDays ~/ 7} weeks';
  final months = (ageInDays / 30.4375).round();
  return months == 1 ? '1 month' : '$months months';
}
