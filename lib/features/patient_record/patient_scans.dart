import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase_config.dart';
import '/components/clinical_care_ui.dart';
import '/components/dawa_design_system.dart';

/// The kinds of scan a mother's record can hold.
enum PatientScanKind {
  cervical('Cervical', Icons.biotech_outlined, Color(0xFFB4235A), Color(0xFFFCE7F0)),
  ultrasound('Ultrasound', Icons.monitor_heart_outlined, Color(0xFF0E7490), Color(0xFFE0F5F9)),
  anemia('Anemia', Icons.water_drop_outlined, Color(0xFFB42318), Color(0xFFFEECEB));

  const PatientScanKind(this.label, this.icon, this.color, this.tint);
  final String label;
  final IconData icon;
  final Color color;
  final Color tint;
}

enum PatientScanTone { good, watch, alert, neutral }

/// One saved scan, whichever module made it. Read only.
@immutable
class PatientScan {
  const PatientScan({
    required this.kind,
    required this.id,
    required this.at,
    required this.headline,
    required this.status,
    required this.tone,
    required this.source,
    this.byUserId,
    this.details = const [],
    this.notes,
    this.imageUrl,
  });

  final PatientScanKind kind;
  final String id;
  final DateTime? at;
  final String headline;
  final String status;
  final PatientScanTone tone;
  final String source;
  final String? byUserId;
  final List<(String, String)> details;
  final String? notes;
  final String? imageUrl;

  static String _text(Object? v) => v?.toString().trim() ?? '';
  static DateTime? _date(Object? v) =>
      v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

