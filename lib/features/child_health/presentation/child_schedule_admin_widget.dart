import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '/components/clinical_navigation_shell.dart';
import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/data/child_schedule_admin_repository.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/child_vaccine_card.dart';
import '/flutter_flow/flutter_flow_util.dart';

/// Admin-only screen to switch child schedule doses on or off and change when
/// they are due. Every change needs a reason and appears in the history.
class ChildScheduleAdminWidget extends StatefulWidget {
  const ChildScheduleAdminWidget(
      {super.key, this.repository, this.wrapInShell = true});

  final ChildScheduleAdminRepository? repository;
  final bool wrapInShell;

  static String routeName = 'ChildScheduleAdmin';
  static String routePath = '/childScheduleAdmin';

  @override
  State<ChildScheduleAdminWidget> createState() =>
      _ChildScheduleAdminWidgetState();
}

class _ChildScheduleAdminWidgetState extends State<ChildScheduleAdminWidget> {
  late final ChildScheduleAdminRepository _repository =
      widget.repository ?? ChildScheduleAdminRepository();

  bool _loading = true;
  bool? _admin;
  String? _error;
  List<ScheduleDose> _doses = const [];
  List<ScheduleChange> _changes = const [];
  String? _changesError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final admin = _admin ?? await _repository.isAdmin();
    if (!mounted) return;
    if (!admin) {
      setState(() {
        _admin = false;
        _loading = false;
      });
      return;
    }
    try {
      final doses = await _repository.doses();
      List<ScheduleChange> changes = const [];
      String? changesError;
      try {
        changes = await _repository.recentChanges();
      } on ChildHealthException catch (error) {
        changesError = error.message;
      }
      if (!mounted) return;
      setState(() {
        _admin = true;
        _doses = doses;
        _changes = changes;
        _changesError = changesError;
        _loading = false;
      });
    } on ChildHealthException catch (error) {
      if (!mounted) return;
      setState(() {
        _admin = true;
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _edit(ScheduleDose dose) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: DawaTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(DawaTokens.radiusXl)),
      ),
      builder: (_) => _EditDoseSheet(dose: dose, repository: _repository),
    );
    if (saved != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:
          Text('${dose.doseLabel} saved. DawaMom updates on its next sync.'),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final body = Material(
      color: Colors.transparent,
      child: RefreshIndicator(
        onRefresh: _load,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: const Text('Profile'),
                    ),
                  ),
                  Semantics(
                      header: true,
                      child: Text('Child schedule',
                          style: DawaTextStyles.pageTitle)),
                  const SizedBox(height: 4),
                  Text(
                    'Switch doses on or off and set when they are due. Changes apply at every clinic '
                    'and to mothers’ DawaMom cards and reminders. Each change is saved with your name '
                    'and reason.',
                    style: DawaTextStyles.secondary
                        .copyWith(color: DawaTokens.textSecondary),
                  ),
                  const SizedBox(height: 20),
                  ..._content(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return widget.wrapInShell ? ClinicalNavigationShell(child: body) : body;
  }

  List<Widget> _content() {
    if (_loading) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_admin == false) {
      return const [
        ClinicalInlineBanner(
          tone: ClinicalBannerTone.info,
          title: 'Admins only',
          message:
              'Only workspace admins can change the child schedule. Ask your admin if a dose '
              'needs to change.',
        ),
      ];
    }
    if (_error != null) {
      return [
        ClinicalInlineBanner(
          tone: ClinicalBannerTone.warning,
          title: 'Schedule not loaded',
          message: _error!,
          actionLabel: 'Try again',
          onAction: _load,
        ),
      ];
    }
    final groups = <ChildScheduleCategory, List<ScheduleDose>>{};
    for (final dose in _doses) {
      groups.putIfAbsent(dose.category, () => []).add(dose);
    }
    return [
      for (final category in ChildScheduleCategory.values)
        if (groups[category]?.isNotEmpty ?? false) ...[
          _SectionTitle(_categoryTitle(category),
              trailing: _countLabel(groups[category]!)),
          const SizedBox(height: 8),
          DawaCard(
            key: ValueKey('schedule-group-${category.name}'),
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (final (index, dose) in groups[category]!.indexed) ...[
                if (index > 0)
                  const Divider(height: 1, color: DawaTokens.border),
                _DoseRow(dose: dose, onTap: () => _edit(dose)),
              ],
            ]),
          ),
          const SizedBox(height: 24),
        ],
      const _SectionTitle('Recent changes'),
      const SizedBox(height: 8),
      if (_changesError != null)
        ClinicalInlineBanner(
          tone: ClinicalBannerTone.warning,
          title: 'History not loaded',
          message: _changesError!,
          actionLabel: 'Try again',
          onAction: _load,
        )
      else if (_changes.isEmpty)
        Text('No changes yet. When an admin changes a dose it is listed here.',
            style: DawaTextStyles.secondary
                .copyWith(color: DawaTokens.textSecondary))
      else
        DawaCard(
          key: const ValueKey('schedule-history'),
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final (index, change) in _changes.indexed) ...[
              if (index > 0) const Divider(height: 1, color: DawaTokens.border),
              _ChangeRow(change: change),
            ],
          ]),
        ),
    ];
  }

  static String _categoryTitle(ChildScheduleCategory category) =>
      switch (category) {
        ChildScheduleCategory.vaccine => 'Vaccines',
        ChildScheduleCategory.vitaminA => 'Vitamin A',
        ChildScheduleCategory.deworming => 'Deworming',
      };

  static String _countLabel(List<ScheduleDose> doses) {
    final on = doses.where((dose) => dose.active).length;
    return on == doses.length ? '$on on' : '$on on, ${doses.length - on} off';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title,
                style: DawaTextStyles.cardTitle.copyWith(fontSize: 16)),
          ),
        ),
        if (trailing != null)
          Text(trailing!,
              style: DawaTextStyles.secondary
                  .copyWith(color: DawaTokens.textSecondary)),
      ]);
}

