import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase_config.dart';

/// Admin tools for per-clinic access: clinic districts, district officers and
/// clinician accounts that are not yet in a clinic. Every write is an
/// admin-only RPC; the database decides who sees which patients.
class ClinicAccessRepository {
  ClinicAccessRepository({SupabaseClient? client}) : _injected = client;

  final SupabaseClient? _injected;
  SupabaseClient get _client => _injected ?? supabaseClient;

  Future<T> _request<T>(Future<T> Function() operation) => _injected == null
      ? runSupabaseRequest(operation)
      : operation().timeout(supabaseRequestTimeout);

  static List<Map<String, dynamic>> _rows(dynamic value) =>
      (value as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();

  Future<bool> isAdmin() async {
    try {
      return await _request(() => _client.rpc('current_clinician_is_admin')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<ClinicAccessOverview> load() async {
    try {
      final results = await Future.wait([
        _request(() =>
            _client.from('clinic').select('id,name,district').order('name')),
        _request(() => _client.rpc('list_district_officers')),
        _request(() => _client
            .from('doctor')
            .select('id,name,phone_number,professional_title')
            .isFilter('clinic_id', null)
            .order('name')),
      ]);
      return ClinicAccessOverview(
        clinics: _rows(results[0])
            .map(ClinicEntry.fromMap)
            .whereType<ClinicEntry>()
            .toList(),
        officers: _rows(results[1])
            .map(DistrictOfficer.fromMap)
            .whereType<DistrictOfficer>()
            .toList(),
        unassigned: _rows(results[2])
            .map(UnassignedClinician.fromMap)
            .whereType<UnassignedClinician>()
            .toList(),
      );
    } on PostgrestException catch (error) {
      debugPrint('[ClinicAccess] Load failed (${error.code ?? 'unknown'}).');
      throw const ClinicAccessException(
          'Clinic access could not be loaded. Check your connection and try again.');
    }
  }

  Future<void> setClinicDistrict(String clinicId, String? district) => _rpc(
      'set_clinic_district',
      {'p_clinic_id': clinicId, 'p_district': _blankToNull(district)});

  Future<void> setDistrictOfficer(String email, String? district) => _rpc(
      'set_district_officer',
      {'p_email': email.trim(), 'p_district': _blankToNull(district)});

  Future<void> setClinicianClinic(String doctorId, String clinicId) => _rpc(
      'set_clinician_clinic',
      {'p_doctor_id': doctorId, 'p_clinic_id': clinicId});

  static String? _blankToNull(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _rpc(String name, Map<String, dynamic> params) async {
    try {
      await _request(() => _client.rpc(name, params: params));
    } on PostgrestException catch (error) {
      const safe = {'22023', '42501', 'P0002'};
      if (safe.contains(error.code)) throw ClinicAccessException(error.message);
      debugPrint('[ClinicAccess] $name failed (${error.code ?? 'unknown'}).');
      throw const ClinicAccessException(
          'Not saved. Check your connection and try again.');
    }
  }
}

class ClinicAccessException implements Exception {
  const ClinicAccessException(this.message);
  final String message;
  @override
  String toString() => message;
}

@immutable
class ClinicAccessOverview {
  const ClinicAccessOverview(
      {required this.clinics,
      required this.officers,
      required this.unassigned});
  final List<ClinicEntry> clinics;
  final List<DistrictOfficer> officers;
  final List<UnassignedClinician> unassigned;

  /// Districts already in use, for suggestions.
  List<String> get districts {
    final seen = <String, String>{};
    for (final name in [
      ...clinics.map((c) => c.district),
      ...officers.map((o) => o.district)
    ]) {
      if (name == null || name.trim().isEmpty) continue;
      seen.putIfAbsent(name.trim().toLowerCase(), () => name.trim());
    }
    return seen.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }
}

@immutable
class ClinicEntry {
  const ClinicEntry({required this.id, required this.name, this.district});
  final String id;
  final String name;
  final String? district;

  static ClinicEntry? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    if (id == null) return null;
    final name = row['name']?.toString().trim();
    final district = row['district']?.toString().trim();
    return ClinicEntry(
      id: id,
      name: name == null || name.isEmpty ? 'Unnamed clinic' : name,
      district: district == null || district.isEmpty ? null : district,
    );
  }
}

@immutable
class DistrictOfficer {
  const DistrictOfficer({required this.email, required this.district});
  final String email;
  final String district;

  static DistrictOfficer? fromMap(Map<String, dynamic> row) {
    final email = row['email']?.toString();
    final district = row['district']?.toString();
    if (email == null || district == null) return null;
    return DistrictOfficer(email: email, district: district);
  }
}

@immutable
class UnassignedClinician {
  const UnassignedClinician(
      {required this.id, this.name, this.phone, this.title});
  final String id;
  final String? name;
  final String? phone;
  final String? title;

  String get displayName => name ?? 'Account without a name';

  static UnassignedClinician? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    if (id == null) return null;
    String? text(Object? value) {
      final t = value?.toString().trim();
      return t == null || t.isEmpty ? null : t;
    }

    return UnassignedClinician(
      id: id,
      name: text(row['name']),
      phone: text(row['phone_number']),
      title: text(row['professional_title']),
    );
  }
}
