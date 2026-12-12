import 'package:flutter/foundation.dart';

import 'child_records.dart';
import 'child_vaccine_card.dart';
import 'who_growth.dart';

/// Inputs for the facility report: everything the clinician can see.
@immutable
class ChildReportInput {
  const ChildReportInput({
    required this.children,
    required this.schedule,
    required this.immunizations,
    required this.measurements,
    this.mothers = const {},
    this.visits = const [],
  });

  final List<ChildProfile> children;
  final List<VaccineScheduleEntry> schedule;

  /// Recorded and voided rows; voided rows are ignored by the report.
  final List<ImmunizationRecord> immunizations;
  final List<GrowthMeasurement> measurements;

  /// Mother id → (name, phone) for follow-up contact.
  final Map<String, (String, String?)> mothers;

  /// Child-health visits booked through DawaMom (existing appointments).
  final List<ReportVisit> visits;
}

@immutable
class ReportVisit {
  const ReportVisit({
    required this.motherId,
    required this.date,
    required this.status,
    this.reason,
  });

  final String motherId;
  final DateTime date;
  final String status;
  final String? reason;

  bool missedOn(DateTime today) =>
      status == 'missed' ||
      (const {'pending', 'confirmed', 'rescheduled'}.contains(status) &&
          date.isBefore(today));
}

@immutable
class FollowUpEntry {
  const FollowUpEntry({
    required this.child,
    required this.overdue,
    required this.guardianName,
    this.guardianPhone,
    this.missedVisit,
  });

  final ChildProfile child;
  final List<String> overdue;
  final String guardianName;
  final String? guardianPhone;
  final DateTime? missedVisit;
}

/// Facility immunisation and growth indicators for a period. Pure and
/// deterministic: the same inputs always give the same numbers.
@immutable
class ChildHealthReport {
  const ChildHealthReport._({
    required this.from,
    required this.to,
    required this.childrenUnderFive,
    required this.dosesByLabel,
    required this.fullyImmunisedUnder1,
    required this.eligibleUnder1,
    required this.fullyImmunisedUnder2,
    required this.eligibleUnder2,
    required this.penta1,
    required this.penta3,
    required this.zeroDose,
    required this.followUp,
    required this.growthAssessed,
    required this.flagCounts,
    required this.muacCounts,
    required this.lowBirthWeight,
    required this.vitaminAEligible,
    required this.vitaminACovered,
  });

  final DateTime from;
  final DateTime to;
  final int childrenUnderFive;

  /// Dose label → doses given in the period (voided entries excluded).
  final Map<String, int> dosesByLabel;

  /// Children aged 12–23 months who received every active vaccine due by
  /// 12 months before their first birthday.
  final int fullyImmunisedUnder1;
  final int eligibleUnder1;

  /// Children aged 24–35 months who received every active vaccine due by
  /// 24 months before their second birthday.
  final int fullyImmunisedUnder2;
  final int eligibleUnder2;

  /// Penta 1 and Penta 3 doses given in the period, for the dropout rate.
  final int penta1;
  final int penta3;

  /// Children older than 10 weeks with no Penta 1 recorded.
  final List<ChildProfile> zeroDose;
  final List<FollowUpEntry> followUp;

  /// Children with at least one measurement, using the latest.
  final int growthAssessed;
  final Map<String, int> flagCounts;
  final Map<MuacZone, int> muacCounts;
  final int lowBirthWeight;

  /// Children 6–59 months with a vitamin A dose in the last 6 months.
  final int vitaminAEligible;
  final int vitaminACovered;

  double? get pentaDropoutPercent =>
      penta1 == 0 ? null : (penta1 - penta3) / penta1 * 100;

