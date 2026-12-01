import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase_config.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/child_vaccine_card.dart';

/// Clinician access to child health records. Every write goes through a
/// validated security-definer RPC that stamps the signed-in clinician; the
/// tables themselves are read-only to the app.
class ChildHealthRepository {
  ChildHealthRepository({SupabaseClient? client}) : _injected = client;

  final SupabaseClient? _injected;
  SupabaseClient get _client => _injected ?? supabaseClient;

  Future<T> _request<T>(Future<T> Function() operation) => _injected == null
      ? runSupabaseRequest(operation)
      : operation().timeout(supabaseRequestTimeout);

  static List<Map<String, dynamic>> _rows(dynamic value) => (value as List)
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList();

  Future<List<VaccineScheduleEntry>> _schedule() async => _rows(await _request(
        () => _client
            .from('child_vaccine_schedule')
            .select('vaccine_code,vaccine_name,dose_number,dose_label,age_in_days,display_order,active')
            .eq('active', true)
            .order('display_order'),
      )).map(VaccineScheduleEntry.fromMap).whereType<VaccineScheduleEntry>().toList();

  static const _immunizationColumns =
      'id,child_id,vaccine_code,dose_number,date_given,batch_number,facility_name,recorded_by_name,status,void_reason,voided_by_name,voided_at';
  static const _growthColumns =
      'id,child_id,measured_on,weight_kg,length_height_cm,measurement_position,muac_cm,facility_name,recorded_by_name,status,void_reason,voided_by_name,voided_at';

  /// Children on a mother's record with a vaccine summary for each.
  Future<List<ChildSummary>> loadForMother(String motherId) async {
    final children = _rows(await _request(
      () => _client
          .from('children')
          .select('id,mother_id,name,sex,date_of_birth,birth_weight_kg,birth_length_cm,place_of_birth,source_project')
          .eq('mother_id', motherId)
          .isFilter('source_deleted_at', null)
          .order('date_of_birth', ascending: false),
    )).map(ChildProfile.fromMap).whereType<ChildProfile>().toList();
    if (children.isEmpty) return const [];
    final results = await Future.wait<dynamic>([
      _schedule(),
      _request(() => _client
          .from('child_immunizations')
          .select(_immunizationColumns)
          .inFilter('child_id', children.map((c) => c.id).toList())
          .eq('status', 'recorded')),
    ]);
    final schedule = results[0] as List<VaccineScheduleEntry>;
    final doses = _rows(results[1])
        .map(ImmunizationRecord.fromMap)
        .whereType<ImmunizationRecord>()
        .toList();
    final now = DateTime.now();
    return [
      for (final child in children)
        ChildSummary(
          child: child,
          card: ChildVaccineCard.build(
            child: child,
            schedule: schedule,
            records: doses,
            today: now,
          ),
        ),
    ];
  }

  Future<ChildHealthRecord> loadChild(String childId) async {
    final childRow = await _request(
      () => _client
          .from('children')
          .select('id,mother_id,name,sex,date_of_birth,birth_weight_kg,birth_length_cm,place_of_birth,source_project')
          .eq('id', childId)
          .maybeSingle(),
    );
    final child = childRow == null
        ? null
        : ChildProfile.fromMap(Map<String, dynamic>.from(childRow));
    if (child == null) throw const ChildHealthException('Child record not found.');
    final results = await Future.wait<dynamic>([
      _schedule(),
      _request(() => _client
          .from('child_immunizations')
          .select(_immunizationColumns)
          .eq('child_id', childId)
          .order('date_given')),
      _request(() => _client
          .from('child_growth_measurements')
          .select(_growthColumns)
          .eq('child_id', childId)
          .order('measured_on')),
    ]);
    return ChildHealthRecord(
      child: child,
      schedule: results[0] as List<VaccineScheduleEntry>,
      immunizations: _rows(results[1])
          .map(ImmunizationRecord.fromMap)
          .whereType<ImmunizationRecord>()
          .toList(),
      measurements: _rows(results[2])
          .map(GrowthMeasurement.fromMap)
          .whereType<GrowthMeasurement>()
          .toList(),
    );
  }

  Future<String> createChild({
    required String motherId,
    required String name,
    required ChildSex sex,
    required DateTime dateOfBirth,
    double? birthWeightKg,
    double? birthLengthCm,
    String? placeOfBirth,
  }) =>
      _rpc('create_child_for_patient', {
        'p_mother_id': motherId,
        'p_name': name.trim(),
        'p_sex': sex.name,
        'p_date_of_birth': dateId(dateOfBirth),
        'p_birth_weight_kg': birthWeightKg,
        'p_birth_length_cm': birthLengthCm,
        'p_place_of_birth': placeOfBirth,
      });

