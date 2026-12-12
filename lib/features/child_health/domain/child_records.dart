import 'package:flutter/foundation.dart';

/// Child health records as clinicians see them: the full history, including
/// entries voided as "entered in error".

enum ChildSex { female, male }

ChildSex? childSexFrom(Object? value) => switch (value?.toString()) {
      'female' => ChildSex.female,
      'male' => ChildSex.male,
      _ => null,
    };

@immutable
class ChildProfile {
  const ChildProfile({
    required this.id,
    required this.motherId,
    required this.name,
    required this.sex,
    required this.dateOfBirth,
    this.birthWeightKg,
    this.birthLengthCm,
    this.placeOfBirth,
    this.childHealthId,
    this.fromDawaMom = false,
  });

  final String id;
  final String motherId;
  final String name;
  final ChildSex sex;
  final DateTime dateOfBirth;
  final double? birthWeightKg;
  final double? birthLengthCm;
  final String? placeOfBirth;

  /// Opaque ID shown as a QR code; see ChildHealthId.
  final String? childHealthId;

  /// Entered by the mother in DawaMom.
  final bool fromDawaMom;

  /// Low birth weight (< 2.5 kg), a standard clinical flag.
  bool get lowBirthWeight => (birthWeightKg ?? 99) < 2.5;

  bool isActiveOn(DateTime today) =>
      DateTime(today.year, today.month, today.day).isBefore(
          DateTime(dateOfBirth.year + 5, dateOfBirth.month, dateOfBirth.day));

  static ChildProfile? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    final motherId = row['mother_id']?.toString();
    final sex = childSexFrom(row['sex']);
    final dob = parseChildDate(row['date_of_birth']);
    if (id == null || motherId == null || sex == null || dob == null)
      return null;
    final name = row['name']?.toString().trim() ?? '';
    return ChildProfile(
      id: id,
      motherId: motherId,
      name: name.isEmpty ? 'Unnamed child' : name,
      sex: sex,
      dateOfBirth: dob,
      birthWeightKg: _double(row['birth_weight_kg']),
      birthLengthCm: _double(row['birth_length_cm']),
      placeOfBirth: _text(row['place_of_birth']),
      childHealthId: _text(row['child_health_id']),
      fromDawaMom: row['source_project']?.toString() == 'dawa_mom',
    );
  }
}

/// Vaccines and the six-monthly supplements share one schedule table.
enum ChildScheduleCategory { vaccine, vitaminA, deworming }

ChildScheduleCategory childScheduleCategoryFrom(Object? value) =>
    switch (value?.toString()) {
      'vitamin_a' => ChildScheduleCategory.vitaminA,
      'deworming' => ChildScheduleCategory.deworming,
      _ => ChildScheduleCategory.vaccine,
    };

@immutable
class VaccineScheduleEntry {
  const VaccineScheduleEntry({
    required this.vaccineCode,
    required this.vaccineName,
    required this.doseNumber,
    required this.doseLabel,
    required this.ageInDays,
    required this.displayOrder,
    this.category = ChildScheduleCategory.vaccine,
    this.maxAgeInDays,
  });

  final ChildScheduleCategory category;

  /// Oldest age at which the dose may still be given; null means no limit.
  final int? maxAgeInDays;
  bool get isSupplement => category != ChildScheduleCategory.vaccine;
  final String vaccineCode;
  final String vaccineName;
  final int doseNumber;
  final String doseLabel;
  final int ageInDays;
  final int displayOrder;

  String get key => '$vaccineCode#$doseNumber';

  static VaccineScheduleEntry? fromMap(Map<String, dynamic> row) {
    final code = row['vaccine_code']?.toString();
    final dose = _int(row['dose_number']);
    final age = _int(row['age_in_days']);
    if (code == null || dose == null || age == null) return null;
    if (row['active'] == false) return null;
    return VaccineScheduleEntry(
      vaccineCode: code,
      vaccineName: row['vaccine_name']?.toString() ?? code,
      doseNumber: dose,
      doseLabel: row['dose_label']?.toString() ?? '$code $dose',
      ageInDays: age,
      displayOrder: _int(row['display_order']) ?? 0,
      category: childScheduleCategoryFrom(row['category']),
      maxAgeInDays: _int(row['max_age_in_days']),
    );
  }
}

