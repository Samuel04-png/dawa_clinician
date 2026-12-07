import 'package:flutter/foundation.dart';

import 'child_vaccine_card.dart';

// Shared rules: keep identical to DawaMom lib/features/child_health/domain/catch_up_plan.dart.

/// Where a child stands with routine vaccines today.
enum ImmunisationStanding {
  /// No vaccine doses in the active schedule.
  noSchedule,

  /// Every dose given (or its window has closed).
  complete,

  /// Nothing late and nothing due today.
  onTrack,

  /// Doses are due today, none late.
  dueToday,

  /// One or more doses are late.
  catchingUp,
}

/// What a clinic can give a child today, following the WHO catch-up rule that
/// doses of the same vaccine are at least four weeks apart. It never invents
/// a dose: everything comes from the child's [ChildVaccineCard].
@immutable
class CatchUpPlan {
  const CatchUpPlan._({
    required this.standing,
    required this.today,
    required this.lateCount,
    required this.giveToday,
    required this.waiting,
    required this.windowClosed,
    required this.nextVisitDate,
    required this.nextVisitDoses,
  });

  /// WHO minimum interval between doses of the same vaccine in a catch-up.
  static const minimumIntervalDays = 28;

  factory CatchUpPlan.of(ChildVaccineCard card) {
    final today = card.today;
    final vaccines =
        card.doses.where((d) => !d.entry.isSupplement).toList(growable: false);
    if (vaccines.isEmpty) {
      return CatchUpPlan._(
        standing: ImmunisationStanding.noSchedule,
        today: today,
        lateCount: 0,
        giveToday: const [],
        waiting: const [],
        windowClosed: const [],
        nextVisitDate: null,
        nextVisitDoses: const [],
      );
    }

    bool open(VaccineDoseView d) =>
        d.status == VaccineDoseStatus.overdue ||
        d.status == VaccineDoseStatus.dueToday ||
        d.status == VaccineDoseStatus.upcoming;

    final bySeries = <String, List<VaccineDoseView>>{};
    for (final dose in vaccines) {
      bySeries.putIfAbsent(dose.entry.vaccineCode, () => []).add(dose);
    }

    final giveToday = <VaccineDoseView>[];
    // Each open dose with the earliest day it could be given.
    final earliest = <VaccineDoseView, DateTime>{};
    for (final series in bySeries.values) {
      series.sort((a, b) => a.entry.doseNumber.compareTo(b.entry.doseNumber));
      DateTime? previous; // when the previous dose was (or will be) given
      for (final dose in series) {
        if (dose.status == VaccineDoseStatus.given) {
          previous = dose.record!.dateGiven;
          continue;
        }
        if (!open(dose)) continue;
        var day = dose.dueDate.isAfter(today) ? dose.dueDate : today;
        if (previous != null) {
          final gap = _addDays(previous, minimumIntervalDays);
          if (gap.isAfter(day)) day = gap;
        }
        earliest[dose] = day;
        if (day == today) giveToday.add(dose);
        previous = day;
      }
    }

    final windowClosed = vaccines
        .where((d) => d.status == VaccineDoseStatus.windowPassed)
        .toList(growable: false);
    final lateCount =
        vaccines.where((d) => d.status == VaccineDoseStatus.overdue).length;

    final later = earliest.entries.where((e) => e.value.isAfter(today)).toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final nextDate = later.isEmpty ? null : later.first.value;
    final nextDoses = [
      for (final e in later)
        if (e.value == nextDate) e.key,
    ];

    final ImmunisationStanding standing;
    if (earliest.isEmpty) {
      standing = ImmunisationStanding.complete;
    } else if (lateCount > 0) {
      standing = ImmunisationStanding.catchingUp;
    } else if (giveToday.isNotEmpty) {
      standing = ImmunisationStanding.dueToday;
    } else {
      standing = ImmunisationStanding.onTrack;
    }

    int order(VaccineDoseView a, VaccineDoseView b) {
      final due = a.dueDate.compareTo(b.dueDate);
      return due != 0
          ? due
          : a.entry.displayOrder.compareTo(b.entry.displayOrder);
    }

    return CatchUpPlan._(
      standing: standing,
      today: today,
      lateCount: lateCount,
      giveToday: List.unmodifiable(giveToday..sort(order)),
      waiting: List.unmodifiable([for (final e in later) e.key]
        ..sort((a, b) => earliest[a]!.compareTo(earliest[b]!))),
      windowClosed: windowClosed,
      nextVisitDate: nextDate,
      nextVisitDoses: List.unmodifiable(nextDoses..sort(order)),
    );
  }

  final ImmunisationStanding standing;
  final DateTime today;

  /// Doses past their due date that can still be given.
  final int lateCount;

  /// Doses that can be given at today's visit.
  final List<VaccineDoseView> giveToday;

  /// Open doses that cannot be given yet, earliest first.
  final List<VaccineDoseView> waiting;

  /// Doses that can no longer be given at this age.
  final List<VaccineDoseView> windowClosed;

  /// The next day a dose can be given after today's visit, if any.
  final DateTime? nextVisitDate;
  final List<VaccineDoseView> nextVisitDoses;

  /// Short status for a chip: "On track", "Due today", "5 doses late".
  String get headline => switch (standing) {
        ImmunisationStanding.noSchedule => 'No schedule',
        ImmunisationStanding.complete => 'Vaccines complete',
        ImmunisationStanding.onTrack => 'On track',
        ImmunisationStanding.dueToday => giveToday.length == 1
            ? '1 dose due today'
            : '${giveToday.length} doses due today',
        ImmunisationStanding.catchingUp =>
          lateCount == 1 ? '1 dose late' : '$lateCount doses late',
      };

  static DateTime _addDays(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);
}
