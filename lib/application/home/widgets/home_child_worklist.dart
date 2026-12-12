import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/components/navigation_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/clinic_worklist.dart';
import '/features/child_health/domain/who_growth.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'home_dashboard_content.dart';

/// Home: the children the clinic should act on this week. A filterable list,
/// not counts: every row says what is due and has the mother's number.
class HomeChildWorklist extends StatefulWidget {
  const HomeChildWorklist({
    super.key,
    this.repository,
    this.reference,
    this.today,
    required this.onOpenChild,
    this.onCall,
    this.onReport,
  });

  final ChildHealthRepository? repository;
  final WhoGrowthReference? reference;
  final DateTime? today;
  final ValueChanged<String> onOpenChild;

  /// Calls the mother; defaults to the phone's dialler.
  final ValueChanged<String>? onCall;
  final VoidCallback? onReport;

  @override
  State<HomeChildWorklist> createState() => HomeChildWorklistState();
}

class HomeChildWorklistState extends State<HomeChildWorklist> {
  static const _preview = 5;

  late final ChildHealthRepository _repository =
      widget.repository ?? ChildHealthRepository();
  late Future<List<WorklistEntry>> _data = _load();
  WorklistReason? _filter;
  bool _showAll = false;

  DateTime get _today {
    final now = widget.today ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<List<WorklistEntry>> _load() async {
    final results = await Future.wait<dynamic>([
      _repository.loadReportInput(),
      widget.reference == null
          ? WhoGrowthReference.load()
          : Future.value(widget.reference),
    ]);
    return ClinicWorklist.build(
      input: results[0],
      today: _today,
      reference: results[1] as WhoGrowthReference,
    );
  }

  /// Reloads after the clinician returns from a child record.
  void reload() {
    setState(() {
      _data = _load();
    });
  }

  @override
  Widget build(BuildContext context) => Material(
        key: const ValueKey('home-child-worklist'),
        color: NavigationTokens.surface,
        shape: DashboardStyles.shape,
        clipBehavior: Clip.antiAlias,
        child: FutureBuilder<List<WorklistEntry>>(
          future: _data,
          builder: (context, snapshot) {
            final entries = snapshot.data;
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(entries),
                  if (snapshot.hasError)
                    DashboardMessage(
                      title: 'Child follow-up list unavailable',
                      message:
                          'Check the connection and try again. Child records are still available from each patient.',
                      onRetry: reload,
                    )
                  else if (entries == null)
                    const DashboardSkeleton(rows: 3)
                  else
                    _body(entries),
                ]);
          },
        ),
      );

  Widget _header(List<WorklistEntry>? entries) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 12, 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Child clinic follow-up', style: DashboardStyles.heading),
              SizedBox(height: 2),
              Text('Children under five who need action this week',
                  style: DashboardStyles.secondary),
            ]),
          ),
          if (widget.onReport != null)
            TextButton(
                onPressed: widget.onReport,
                child: const Text('Facility report')),
        ]),
      );

  Widget _body(List<WorklistEntry> all) {
    int count(WorklistReason r) =>
        all.where((e) => e.reasons.contains(r)).length;
    final shown = _filter == null
        ? all
        : all.where((e) => e.reasons.contains(_filter)).toList();
    final visible = _showAll ? shown : shown.take(_preview).toList();

    Widget chip(String label, WorklistReason? reason, int n) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            key: ValueKey('worklist-filter-${reason?.name ?? 'all'}'),
            label: Text('$label  $n'),
            selected: _filter == reason,
            showCheckmark: false,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            labelStyle: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: _filter == reason
                  ? DawaTokens.brandPrimary
                  : n == 0 && reason != null
                      ? NavigationTokens.secondary
                      : NavigationTokens.itemText,
            ),
            selectedColor: DawaTokens.brandPrimaryPale,
            backgroundColor: NavigationTokens.surface,
            // An empty filter stays quiet instead of turning into a grey block.
            disabledColor: NavigationTokens.surface,
            side: BorderSide(
                color: _filter == reason
                    ? DawaTokens.brandPrimary
                    : n == 0 && reason != null
                        ? DawaTokens.border
                        : DawaTokens.borderStrong),
            onSelected: n == 0 && reason != null
                ? null
                : (_) => setState(() {
                      _filter = reason;
                      _showAll = false;
                    }),
          ),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(18, 6, 10, 8),
        child: Row(children: [
          chip('All', null, all.length),
          chip('Late doses', WorklistReason.late, count(WorklistReason.late)),
          chip('Due this week', WorklistReason.dueThisWeek,
              count(WorklistReason.dueThisWeek)),
          chip('Missed visits', WorklistReason.missedVisit,
              count(WorklistReason.missedVisit)),
          chip('Growth', WorklistReason.growth, count(WorklistReason.growth)),
        ]),
      ),
      const Divider(height: 1, color: NavigationTokens.border),
      if (shown.isEmpty)
        DashboardMessage(
          title: all.isEmpty
              ? 'No child needs follow-up this week.'
              : 'No child in this list.',
          message: all.isEmpty
              ? 'Children with late or due vaccines, a missed visit or a growth concern appear here.'
              : null,
          icon: PhosphorIconsRegular.checkCircle,
        )
      else ...[
        for (var i = 0; i < visible.length; i++) ...[
          if (i > 0)
            const Divider(
                height: 1, indent: 18, color: NavigationTokens.border),
          _WorklistRow(
            entry: visible[i],
            today: _today,
            onOpen: () => widget.onOpenChild(visible[i].child.id),
            onCall: visible[i].motherPhone == null
                ? null
                : () => (widget.onCall ?? _dial)(visible[i].motherPhone!),
          ),
        ],
        if (shown.length > _preview)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: TextButton(
              key: const ValueKey('worklist-show-all'),
              onPressed: () => setState(() => _showAll = !_showAll),
              child: Text(_showAll
                  ? 'Show fewer'
                  : 'Show all ${shown.length} children'),
            ),
          ),
      ],
    ]);
  }

  static Future<void> _dial(String phone) =>
      launchURL('tel:${phone.replaceAll(RegExp(r'[^0-9+]'), '')}');
}

