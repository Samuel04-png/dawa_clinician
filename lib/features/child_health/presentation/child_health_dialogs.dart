import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '/components/dawa_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/child_vaccine_card.dart';
import '/flutter_flow/flutter_flow_util.dart';

/// Shared frame for the child-health forms so they read like the rest of the
/// clinical workspace (dialog on wide screens, near-full width on phones).
class _FormDialog extends StatelessWidget {
  const _FormDialog({
    required this.title,
    required this.subtitle,
    required this.children,
    required this.error,
    required this.saving,
    required this.saveLabel,
    required this.onSave,
    this.destructive = false,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;
  final String? error;
  final bool saving;
  final String saveLabel;
  final VoidCallback onSave;
  final bool destructive;

  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: DawaTokens.surface,
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DawaTokens.radiusLg),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(context).height * .9,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: DawaTextStyles.pageTitle.copyWith(fontSize: 20)),
                ),
                const SizedBox(height: 4),
                Text(subtitle, style: DawaTextStyles.secondary),
                const SizedBox(height: 20),
                ...children,
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: DawaTextStyles.secondary.copyWith(
                        color: DawaTokens.statusDangerText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    OutlinedButton(
                      onPressed: saving ? null : () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('child-form-save'),
                      style: destructive
                          ? FilledButton.styleFrom(backgroundColor: DawaTokens.statusDanger)
                          : null,
                      onPressed: saving ? null : onSave,
                      icon: saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(destructive ? Icons.block_rounded : Icons.check_rounded, size: 18),
                      label: Text(saveLabel),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.value,
    required this.first,
    required this.onPicked,
    this.fieldKey,
  });

  final String label;
  final DateTime? value;
  final DateTime first;
  final ValueChanged<DateTime> onPicked;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return InkWell(
      key: fieldKey,
      borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: value ?? today,
          firstDate: first,
          lastDate: today,
        );
        if (picked != null) onPicked(picked);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
        ),
        child: Text(value == null ? 'Choose a date' : dateTimeFormat('d MMM y', value!)),
      ),
    );
  }
}

InputDecoration _numberDecoration(String label, String unit, {String? helper}) =>
    InputDecoration(labelText: label, suffixText: unit, helperText: helper);

/// Brand-blue segmented buttons, matching the clinical tab bar selection.
final childSegmentStyle = SegmentedButton.styleFrom(
  selectedBackgroundColor: DawaTokens.brandPrimaryPale,
  selectedForegroundColor: DawaTokens.brandPrimary,
  foregroundColor: DawaTokens.textSecondary,
  side: const BorderSide(color: DawaTokens.borderStrong),
);

final _decimalOnly = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];

double? _parse(String text) => text.trim().isEmpty
    ? null
    : double.tryParse(text.trim().replaceAll(',', '.'));

// ---------------------------------------------------------------------------
// Add child
// ---------------------------------------------------------------------------