  static String _words(String v) => v.isEmpty
      ? v
      : v
          .replaceAll('_', ' ')
          .split(' ')
          .where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase() + w.substring(1))
          .join(' ');

  static PatientScanTone _toneFor(String level) {
    final l = level.toLowerCase();
    if (l.contains('high') || l.contains('urgent') || l.contains('severe') || l.contains('abnormal') || l.contains('positive')) {
      return PatientScanTone.alert;
    }
    if (l.contains('medium') || l.contains('monitor') || l.contains('moderate') || l.contains('mild') || l.contains('watch')) {
      return PatientScanTone.watch;
    }
    if (l.contains('low') || l.contains('normal') || l.contains('negative') || l.contains('non')) {
      return PatientScanTone.good;
    }
    return PatientScanTone.neutral;
  }

  static String _source(String raw) => switch (raw) {
        'edgeDevice' || 'edge_device' || 'arduino_device' || 'device' => 'Dawa device',
        'online' || 'gradio_server' || 'cloud' => 'Online service',
        '' => 'Clinic',
        _ => _words(raw),
      };

  /// Cervical rows from `cacx_screening_results`.
  static PatientScan? cervical(Map<String, dynamic> row) {
    final id = _text(row['id']);
    if (id.isEmpty) return null;
    final result = _text(row['primary_result']);
    final risk = _text(row['risk_level']);
    final device = _text(row['device_status']);
    final second = _text(row['second_opinion_status']);
    final confidence = row['primary_confidence'];
    return PatientScan(
      kind: PatientScanKind.cervical,
      id: id,
      at: _date(row['created_at']),
      headline: result.isEmpty ? 'Result not recorded' : result,
      status: device == 'failed'
          ? 'Didn’t finish'
          : second == 'pending' || second == 'required'
              ? 'Second opinion due'
              : 'Saved',
      tone: _toneFor(risk),
      source: _source(_text(row['primary_source'])),
      byUserId: _text(row['user_id']),
      imageUrl: _text(row['image_url']).isEmpty ? null : _text(row['image_url']),
      details: [
        if (risk.isNotEmpty) ('Risk level', _words(risk)),
        if (confidence is num) ('Confidence', '${confidence.toStringAsFixed(1)}%'),
        if (second.isNotEmpty && second != 'not_required') ('Second opinion', _words(second)),
        if (_text(row['second_opinion_result']).isNotEmpty)
          ('Second opinion result', _text(row['second_opinion_result'])),
      ],
    );
  }

  /// Ultrasound rows from `ultrasound_scan_records`.
  static PatientScan? ultrasound(Map<String, dynamic> row) {
    final id = _text(row['id']);
    if (id.isEmpty) return null;
    final assessment = _text(row['overall_assessment']);
    final level = _text(row['overall_level']);
    final ga = row['estimated_gestational_age'];
    final measurements = row['measurements'];
    final findings = row['findings'];
    return PatientScan(
      kind: PatientScanKind.ultrasound,
      id: id,
      at: _date(row['created_at']),
      headline: assessment.isEmpty ? 'Ultrasound recorded' : assessment,
      status: 'Saved',
      tone: _toneFor(level),
      source: _source(_text(row['analysis_provider'])),
      byUserId: _text(row['user_id']),
      notes: _text(row['recommendation']).isEmpty ? null : _text(row['recommendation']),
      details: [
        if (_text(row['workflow']).isNotEmpty) ('Scan type', _words(_text(row['workflow']))),
        if (ga is num) ('Gestational age', '${ga.round()} weeks'),
        if (level.isNotEmpty) ('Overall level', _words(level)),
        if (measurements is Map)
          for (final e in measurements.entries)
            if (e.value is num || e.value is String) (_words(e.key.toString()), e.value.toString()),
        if (findings is List)
          for (final f in findings.take(6))
            ('Finding', f is Map ? _text(f['label'] ?? f['name'] ?? f['finding'] ?? f) : f.toString()),
        if (_text(row['model_version']).isNotEmpty) ('Model', _text(row['model_version'])),
      ],
    );
  }

  /// Anemia rows from `anemia_screening_records` (reviewed results only).
  static PatientScan? anemia(Map<String, dynamic> row) {
    final id = _text(row['id']);
    if (id.isEmpty) return null;
    final result = row['result'] is Map ? Map<String, dynamic>.from(row['result'] as Map) : const <String, dynamic>{};
    final cls = _text(result['classification']);
    final confidence = result['confidence'];
    return PatientScan(
      kind: PatientScanKind.anemia,
      id: id,
      at: _date(row['created_at']),
      headline: cls.isEmpty ? 'Anemia screening' : _words(cls),
      status: _text(row['review_status']) == 'reviewed' ? 'Reviewed' : 'Needs review',
      tone: _toneFor(cls),
      source: _source(_text(result['analysis_provider'])),
      byUserId: _text(row['user_id']),
      notes: _text(row['review_notes']).isEmpty ? null : _text(row['review_notes']),
      details: [
        if (confidence is num)
          ('Confidence', confidence <= 1 ? '${(confidence * 100).toStringAsFixed(0)}%' : '${confidence.toStringAsFixed(0)}%'),
        if (_text(row['model_id']).isNotEmpty) ('Model', _words(_text(row['model_id']))),
        if (_text(row['clinic_id']).isNotEmpty) ('Clinic', _text(row['clinic_id'])),
      ],
    );
  }
}

/// What came back for one mother: the scans the clinician may see, and the
/// kinds that could not be loaded (shown as a notice, never as "no scans").
@immutable
class PatientScansResult {
  const PatientScansResult(this.scans, {this.unavailable = const {}});
  final List<PatientScan> scans;
  final Set<PatientScanKind> unavailable;
}

typedef ScanRowsLoader = Future<List<Map<String, dynamic>>> Function(
    String table, List<String> patientIds);

/// Reads every scan table for a mother. Scans are saved under either the
/// mother's row id (Ultrasound, Anemia, Cervical module) or her clinic
/// reference (Cervical started from the record), so both are queried.
/// RLS decides what comes back; nothing here widens access.
class PatientScansRepository {
  const PatientScansRepository({this.loadRows});
  final ScanRowsLoader? loadRows;

