import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/hiv_followup/data/hiv_followup_repository.dart';
import '/features/hiv_followup/domain/hiv_followup.dart';

/// Confidential HIV follow-up for the mother and her HIV-exposed infants.
///
/// Renders nothing at all unless the server reports the feature available to
/// this clinician (flag on + HIV-care permission). Every load and save is
/// logged on the server.
class HivFollowupCard extends StatefulWidget {
  const HivFollowupCard({
    super.key,
    required this.motherId,
    this.repository,
    this.today,
  });

  final String motherId;
  final HivFollowupRepository? repository;
  final DateTime Function()? today;

  @override
  State<HivFollowupCard> createState() => _HivFollowupCardState();
}

class _HivFollowupCardState extends State<HivFollowupCard> {
  late final HivFollowupRepository _repository =
      widget.repository ?? HivFollowupRepository();
  late final Future<bool> _available = _repository.available();
  Future<HivFollowupRecord>? _record;
  bool _open = false;

  DateTime get _today => widget.today?.call() ?? DateTime.now();

  void _reload() {
    if (!mounted) return;
    setState(() {
      _record = _repository.load(widget.motherId);
    });
  }

  Future<void> _save(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(const SnackBar(content: Text('Saved')));
      _reload();
    } on HivFollowupException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: _available,
        builder: (context, available) {
          if (available.data != true) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: DawaTokens.space4),
            child: DawaCard(
              key: const ValueKey('hiv-followup-card'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  AnimatedSize(
                    duration:
                        MediaQuery.maybeDisableAnimationsOf(context) == true
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_open) ...[
                          const SizedBox(height: DawaTokens.space3),
                          FutureBuilder<HivFollowupRecord>(
                            future: _record,
                            builder: (context, snapshot) {
                              if (snapshot.connectionState !=
                                  ConnectionState.done) {
                                return Text('Loading…',
                                    style: DawaTextStyles.secondary);
                              }
                              if (snapshot.hasError || !snapshot.hasData) {
                                return ClinicalEmptyState(
                                  surface: false,
                                  icon: Icons.cloud_off_outlined,
                                  title: 'Follow-up unavailable',
                                  message:
                                      'Check your connection and try again.',
                                  actionLabel: 'Retry',
                                  onAction: _reload,
                                );
                              }
                              return _body(snapshot.data!);
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

  /// Closed by default so the record is not on screen until asked for.
  Widget _header() => Row(
        children: [
          const Icon(Icons.lock_outline_rounded,
              size: 20, color: DawaTokens.textSecondary),
          const SizedBox(width: DawaTokens.space2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Confidential follow-up', style: DawaTextStyles.cardTitle),
                Text(
                    'HIV care. Only staff with HIV-care access. Views are logged.',
                    style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
              ],
            ),
          ),
          Semantics(
            expanded: _open,
            child: TextButton(
              key: const ValueKey('hiv-followup-toggle'),
              onPressed: () => setState(() {
                _open = !_open;
                if (_open) _record = _repository.load(widget.motherId);
              }),
              child: Text(_open ? 'Hide' : 'Show'),
            ),
          ),
        ],
      );

  Widget _body(HivFollowupRecord record) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MotherSection(
            status: record.mother,
            onEdit: () => _editMother(record.mother),
          ),
          for (final child in record.children) ...[
            const Divider(height: DawaTokens.space6, color: DawaTokens.border),
            _ChildSection(
              child: child,
              schedule: record.schedule,
              today: _today,
              onEnrol: () => _enrol(child),
              onRecord: (step) => _recordStep(child, step),
              onUpdate: () => _updateChild(child),
            ),
          ],
        ],
      );

  Future<void> _editMother(MotherHivStatus? current) async {
    final result = await showDialog<_MotherDraft>(
      context: context,
      builder: (_) => _MotherDialog(current: current, today: _today),
    );
    if (result == null) return;
    await _save(() => _repository.setMotherStatus(
          motherId: widget.motherId,
          status: result.status,
          onArt: result.onArt,
          artStartDate: result.artStartDate,
          lastViralLoadDate: result.viralLoadDate,
          lastViralLoadSuppressed: result.suppressed,
        ));
  }

  Future<void> _enrol(HivChild child) async {
    final risk = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Enrol ${child.name} as HIV-exposed'),
        children: [
          SimpleDialogOption(
            key: const ValueKey('hiv-enrol-high'),
            onPressed: () => Navigator.pop(context, 'high'),
            child: const Text(
                'High risk (mother not on ART, or not suppressed near delivery)'),
          ),
          SimpleDialogOption(
            key: const ValueKey('hiv-enrol-standard'),
            onPressed: () => Navigator.pop(context, 'standard'),
            child: const Text('Standard risk'),
          ),
        ],
      ),
    );
    if (risk == null) return;
    await _save(
        () => _repository.enrolChild(childId: child.childId, riskGroup: risk));
  }