String _ageText(int days) {
  final label = vaccineVisitLabel(days);
  return days == 0 ? label : '$label ($days days)';
}

String doseTimingText(ScheduleDose dose) {
  final age = dose.ageInDays;
  if (age == null) return 'No due age set';
  final due = 'Due ${age == 0 ? 'at birth' : 'at ${vaccineVisitLabel(age)}'}';
  final latest = dose.maxAgeInDays;
  return latest == null ? due : '$due · give by ${vaccineVisitLabel(latest)}';
}

class _DoseRow extends StatelessWidget {
  const _DoseRow({required this.dose, required this.onTap});

  final ScheduleDose dose;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final muted = !dose.active;
    return Semantics(
      button: true,
      label:
          '${dose.doseLabel}, ${dose.active ? 'on' : 'off'}, ${doseTimingText(dose)}. Change',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('schedule-dose-${dose.key}'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dose.doseLabel,
                        style: DawaTextStyles.cardTitle.copyWith(
                          color: muted
                              ? DawaTokens.textSecondary
                              : DawaTokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(doseTimingText(dose),
                          style: DawaTextStyles.secondary
                              .copyWith(color: DawaTokens.textSecondary)),
                      if (muted && dose.note != null) ...[
                        const SizedBox(height: 4),
                        Text(dose.note!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: DawaTextStyles.secondary
                                .copyWith(color: DawaTokens.textMuted)),
                      ],
                    ]),
              ),
              const SizedBox(width: 12),
              ClinicalStatusChip(
                label: dose.active ? 'On' : 'Off',
                tone: dose.active
                    ? ClinicalStatusTone.success
                    : ClinicalStatusTone.neutral,
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded,
                  color: DawaTokens.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Switched on, due at 9 months", "Due age 14 weeks → 9 months".
String scheduleChangeSummary(ScheduleChange change) {
  String age(int? days) => days == null ? 'not set' : vaccineVisitLabel(days);
  final parts = <String>[];
  if (change.oldActive != change.newActive) {
    parts.add(change.newActive ? 'Switched on' : 'Switched off');
  }
  if (change.oldAgeInDays != change.newAgeInDays) {
    parts.add(
        'due age ${age(change.oldAgeInDays)} → ${age(change.newAgeInDays)}');
  }
  if (change.oldMaxAgeInDays != change.newMaxAgeInDays) {
    parts.add(
        'give by ${age(change.oldMaxAgeInDays)} → ${age(change.newMaxAgeInDays)}');
  }
  if (parts.isEmpty) return 'Updated';
  final text = parts.join(', ');
  return text[0].toUpperCase() + text.substring(1);
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.change});

