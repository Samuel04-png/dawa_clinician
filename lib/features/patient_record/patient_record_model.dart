import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/child_vaccine_card.dart';

/// The link staff share when inviting a mother to DawaMom.
/// Needs product confirmation before release (see docs/ux-polish.md).
const dawaMomInviteLink = 'https://dawa-health.com/';

/// What the record header and care plan need about the mother. Read-only,
/// built from the existing record; nothing here is stored.
@immutable
class PatientShellSummary {
  const PatientShellSummary({
    required this.name,
    this.ageYears,
    this.phone = '',
    this.clinicName = '',
    this.identifier = '',
    this.onDawaMom = false,
    this.syncedAt,
    this.missingFields = const [],
  });

  final String name;
  final int? ageYears;
  final String phone;
  final String clinicName;
  final String identifier;
  final bool onDawaMom;
  final DateTime? syncedAt;
  final List<String> missingFields;

  String get displayName => name.trim().isEmpty ? 'Name not recorded' : name.trim();
  String get firstName => displayName.split(RegExp(r'\s+')).first;
}

enum CareTone { now, soon, info }

/// One line of the care plan: what needs doing, for whom, and where to tap.
@immutable
class PatientCareItem {
  const PatientCareItem({
    required this.key,
    required this.title,
    required this.detail,
    required this.tone,
    required this.icon,
    this.actionLabel,
    this.target,
  });

  final String key;
  final String title;
  final String detail;
  final CareTone tone;
  final IconData icon;
  final String? actionLabel;

  /// Which tab the action opens (see PatientRecordTab).
  final PatientRecordTab? target;
}

/// The tabs of the record, in order.
enum PatientRecordTab {
  overview('Overview'),
  children('Children'),
  pregnancy('Pregnancy & ANC'),
  screenings('Screenings'),
  appointments('Appointments'),
  timeline('Timeline');

  const PatientRecordTab(this.label);
  final String label;
}

/// Something that happened on the record, newest first in the timeline.
@immutable
class PatientTimelineEvent {
  const PatientTimelineEvent({
    required this.at,
    required this.title,
    this.detail,
    this.fromApp = false,
    this.by,
  });

  final DateTime at;
  final String title;
  final String? detail;
  final bool fromApp;
  final String? by;
}

/// The care plan, most urgent first. It only arranges facts the record
/// already holds (vaccine card states, missing fields, sync age); it makes
/// no clinical decisions of its own.
List<PatientCareItem> buildCarePlan({
  required PatientShellSummary summary,
  required List<ChildSummary>? children,
  required int? screeningCount,
  required DateTime now,
}) {
  final items = <PatientCareItem>[];
  final today = DateTime(now.year, now.month, now.day);
  for (final c in children ?? const <ChildSummary>[]) {
    if (!c.child.isActiveOn(today)) continue;
    final card = c.card;
    final late = card.doses.where((d) => d.status == VaccineDoseStatus.overdue).toList();
    final dueToday = card.doses.where((d) => d.status == VaccineDoseStatus.dueToday).toList();
    if (late.isNotEmpty) {
      items.add(PatientCareItem(
        key: 'care-vaccines-late-${c.child.id}',
        title: '${c.child.name}: ${late.length == 1 ? '1 vaccine' : '${late.length} vaccines'} past due',
        detail: late.take(4).map((d) => d.entry.doseLabel).join(', ') +
            (late.length > 4 ? ' and ${late.length - 4} more' : ''),
        tone: CareTone.now,
        icon: Icons.vaccines_outlined,
        actionLabel: 'Open card',
        target: PatientRecordTab.children,
      ));
    } else if (dueToday.isNotEmpty) {
      items.add(PatientCareItem(
        key: 'care-vaccines-today-${c.child.id}',
        title: '${c.child.name}: vaccines due today',
        detail: dueToday.map((d) => d.entry.doseLabel).join(', '),
        tone: CareTone.now,
        icon: Icons.vaccines_outlined,
        actionLabel: 'Open card',
        target: PatientRecordTab.children,
      ));
    } else if (card.next != null) {
      items.add(PatientCareItem(
        key: 'care-vaccines-next-${c.child.id}',
        title: '${c.child.name}: next vaccines ${DateFormat('d MMM').format(card.next!.dueDate)}',
        detail: '${ChildAge.label(c.child.dateOfBirth, today)} · ${card.nextVisit.map((d) => d.entry.doseLabel).join(', ')}',
        tone: CareTone.info,
        icon: Icons.event_outlined,
        target: PatientRecordTab.children,
      ));
    }
  }
  if (summary.missingFields.isNotEmpty) {
    items.add(PatientCareItem(
      key: 'care-registration',
      title: 'Complete registration',
      detail: 'Missing ${summary.missingFields.join(', ')}',
      tone: CareTone.soon,
      icon: Icons.edit_note_rounded,
      actionLabel: 'Open full record',
      target: PatientRecordTab.overview,
    ));
  }
  if (summary.onDawaMom && summary.syncedAt != null &&
      now.difference(summary.syncedAt!.toLocal()).inDays >= 7) {
    items.add(const PatientCareItem(
      key: 'care-stale',
      title: 'Confirm her details',
      detail: 'DawaMom has not synced for over a week. Check phone and address.',
      tone: CareTone.soon,
      icon: Icons.sync_problem_outlined,
      target: PatientRecordTab.overview,
    ));
  }
  if (screeningCount == 0) {
    items.add(const PatientCareItem(
      key: 'care-no-screening',
      title: 'No cervical screening on record',
      detail: 'No results are saved for this patient yet.',
      tone: CareTone.info,
      icon: Icons.assignment_outlined,
      actionLabel: 'Screenings',
      target: PatientRecordTab.screenings,
    ));
  }
  items.sort((a, b) => a.tone.index.compareTo(b.tone.index));
  return items;
}