  Future<void> _recordStep(HivChild child, HeiStep step) async {
    final draft = await showDialog<_EventDraft>(
      context: context,
      builder: (_) => _EventDialog(step: step, today: _today),
    );
    if (draft == null) return;
    await _save(() => _repository.recordEvent(
          childId: child.childId,
          kind: draft.kind,
          eventDate: draft.date,
          result: draft.result,
          resultDate: draft.result == null || draft.result == 'pending'
              ? null
              : draft.date,
          scheduleKey: step.item.key,
        ));
  }

  Future<void> _updateChild(HivChild child) async {
    final draft = await showDialog<_ChildDraft>(
      context: context,
      builder: (_) => _ChildDialog(current: child.exposure!, today: _today),
    );
    if (draft == null) return;
    await _save(() => _repository.updateChild(
          childId: child.childId,
          feeding: draft.feeding,
          breastfeedingStoppedOn: draft.stoppedOn,
          outcome: draft.outcome,
          outcomeDate: draft.outcome == null ? null : _today,
        ));
  }
}

final _dateFormat = DateFormat('d MMM yyyy');

class _MotherSection extends StatelessWidget {
  const _MotherSection({required this.status, required this.onEdit});

  final MotherHivStatus? status;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final (label, tone) = switch (s?.status) {
      'positive' => ('Living with HIV', ClinicalStatusTone.warning),
      'negative' => ('HIV-negative', ClinicalStatusTone.success),
      'unknown' => ('Status unknown', ClinicalStatusTone.neutral),
      _ => ('Not recorded', ClinicalStatusTone.neutral),
    };
    final details = <String>[
      if (s?.onArt == true)
        'On ART${s!.artStartDate == null ? '' : ' since ${_dateFormat.format(s.artStartDate!)}'}',
      if (s?.onArt == false) 'Not on ART',
      if (s?.lastViralLoadDate != null)
        'Viral load ${_dateFormat.format(s!.lastViralLoadDate!)}: '
            '${s.lastViralLoadSuppressed == true ? 'suppressed' : s.lastViralLoadSuppressed == false ? 'not suppressed' : 'result pending'}',
      if (s?.selfReported == true)
        'Added by the mother in DawaMom; confirm at the clinic',
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Mother', style: DawaTextStyles.secondary),
              const SizedBox(height: DawaTokens.space1),
              ClinicalStatusChip(label: label, tone: tone),
              for (final line in details)
                Padding(
                  padding: const EdgeInsets.only(top: DawaTokens.space1),
                  child: Text(line, style: DawaTextStyles.secondary),
                ),
            ],
          ),
        ),
        TextButton(
          key: const ValueKey('hiv-mother-edit'),
          onPressed: onEdit,
          child: Text(s == null ? 'Record' : 'Update'),
        ),
      ],
    );
  }
}

class _ChildSection extends StatelessWidget {
  const _ChildSection({
    required this.child,
    required this.schedule,
    required this.today,
    required this.onEnrol,
    required this.onRecord,
    required this.onUpdate,
  });

