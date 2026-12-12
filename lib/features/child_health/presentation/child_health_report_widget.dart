import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '/components/clinical_navigation_shell.dart';
import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/child_health_report.dart';
import '/features/child_health/domain/who_growth.dart';
import '/features/child_health/presentation/child_health_dialogs.dart';
import '/features/child_health/presentation/child_health_widget.dart';
import '/flutter_flow/flutter_flow_util.dart';

enum ReportPeriod { thisMonth, lastMonth, lastThreeMonths }

/// Facility immunisation and growth report: coverage, dropout, zero-dose,
/// children to follow up, and growth flags. Computed from records the
/// clinician can already read; nothing is stored.
class ChildHealthReportWidget extends StatefulWidget {
  const ChildHealthReportWidget({
    super.key,
    this.repository,
    this.reference,
    this.today,
    this.wrapInShell = true,
  });

  final ChildHealthRepository? repository;
  final WhoGrowthReference? reference;
  final DateTime? today;
  final bool wrapInShell;

  static String routeName = 'ChildHealthReport';
  static String routePath = '/childHealthReport';

  @override
  State<ChildHealthReportWidget> createState() =>
      _ChildHealthReportWidgetState();
}

class _ChildHealthReportWidgetState extends State<ChildHealthReportWidget> {
  late final ChildHealthRepository _repository =
      widget.repository ?? ChildHealthRepository();
  ReportPeriod _period = ReportPeriod.thisMonth;
  bool _clinicOnly = false;
  late Future<(ChildReportInput, WhoGrowthReference)> _data = _load();

  DateTime get _today {
    final now = widget.today ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<(ChildReportInput, WhoGrowthReference)> _load() async {
    final results = await Future.wait<dynamic>([
      _repository.loadReportInput(clinicOnly: _clinicOnly),
      widget.reference == null
          ? WhoGrowthReference.load()
          : Future.value(widget.reference),
    ]);
    return (results[0] as ChildReportInput, results[1] as WhoGrowthReference);
  }

  (DateTime, DateTime) get _range => switch (_period) {
        ReportPeriod.thisMonth => (
            DateTime(_today.year, _today.month, 1),
            _today
          ),
        ReportPeriod.lastMonth => (
            DateTime(_today.year, _today.month - 1, 1),
            DateTime(_today.year, _today.month, 0),
          ),
        ReportPeriod.lastThreeMonths => (
            DateTime(_today.year, _today.month - 2, 1),
            _today
          ),
      };

  Future<void> _copyCsv(ChildHealthReport report) async {
    await Clipboard.setData(ClipboardData(
        text: report.toCsv((d) => dateTimeFormat('yyyy-MM-dd', d))));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Report copied as CSV. Paste it into a spreadsheet.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final body = Material(
      color: Colors.transparent,
      child: FutureBuilder<(ChildReportInput, WhoGrowthReference)>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text('Preparing report…', style: DawaTextStyles.secondary),
              ]),
            );
          }
          if (snapshot.hasError || snapshot.data == null) {
            return ClinicalEmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Report unavailable',
              message: 'Check your connection and try again.',
              actionLabel: 'Retry',
              onAction: () => setState(() => _data = _load()),
            );
          }
          final (input, reference) = snapshot.data!;
          final (from, to) = _range;
          final report = ChildHealthReport.build(
            input: input,
            from: from,
            to: to,
            today: _today,
            reference: reference,
          );
          return LayoutBuilder(builder: (context, size) {
            final padding = size.maxWidth < 600 ? 16.0 : 24.0;
            final wide = size.maxWidth - padding * 2 >= 760;
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(padding, 20, padding, 32),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                      maxWidth: DawaTokens.workspaceMaxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(report),
                      const SizedBox(height: 16),
                      _controls(),
                      const SizedBox(height: 20),
                      _Indicators(report: report, columns: wide ? 3 : 1),
                      const SizedBox(height: 20),
                      if (wide)
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _DosesCard(report: report)),
                              const SizedBox(width: 20),
                              Expanded(child: _GrowthCard(report: report)),
                            ])
                      else ...[
                        _DosesCard(report: report),
                        const SizedBox(height: 20),
                        _GrowthCard(report: report),
                      ],
                      const SizedBox(height: 20),
                      _FollowUpCard(report: report, today: _today),
                    ],
                  ),
                ),
              ),
            );
          });
        },
      ),
    );
    return widget.wrapInShell ? ClinicalNavigationShell(child: body) : body;
  }

  Widget _header(ChildHealthReport report) {
    final (from, to) = _range;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 16,
      runSpacing: 12,
      children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('Patients'),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
              minimumSize: const Size(48, 36),
            ),
          ),
          Semantics(
            header: true,
            child: Text('Child health report', style: DawaTextStyles.pageTitle),
          ),
          const SizedBox(height: 4),
          Text(
            '${dateTimeFormat('d MMM y', from)} – ${dateTimeFormat('d MMM y', to)} · '
            '${_clinicOnly ? 'records from your clinic' : 'all records you can access'}',
            style: DawaTextStyles.secondary,
          ),
        ]),
        OutlinedButton.icon(
          key: const ValueKey('child-report-copy-csv'),
          onPressed: () => _copyCsv(report),
          icon: const Icon(Icons.file_download_outlined, size: 18),
          label: const Text('Copy CSV'),
        ),
      ],
    );
  }

  Widget _controls() => Wrap(spacing: 12, runSpacing: 10, children: [
        SegmentedButton<ReportPeriod>(
          style: childSegmentStyle,
          segments: const [
            ButtonSegment(
                value: ReportPeriod.thisMonth, label: Text('This month')),
            ButtonSegment(
                value: ReportPeriod.lastMonth, label: Text('Last month')),
            ButtonSegment(
                value: ReportPeriod.lastThreeMonths, label: Text('3 months')),
          ],
          selected: {_period},
          onSelectionChanged: (value) => setState(() => _period = value.first),
        ),
        SegmentedButton<bool>(
          style: childSegmentStyle,
          segments: const [
            ButtonSegment(value: false, label: Text('All records')),
            ButtonSegment(value: true, label: Text('My clinic')),
          ],
          selected: {_clinicOnly},
          onSelectionChanged: (value) => setState(() {
            _clinicOnly = value.first;
            _data = _load();
          }),
        ),
      ]);
}

