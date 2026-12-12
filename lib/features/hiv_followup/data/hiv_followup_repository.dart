import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase_config.dart';
import '/features/hiv_followup/domain/hiv_followup.dart';

/// HIV follow-up reads and writes. Everything goes through security-definer
/// RPCs that check the `hiv_followup` flag, the clinician's `hiv_care`
/// permission and clinic access, and write the access log. The tables are
/// not readable by the app directly.
class HivFollowupRepository {
  HivFollowupRepository({SupabaseClient? client}) : _injected = client;

  final SupabaseClient? _injected;
  SupabaseClient get _client => _injected ?? supabaseClient;

  Future<T> _request<T>(Future<T> Function() operation) => _injected == null
      ? runSupabaseRequest(operation)
      : operation().timeout(supabaseRequestTimeout);

  /// False while the feature is switched off, for clinicians without the
  /// HIV-care permission, and when the server does not have the feature yet.
  /// Never throws: the section simply stays hidden.
  Future<bool> available() async {
    try {
      final value =
          await _request(() => _client.rpc('hiv_followup_available'));
      return value == true;
    } catch (_) {
      return false;
    }
  }

  Future<HivFollowupRecord> load(String motherId) async {
    final value = await _call('hiv_get_record', {'p_mother_id': motherId});
    return value is Map
        ? HivFollowupRecord.fromMap(Map<String, dynamic>.from(value))
        : const HivFollowupRecord();
  }

  Future<void> setMotherStatus({
    required String motherId,
    required String status,
    bool? onArt,
    DateTime? artStartDate,
    DateTime? lastViralLoadDate,
    bool? lastViralLoadSuppressed,
  }) =>
      _call('hiv_set_mother_status', {
        'p_mother_id': motherId,
        'p_status': status,
        'p_on_art': onArt,
        'p_art_start_date': _dateId(artStartDate),
        'p_last_viral_load_date': _dateId(lastViralLoadDate),
        'p_last_viral_load_suppressed': lastViralLoadSuppressed,
      });

  Future<void> enrolChild({
    required String childId,
    required String riskGroup,
    String? feeding,
  }) =>
      _call('hiv_enrol_child', {
        'p_child_id': childId,
        'p_risk_group': riskGroup,
        'p_feeding': feeding,
      });

  Future<void> recordEvent({
    required String childId,
    required String kind,
    required DateTime eventDate,
    String? result,
    DateTime? resultDate,
    String? scheduleKey,
  }) =>
      _call('hiv_record_event', {
        'p_child_id': childId,
        'p_kind': kind,
        'p_event_date': _dateId(eventDate),
        'p_result': result,
        'p_result_date': _dateId(resultDate),
        'p_schedule_key': scheduleKey,
      });

  Future<void> updateChild({
    required String childId,
    String? feeding,
    DateTime? breastfeedingStoppedOn,
    String? outcome,
    DateTime? outcomeDate,
  }) =>
      _call('hiv_update_child', {
        'p_child_id': childId,
        'p_feeding': feeding,
        'p_breastfeeding_stopped_on': _dateId(breastfeedingStoppedOn),
        'p_outcome': outcome,
        'p_outcome_date': _dateId(outcomeDate),
      });

  Future<dynamic> _call(String name, Map<String, dynamic> params) async {
    try {
      return await _request(() => _client.rpc(name, params: params));
    } on PostgrestException catch (error) {
      throw HivFollowupException(messageFor(error));
    }
  }

  @visibleForTesting
  static String messageFor(PostgrestException error) {
    if (error.code == '42501') {
      return 'You do not have access to this follow-up.';
    }
    if (const {'22023', '23505', 'P0002', '23514'}.contains(error.code)) {
      return 'Check the details and try again.';
    }
    // No server text here: it could name the record.
    debugPrint('[HivFollowup] RPC failed (${error.code ?? 'unknown'}).');
    return 'This could not be saved. Check your connection and try again.';
  }

  static String? _dateId(DateTime? value) => value == null
      ? null
      : '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')}';
}

class HivFollowupException implements Exception {
  const HivFollowupException(this.message);

  final String message;

  @override
  String toString() => message;
}