  static ChildHealthReport build({
    required ChildReportInput input,
    required DateTime from,
    required DateTime to,
    required DateTime today,
    WhoGrowthReference? reference,
  }) {
    final day = DateTime(today.year, today.month, today.day);
    DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
    DateTime addMonths(DateTime d, int n) =>
        DateTime(d.year, d.month + n, d.day);
    bool inPeriod(DateTime d) => !d.isBefore(from) && !d.isAfter(to);
    final active = input.children.where((c) => c.isActiveOn(day)).toList();
    final vaccines = input.schedule.where((e) => !e.isSupplement).toList();
    final doses = input.immunizations.where((d) => !d.isVoided).toList();
    final byChild = <String, List<ImmunizationRecord>>{};
    for (final dose in doses) {
      byChild.putIfAbsent(dose.childId, () => []).add(dose);
    }
    final labels = {for (final e in input.schedule) e.key: e.doseLabel};

    final dosesByLabel = <String, int>{};
    var penta1 = 0, penta3 = 0;
    for (final dose in doses.where((d) => inPeriod(d.dateGiven))) {
      final label =
          labels[dose.key] ?? '${dose.vaccineCode} ${dose.doseNumber}';
      dosesByLabel[label] = (dosesByLabel[label] ?? 0) + 1;
      if (dose.vaccineCode == 'PENTA' && dose.doseNumber == 1) penta1++;
      if (dose.vaccineCode == 'PENTA' && dose.doseNumber == 3) penta3++;
    }

    bool fullyBy(ChildProfile child, int months) {
      final cutoff = addMonths(child.dateOfBirth, months);
      final mine = byChild[child.id] ?? const [];
      for (final entry in vaccines) {
        if (addDays(child.dateOfBirth, entry.ageInDays)
            .isAfter(addDays(cutoff, -1))) continue;
        final ok =
            mine.any((d) => d.key == entry.key && d.dateGiven.isBefore(cutoff));
        if (!ok) return false;
      }
      return true;
    }

    int ageMonths(ChildProfile c) {
      var m = (day.year - c.dateOfBirth.year) * 12 +
          day.month -
          c.dateOfBirth.month;
      if (day.day < c.dateOfBirth.day) m -= 1;
      return m;
    }

    final cohort1 =
        active.where((c) => ageMonths(c) >= 12 && ageMonths(c) < 24).toList();
    final cohort2 =
        active.where((c) => ageMonths(c) >= 24 && ageMonths(c) < 36).toList();

    final zeroDose = active
        .where((c) => day.difference(c.dateOfBirth).inDays > 70)
        .where((c) => !(byChild[c.id] ?? const [])
            .any((d) => d.vaccineCode == 'PENTA' && d.doseNumber == 1))
        .toList();

    final followUp = <FollowUpEntry>[];
    for (final child in active) {
      final card = ChildVaccineCard.build(
        child: child,
        schedule: input.schedule,
        records: doses,
        today: day,
        categories: ChildScheduleCategory.values.toSet(),
      );
      final overdue = [for (final d in card.overdue) d.entry.doseLabel];
      final missed = input.visits
          .where((v) => v.motherId == child.motherId && v.missedOn(day))
          .map((v) => v.date)
          .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
      if (overdue.isEmpty && missed == null) continue;
      final mother = input.mothers[child.motherId];
      followUp.add(FollowUpEntry(
        child: child,
        overdue: overdue,
        guardianName: mother?.$1 ?? 'Mother not recorded',
        guardianPhone: mother?.$2,
        missedVisit: missed,
      ));
    }
    followUp.sort((a, b) => b.overdue.length.compareTo(a.overdue.length));

    final flagCounts = <String, int>{};
    final muacCounts = <MuacZone, int>{};
    var assessed = 0;
    if (reference != null) {
      for (final child in active) {
        final mine = input.measurements
            .where((m) => m.childId == child.id && !m.isVoided)
            .toList()
          ..sort((a, b) => a.measuredOn.compareTo(b.measuredOn));
        if (mine.isEmpty) continue;
        assessed++;
        final a = GrowthAssessment.of(
            child: child, measurement: mine.last, reference: reference);
        for (final flag in a.flags) {
          flagCounts[flag.label] = (flagCounts[flag.label] ?? 0) + 1;
        }
        if (a.muac != null)
          muacCounts[a.muac!] = (muacCounts[a.muac!] ?? 0) + 1;
      }
    }

    final vitaminAEligible = active.where((c) => ageMonths(c) >= 6).toList();
    final sixMonthsAgo = addMonths(day, -6);
    final vitaminACovered = vitaminAEligible
        .where((c) => (byChild[c.id] ?? const []).any((d) =>
            d.vaccineCode == 'VITA' && !d.dateGiven.isBefore(sixMonthsAgo)))
        .length;

    return ChildHealthReport._(
      from: from,
      to: to,
      childrenUnderFive: active.length,
      dosesByLabel: dosesByLabel,
      fullyImmunisedUnder1: cohort1.where((c) => fullyBy(c, 12)).length,
      eligibleUnder1: cohort1.length,
      fullyImmunisedUnder2: cohort2.where((c) => fullyBy(c, 24)).length,
      eligibleUnder2: cohort2.length,
      penta1: penta1,
      penta3: penta3,
      zeroDose: zeroDose,
      followUp: followUp,
      growthAssessed: assessed,
      flagCounts: flagCounts,
      muacCounts: muacCounts,
      lowBirthWeight: active.where((c) => c.lowBirthWeight).length,
      vitaminAEligible: vitaminAEligible.length,
      vitaminACovered: vitaminACovered,
    );
  }