class _WorklistRow extends StatelessWidget {
  const _WorklistRow({
    required this.entry,
    required this.today,
    required this.onOpen,
    required this.onCall,
  });

  final WorklistEntry entry;
  final DateTime today;
  final VoidCallback onOpen;
  final VoidCallback? onCall;

  @override
  Widget build(BuildContext context) {
    final plan = entry.plan;
    final lines = <(String, ClinicalStatusTone)>[
      if (entry.reasons.contains(WorklistReason.late))
        (
          '${plan.headline} · give today: ${_list(entry.doseLabels)}',
          ClinicalStatusTone.danger
        )
      else if (entry.reasons.contains(WorklistReason.dueThisWeek))
        (
          plan.giveToday.isNotEmpty
              ? 'Due today: ${_list(entry.doseLabels)}'
              : 'Due ${_day(plan.nextVisitDate!)}: ${_list(entry.doseLabels)}',
          ClinicalStatusTone.info
        ),
      if (entry.missedVisit != null)
        (
          'Missed visit ${dateTimeFormat('d MMM', entry.missedVisit!)}',
          ClinicalStatusTone.warning
        ),
      if (entry.growthNote != null)
        (entry.growthNote!, ClinicalStatusTone.warning),
      if (entry.bookedVisit != null)
        (
          'Visit booked ${_day(entry.bookedVisit!)}',
          ClinicalStatusTone.success
        ),
    ];
    return InkWell(
      key: ValueKey('worklist-row-${entry.child.id}'),
      onTap: onOpen,
      hoverColor: NavigationTokens.hover,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DawaAvatarCircle(name: entry.child.name, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  '${entry.child.name} · ${ChildAge.label(entry.child.dateOfBirth, today)}',
                  style: DashboardStyles.body
                      .copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                'Mother: ${entry.motherName}${entry.motherPhone == null ? ' · no phone recorded' : ' · ${entry.motherPhone}'}',
                style: DashboardStyles.secondary,
              ),
              for (final (text, tone) in lines) ...[
                const SizedBox(height: 4),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 8),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          color: _dot(tone), shape: BoxShape.circle),
                    ),
                  ),
                  Expanded(
                      child: Text(text,
                          style: DashboardStyles.body.copyWith(
                              fontSize: 13,
                              color: tone == ClinicalStatusTone.danger
                                  ? DawaTokens.statusDangerText
                                  : NavigationTokens.text))),
                ]),
              ],
            ]),
          ),
          const SizedBox(width: 8),
          if (onCall != null)
            IconButton.outlined(
              key: ValueKey('worklist-call-${entry.child.id}'),
              tooltip: 'Call ${entry.motherName}',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              style: IconButton.styleFrom(
                foregroundColor: DawaTokens.brandPrimary,
                backgroundColor: DawaTokens.brandPrimaryPale,
                side: const BorderSide(color: DawaTokens.brandPrimaryPale),
              ),
              onPressed: onCall,
              icon: const Icon(PhosphorIconsRegular.phone, size: 20),
            ),
        ]),
      ),
    );
  }

  String _day(DateTime d) {
    final days = d.difference(today).inDays;
    return days == 0
        ? 'today'
        : days == 1
            ? 'tomorrow'
            : '${dateTimeFormat('EEE d MMM', d)} (in $days days)';
  }

  static String _list(List<String> labels) => labels.length <= 4
      ? labels.join(', ')
      : '${labels.take(3).join(', ')} and ${labels.length - 3} more';

  static Color _dot(ClinicalStatusTone tone) => switch (tone) {
        ClinicalStatusTone.danger => DawaTokens.statusDanger,
        ClinicalStatusTone.warning => DawaTokens.statusWarning,
        ClinicalStatusTone.success => DawaTokens.statusSuccess,
        _ => DawaTokens.brandPrimaryLight,
      };
}