  static Future<List<Map<String, dynamic>>> _supabase(String table, List<String> ids) async {
    final rows = await runSupabaseRequest(() => supabaseClient
        .from(table)
        .select()
        .inFilter('patient_id', ids)
        .order('created_at', ascending: false));
    return (rows as List).whereType<Map>().map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future<PatientScansResult> load(List<String> patientIds,
      {Set<PatientScanKind> kinds = const {PatientScanKind.ultrasound, PatientScanKind.anemia}}) async {
    final ids = patientIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const PatientScansResult([]);
    final load = loadRows ?? _supabase;
    final scans = <PatientScan>[];
    final unavailable = <PatientScanKind>{};
    Future<void> one(PatientScanKind kind, String table, PatientScan? Function(Map<String, dynamic>) parse) async {
      try {
        for (final row in await load(table, ids)) {
          final scan = parse(row);
          if (scan != null) scans.add(scan);
        }
      } on AuthException {
        rethrow;
      } catch (_) {
        unavailable.add(kind);
      }
    }

    await Future.wait([
      if (kinds.contains(PatientScanKind.cervical))
        one(PatientScanKind.cervical, 'cacx_screening_results', PatientScan.cervical),
      if (kinds.contains(PatientScanKind.ultrasound))
        one(PatientScanKind.ultrasound, 'ultrasound_scan_records', PatientScan.ultrasound),
      if (kinds.contains(PatientScanKind.anemia))
        one(PatientScanKind.anemia, 'anemia_screening_records', PatientScan.anemia),
    ]);
    scans.sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
    return PatientScansResult(scans, unavailable: unavailable);
  }
}

/// A row in the scan history: type badge, result, status, source and who.
class PatientScanTile extends StatelessWidget {
  const PatientScanTile({super.key, required this.scan, required this.onOpen, this.currentUserId, this.now});

  final PatientScan scan;
  final VoidCallback onOpen;
  final String? currentUserId;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final kind = scan.kind;
    final at = scan.at;
    final by = scan.byUserId == null || scan.byUserId!.isEmpty
        ? null
        : scan.byUserId == currentUserId
            ? 'You'
            : 'Another clinician';
    return Semantics(
      button: true,
      label: '${kind.label} scan, ${scan.headline}, ${scan.status}',
      child: InkWell(
        key: ValueKey('scan-tile-${kind.name}-${scan.id}'),
        borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
        onTap: () {
          ClinicalFeedback.tap();
          onOpen();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: kind.tint, borderRadius: BorderRadius.circular(12)),
              child: Icon(kind.icon, color: kind.color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(kind.label.toUpperCase(),
                      style: DawaTextStyles.secondary.copyWith(
                          fontSize: 11, letterSpacing: .6, fontWeight: FontWeight.w700, color: kind.color)),
                  if (at != null)
                    Text(_dateLabel(at), style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
                ]),
                const SizedBox(height: 3),
                Text(scan.headline, style: DawaTextStyles.cardTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  ScanToneChip(tone: scan.tone, label: scan.status),
                  ClinicalChip(label: scan.source, icon: Icons.memory_rounded, color: DawaTokens.textSecondary, background: DawaTokens.surfaceTertiary),
                  if (by != null) ClinicalChip(label: by, icon: Icons.person_outline_rounded, color: DawaTokens.textSecondary, background: DawaTokens.surfaceTertiary),
                ]),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: DawaTokens.textMuted),
          ]),
        ),
      ),
    );
  }
}

String _dateLabel(DateTime at) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hh = at.hour.toString().padLeft(2, '0');
  final mm = at.minute.toString().padLeft(2, '0');
  return '${at.day} ${m[at.month - 1]} ${at.year} · $hh:$mm';
}