String _pct(int n, int d) => d == 0 ? '—' : '${(n / d * 100).round()}%';

class _Indicators extends StatelessWidget {
  const _Indicators({required this.report, required this.columns});

  final ChildHealthReport report;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final dropout = report.pentaDropoutPercent;
    final tiles = [
      _Indicator(
          'Fully immunised under 1',
          _pct(report.fullyImmunisedUnder1, report.eligibleUnder1),
          '${report.fullyImmunisedUnder1} of ${report.eligibleUnder1} children aged 12–23 months'),
      _Indicator(
          'Fully immunised under 2',
          _pct(report.fullyImmunisedUnder2, report.eligibleUnder2),
          '${report.fullyImmunisedUnder2} of ${report.eligibleUnder2} children aged 24–35 months'),
      _Indicator(
          'Penta 1 → 3 dropout',
          dropout == null ? '—' : '${dropout.round()}%',
          '${report.penta1} Penta 1 and ${report.penta3} Penta 3 in the period',
          warn: (dropout ?? 0) > 10),
      _Indicator('Zero-dose children', '${report.zeroDose.length}',
          'Older than 10 weeks with no Penta 1',
          warn: report.zeroDose.isNotEmpty),
      _Indicator('Need follow-up', '${report.followUp.length}',
          'Overdue doses or a missed visit',
          warn: report.followUp.isNotEmpty),
      _Indicator(
          'Vitamin A, last 6 months',
          _pct(report.vitaminACovered, report.vitaminAEligible),
          '${report.vitaminACovered} of ${report.vitaminAEligible} children aged 6–59 months'),
    ];
    return LayoutBuilder(builder: (context, size) {
      final width = (size.maxWidth - (columns - 1) * 16) / columns;
      return Wrap(spacing: 16, runSpacing: 16, children: [
        for (final tile in tiles) SizedBox(width: width, child: tile),
      ]);
    });
  }
}

class _Indicator extends StatelessWidget {
  const _Indicator(this.label, this.value, this.detail, {this.warn = false});

  final String label;
  final String value;
  final String detail;
  final bool warn;

  @override
  Widget build(BuildContext context) => DawaCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: DawaTextStyles.secondary
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(value,
              style: DawaTextStyles.statNumber.copyWith(
                color: warn
                    ? DawaTokens.statusWarningText
                    : DawaTokens.textPrimary,
              )),
          const SizedBox(height: 6),
          Text(detail, style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
        ]),
      );
}

