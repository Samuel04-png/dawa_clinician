import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase_config.dart';

enum ReferralUrgency { routine, urgent, emergency }

enum ReferralStatus { sent, accepted, declined, completed, cancelled }

enum ReferralAction { accept, decline, complete, cancel }

extension ReferralUrgencyLabel on ReferralUrgency {
  String get label => switch (this) {
        ReferralUrgency.routine => 'Routine',
        ReferralUrgency.urgent => 'Urgent',
        ReferralUrgency.emergency => 'Emergency',
      };
}

extension ReferralStatusLabel on ReferralStatus {
  String get label => switch (this) {
        ReferralStatus.sent => 'Waiting for reply',
        ReferralStatus.accepted => 'Accepted',
        ReferralStatus.declined => 'Declined',
        ReferralStatus.completed => 'Completed',
        ReferralStatus.cancelled => 'Cancelled',
      };
  bool get isOpen =>
      this == ReferralStatus.sent || this == ReferralStatus.accepted;
}

/// Referrals between clinics. The database decides who may see and change a
/// referral; every write is an RPC.
class ReferralRepository {
  ReferralRepository({SupabaseClient? client}) : _injected = client;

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

  Future<String?> myClinicId() async {
    final value =
        await _request(() => _client.rpc('current_clinician_clinic_id'));
    final id = value?.toString();
    return id == null || id.isEmpty ? null : id;
  }

  Future<List<ReferralClinic>> clinics() async {
    try {
      final rows = _rows(await _request(() =>
          _client.from('clinic').select('id,name,district').order('name')));
      return rows
          .map(ReferralClinic.fromMap)
          .whereType<ReferralClinic>()
          .toList();
    } on PostgrestException catch (error) {
      throw _failure(error,
          'Clinics could not be loaded. Check your connection and try again.');
    }
  }

  Future<ReferralInbox> inbox() async {
    try {
      final myClinic = await myClinicId();
      final rows = _rows(await _request(() => _client
          .from('child_referrals')
          .select(
              'id,child_id,from_clinic_id,to_clinic_id,urgency,reason,status,created_by_name,created_at,'
              'responded_by_name,responded_at,response_note')
          .order('created_at', ascending: false)
          .limit(200)));
      final childIds = {for (final row in rows) row['child_id']?.toString()}
          .whereType<String>()
          .toList();
      final results = await Future.wait([
        _request(() => _client.from('clinic').select('id,name')),
        childIds.isEmpty
            ? Future.value(const <dynamic>[])
            : _request(() => _client
                .from('children')
                .select('id,name,date_of_birth')
                .inFilter('id', childIds)),
      ]);
      final clinicNames = {
        for (final row in _rows(results[0]))
          row['id'].toString(): row['name']?.toString() ?? 'Clinic',
      };
      final children = {
        for (final row in _rows(results[1])) row['id'].toString(): row
      };
      final referrals = rows
          .map((row) => Referral.fromMap(row,
              clinicNames: clinicNames,
              children: children,
              myClinicId: myClinic))
          .whereType<Referral>()
          .toList();
      return ReferralInbox(myClinicId: myClinic, referrals: referrals);
    } on PostgrestException catch (error) {
      throw _failure(error,
          'Referrals could not be loaded. Check your connection and try again.');
    }
  }

  Future<void> create({
    required String childId,
    required String toClinicId,
    required ReferralUrgency urgency,
    required String reason,
  }) async {
    try {
      await _request(() => _client.rpc('create_child_referral', params: {
            'p_child_id': childId,
            'p_to_clinic_id': toClinicId,
            'p_urgency': urgency.name,
            'p_reason': reason.trim(),
          }));
    } on PostgrestException catch (error) {
      throw _failure(error,
          'The referral was not sent. Check your connection and try again.');
    }
  }

  Future<void> update(String referralId, ReferralAction action,
      {String? note}) async {
    try {
      await _request(() => _client.rpc('update_child_referral', params: {
            'p_referral_id': referralId,
            'p_action': action.name,
            'p_note': note?.trim(),
          }));
    } on PostgrestException catch (error) {
      throw _failure(error, 'Not saved. Check your connection and try again.');
    }
  }