/// One merged, newest-first history across the mother and her children.
List<PatientTimelineEvent> buildTimeline({
  required PatientShellSummary summary,
  required List<ChildSummary>? children,
  required List<DateTime> screeningDates,
}) {
  final events = <PatientTimelineEvent>[
    if (summary.onDawaMom && summary.syncedAt != null)
      PatientTimelineEvent(
        at: summary.syncedAt!,
        title: 'Details synced from DawaMom',
        fromApp: true,
      ),
    for (final at in screeningDates)
      PatientTimelineEvent(at: at, title: 'Cervical screening recorded'),
  ];
  for (final c in children ?? const <ChildSummary>[]) {
    events.add(PatientTimelineEvent(
      at: c.child.dateOfBirth,
      title: '${c.child.name} born',
      detail: c.child.birthWeightKg == null ? null : '${c.child.birthWeightKg!.toStringAsFixed(1)} kg',
      fromApp: c.child.fromDawaMom,
    ));
    final byDay = <DateTime, List<VaccineDoseView>>{};
    for (final d in c.card.doses) {
      final r = d.record;
      if (d.status != VaccineDoseStatus.given || r == null) continue;
      final day = DateTime(r.dateGiven.year, r.dateGiven.month, r.dateGiven.day);
      (byDay[day] ??= []).add(d);
    }
    for (final MapEntry(key: day, value: doses) in byDay.entries) {
      final by = doses.map((d) => d.record?.recordedByName).whereType<String>().where((n) => n.trim().isNotEmpty);
      events.add(PatientTimelineEvent(
        at: day,
        title: '${c.child.name}: ${doses.map((d) => d.entry.doseLabel).join(', ')} given',
        detail: doses.first.record?.facilityName,
        by: by.isEmpty ? null : by.first,
      ));
    }
  }
  events.sort((a, b) => b.at.compareTo(a.at));
  return events;
}

/// "Last recorded today 10:42 by Nurse Banda", from the newest timeline entry
/// that names who recorded it. Null when nobody is named.
String? lastSeenLine(List<PatientTimelineEvent> timeline, DateTime now) {
  for (final e in timeline) {
    if (e.by == null) continue;
    final local = e.at.toLocal();
    final sameDay = local.year == now.year && local.month == now.month && local.day == now.day;
    final when = sameDay
        ? (local.hour == 0 && local.minute == 0 ? 'today' : 'today ${DateFormat('HH:mm').format(local)}')
        : DateFormat('d MMM').format(local);
    return 'Last recorded $when by ${e.by}';
  }
  return null;
}