@immutable
class VoidInfo {
  const VoidInfo({required this.at, required this.reason, this.byName});

  final DateTime at;
  final String reason;
  final String? byName;

  static VoidInfo? fromMap(Map<String, dynamic> row) {
    final at = DateTime.tryParse(row['voided_at']?.toString() ?? '');
    final reason = _text(row['void_reason']);
    if (row['status'] != 'voided' || at == null || reason == null) return null;
    return VoidInfo(
        at: at.toLocal(), reason: reason, byName: _text(row['voided_by_name']));
  }
}

@immutable
class ImmunizationRecord {
  const ImmunizationRecord({
    required this.id,
    required this.childId,
    required this.vaccineCode,
    required this.doseNumber,
    required this.dateGiven,
    this.facilityName,
    this.batchNumber,
    this.recordedByName,
    this.voided,
  });

  final String id;
  final String childId;
  final String vaccineCode;
  final int doseNumber;
  final DateTime dateGiven;
  final String? facilityName;
  final String? batchNumber;
  final String? recordedByName;
  final VoidInfo? voided;

  String get key => '$vaccineCode#$doseNumber';
  bool get isVoided => voided != null;

  static ImmunizationRecord? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    final childId = row['child_id']?.toString();
    final code = row['vaccine_code']?.toString();
    final dose = _int(row['dose_number']);
    final date = parseChildDate(row['date_given']);
    if (id == null ||
        childId == null ||
        code == null ||
        dose == null ||
        date == null) {
      return null;
    }
    return ImmunizationRecord(
      id: id,
      childId: childId,
      vaccineCode: code,
      doseNumber: dose,
      dateGiven: date,
      facilityName: _text(row['facility_name']),
      batchNumber: _text(row['batch_number']),
      recordedByName: _text(row['recorded_by_name']),
      voided: VoidInfo.fromMap(row),
    );
  }
}

enum MeasurementPosition { lying, standing }

@immutable
class GrowthMeasurement {
  const GrowthMeasurement({
    required this.id,
    required this.childId,
    required this.measuredOn,
    this.weightKg,
    this.lengthHeightCm,
    this.position,
    this.muacCm,
    this.headCircumferenceCm,
    this.facilityName,
    this.recordedByName,
    this.voided,
  });

  final String id;
  final String childId;
  final DateTime measuredOn;
  final double? weightKg;
  final double? lengthHeightCm;
  final MeasurementPosition? position;
  final double? muacCm;
  final double? headCircumferenceCm;
  final String? facilityName;
  final String? recordedByName;
  final VoidInfo? voided;

  bool get isVoided => voided != null;

  static GrowthMeasurement? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    final childId = row['child_id']?.toString();
    final date = parseChildDate(row['measured_on']);
    if (id == null || childId == null || date == null) return null;
    return GrowthMeasurement(
      id: id,
      childId: childId,
      measuredOn: date,
      weightKg: _double(row['weight_kg']),
      lengthHeightCm: _double(row['length_height_cm']),
      position: switch (row['measurement_position']?.toString()) {
        'lying' => MeasurementPosition.lying,
        'standing' => MeasurementPosition.standing,
        _ => null,
      },
      muacCm: _double(row['muac_cm']),
      headCircumferenceCm: _double(row['head_circumference_cm']),
      facilityName: _text(row['facility_name']),
      recordedByName: _text(row['recorded_by_name']),
      voided: VoidInfo.fromMap(row),
    );
  }
}

DateTime? parseChildDate(Object? value) {
  if (value == null) return null;
  final parsed =
      value is DateTime ? value : DateTime.tryParse(value.toString());
  return parsed == null
      ? null
      : DateTime(parsed.year, parsed.month, parsed.day);
}

double? _double(Object? value) =>
    value == null ? null : double.tryParse(value.toString());

int? _int(Object? value) =>
    value == null ? null : int.tryParse(value.toString());

String? _text(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}