  /// CSV with one indicator per row, then the follow-up list.
  String toCsv(String Function(DateTime) formatDate) {
    String cell(Object? v) {
      final text = v?.toString() ?? '';
      return text.contains(RegExp(r'[",\n]'))
          ? '"${text.replaceAll('"', '""')}"'
          : text;
    }

    String row(List<Object?> cells) => cells.map(cell).join(',');
    String pct(int n, int d) => d == 0 ? '' : (n / d * 100).toStringAsFixed(1);
    final lines = <String>[
      row([
        'Dawa child health report',
        '${formatDate(from)} to ${formatDate(to)}'
      ]),
      row(['Indicator', 'Value', 'Denominator', 'Percent']),
      row(['Children under 5', childrenUnderFive, '', '']),
      row([
        'Fully immunised under 1 (12-23 months)',
        fullyImmunisedUnder1,
        eligibleUnder1,
        pct(fullyImmunisedUnder1, eligibleUnder1)
      ]),
      row([
        'Fully immunised under 2 (24-35 months)',
        fullyImmunisedUnder2,
        eligibleUnder2,
        pct(fullyImmunisedUnder2, eligibleUnder2)
      ]),
      row(['Penta 1 given in period', penta1, '', '']),
      row(['Penta 3 given in period', penta3, '', '']),
      row([
        'Penta 1 to 3 dropout',
        pentaDropoutPercent?.toStringAsFixed(1) ?? '',
        '',
        ''
      ]),
      row(['Zero-dose children (no Penta 1)', zeroDose.length, '', '']),
      row(['Children needing follow-up', followUp.length, '', '']),
      row(['Children with growth measured', growthAssessed, '', '']),
      for (final e in flagCounts.entries)
        row([e.key, e.value, growthAssessed, pct(e.value, growthAssessed)]),
      for (final e in muacCounts.entries)
        row(['MUAC ${e.key.name}', e.value, '', '']),
      row([
        'Low birth weight (<2.5 kg)',
        lowBirthWeight,
        childrenUnderFive,
        pct(lowBirthWeight, childrenUnderFive)
      ]),
      row([
        'Vitamin A in last 6 months (6-59 months)',
        vitaminACovered,
        vitaminAEligible,
        pct(vitaminACovered, vitaminAEligible)
      ]),
      '',
      row(['Doses given in period', 'Count']),
      for (final e
          in (dosesByLabel.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key))))
        row([e.key, e.value]),
      '',
      row([
        'Follow-up: child',
        'Date of birth',
        'Overdue',
        'Missed visit',
        'Mother',
        'Phone'
      ]),
      for (final f in followUp)
        row([
          f.child.name,
          formatDate(f.child.dateOfBirth),
          f.overdue.join('; '),
          f.missedVisit == null ? '' : formatDate(f.missedVisit!),
          f.guardianName,
          f.guardianPhone ?? '',
        ]),
    ];
    return lines.join('\n');
  }
}