  final HivChild child;
  final List<HeiScheduleItem> schedule;
  final DateTime today;
  final VoidCallback onEnrol;
  final void Function(HeiStep step) onRecord;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final exposure = child.exposure;
    final title = Text(child.name, style: DawaTextStyles.cardTitle);
    if (exposure == null) {
      return Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            title,
            Text('Not enrolled as HIV-exposed',
                style: DawaTextStyles.secondary),
          ]),
        ),
        TextButton(
          key: ValueKey('hiv-enrol-${child.childId}'),
          onPressed: onEnrol,
          child: const Text('Enrol'),
        ),
      ]);
    }
    final steps = child.steps(schedule, today);
    final summary = [
      exposure.riskGroup == 'high' ? 'High risk' : 'Standard risk',
      if (exposure.feeding != null) hivFeedingLabels[exposure.feeding] ?? '',
      if (exposure.outcome != null)
        hivOutcomeLabels[exposure.outcome] ?? exposure.outcome!,
    ].where((s) => s.isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              title,
              Text(summary, style: DawaTextStyles.secondary),
            ]),
          ),
          TextButton(
            key: ValueKey('hiv-child-update-${child.childId}'),
            onPressed: onUpdate,
            child: const Text('Feeding / outcome'),
          ),
        ]),
        const SizedBox(height: DawaTokens.space2),
        for (final step in steps)
          _StepRow(
            step: step,
            onRecord: exposure.closed || step.state == HeiStepState.done
                ? null
                : () => onRecord(step),
          ),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, this.onRecord});

  final HeiStep step;
  final VoidCallback? onRecord;

  @override
  Widget build(BuildContext context) {
    final due = step.dueOn == null ? null : _dateFormat.format(step.dueOn!);
    final (label, tone) = switch (step.state) {
      HeiStepState.done => (
          step.event?.result == null
              ? 'Done'
              : 'Done · ${_resultLabel(step.event!.result!)}',
          ClinicalStatusTone.success
        ),
      HeiStepState.overdue => ('Overdue', ClinicalStatusTone.danger),
      HeiStepState.dueSoon => ('Due soon', ClinicalStatusTone.warning),
      HeiStepState.upcoming => ('Upcoming', ClinicalStatusTone.neutral),
      HeiStepState.waiting => (
          'After breastfeeding stops',
          ClinicalStatusTone.neutral
        ),
    };
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(step.item.label,
            style: DawaTextStyles.body.copyWith(fontWeight: FontWeight.w600)),
        Text(
          [
            if (step.event != null)
              _dateFormat.format(step.event!.eventDate)
            else if (due != null)
              'Due $due',
            step.item.guidance,
          ].join(' · '),
          style: DawaTextStyles.secondary.copyWith(fontSize: 12),
        ),
      ],
    );
    final status = Row(mainAxisSize: MainAxisSize.min, children: [
      ClinicalStatusChip(label: label, tone: tone),
      if (onRecord != null)
        TextButton(
          key: ValueKey('hiv-record-${step.item.key}'),
          onPressed: onRecord,
          child: const Text('Record'),
        ),
    ]);
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DawaTokens.space1),
        // On a phone the status sits under the step, so the step's name
        // and guidance keep the full width instead of breaking mid-word.
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth < 520
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    text,
                    const SizedBox(height: DawaTokens.space1),
                    status,
                  ],
                )
              : Row(children: [
                  Expanded(child: text),
                  const SizedBox(width: DawaTokens.space2),
                  status,
                ]),
        ),
      ),
    );
  }
}

/// "negative" → "Negative": results read as words, not database values.
String _resultLabel(String raw) => raw.isEmpty
    ? raw
    : raw[0].toUpperCase() + raw.substring(1).replaceAll('_', ' ');

Future<DateTime?> _pickDate(BuildContext context, DateTime today,
        {DateTime? initial}) =>
    showDatePicker(
      context: context,
      initialDate: initial ?? today,
      firstDate: DateTime(today.year - 25),
      lastDate: today,
    );

class _MotherDraft {
  const _MotherDraft(this.status, this.onArt, this.artStartDate,
      this.viralLoadDate, this.suppressed);
  final String status;
  final bool? onArt;
  final DateTime? artStartDate;
  final DateTime? viralLoadDate;
  final bool? suppressed;
}

class _MotherDialog extends StatefulWidget {
  const _MotherDialog({required this.current, required this.today});
  final MotherHivStatus? current;
  final DateTime today;

  @override
  State<_MotherDialog> createState() => _MotherDialogState();
}

