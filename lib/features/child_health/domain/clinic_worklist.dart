import 'package:flutter/foundation.dart';

import '../data/child_health_repository.dart';
import 'catch_up_plan.dart';
import 'child_health_report.dart';
import 'child_records.dart';
import 'growth_trend.dart';
import 'who_growth.dart';

/// Why a child is on the clinic worklist. A child can have several reasons.
enum WorklistReason { dueThisWeek, late, missedVisit, growth }

/// One child the clinic should act on, with everything needed to act from
/// the list: what is due, whom to call, and why.
@immutable
class WorklistEntry {
  const WorklistEntry({
    required this.child,
    required this.reasons,
    required this.plan,
    required this.motherName,
    this.motherPhone,
    this.missedVisit,
    this.growthNote,
    this.bookedVisit,
  });

  final ChildProfile child;
  final Set<WorklistReason> reasons;
  final CatchUpPlan plan;
  final String motherName;
  final String? motherPhone;
  final DateTime? missedVisit;

  /// The next open booking for this child (or its mother) from today on.
  final DateTime? bookedVisit;

  /// Flag labels or a faltering note, when growth needs attention.
  final String? growthNote;

  /// Doses this entry is about: late or due today, else the next visit's.
  List<String> get doseLabels => [
        for (final d
            in plan.giveToday.isNotEmpty ? plan.giveToday : plan.nextVisitDoses)
          d.entry.doseLabel,
      ];

  /// Sort key: most urgent first (late, then missed, growth, then due soonest).
  int get _rank => reasons.contains(WorklistReason.late)
      ? 0
      : reasons.contains(WorklistReason.missedVisit)
          ? 1
          : reasons.contains(WorklistReason.growth)
              ? 2
              : 3;
}

/// The clinic's child follow-up list for today. Pure: the same input and day
/// always give the same list.
abstract final class ClinicWorklist {
  /// Children older than this are no longer followed by the under-five clinic.
  static const underFiveDays = 1826;

  /// Missed visits older than this are left to the facility report.
  static const missedLookbackDays = 60;

  static List<WorklistEntry> build({
    required ChildReportInput input,
    required DateTime today,
    WhoGrowthReference? reference,
  }) {
    final day = DateTime(today.year, today.month, today.day);
    final weekEnd = DateTime(day.year, day.month, day.day + 7);
    final dosesByChild = <String, List<ImmunizationRecord>>{};
    for (final d in input.immunizations) {
      dosesByChild.putIfAbsent(d.childId, () => []).add(d);
    }
    final growthByChild = <String, List<GrowthMeasurement>>{};
    for (final m in input.measurements) {
      growthByChild.putIfAbsent(m.childId, () => []).add(m);
    }

    final entries = <WorklistEntry>[];
    for (final child in input.children) {
      final age = day.difference(child.dateOfBirth).inDays;
      if (age < 0 || age > underFiveDays) continue;
      final record = ChildHealthRecord(
        child: child,
        schedule: input.schedule,
        immunizations: dosesByChild[child.id] ?? const [],
        measurements: [...?growthByChild[child.id]]
          ..sort((a, b) => a.measuredOn.compareTo(b.measuredOn)),
      );
      final plan = CatchUpPlan.of(record.card(day));
      final reasons = <WorklistReason>{};
      if (plan.standing == ImmunisationStanding.catchingUp) {
        reasons.add(WorklistReason.late);
      } else if (plan.giveToday.isNotEmpty ||
          (plan.nextVisitDate != null &&
              plan.nextVisitDate!.isBefore(weekEnd))) {
        reasons.add(WorklistReason.dueThisWeek);
      }

      final lookback =
          DateTime(day.year, day.month, day.day - missedLookbackDays);
      final missed = input.visits
          .where((v) =>
              v.motherId == child.motherId &&
              v.missedOn(day) &&
              !v.date.isBefore(lookback))
          .map((v) => v.date)
          .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
      if (missed != null) reasons.add(WorklistReason.missedVisit);

      // A booking that names another child is not this child's.
      final booked = input.visits
          .where((v) =>
              v.motherId == child.motherId &&
              const {'pending', 'confirmed', 'rescheduled'}
                  .contains(v.status) &&
              !v.date.isBefore(day) &&
              (v.reason == null ||
                  !v.reason!.startsWith('Child clinic: ') ||
                  v.reason!.startsWith('Child clinic: ${child.name}')))
          .map((v) => v.date)
          .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);

      String? growthNote;
      if (reference != null && record.activeMeasurements.isNotEmpty) {
        final trend = GrowthTrend.of(record, reference);
        final labels = [for (final f in trend.flags) f.label];
        if (trend.action != null) {
          labels.add(trend.action!.startsWith('Weight is not')
              ? 'Not gaining weight'
              : 'Gaining too slowly');
        }
        if (labels.isNotEmpty) {
          growthNote = labels.join(' · ');
          reasons.add(WorklistReason.growth);
        }
      }

      if (reasons.isEmpty) continue;
      final mother = input.mothers[child.motherId];
      entries.add(WorklistEntry(
        child: child,
        reasons: reasons,
        plan: plan,
        motherName: mother?.$1 ?? 'Mother not recorded',
        motherPhone:
            (mother?.$2?.trim().isEmpty ?? true) ? null : mother!.$2!.trim(),
        missedVisit: missed,
        growthNote: growthNote,
        bookedVisit: booked,
      ));
    }
    entries.sort((a, b) {
      final rank = a._rank.compareTo(b._rank);
      if (rank != 0) return rank;
      final late = b.plan.lateCount.compareTo(a.plan.lateCount);
      if (late != 0) return late;
      final aNext = a.plan.giveToday.isNotEmpty ? day : a.plan.nextVisitDate;
      final bNext = b.plan.giveToday.isNotEmpty ? day : b.plan.nextVisitDate;
      if (aNext != null && bNext != null) return aNext.compareTo(bNext);
      return a.child.name.compareTo(b.child.name);
    });
    return List.unmodifiable(entries);
  }
}
