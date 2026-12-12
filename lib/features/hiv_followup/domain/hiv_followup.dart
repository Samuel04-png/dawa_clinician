import 'package:flutter/foundation.dart';

/// HIV follow-up for a mother and her HIV-exposed infants (HEI).
///
/// The schedule comes from `hei_schedule` on the server (seeded from the
/// Zambia national guidelines, editable by admins), so this file only turns
/// schedule rows plus recorded events into "what is due".

DateTime? _date(Object? value) =>
    value == null ? null : DateTime.tryParse(value.toString());

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

@immutable
class HeiScheduleItem {
  const HeiScheduleItem({
    required this.key,
    required this.label,
    required this.kind,
    required this.guidance,
    this.ageDays,
    this.afterBreastfeedingDays,
  });

  final String key;
  final String label;

  /// test, medicine or check.
  final String kind;
  final String guidance;
  final int? ageDays;
  final int? afterBreastfeedingDays;

  static HeiScheduleItem? fromMap(Map<String, dynamic> map) {
    final key = map['key']?.toString();
    final label = map['label']?.toString();
    if (key == null || label == null) return null;
    return HeiScheduleItem(
      key: key,
      label: label,
      kind: map['kind']?.toString() ?? 'check',
      guidance: map['guidance']?.toString() ?? '',
      ageDays: (map['age_days'] as num?)?.toInt(),
      afterBreastfeedingDays: (map['after_breastfeeding_days'] as num?)?.toInt(),
    );
  }

  /// When it is due for this child, or null when it cannot be known yet
  /// (the final test waits until breastfeeding has stopped).
  DateTime? dueOn(DateTime dateOfBirth, DateTime? breastfeedingStoppedOn) {
    if (afterBreastfeedingDays != null) {
      if (breastfeedingStoppedOn == null) return null;
      return _day(breastfeedingStoppedOn)
          .add(Duration(days: afterBreastfeedingDays!));
    }
    return _day(dateOfBirth).add(Duration(days: ageDays ?? 0));
  }
}

@immutable
class HivEvent {
  const HivEvent({
    required this.id,
    required this.kind,
    required this.eventDate,
    this.scheduleKey,
    this.result,
  });

  final String id;
  final String kind;
  final DateTime eventDate;
  final String? scheduleKey;
  final String? result;

  static HivEvent? fromMap(Map<String, dynamic> map) {
    final date = _date(map['event_date']);
    if (date == null || map['id'] == null) return null;
    return HivEvent(
      id: map['id'].toString(),
      kind: map['kind']?.toString() ?? '',
      eventDate: date,
      scheduleKey: map['schedule_key']?.toString(),
      result: map['result']?.toString(),
    );
  }
}

@immutable
class MotherHivStatus {
  const MotherHivStatus({
    required this.status,
    this.onArt,
    this.artStartDate,
    this.lastViralLoadDate,
    this.lastViralLoadSuppressed,
    this.selfReported = false,
  });

  /// positive, negative or unknown.
  final String status;
  final bool? onArt;
  final DateTime? artStartDate;
  final DateTime? lastViralLoadDate;
  final bool? lastViralLoadSuppressed;

  /// Added by the mother in DawaMom, not yet confirmed at a clinic.
  final bool selfReported;

  static MotherHivStatus? fromMap(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final status = map['status']?.toString();
    if (status == null) return null;
    return MotherHivStatus(
      status: status,
      onArt: map['on_art'] as bool?,
      artStartDate: _date(map['art_start_date']),
      lastViralLoadDate: _date(map['last_viral_load_date']),
      lastViralLoadSuppressed: map['last_viral_load_suppressed'] as bool?,
      selfReported: map['source'] == 'dawa_mom_self_report',
    );
  }
}

@immutable
class ChildHivExposure {
  const ChildHivExposure({
    required this.riskGroup,
    this.feeding,
    this.breastfeedingStoppedOn,
    this.outcome,
    this.outcomeDate,
  });

  /// high or standard.
  final String riskGroup;
  final String? feeding;
  final DateTime? breastfeedingStoppedOn;
  final String? outcome;
  final DateTime? outcomeDate;

  bool get closed => outcome != null;