Future<String?> showAddChildDialog(
  BuildContext context, {
  required ChildHealthRepository repository,
  required String motherId,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _AddChildDialog(repository: repository, motherId: motherId),
    );

class _AddChildDialog extends StatefulWidget {
  const _AddChildDialog({required this.repository, required this.motherId});

  final ChildHealthRepository repository;
  final String motherId;

  @override
  State<_AddChildDialog> createState() => _AddChildDialogState();
}

class _AddChildDialogState extends State<_AddChildDialog> {
  final _name = TextEditingController();
  final _weight = TextEditingController();
  final _length = TextEditingController();
  ChildSex? _sex;
  DateTime? _dob;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _weight.dispose();
    _length.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final weight = _parse(_weight.text);
    final length = _parse(_length.text);
    final problem = _name.text.trim().isEmpty
        ? 'Enter the child’s name.'
        : _sex == null
            ? 'Choose the child’s sex.'
            : _dob == null
                ? 'Enter the date of birth.'
                : (_weight.text.trim().isNotEmpty && (weight == null || weight < 0.3 || weight > 7))
                    ? 'Birth weight must be between 0.3 and 7 kg.'
                    : (_length.text.trim().isNotEmpty && (length == null || length < 20 || length > 65))
                        ? 'Birth length must be between 20 and 65 cm.'
                        : null;
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = await widget.repository.createChild(
        motherId: widget.motherId,
        name: _name.text,
        sex: _sex!,
        dateOfBirth: _dob!,
        birthWeightKg: weight,
        birthLengthCm: length,
      );
      if (mounted) Navigator.of(context).pop(id);
    } on ChildHealthException catch (error) {
      if (mounted) setState(() {
        _saving = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return _FormDialog(
      title: 'Add child',
      subtitle: 'Children under five on this mother’s record.',
      error: _error,
      saving: _saving,
      saveLabel: 'Add child',
      onSave: _save,
      children: [
        TextField(
          key: const ValueKey('add-child-name'),
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name'),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 14),
        SegmentedButton<ChildSex>(
          style: childSegmentStyle,
          emptySelectionAllowed: true,
          segments: const [
            ButtonSegment(value: ChildSex.female, label: Text('Girl')),
            ButtonSegment(value: ChildSex.male, label: Text('Boy')),
          ],
          selected: {if (_sex != null) _sex!},
          onSelectionChanged: (value) =>
              setState(() => _sex = value.isEmpty ? null : value.first),
        ),
        const SizedBox(height: 14),
        _DateField(
          label: 'Date of birth',
          value: _dob,
          first: DateTime(now.year - 5, now.month, now.day + 1),
          onPicked: (value) => setState(() => _dob = value),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _weight,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimalOnly,
              decoration: _numberDecoration('Birth weight', 'kg', helper: 'Optional'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _length,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimalOnly,
              decoration: _numberDecoration('Birth length', 'cm', helper: 'Optional'),
            ),
          ),
        ]),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Record a vaccine dose
// ---------------------------------------------------------------------------

Future<bool> showRecordDoseDialog(
  BuildContext context, {
  required ChildHealthRepository repository,
  required ChildProfile child,
  required ChildVaccineCard card,
  VaccineScheduleEntry? initial,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _RecordDoseDialog(
        repository: repository,
        child: child,
        card: card,
        initial: initial,
      ),
    ) ??
    false;

class _RecordDoseDialog extends StatefulWidget {
  const _RecordDoseDialog({
    required this.repository,
    required this.child,
    required this.card,
    this.initial,
  });

  final ChildHealthRepository repository;
  final ChildProfile child;
  final ChildVaccineCard card;
  final VaccineScheduleEntry? initial;

  @override
  State<_RecordDoseDialog> createState() => _RecordDoseDialogState();
}

class _RecordDoseDialogState extends State<_RecordDoseDialog> {
  late VaccineScheduleEntry? _dose =
      widget.initial ?? widget.card.next?.entry;
  final _batch = TextEditingController();
  DateTime? _date = DateTime.now();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _batch.dispose();
    super.dispose();
  }

  List<VaccineScheduleEntry> get _available => [
        for (final dose in widget.card.doses)
          if (dose.status != VaccineDoseStatus.given) dose.entry,
      ];

  Future<void> _save() async {
    final dose = _dose;
    final date = _date == null ? null : DateTime(_date!.year, _date!.month, _date!.day);
    final now = DateTime.now();
    final problem = dose == null
        ? 'Choose the vaccine and dose.'
        : date == null
            ? 'Enter the date given.'
            : date.isAfter(DateTime(now.year, now.month, now.day))
                ? 'The date given cannot be in the future.'
                : date.isBefore(widget.child.dateOfBirth)
                    ? 'The date given cannot be before the date of birth.'
                    : null;
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.recordImmunization(
        childId: widget.child.id,
        dose: dose!,
        dateGiven: date!,
        batchNumber: _batch.text.trim().isEmpty ? null : _batch.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ChildHealthException catch (error) {
      if (mounted) setState(() {
        _saving = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = _available;
    final selected = available.contains(_dose) ? _dose : null;
    return _FormDialog(
      title: 'Record vaccine',
      subtitle: '${widget.child.name} · facility and clinician are recorded from your account.',
      error: _error,
      saving: _saving,
      saveLabel: 'Record dose',
      onSave: _save,
      children: [
        DropdownButtonFormField<VaccineScheduleEntry>(
          key: const ValueKey('record-dose-vaccine'),
          initialValue: selected,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Vaccine and dose',
            prefixIcon: Icon(Icons.vaccines_outlined),
          ),
          items: [
            for (final entry in available)
              DropdownMenuItem(
                value: entry,
                child: Text('${entry.doseLabel} · ${vaccineVisitLabel(entry.ageInDays)}'),
              ),
          ],
          onChanged: (value) => setState(() => _dose = value),
        ),
        const SizedBox(height: 14),
        _DateField(
          fieldKey: const ValueKey('record-dose-date'),
          label: 'Date given',
          value: _date,
          first: widget.child.dateOfBirth,
          onPicked: (value) => setState(() => _date = value),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _batch,
          decoration: const InputDecoration(
            labelText: 'Batch number',
            helperText: 'Optional',
            prefixIcon: Icon(Icons.qr_code_2_outlined),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Record a growth measurement
// ---------------------------------------------------------------------------

Future<bool> showRecordMeasurementDialog(
  BuildContext context, {
  required ChildHealthRepository repository,
  required ChildProfile child,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _RecordMeasurementDialog(repository: repository, child: child),
    ) ??
    false;

class _RecordMeasurementDialog extends StatefulWidget {
  const _RecordMeasurementDialog({required this.repository, required this.child});

  final ChildHealthRepository repository;
  final ChildProfile child;

  @override
  State<_RecordMeasurementDialog> createState() => _RecordMeasurementDialogState();
}

class _RecordMeasurementDialogState extends State<_RecordMeasurementDialog> {
  final _weight = TextEditingController();
  final _length = TextEditingController();
  final _muac = TextEditingController();
  final _head = TextEditingController();
  late DateTime _date = DateTime.now();
  late MeasurementPosition _position =
      MeasurementDraft.defaultPosition(widget.child.dateOfBirth, DateTime.now());
  bool _positionTouched = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _weight.dispose();
    _length.dispose();
    _muac.dispose();
    _head.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    for (final (controller, label) in [
      (_weight, 'Weight'),
      (_length, 'Length or height'),
      (_muac, 'MUAC'),
      (_head, 'Head circumference'),
    ]) {
      if (controller.text.trim().isNotEmpty && _parse(controller.text) == null) {
        return setState(() => _error = '$label must be a number.');
      }
    }
    final draft = MeasurementDraft(
      measuredOn: DateTime(_date.year, _date.month, _date.day),
      position: _position,
      weightKg: _parse(_weight.text),
      lengthHeightCm: _parse(_length.text),
      muacCm: _parse(_muac.text),
      headCircumferenceCm: _parse(_head.text),
    );
    final problem = draft.validate(dateOfBirth: widget.child.dateOfBirth, now: DateTime.now());
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.recordMeasurement(childId: widget.child.id, draft: draft);
      if (mounted) Navigator.of(context).pop(true);
    } on ChildHealthException catch (error) {
      if (mounted) setState(() {
        _saving = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _FormDialog(
        title: 'Record measurement',
        subtitle: '${widget.child.name} · enter any of weight, length/height, head circumference and MUAC.',
        error: _error,
        saving: _saving,
        saveLabel: 'Record measurement',
        onSave: _save,
        children: [
          _DateField(
            label: 'Date measured',
            value: _date,
            first: widget.child.dateOfBirth,
            onPicked: (value) => setState(() {
              _date = value;
              if (!_positionTouched) {
                _position = MeasurementDraft.defaultPosition(widget.child.dateOfBirth, value);
              }
            }),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('record-growth-weight'),
            controller: _weight,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _decimalOnly,
            decoration: _numberDecoration('Weight', 'kg', helper: '0.5 to 30 kg'),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('record-growth-length'),
            controller: _length,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _decimalOnly,
            decoration: _numberDecoration('Length / height', 'cm', helper: '30 to 125 cm'),
          ),
          const SizedBox(height: 10),
          SegmentedButton<MeasurementPosition>(
            style: childSegmentStyle,
            segments: const [
              ButtonSegment(
                value: MeasurementPosition.lying,
                label: Text('Lying (length)'),
              ),
              ButtonSegment(
                value: MeasurementPosition.standing,
                label: Text('Standing (height)'),
              ),
            ],
            selected: {_position},
            onSelectionChanged: (value) => setState(() {
              _position = value.first;
              _positionTouched = true;
            }),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('record-growth-head'),
            controller: _head,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _decimalOnly,
            decoration: _numberDecoration('Head circumference', 'cm',
                helper: 'Optional, 20 to 60 cm around the widest part'),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('record-growth-muac'),
            controller: _muac,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _decimalOnly,
            decoration: _numberDecoration('MUAC', 'cm', helper: 'Optional, 6 to 59 months'),
          ),
        ],
      );
}

// ---------------------------------------------------------------------------
// Void an entry made in error
// ---------------------------------------------------------------------------

Future<bool> showVoidRecordDialog(
  BuildContext context, {
  required ChildHealthRepository repository,
  required ChildRecordKind kind,
  required String recordId,
  required String description,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _VoidDialog(
        repository: repository,
        kind: kind,
        recordId: recordId,
        description: description,
      ),
    ) ??
    false;

class _VoidDialog extends StatefulWidget {
  const _VoidDialog({
    required this.repository,
    required this.kind,
    required this.recordId,
    required this.description,
  });

  final ChildHealthRepository repository;
  final ChildRecordKind kind;
  final String recordId;
  final String description;

  @override
  State<_VoidDialog> createState() => _VoidDialogState();
}

class _VoidDialogState extends State<_VoidDialog> {
  final _reason = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_reason.text.trim().length < 5) {
      return setState(() => _error = 'Give a reason of at least 5 characters.');
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.voidRecord(
        kind: widget.kind,
        recordId: widget.recordId,
        reason: _reason.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ChildHealthException catch (error) {
      if (mounted) setState(() {
        _saving = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _FormDialog(
        title: 'Mark as entered in error',
        subtitle:
            '${widget.description}. The entry stays in the history with your name and reason, and is removed from the mother’s app.',
        error: _error,
        saving: _saving,
        saveLabel: 'Void entry',
        destructive: true,
        onSave: _save,
        children: [
          TextField(
            key: const ValueKey('void-reason'),
            controller: _reason,
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Reason',
              hintText: 'For example: recorded for the wrong child',
            ),
          ),
        ],
      );
}
