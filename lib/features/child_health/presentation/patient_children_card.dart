import 'package:flutter/material.dart';

import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/components/clinical_care_ui.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/catch_up_plan.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/presentation/child_health_dialogs.dart';
import '/features/child_health/presentation/child_health_widget.dart';
import '/flutter_flow/flutter_flow_util.dart';

/// Children on a patient's record. The way into each child's immunisation
/// card and growth chart (no QR lookup in Phase 1).
class PatientChildrenCard extends StatefulWidget {
  const PatientChildrenCard({
    super.key,
    required this.motherId,
    this.repository,
  });

  final String motherId;
  final ChildHealthRepository? repository;

  @override
  State<PatientChildrenCard> createState() => _PatientChildrenCardState();
}

class _PatientChildrenCardState extends State<PatientChildrenCard> {
  late final ChildHealthRepository _repository =
      widget.repository ?? ChildHealthRepository();
  late Future<List<ChildSummary>> _children = _load();

  Future<List<ChildSummary>> _load() =>
      _repository.loadForMother(widget.motherId);

  void _reload() => setState(() => _children = _load());

  Future<void> _addChild() async {
    final id = await showAddChildDialog(
      context,
      repository: _repository,
      motherId: widget.motherId,
    );
    if (id != null && mounted) _reload();
  }

  Future<void> _open(ChildSummary summary) async {
    await context.pushNamed(
      ChildHealthWidget.routeName,
      queryParameters: {'childId': summary.child.id},
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => DawaCard(
        key: const ValueKey('patient-children-card'),
        child: FutureBuilder<List<ChildSummary>>(
          future: _children,
          builder: (context, snapshot) {
            final loading = snapshot.connectionState != ConnectionState.done;
            final children = snapshot.data ?? const <ChildSummary>[];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Text('Children', style: DawaTextStyles.cardTitle),
                    TextButton.icon(
                      key: const ValueKey('patient-add-child'),
                      onPressed: _addChild,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add child'),
                    ),
                  ],
                ),
                Text('Immunisation and growth, under five',
                    style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
                const SizedBox(height: 12),
                if (loading)
                  // A quiet secondary state: the screening history owns the
                  // page's primary loading indicator.
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('Loading children…',
                        style: DawaTextStyles.secondary),
                  )
                else if (snapshot.hasError)
                  ClinicalEmptyState(
                    surface: false,
                    icon: Icons.cloud_off_outlined,
                    title: 'Children unavailable',
                    message: 'Check your connection and try again.',
                    actionLabel: 'Retry',
                    onAction: _reload,
                  )
                else if (children.isEmpty)
                  ClinicalEmptyState(
                    surface: false,
                    icon: Icons.child_care_outlined,
                    title: 'No children recorded',
                    message:
                        'Children the mother adds in DawaMom appear here. You can also add a child.',
                    actionLabel: 'Add child',
                    onAction: _addChild,
                  )
                else
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, color: DawaTokens.border),
                    _ChildRow(
                        summary: children[i], onOpen: () => _open(children[i])),
                  ],
              ],
            );
          },
        ),
      );
}

class _ChildRow extends StatelessWidget {
  const _ChildRow({required this.summary, required this.onOpen});

  final ChildSummary summary;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final child = summary.child;
    final card = summary.card;
    final today = DateTime.now();
    final plan = CatchUpPlan.of(card);
    final next = plan.giveToday.isNotEmpty
        ? 'give today: ${plan.giveToday.length == 1 ? '1 dose' : '${plan.giveToday.length} doses'}'
        : plan.nextVisitDate == null
            ? null
            : 'next ${dateTimeFormat('d MMM', plan.nextVisitDate!)}';
    return InkWell(
      key: ValueKey('patient-child-${child.id}'),
      onTap: onOpen,
      borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            DawaAvatarCircle(name: child.name, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(child.name, style: DawaTextStyles.cardTitle),
                  const SizedBox(height: 2),
                  Text(
                    '${child.sex == ChildSex.female ? 'Girl' : 'Boy'} · '
                    '${ChildAge.label(child.dateOfBirth, today)} · '
                    'born ${dateTimeFormat('d MMM y', child.dateOfBirth)}',
                    style: DawaTextStyles.secondary,
                  ),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    ClinicalStatusChip(
                      key: ValueKey('patient-child-status-${child.id}'),
                      label:
                          [plan.headline, if (next != null) next].join(' · '),
                      tone: switch (plan.standing) {
                        ImmunisationStanding.catchingUp =>
                          ClinicalStatusTone.warning,
                        ImmunisationStanding.dueToday =>
                          ClinicalStatusTone.info,
                        ImmunisationStanding.noSchedule =>
                          ClinicalStatusTone.neutral,
                        _ => ClinicalStatusTone.success,
                      },
                      icon: plan.standing == ImmunisationStanding.catchingUp
                          ? Icons.update_rounded
                          : Icons.vaccines_outlined,
                    ),
                    if (child.lowBirthWeight)
                      const ClinicalStatusChip(
                        label: 'Low birth weight',
                        tone: ClinicalStatusTone.warning,
                      ),
                    if (child.fromDawaMom)
                      const SourcePill(fromApp: true),
                  ]),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: DawaTokens.textMuted),
          ],
        ),
      ),
    );
  }
}