class _DosesCard extends StatelessWidget {
  const _DosesCard({required this.report});

  final ChildHealthReport report;

  @override
  Widget build(BuildContext context) {
    final rows = report.dosesByLabel.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return DawaCard(
      key: const ValueKey('child-report-doses'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Doses given', style: DawaTextStyles.cardTitle),
        Text('In the period · entries voided as errors excluded',
            style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text('No doses recorded in this period.',
                style: DawaTextStyles.body),
          )
        else
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(child: Text(row.key, style: DawaTextStyles.body)),
                Text('${row.value}',
                    style: DawaTextStyles.body
                        .copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
      ]),
    );
  }
}

class _GrowthCard extends StatelessWidget {
  const _GrowthCard({required this.report});

  final ChildHealthReport report;

  @override
  Widget build(BuildContext context) {
    final n = report.growthAssessed;
    final rows = <(String, int)>[
      for (final label in const [
        'Underweight',
        'Severely underweight',
        'Stunted',
        'Severely stunted',
        'Wasted',
        'Severely wasted',
      ])
        (label, report.flagCounts[label] ?? 0),
      ('MUAC red zone', report.muacCounts[MuacZone.red] ?? 0),
      ('MUAC yellow zone', report.muacCounts[MuacZone.yellow] ?? 0),
      ('Low birth weight (< 2.5 kg)', report.lowBirthWeight),
    ];
    return DawaCard(
      key: const ValueKey('child-report-growth'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Growth', style: DawaTextStyles.cardTitle),
        Text(
            'Latest measurement of $n ${n == 1 ? 'child' : 'children'} under 5',
            style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
        const SizedBox(height: 8),
        for (final (label, count) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(child: Text(label, style: DawaTextStyles.body)),
              Text(
                label.startsWith('Low birth') || n == 0
                    ? '$count'
                    : '$count · ${_pct(count, n)}',
                style: DawaTextStyles.body.copyWith(
                  fontWeight: FontWeight.w700,
                  color: count > 0
                      ? DawaTokens.statusWarningText
                      : DawaTokens.textPrimary,
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}

class _FollowUpCard extends StatelessWidget {
  const _FollowUpCard({required this.report, required this.today});

  final ChildHealthReport report;
  final DateTime today;

  @override
  Widget build(BuildContext context) => DawaCard(
        key: const ValueKey('child-report-follow-up'),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Children to follow up', style: DawaTextStyles.cardTitle),
          Text(
              'Overdue doses or a missed child health visit, most overdue first',
              style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
          const SizedBox(height: 8),
          if (report.followUp.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('No child is overdue. Well done.',
                  style: DawaTextStyles.body),
            )
          else
            for (var i = 0; i < report.followUp.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: DawaTokens.border),
              _FollowUpRow(entry: report.followUp[i], today: today),
            ],
        ]),
      );
}

class _FollowUpRow extends StatelessWidget {
  const _FollowUpRow({required this.entry, required this.today});

  final FollowUpEntry entry;
  final DateTime today;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => context.pushNamed(
          ChildHealthWidget.routeName,
          queryParameters: {'childId': entry.child.id},
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            DawaAvatarCircle(name: entry.child.name, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '${entry.child.name} · ${ChildAge.label(entry.child.dateOfBirth, today)}',
                        style: DawaTextStyles.cardTitle),
                    const SizedBox(height: 2),
                    Text(
                      'Mother: ${entry.guardianName}${entry.guardianPhone == null ? '' : ' · ${entry.guardianPhone}'}',
                      style: DawaTextStyles.secondary,
                    ),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      if (entry.overdue.isNotEmpty)
                        ClinicalStatusChip(
                          label: 'Overdue: ${entry.overdue.join(', ')}',
                          tone: ClinicalStatusTone.warning,
                          icon: Icons.event_busy_outlined,
                        ),
                      if (entry.missedVisit != null)
                        ClinicalStatusChip(
                          label:
                              'Missed visit ${dateTimeFormat('d MMM', entry.missedVisit!)}',
                          tone: ClinicalStatusTone.warning,
                          icon: Icons.event_note_outlined,
                        ),
                    ]),
                  ]),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: DawaTokens.textMuted),
          ]),
        ),
      );
}