class _MotherDialogState extends State<_MotherDialog> {
  late String _status = widget.current?.status ?? 'unknown';
  late bool? _onArt = widget.current?.onArt;
  late DateTime? _artStart = widget.current?.artStartDate;
  late DateTime? _vlDate = widget.current?.lastViralLoadDate;
  late bool? _suppressed = widget.current?.lastViralLoadSuppressed;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text("Mother's HIV status"),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('hiv-mother-status'),
                initialValue: _status,
                decoration: const InputDecoration(labelText: 'Status'),
                items: const [
                  DropdownMenuItem(
                      value: 'positive', child: Text('Living with HIV')),
                  DropdownMenuItem(
                      value: 'negative', child: Text('HIV-negative')),
                  DropdownMenuItem(value: 'unknown', child: Text('Unknown')),
                ],
                onChanged: (v) => setState(() => _status = v ?? _status),
              ),
              if (_status == 'positive') ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('On ART'),
                  value: _onArt ?? false,
                  onChanged: (v) => setState(() => _onArt = v),
                ),
                if (_onArt == true)
                  _DateField(
                    label: 'ART start date',
                    value: _artStart,
                    onPick: () async {
                      final d = await _pickDate(context, widget.today,
                          initial: _artStart);
                      if (d != null) setState(() => _artStart = d);
                    },
                  ),
                _DateField(
                  label: 'Last viral load date',
                  value: _vlDate,
                  onPick: () async {
                    final d = await _pickDate(context, widget.today,
                        initial: _vlDate);
                    if (d != null) setState(() => _vlDate = d);
                  },
                ),
                if (_vlDate != null)
                  DropdownButtonFormField<bool?>(
                    initialValue: _suppressed,
                    decoration:
                        const InputDecoration(labelText: 'Viral load result'),
                    items: const [
                      DropdownMenuItem(value: true, child: Text('Suppressed')),
                      DropdownMenuItem(
                          value: false, child: Text('Not suppressed')),
                      DropdownMenuItem(
                          value: null, child: Text('Result pending')),
                    ],
                    onChanged: (v) => setState(() => _suppressed = v),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('hiv-mother-save'),
            onPressed: () {
              final positive = _status == 'positive';
              Navigator.pop(
                context,
                _MotherDraft(
                  _status,
                  positive ? _onArt : null,
                  positive && _onArt == true ? _artStart : null,
                  positive ? _vlDate : null,
                  positive && _vlDate != null ? _suppressed : null,
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      );
}

class _EventDraft {
  const _EventDraft(this.kind, this.date, this.result);
  final String kind;
  final DateTime date;
  final String? result;
}

class _EventDialog extends StatefulWidget {
  const _EventDialog({required this.step, required this.today});
  final HeiStep step;
  final DateTime today;

  @override
  State<_EventDialog> createState() => _EventDialogState();
}

class _EventDialogState extends State<_EventDialog> {
  late DateTime _date = widget.today;
  String? _result = 'pending';

  bool get _isTest => widget.step.item.kind == 'test';

  String get _kind {
    final key = widget.step.item.key;
    if (key.startsWith('pcr')) return 'pcr';
    if (key.startsWith('ctx')) return 'ctx_start';
    if (key.startsWith('prophylaxis')) return 'prophylaxis_start';
    return 'rapid_test';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.step.item.label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.step.item.guidance, style: DawaTextStyles.secondary),
            const SizedBox(height: DawaTokens.space3),
            _DateField(
              label: _isTest ? 'Sample date' : 'Start date',
              value: _date,
              onPick: () async {
                final d =
                    await _pickDate(context, widget.today, initial: _date);
                if (d != null) setState(() => _date = d);
              },
            ),
            if (_isTest)
              DropdownButtonFormField<String>(
                key: const ValueKey('hiv-event-result'),
                initialValue: _result,
                decoration: const InputDecoration(labelText: 'Result'),
                items: const [
                  DropdownMenuItem(
                      value: 'pending', child: Text('Awaiting result')),
                  DropdownMenuItem(value: 'negative', child: Text('Negative')),
                  DropdownMenuItem(value: 'positive', child: Text('Positive')),
                  DropdownMenuItem(
                      value: 'indeterminate', child: Text('Indeterminate')),
                ],
                onChanged: (v) => setState(() => _result = v),
              ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('hiv-event-save'),
            onPressed: () => Navigator.pop(
                context, _EventDraft(_kind, _date, _isTest ? _result : null)),
            child: const Text('Save'),
          ),
        ],
      );
}

class _ChildDraft {
  const _ChildDraft(this.feeding, this.stoppedOn, this.outcome);
  final String? feeding;
  final DateTime? stoppedOn;
  final String? outcome;
}

class _ChildDialog extends StatefulWidget {
  const _ChildDialog({required this.current, required this.today});
  final ChildHivExposure current;
  final DateTime today;

  @override
  State<_ChildDialog> createState() => _ChildDialogState();
}

class _ChildDialogState extends State<_ChildDialog> {
  late String? _feeding = widget.current.feeding;
  late DateTime? _stopped = widget.current.breastfeedingStoppedOn;
  late String? _outcome = widget.current.outcome;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Feeding and outcome'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _feeding,
              decoration: const InputDecoration(labelText: 'Feeding'),
              items: [
                for (final e in hivFeedingLabels.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _feeding = v),
            ),
            if (_feeding == 'stopped')
              _DateField(
                label: 'Breastfeeding stopped on',
                value: _stopped,
                onPick: () async {
                  final d =
                      await _pickDate(context, widget.today, initial: _stopped);
                  if (d != null) setState(() => _stopped = d);
                },
              ),
            DropdownButtonFormField<String?>(
              initialValue: _outcome,
              decoration: const InputDecoration(labelText: 'Final outcome'),
              items: [
                const DropdownMenuItem(
                    value: null, child: Text('Still in follow-up')),
                for (final e in hivOutcomeLabels.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _outcome = v),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(
                context,
                _ChildDraft(_feeding, _feeding == 'stopped' ? _stopped : null,
                    _outcome)),
            child: const Text('Save'),
          ),
        ],
      );
}

class _DateField extends StatelessWidget {
  const _DateField(
      {required this.label, required this.value, required this.onPick});
  final String label;
  final DateTime? value;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(value == null ? 'Not set' : _dateFormat.format(value!)),
        trailing: const Icon(Icons.calendar_today_outlined, size: 18),
        onTap: onPick,
      );
}
