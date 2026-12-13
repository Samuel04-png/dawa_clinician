import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '/backend/supabase/supabase_config.dart';
import '/features/appointments/data/clinician_appointment_repository.dart';
import '/features/child_health/domain/child_health_report.dart';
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
            .select(
                'vaccine_code,vaccine_name,dose_number,dose_label,age_in_days,display_order,active,category,max_age_in_days')
            .eq('active', true)
            .order('display_order', ascending: true),
      ))
          .map(VaccineScheduleEntry.fromMap)
          .whereType<VaccineScheduleEntry>()
          .toList();

  static const _immunizationColumns =
      'id,child_id,vaccine_code,dose_number,date_given,batch_number,facility_name,recorded_by_name,status,void_reason,voided_by_name,voided_at';
  static const _growthColumns =
      'id,child_id,measured_on,weight_kg,length_height_cm,measurement_position,muac_cm,head_circumference_cm,facility_name,recorded_by_name,status,void_reason,voided_by_name,voided_at';

  /// Children on a mother's record with a vaccine summary for each.
  Future<List<ChildSummary>> loadForMother(String motherId) async {
    final children = _rows(await _request(
      () => _client
          .from('children')
          .select(
              'id,mother_id,name,sex,date_of_birth,birth_weight_kg,birth_length_cm,place_of_birth,source_project,child_health_id')
          .eq('mother_id', motherId)
          .isFilter('source_deleted_at', null)
          .order('date_of_birth', ascending: false),
    ))
        .map(ChildProfile.fromMap)
        .whereType<ChildProfile>()
        .toList();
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
          .select(
              'id,mother_id,name,sex,date_of_birth,birth_weight_kg,birth_length_cm,place_of_birth,source_project,child_health_id')
          .eq('id', childId)
          .maybeSingle(),
    );
    final child = childRow == null
        ? null
        : ChildProfile.fromMap(Map<String, dynamic>.from(childRow));
    if (child == null)
      throw const ChildHealthException('Child record not found.');
    final results = await Future.wait<dynamic>([
      _schedule(),
      _request(() => _client
          .from('child_immunizations')
          .select(_immunizationColumns)
          .eq('child_id', childId)
          .order('date_given', ascending: true)),
      _request(() => _client
          .from('child_growth_measurements')
          .select(_growthColumns)
          .eq('child_id', childId)
          .order('measured_on', ascending: true)),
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

  /// Child-health visits booked through DawaMom for this mother that are due
  /// today or earlier and not yet completed (existing appointments table).
  Future<List<OpenChildVisit>> loadOpenChildVisits(String motherId) async {
    final now = DateTime.now();
    final rows = _rows(await _request(
      () => _client
          .from('appointments')
          .select('id,appointment_date,start_time,status,reason')
          .eq('patient_record_id', motherId)
          .eq('appointment_type', 'child_immunization')
          .inFilter('status', ['pending', 'confirmed', 'rescheduled'])
          .lte('appointment_date', dateId(now))
          .order('appointment_date', ascending: true),
    ));
    return [
      for (final row in rows)
        if (parseChildDate(row['appointment_date']) != null)
          OpenChildVisit(
            id: row['id'].toString(),
            date: parseChildDate(row['appointment_date'])!,
            reason: row['reason']?.toString(),
          ),
    ];
  }

  /// Books the child's next clinic visit as a clinician appointment for the
  /// mother. It appears in Appointments and, once the day passes without the
  /// visit being completed, as a missed visit on the Home follow-up list.
  Future<void> bookChildVisit({
    required ChildProfile child,
    required DateTime date,
    required String startTime,
    required List<String> doses,
  }) async {
    try {
      final doctorId =
          (await _request(() => _client.rpc('current_clinician_id')))
              ?.toString();
      if (doctorId == null || doctorId.isEmpty) {
        throw const ChildHealthException(
            'Your clinician profile is not set up, so the visit was not booked.');
      }
      await _request(() => _client.from('appointments').insert({
            'id': const Uuid().v4(),
            'doctor_id': doctorId,
            'assigned_doctor_id': doctorId,
            'patient_record_id': child.motherId,
            'mother_id': child.motherId,
            'source_project': 'clinician',
            'appointment_type': 'child_immunization',
            'appointment_date': dateId(date),
            'start_time': startTime,
            'status': 'confirmed',
            'reason': childVisitReason(child.name, doses),
            'payload': {'child_id': child.id},
          }));
    } on PostgrestException catch (error) {
      throw ChildHealthException(messageFor(error));
    }
  }

  static String childVisitReason(String childName, List<String> doses) =>
      doses.isEmpty
          ? 'Child clinic: $childName'
          : 'Child clinic: $childName · ${doses.join(', ')}';

  /// Marks a child-health visit attended through the existing appointment
  /// status RPC, which syncs the change back to DawaMom.
  Future<void> markVisitAttended(String appointmentId) async {
    try {
      await ClinicianAppointmentRepository(client: _injected)
          .updateStatus(appointmentId: appointmentId, status: 'completed');
    } on PostgrestException catch (error) {
      throw ChildHealthException(messageFor(error));
    }
  }

  /// Everything the facility report needs, limited by RLS to what the
  /// signed-in clinician may read. With [clinicOnly], only children with a
  /// dose or measurement recorded at the clinician's clinic are included.
  Future<ChildReportInput> loadReportInput({bool clinicOnly = false}) async {
    final results = await Future.wait<dynamic>([
      _request(() => _client
          .from('children')
          .select(
              'id,mother_id,name,sex,date_of_birth,birth_weight_kg,birth_length_cm,place_of_birth,source_project,child_health_id')
          .isFilter('source_deleted_at', null)),
      _schedule(),
      _request(() => _client
          .from('child_immunizations')
          .select('$_immunizationColumns,clinic_id')),
      _request(() => _client
          .from('child_growth_measurements')
          .select('$_growthColumns,clinic_id')),
      _request(() => _client
          .from('appointments')
          .select('patient_record_id,appointment_date,status,reason')
          .eq('appointment_type', 'child_immunization')),
      clinicOnly
          ? _request(() => _client.rpc('current_clinician_id'))
          : Future.value(null),
    ]);
    var children = _rows(results[0])
        .map(ChildProfile.fromMap)
        .whereType<ChildProfile>()
        .toList();
    final doseRows = _rows(results[2]);
    final growthRows = _rows(results[3]);
    if (clinicOnly) {
      final doctorId = results[5]?.toString();
      final clinicRows = doctorId == null
          ? const <Map<String, dynamic>>[]
          : _rows(await _request(() =>
              _client.from('doctor').select('clinic_id').eq('id', doctorId)));
      final clinicId =
          clinicRows.isEmpty ? null : clinicRows.first['clinic_id']?.toString();
      final atClinic = {
        for (final row in [...doseRows, ...growthRows])
          if (clinicId != null && row['clinic_id']?.toString() == clinicId)
            row['child_id'].toString(),
      };
      children = children.where((c) => atClinic.contains(c.id)).toList();
    }
    final motherIds = children.map((c) => c.motherId).toSet().toList();
    final mothers = motherIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : _rows(await _request(() => _client
            .from('mother')
            .select('id,name,phone_number')
            .inFilter('id', motherIds)));
    return ChildReportInput(
      children: children,
      schedule: results[1] as List<VaccineScheduleEntry>,
      immunizations: doseRows
          .map(ImmunizationRecord.fromMap)
          .whereType<ImmunizationRecord>()
          .toList(),
      measurements: growthRows
          .map(GrowthMeasurement.fromMap)
          .whereType<GrowthMeasurement>()
          .toList(),
      mothers: {
        for (final m in mothers)
          m['id'].toString(): (
            (m['name']?.toString().trim().isNotEmpty ?? false)
                ? m['name'].toString()
                : 'Unnamed patient',
            m['phone_number']?.toString(),
          ),
      },
      visits: [
        for (final row in _rows(results[4]))
          if (parseChildDate(row['appointment_date']) != null)
            ReportVisit(
              motherId: row['patient_record_id']?.toString() ?? '',
              date: parseChildDate(row['appointment_date'])!,
              status: row['status']?.toString() ?? 'pending',
              reason: row['reason']?.toString(),
            ),
      ],
    );
  }

  /// Finds a child by Child Health ID (typed or scanned). Access follows the
  /// same rule as the child record; returns null when nothing matches.
  Future<ChildLookupResult?> findByHealthId(String childHealthId) async {
    try {
      final rows = _rows(await _request(() => _client.rpc(
            'find_child_by_health_id',
            params: {'p_child_health_id': childHealthId},
          )));
      if (rows.isEmpty) return null;
      final row = rows.first;
      return ChildLookupResult(
        childId: row['child_id'].toString(),
        name: row['name']?.toString() ?? 'Unnamed child',
        dateOfBirth: parseChildDate(row['date_of_birth']),
        motherName: row['mother_name']?.toString(),
      );
    } on PostgrestException catch (error) {
      throw ChildHealthException(messageFor(error));
    }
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
        'p_measurement_position':
            draft.lengthHeightCm == null ? null : draft.position.name,
        'p_muac_cm': draft.muacCm,
        // Sent only when entered, so recording still works on a database
        // that has not applied 202612060001 yet.
        if (draft.headCircumferenceCm != null)
          'p_head_circumference_cm': draft.headCircumferenceCm,
      });

  Future<void> voidRecord({
    required ChildRecordKind kind,
    required String recordId,
    required String reason,
  }) async {
    await _rpc('void_child_health_record', {
      'p_kind':
          kind == ChildRecordKind.immunization ? 'immunization' : 'growth',
      'p_record_id': recordId,
      'p_reason': reason.trim(),
    });
  }

  /// Corrects birth details the clinic recorded, with a reason. The change
  /// and the reason are kept in child_birth_corrections and sync to DawaMom.
  Future<String> correctBirthDetails({
    required String childId,
    required String name,
    required ChildSex sex,
    required DateTime dateOfBirth,
    double? birthWeightKg,
    double? birthLengthCm,
    String? placeOfBirth,
    required String reason,
  }) =>
      _rpc('correct_child_birth_details', {
        'p_child_id': childId,
        'p_name': name.trim(),
        'p_sex': sex.name,
        'p_date_of_birth': dateId(dateOfBirth),
        'p_birth_weight_kg': birthWeightKg,
        'p_birth_length_cm': birthLengthCm,
        'p_place_of_birth': placeOfBirth,
        'p_reason': reason.trim(),
      });

  /// Past corrections, newest first. Empty until migration 202612120001 is
  /// applied, so the child record still opens before it is deployed.
  Future<List<BirthCorrection>> loadBirthCorrections(String childId) async {
    try {
      final rows = _rows(await _request(() => _client
          .from('child_birth_corrections')
          .select('created_at,reason,previous,corrected,corrected_by_name')
          .eq('child_id', childId)
          .order('created_at', ascending: false)));
      return rows.map(BirthCorrection.fromMap).whereType<BirthCorrection>().toList();
    } on PostgrestException catch (error) {
      if (error.code == '42P01' || error.code == 'PGRST205') return const [];
      throw ChildHealthException(messageFor(error));
    }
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

  /// Vitamin A and deworming rounds.
  ChildVaccineCard supplementCard(DateTime today) => ChildVaccineCard.build(
        child: child,
        schedule: schedule,
        records: immunizations,
        today: today,
        categories: const {
          ChildScheduleCategory.vitaminA,
          ChildScheduleCategory.deworming
        },
      );

  /// Every active row, used by the record-dose dialog.
  ChildVaccineCard allDosesCard(DateTime today) => ChildVaccineCard.build(
        child: child,
        schedule: schedule,
        records: immunizations,
        today: today,
        categories: ChildScheduleCategory.values.toSet(),
      );

  /// Oldest first, whatever order the rows arrived in: the trend and charts
  /// read the last entry as the latest measurement.
  List<GrowthMeasurement> get activeMeasurements =>
      measurements.where((m) => !m.isVoided).toList()
        ..sort((a, b) => a.measuredOn.compareTo(b.measuredOn));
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
    this.headCircumferenceCm,
  });

  final DateTime measuredOn;
  final MeasurementPosition position;
  final double? weightKg;
  final double? lengthHeightCm;
  final double? muacCm;
  final double? headCircumferenceCm;

  static const weightRange = (0.5, 30.0);
  static const lengthRange = (30.0, 125.0);
  static const muacRange = (5.0, 25.0);
  static const headRange = (20.0, 60.0);

  /// Lying under 24 months, standing from 24 months (WHO convention).
  static MeasurementPosition defaultPosition(DateTime dob, DateTime on) =>
      on.isBefore(DateTime(dob.year + 2, dob.month, dob.day))
          ? MeasurementPosition.lying
          : MeasurementPosition.standing;

  String? validate({required DateTime dateOfBirth, required DateTime now}) {
    final today = DateTime(now.year, now.month, now.day);
    if (measuredOn.isAfter(today))
      return 'The measurement date cannot be in the future.';
    if (measuredOn.isBefore(dateOfBirth)) {
      return 'The measurement date cannot be before the date of birth.';
    }
    if (weightKg == null &&
        lengthHeightCm == null &&
        muacCm == null &&
        headCircumferenceCm == null) {
      return 'Add at least one measurement, such as weight.';
    }
    bool outside(double? v, (double, double) r) =>
        v != null && (v < r.$1 || v > r.$2);
    if (outside(weightKg, weightRange))
      return 'Weight looks off. Enter 0.5 to 30 kg (check the scale shows kg, not grams).';
    if (outside(lengthHeightCm, lengthRange)) {
      return 'Length or height looks off. Enter 30 to 125 cm.';
    }
    if (outside(muacCm, muacRange)) return 'MUAC looks off. Enter 5 to 25 cm, read from the tape in cm.';
    if (outside(headCircumferenceCm, headRange)) {
      return 'Head size looks off. Enter 20 to 60 cm.';
    }
    return null;
  }
}