class ScanToneChip extends StatelessWidget {
  const ScanToneChip({super.key, required this.tone, required this.label});
  final PatientScanTone tone;
  final String label;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      PatientScanTone.good => (DawaTokens.statusSuccessText, DawaTokens.statusSuccessBg),
      PatientScanTone.watch => (DawaTokens.statusWarningText, DawaTokens.statusWarningBg),
      PatientScanTone.alert => (DawaTokens.statusDangerText, DawaTokens.statusDangerBg),
      PatientScanTone.neutral => (DawaTokens.textSecondary, DawaTokens.surfaceTertiary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label, style: DawaTextStyles.secondary.copyWith(fontSize: 12, color: fg, fontWeight: FontWeight.w700)),
    );
  }
}

/// Filter chips: All · Cervical n · Ultrasound n · Anemia n.
class ScanKindFilter extends StatelessWidget {
  const ScanKindFilter({super.key, required this.counts, required this.selected, required this.onSelected});
  final Map<PatientScanKind, int> counts;
  final PatientScanKind? selected;
  final ValueChanged<PatientScanKind?> onSelected;

  @override
  Widget build(BuildContext context) {
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    Widget chip(PatientScanKind? kind, String label, int n) => ChoiceChip(
          key: ValueKey('scan-filter-${kind?.name ?? 'all'}'),
          label: Text('$label · $n'),
          selected: selected == kind,
          avatar: kind == null ? null : Icon(kind.icon, size: 16, color: kind.color),
          showCheckmark: false,
          selectedColor: kind?.tint ?? DawaTokens.brandPrimaryPale,
          onSelected: (_) {
            ClinicalFeedback.select();
            onSelected(kind);
          },
        );
    return Wrap(spacing: 8, runSpacing: 8, children: [
      chip(null, 'All', total),
      for (final kind in PatientScanKind.values) chip(kind, kind.label, counts[kind] ?? 0),
    ]);
  }
}

/// Detail for an Ultrasound or Anemia scan, as a sheet on phones and a
/// dialog on wide screens.
Future<void> showPatientScanDetails(BuildContext context, PatientScan scan, {String? currentUserId}) {
  final wide = MediaQuery.sizeOf(context).width >= 900;
  Widget body(BuildContext context) => SingleChildScrollView(
        key: const ValueKey('scan-detail'),
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: scan.kind.tint, borderRadius: BorderRadius.circular(12)),
              child: Icon(scan.kind.icon, color: scan.kind.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                header: true,
                child: Text('${scan.kind.label} scan', style: DawaTextStyles.pageTitle),
              ),
            ),
            IconButton(
              tooltip: 'Close scan details',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ]),
          const SizedBox(height: 16),
          Text(scan.headline, style: DawaTextStyles.pageTitle.copyWith(fontSize: 22)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ScanToneChip(tone: scan.tone, label: scan.status),
            ClinicalChip(label: scan.source, icon: Icons.memory_rounded, color: DawaTokens.textSecondary, background: DawaTokens.surfaceTertiary),
          ]),
          if (scan.imageUrl != null) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: Image.network(scan.imageUrl!, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                        color: DawaTokens.surfaceTertiary,
                        alignment: Alignment.center,
                        child: Text('Image not available offline', style: DawaTextStyles.secondary))),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text('Details', style: DawaTextStyles.cardTitle),
          const SizedBox(height: 8),
          for (final (label, value) in [
            if (scan.at != null) ('Date', _dateLabel(scan.at!)),
            ('Recorded by', scan.byUserId == currentUserId ? 'You' : 'Clinician at your clinic'),
            ...scan.details,
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 150, child: Text(label, style: DawaTextStyles.secondary)),
                Expanded(child: Text(value, style: DawaTextStyles.body)),
              ]),
            ),
          if (scan.notes != null) ...[
            const SizedBox(height: 16),
            Text('Clinician notes', style: DawaTextStyles.cardTitle),
            const SizedBox(height: 6),
            Text(scan.notes!, style: DawaTextStyles.body),
          ],
          const SizedBox(height: 16),
          Text('AI estimate — clinician must review', style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
        ]),
      );
  if (wide) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760), child: body(context)),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => FractionallySizedBox(heightFactor: .9, child: body(context)),
  );
}