  final ScheduleChange change;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(change.doseLabel, style: DawaTextStyles.cardTitle),
          const SizedBox(height: 2),
          Text(scheduleChangeSummary(change),
              style: DawaTextStyles.body.copyWith(height: 1.4)),
          const SizedBox(height: 4),
          Text('Reason: ${change.reason}',
              style: DawaTextStyles.secondary
                  .copyWith(color: DawaTokens.textSecondary)),
          const SizedBox(height: 2),
          Text(
            [
              change.changedByName ?? 'Admin',
              dateTimeFormat('d MMM y, HH:mm', change.changedAt),
            ].join(' · '),
            style:
                DawaTextStyles.secondary.copyWith(color: DawaTokens.textMuted),
          ),
        ]),
      );
}

class _EditDoseSheet extends StatefulWidget {
  const _EditDoseSheet({required this.dose, required this.repository});

  final ScheduleDose dose;
  final ChildScheduleAdminRepository repository;

  @override
  State<_EditDoseSheet> createState() => _EditDoseSheetState();
}

class _EditDoseSheetState extends State<_EditDoseSheet> {
  late bool _active = widget.dose.active;
  late final _age =
      TextEditingController(text: widget.dose.ageInDays?.toString() ?? '');
  late final _latest =
      TextEditingController(text: widget.dose.maxAgeInDays?.toString() ?? '');
  final _reason = TextEditingController();
  bool _saving = false;
  String? _problem;

  @override
  void dispose() {
    _age.dispose();
    _latest.dispose();
    _reason.dispose();
    super.dispose();
  }

  int? _days(TextEditingController controller) =>
      int.tryParse(controller.text.trim());

  ScheduleEdit get _edit => ScheduleEdit(
        active: _active,
        ageInDays: _days(_age),
        maxAgeInDays: _days(_latest),
        reason: _reason.text,
      );

  String? _ageHelper(TextEditingController controller, String fallback) {
    final days = _days(controller);
    if (days == null || days < 0 || days > ScheduleEdit.maxDays)
      return fallback;
    return '= ${_ageText(days)}';
  }

  Future<void> _save() async {
    final problem = ScheduleEdit.problem(widget.dose, _edit);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.repository.update(widget.dose, _edit);
      if (mounted) Navigator.of(context).pop(true);
    } on ChildHealthException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dose = widget.dose;
    final digits = [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(4)
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: DawaTokens.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Semantics(
                header: true,
                child: Text('Change ${dose.doseLabel}',
                    style: DawaTextStyles.pageTitle)),
            const SizedBox(height: 2),
            Text(dose.vaccineName,
                style: DawaTextStyles.secondary
                    .copyWith(color: DawaTokens.textSecondary)),
            const SizedBox(height: 12),
            SwitchListTile(
              key: const ValueKey('schedule-edit-active'),
              contentPadding: EdgeInsets.zero,
              value: _active,
              onChanged:
                  _saving ? null : (value) => setState(() => _active = value),
              title: Text('Give this dose', style: DawaTextStyles.cardTitle),
              subtitle: Text(
                _active
                    ? 'Shown on child records and cards, with reminders to mothers.'
                    : 'Hidden from clinicians and mothers. No reminders are sent. Doses already '
                        'recorded stay on each child’s record.',
                style: DawaTextStyles.secondary
                    .copyWith(color: DawaTokens.textSecondary),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('schedule-edit-age'),
              controller: _age,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              inputFormatters: digits,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Due age in days',
                helperText: _ageHelper(
                    _age, '0 is at birth, 42 is 6 weeks, 274 is 9 months'),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('schedule-edit-latest'),
              controller: _latest,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              inputFormatters: digits,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Give by age in days (optional)',
                helperText: _ageHelper(_latest,
                    'After this age the dose shows as “window passed”, not overdue'),
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('schedule-edit-reason'),
              controller: _reason,
              enabled: !_saving,
              minLines: 2,
              maxLines: 4,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Reason for the change',
                helperText:
                    'Saved in the history, for example “MoH circular 14/2026”',
                helperMaxLines: 2,
                alignLabelWithHint: true,
              ),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  _problem!,
                  key: const ValueKey('schedule-edit-problem'),
                  style: DawaTextStyles.secondary.copyWith(
                    color: DawaTokens.statusDangerText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('schedule-edit-save'),
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save change'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed:
                  _saving ? null : () => Navigator.of(context).pop(false),
              style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}