/// One saved correction of a child's birth details.
@immutable
class BirthCorrection {
  const BirthCorrection({
    required this.at,
    required this.reason,
    required this.changes,
    this.byName,
  });

  final DateTime at;
  final String reason;
  final String? byName;

  /// What changed, e.g. "Date of birth 1 Nov 2026 → 30 Oct 2026".
  final List<String> changes;

  static BirthCorrection? fromMap(Map<String, dynamic> row) {
    final at = DateTime.tryParse(row['created_at']?.toString() ?? '');
    final before = row['previous'], after = row['corrected'];
    if (at == null || before is! Map || after is! Map) return null;
    String show(String key, Object? value) {
      if (value == null || value.toString().isEmpty) return 'blank';
      final date = key == 'date_of_birth' ? DateTime.tryParse('$value') : null;
      if (date != null) {
        const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
        return '${date.day} ${months[date.month - 1]} ${date.year}';
      }
      return switch (key) {
        'sex' => value == 'female' ? 'girl' : 'boy',
        'birth_weight_kg' => '$value kg',
        'birth_length_cm' => '$value cm',
        _ => value.toString(),
      };
    }

    const labels = {
      'name': 'Name',
      'sex': 'Sex',
      'date_of_birth': 'Date of birth',
      'birth_weight_kg': 'Birth weight',
      'birth_length_cm': 'Birth length',
      'place_of_birth': 'Place of birth',
    };
    bool same(Object? a, Object? b) =>
        a?.toString() == b?.toString() ||
        (num.tryParse('$a') != null && num.tryParse('$a') == num.tryParse('$b'));
    return BirthCorrection(
      at: at.toLocal(),
      reason: row['reason']?.toString() ?? '',
      byName: row['corrected_by_name']?.toString(),
      changes: [
        for (final MapEntry(:key, value: label) in labels.entries)
          if (!same(before[key], after[key]))
            '$label ${show(key, before[key])} → ${show(key, after[key])}',
      ],
    );
  }
}

class ChildHealthException implements Exception {
  const ChildHealthException(this.message);

  final String message;

  @override
  String toString() => message;
}

@immutable
class OpenChildVisit {
  const OpenChildVisit({required this.id, required this.date, this.reason});

  final String id;
  final DateTime date;
  final String? reason;
}

@immutable
class ChildLookupResult {
  const ChildLookupResult({
    required this.childId,
    required this.name,
    this.dateOfBirth,
    this.motherName,
  });

  final String childId;
  final String name;
  final DateTime? dateOfBirth;
  final String? motherName;
}
