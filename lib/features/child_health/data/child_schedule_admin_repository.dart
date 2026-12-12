import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase_config.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_records.dart';

/// Admin access to the child schedule. Reads use the table's RLS (admins see
/// inactive doses too); every change goes through
/// `update_child_vaccine_schedule`, which checks the admin role, writes the
/// audit row and queues the change for DawaMom.
class ChildScheduleAdminRepository {
  ChildScheduleAdminRepository({SupabaseClient? client}) : _injected = client;

  final SupabaseClient? _injected;
  SupabaseClient get _client => _injected ?? supabaseClient;

  Future<T> _request<T>(Future<T> Function() operation) => _injected == null
      ? runSupabaseRequest(operation)
      : operation().timeout(supabaseRequestTimeout);

  Future<bool> isAdmin() async {
    try {
      return await _request(() => _client.rpc('current_clinician_is_admin')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<List<ScheduleDose>> doses() async {
    try {
      final rows = await _request(() => _client
          .from('child_vaccine_schedule')
          .select(
              'vaccine_code,vaccine_name,dose_number,dose_label,age_in_days,max_age_in_days,'
              'display_order,active,category,clinical_note')
          .order('display_order', ascending: true));
      return (rows as List)
          .whereType<Map>()
          .map((row) => ScheduleDose.fromMap(Map<String, dynamic>.from(row)))
          .whereType<ScheduleDose>()
          .toList();
    } on PostgrestException catch (error) {
      debugPrint('[ScheduleAdmin] Load failed (${error.code ?? 'unknown'}).');
      throw const ChildHealthException(
          'The schedule could not be loaded. Check your connection and try again.');
    }
  }

  Future<List<ScheduleChange>> recentChanges({int limit = 30}) async {
    try {
      final rows = await _request(() => _client
          .from('child_vaccine_schedule_changes')
          .select(
              'id,dose_label,old_active,new_active,old_age_in_days,new_age_in_days,'
              'old_max_age_in_days,new_max_age_in_days,reason,changed_by_name,changed_at')
          .order('changed_at', ascending: false)
          .limit(limit));
      return (rows as List)
          .whereType<Map>()
          .map((row) => ScheduleChange.fromMap(Map<String, dynamic>.from(row)))
          .whereType<ScheduleChange>()
          .toList();
    } on PostgrestException catch (error) {
      debugPrint(
          '[ScheduleAdmin] History failed (${error.code ?? 'unknown'}).');
      throw const ChildHealthException('Recent changes could not be loaded.');
    }
  }

  Future<void> update(ScheduleDose dose, ScheduleEdit edit) async {
    try {
      await _request(
          () => _client.rpc('update_child_vaccine_schedule', params: {
                'p_vaccine_code': dose.vaccineCode,
                'p_dose_number': dose.doseNumber,
                'p_active': edit.active,
                'p_age_in_days': edit.ageInDays,
                'p_max_age_in_days': edit.maxAgeInDays,
                'p_reason': edit.reason.trim(),
              }));
    } on PostgrestException catch (error) {
      throw ChildHealthException(ChildHealthRepository.messageFor(error));
    }
  }
}

@immutable
class ScheduleDose {
  const ScheduleDose({
    required this.vaccineCode,
    required this.vaccineName,
    required this.doseNumber,
    required this.doseLabel,
    required this.active,
    required this.displayOrder,
    this.ageInDays,
    this.maxAgeInDays,
    this.category = ChildScheduleCategory.vaccine,
    this.note,
  });

  final String vaccineCode;
  final String vaccineName;
  final int doseNumber;
  final String doseLabel;
  final bool active;
  final int displayOrder;
  final int? ageInDays;
  final int? maxAgeInDays;
  final ChildScheduleCategory category;
  final String? note;

  String get key => '$vaccineCode#$doseNumber';

  static ScheduleDose? fromMap(Map<String, dynamic> row) {
    final code = row['vaccine_code']?.toString();
    final dose = _int(row['dose_number']);
    if (code == null || dose == null) return null;
    final note = row['clinical_note']?.toString().trim();
    return ScheduleDose(
      vaccineCode: code,
      vaccineName: row['vaccine_name']?.toString() ?? code,
      doseNumber: dose,
      doseLabel: row['dose_label']?.toString() ?? '$code $dose',
      active: row['active'] == true,
      displayOrder: _int(row['display_order']) ?? 0,
      ageInDays: _int(row['age_in_days']),
      maxAgeInDays: _int(row['max_age_in_days']),
      category: childScheduleCategoryFrom(row['category']),
      note: note == null || note.isEmpty ? null : note,
    );
  }
}

/// What the admin wants the dose to become, with the reason for the audit.
@immutable
class ScheduleEdit {
  const ScheduleEdit({
    required this.active,
    required this.ageInDays,
    required this.maxAgeInDays,
    required this.reason,
  });

  final bool active;
  final int? ageInDays;
  final int? maxAgeInDays;
  final String reason;

  static const maxDays = 1826;

  /// Mirrors the RPC's rules so most mistakes are caught before saving.
  /// Returns null when the edit can be sent.
  static String? problem(ScheduleDose dose, ScheduleEdit edit) {
    final age = edit.ageInDays;
    final latest = edit.maxAgeInDays;
    if (age != null && (age < 0 || age > maxDays)) {
      return 'Due age must be between 0 and $maxDays days (5 years).';
    }
    if (edit.active && age == null)
      return 'Set a due age before switching the dose on.';
    if (latest != null && (age == null || latest < age || latest > maxDays)) {
      return 'Latest age must be on or after the due age, and within 5 years.';
    }
    if (edit.reason.trim().length < 5)
      return 'Give a reason of at least 5 characters.';
    if (edit.reason.trim().length > 500)
      return 'Keep the reason under 500 characters.';
    if (edit.active == dose.active &&
        age == dose.ageInDays &&
        latest == dose.maxAgeInDays) {
      return 'Nothing has changed.';
    }
    return null;
  }
}

@immutable
class ScheduleChange {
  const ScheduleChange({
    required this.id,
    required this.doseLabel,
    required this.oldActive,
    required this.newActive,
    required this.reason,
    required this.changedAt,
    this.oldAgeInDays,
    this.newAgeInDays,
    this.oldMaxAgeInDays,
    this.newMaxAgeInDays,
    this.changedByName,
  });

  final String id;
  final String doseLabel;
  final bool oldActive;
  final bool newActive;
  final int? oldAgeInDays;
  final int? newAgeInDays;
  final int? oldMaxAgeInDays;
  final int? newMaxAgeInDays;
  final String reason;
  final String? changedByName;
  final DateTime changedAt;

  static ScheduleChange? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    final at = DateTime.tryParse(row['changed_at']?.toString() ?? '');
    if (id == null || at == null) return null;
    return ScheduleChange(
      id: id,
      doseLabel: row['dose_label']?.toString() ?? 'Dose',
      oldActive: row['old_active'] == true,
      newActive: row['new_active'] == true,
      oldAgeInDays: _int(row['old_age_in_days']),
      newAgeInDays: _int(row['new_age_in_days']),
      oldMaxAgeInDays: _int(row['old_max_age_in_days']),
      newMaxAgeInDays: _int(row['new_max_age_in_days']),
      reason: row['reason']?.toString() ?? '',
      changedByName: row['changed_by_name']?.toString(),
      changedAt: at.toLocal(),
    );
  }
}

int? _int(Object? value) => switch (value) {
      int v => v,
      num v => v.toInt(),
      String v => int.tryParse(v),
      _ => null,
    };