  static ReferralException _failure(PostgrestException error, String fallback) {
    const safe = {'22023', '23505', '42501', 'P0002'};
    if (safe.contains(error.code)) return ReferralException(error.message);
    debugPrint('[Referrals] Request failed (${error.code ?? 'unknown'}).');
    return ReferralException(fallback);
  }
}

class ReferralException implements Exception {
  const ReferralException(this.message);
  final String message;
  @override
  String toString() => message;
}

@immutable
class ReferralClinic {
  const ReferralClinic({required this.id, required this.name, this.district});
  final String id;
  final String name;
  final String? district;

  static ReferralClinic? fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    if (id == null) return null;
    final name = row['name']?.toString().trim();
    final district = row['district']?.toString().trim();
    return ReferralClinic(
      id: id,
      name: name == null || name.isEmpty ? 'Unnamed clinic' : name,
      district: district == null || district.isEmpty ? null : district,
    );
  }
}

@immutable
class ReferralInbox {
  const ReferralInbox({required this.myClinicId, required this.referrals});
  final String? myClinicId;
  final List<Referral> referrals;

  List<Referral> get incoming => referrals.where((r) => r.incoming).toList();
  List<Referral> get sent => referrals.where((r) => !r.incoming).toList();
  int get openIncoming =>
      incoming.where((r) => r.status == ReferralStatus.sent).length;
}

@immutable
class Referral {
  const Referral({
    required this.id,
    required this.childId,
    required this.childName,
    required this.fromClinic,
    required this.toClinic,
    required this.urgency,
    required this.reason,
    required this.status,
    required this.createdAt,
    required this.incoming,
    this.childDateOfBirth,
    this.createdByName,
    this.respondedByName,
    this.respondedAt,
    this.responseNote,
  });

  final String id;
  final String childId;
  final String childName;
  final DateTime? childDateOfBirth;
  final String fromClinic;
  final String toClinic;
  final ReferralUrgency urgency;
  final String reason;
  final ReferralStatus status;
  final DateTime createdAt;
  final bool incoming;
  final String? createdByName;
  final String? respondedByName;
  final DateTime? respondedAt;
  final String? responseNote;

  /// What this clinic can do next.
  List<ReferralAction> get actions => switch ((incoming, status)) {
        (true, ReferralStatus.sent) => const [
            ReferralAction.accept,
            ReferralAction.decline
          ],
        (true, ReferralStatus.accepted) => const [ReferralAction.complete],
        (false, ReferralStatus.sent) ||
        (false, ReferralStatus.accepted) =>
          const [ReferralAction.cancel],
        _ => const [],
      };

  static Referral? fromMap(
    Map<String, dynamic> row, {
    required Map<String, String> clinicNames,
    required Map<String, Map<String, dynamic>> children,
    required String? myClinicId,
  }) {
    final id = row['id']?.toString();
    final childId = row['child_id']?.toString();
    final created = DateTime.tryParse(row['created_at']?.toString() ?? '');
    if (id == null || childId == null || created == null) return null;
    final child = children[childId];
    final from = row['from_clinic_id']?.toString();
    final to = row['to_clinic_id']?.toString();
    String? text(Object? value) {
      final t = value?.toString().trim();
      return t == null || t.isEmpty ? null : t;
    }

    return Referral(
      id: id,
      childId: childId,
      childName: text(child?['name']) ?? 'Child',
      childDateOfBirth:
          DateTime.tryParse(child?['date_of_birth']?.toString() ?? ''),
      fromClinic: clinicNames[from] ?? 'Clinic',
      toClinic: clinicNames[to] ?? 'Clinic',
      urgency: ReferralUrgency.values.firstWhere(
          (u) => u.name == row['urgency'],
          orElse: () => ReferralUrgency.routine),
      reason: text(row['reason']) ?? '',
      status: ReferralStatus.values.firstWhere((s) => s.name == row['status'],
          orElse: () => ReferralStatus.sent),
      createdAt: created.toLocal(),
      incoming: myClinicId != null && to == myClinicId,
      createdByName: text(row['created_by_name']),
      respondedByName: text(row['responded_by_name']),
      respondedAt:
          DateTime.tryParse(row['responded_at']?.toString() ?? '')?.toLocal(),
      responseNote: text(row['response_note']),
    );
  }
}