  static ChildHivExposure? fromMap(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final risk = map['risk_group']?.toString();
    if (risk == null) return null;
    return ChildHivExposure(
      riskGroup: risk,
      feeding: map['feeding']?.toString(),
      breastfeedingStoppedOn: _date(map['breastfeeding_stopped_on']),
      outcome: map['outcome']?.toString(),
      outcomeDate: _date(map['outcome_date']),
    );
  }
}

enum HeiStepState { done, overdue, dueSoon, upcoming, waiting }

@immutable
class HeiStep {
  const HeiStep({
    required this.item,
    required this.state,
    this.dueOn,
    this.event,
  });

  final HeiScheduleItem item;
  final HeiStepState state;
  final DateTime? dueOn;
  final HivEvent? event;
}

@immutable
class HivChild {
  const HivChild({
    required this.childId,
    required this.name,
    required this.dateOfBirth,
    this.exposure,
    this.events = const [],
  });

  final String childId;
  final String name;
  final DateTime dateOfBirth;
  final ChildHivExposure? exposure;
  final List<HivEvent> events;

  static HivChild? fromMap(Map<String, dynamic> map) {
    final dob = _date(map['date_of_birth']);
    if (dob == null || map['child_id'] == null) return null;
    return HivChild(
      childId: map['child_id'].toString(),
      name: map['name']?.toString() ?? 'Child',
      dateOfBirth: dob,
      exposure: ChildHivExposure.fromMap(map['exposure']),
      events: [
        for (final e in (map['events'] as List? ?? const []))
          if (e is Map) HivEvent.fromMap(Map<String, dynamic>.from(e)),
      ].whereType<HivEvent>().toList(),
    );
  }

  /// The follow-up schedule for this child as of [today]. A step counts as
  /// done when an event was recorded against it. Due within 14 days is
  /// "due soon"; the step after the last birth-age step stays "upcoming".
  List<HeiStep> steps(List<HeiScheduleItem> schedule, DateTime today) {
    final now = _day(today);
    final byKey = {
      for (final e in events)
        if (e.scheduleKey != null) e.scheduleKey!: e,
    };
    return [
      for (final item in schedule)
        () {
          final event = byKey[item.key];
          final due = item.dueOn(dateOfBirth, exposure?.breastfeedingStoppedOn);
          final HeiStepState state;
          if (event != null) {
            state = HeiStepState.done;
          } else if (due == null) {
            state = HeiStepState.waiting;
          } else if (due.isBefore(now)) {
            state = HeiStepState.overdue;
          } else if (!due.isAfter(now.add(const Duration(days: 14)))) {
            state = HeiStepState.dueSoon;
          } else {
            state = HeiStepState.upcoming;
          }
          return HeiStep(item: item, state: state, dueOn: due, event: event);
        }(),
    ];
  }
}

@immutable
class HivFollowupRecord {
  const HivFollowupRecord({
    this.mother,
    this.schedule = const [],
    this.children = const [],
  });

  final MotherHivStatus? mother;
  final List<HeiScheduleItem> schedule;
  final List<HivChild> children;

  static HivFollowupRecord fromMap(Map<String, dynamic> map) =>
      HivFollowupRecord(
        mother: MotherHivStatus.fromMap(map['mother']),
        schedule: [
          for (final s in (map['schedule'] as List? ?? const []))
            if (s is Map) HeiScheduleItem.fromMap(Map<String, dynamic>.from(s)),
        ].whereType<HeiScheduleItem>().toList(),
        children: [
          for (final c in (map['children'] as List? ?? const []))
            if (c is Map) HivChild.fromMap(Map<String, dynamic>.from(c)),
        ].whereType<HivChild>().toList(),
      );
}

const hivOutcomeLabels = {
  'negative_final': 'HIV-negative (final)',
  'positive_on_art': 'HIV-positive, started on ART',
  'transferred_out': 'Transferred out',
  'lost_to_follow_up': 'Lost to follow-up',
  'died': 'Died',
};

const hivFeedingLabels = {
  'exclusive_breastfeeding': 'Exclusive breastfeeding',
  'replacement': 'Replacement feeding',
  'mixed': 'Mixed feeding',
  'stopped': 'Breastfeeding stopped',
};