  Future<String> recordImmunization({
    required String childId,
    required VaccineScheduleEntry dose,
    required DateTime dateGiven,
    String? batchNumber,
  }) =>
      _rpc('record_child_immunization', {
        'p_child_id': childId,
        'p_vaccine_code': dose.vaccineCode,
        'p_dose_number': dose.doseNumber,
        'p_date_given': dateId(dateGiven),
        'p_batch_number': batchNumber,
      });

  Future<String> recordMeasurement({
    required String childId,
    required MeasurementDraft draft,
  }) =>
      _rpc('record_child_growth_measurement', {
        'p_child_id': childId,
        'p_measured_on': dateId(draft.measuredOn),
        'p_weight_kg': draft.weightKg,
        'p_length_height_cm': draft.lengthHeightCm,
        'p_measurement_position': draft.lengthHeightCm == null ? null : draft.position.name,
        'p_muac_cm': draft.muacCm,
      });

  Future<void> voidRecord({
    required ChildRecordKind kind,
    required String recordId,
    required String reason,
  }) async {
    await _rpc('void_child_health_record', {
      'p_kind': kind == ChildRecordKind.immunization ? 'immunization' : 'growth',
      'p_record_id': recordId,
      'p_reason': reason.trim(),
    });
  }

  Future<String> _rpc(String name, Map<String, dynamic> params) async {
    try {
      final result = await _request(() => _client.rpc(name, params: params));
      return result?.toString() ?? '';
    } on PostgrestException catch (error) {
      throw ChildHealthException(messageFor(error));
    }
  }

  /// The RPCs raise short, clinician-safe messages for validation (22023),
  /// duplicates (23505), access (42501) and missing records (P0002).
  @visibleForTesting
  static String messageFor(PostgrestException error) {
    const safe = {'22023', '23505', '42501', 'P0002'};
    if (safe.contains(error.code)) return error.message;
    debugPrint('[ChildHealth] RPC failed (${error.code ?? 'unknown'}).');
    return 'The record could not be saved. Check your connection and try again.';
  }

  static String dateId(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}

enum ChildRecordKind { immunization, growth }

@immutable
class ChildSummary {
  const ChildSummary({required this.child, required this.card});

  final ChildProfile child;
  final ChildVaccineCard card;
}

@immutable
class ChildHealthRecord {
  const ChildHealthRecord({
    required this.child,
    required this.schedule,
    required this.immunizations,
    required this.measurements,
  });

  final ChildProfile child;
  final List<VaccineScheduleEntry> schedule;
  final List<ImmunizationRecord> immunizations;
  final List<GrowthMeasurement> measurements;

  ChildVaccineCard card(DateTime today) => ChildVaccineCard.build(
        child: child,
        schedule: schedule,
        records: immunizations,
        today: today,
      );

  List<GrowthMeasurement> get activeMeasurements =>
      measurements.where((m) => !m.isVoided).toList();
}

/// Form input for a growth measurement, validated before the network call with
/// the same ranges the database enforces.
@immutable
class MeasurementDraft {
  const MeasurementDraft({
    required this.measuredOn,
    required this.position,
    this.weightKg,
    this.lengthHeightCm,
    this.muacCm,
  });

  final DateTime measuredOn;
  final MeasurementPosition position;
  final double? weightKg;
  final double? lengthHeightCm;
  final double? muacCm;

  static const weightRange = (0.5, 30.0);
  static const lengthRange = (30.0, 125.0);
  static const muacRange = (5.0, 25.0);

  /// Lying under 24 months, standing from 24 months (WHO convention).
  static MeasurementPosition defaultPosition(DateTime dob, DateTime on) =>
      on.isBefore(DateTime(dob.year + 2, dob.month, dob.day))
          ? MeasurementPosition.lying
          : MeasurementPosition.standing;

  String? validate({required DateTime dateOfBirth, required DateTime now}) {
    final today = DateTime(now.year, now.month, now.day);
    if (measuredOn.isAfter(today)) return 'The measurement date cannot be in the future.';
    if (measuredOn.isBefore(dateOfBirth)) {
      return 'The measurement date cannot be before the date of birth.';
    }
    if (weightKg == null && lengthHeightCm == null && muacCm == null) {
      return 'Enter at least one measurement.';
    }
    bool outside(double? v, (double, double) r) => v != null && (v < r.$1 || v > r.$2);
    if (outside(weightKg, weightRange)) return 'Weight must be between 0.5 and 30 kg.';
    if (outside(lengthHeightCm, lengthRange)) {
      return 'Length or height must be between 30 and 125 cm.';
    }
    if (outside(muacCm, muacRange)) return 'MUAC must be between 5 and 25 cm.';
    return null;
  }
}

class ChildHealthException implements Exception {
  const ChildHealthException(this.message);

  final String message;

  @override
  String toString() => message;
}
