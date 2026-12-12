import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/catch_up_plan.dart';
import '/features/child_health/domain/child_vaccine_card.dart';
import '/features/child_health/domain/who_growth.dart';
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
                  child: Text(title,
                      style: DawaTextStyles.pageTitle.copyWith(fontSize: 20)),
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
                      onPressed:
                          saving ? null : () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('child-form-save'),
                      style: destructive
                          ? FilledButton.styleFrom(
                              backgroundColor: DawaTokens.statusDanger)
                          : null,
                      onPressed: saving ? null : onSave,
                      icon: saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              destructive
                                  ? Icons.block_rounded
                                  : Icons.check_rounded,
                              size: 18),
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
    this.last,
  });

  final String label;
  final DateTime? value;
  final DateTime first;

  /// Latest date allowed; today when null (records are never in the future).
  final DateTime? last;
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
          lastDate: last ?? today,
        );
        if (picked != null) onPicked(picked);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
        ),
        child: Text(value == null
            ? 'Choose a date'
            : dateTimeFormat('d MMM y', value!)),
      ),
    );
  }
}

InputDecoration _numberDecoration(String label, String unit,
        {String? helper}) =>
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
      builder: (_) =>
          _AddChildDialog(repository: repository, motherId: motherId),
    );

/// Corrects birth details the clinic recorded. Returns true when saved.
Future<bool> showCorrectBirthDialog(
  BuildContext context, {
  required ChildHealthRepository repository,
  required ChildProfile child,
}) async =>
    await showDialog<String>(
      context: context,
      builder: (_) => _AddChildDialog(
          repository: repository, motherId: child.motherId, editing: child),
    ) !=
    null;

class _AddChildDialog extends StatefulWidget {
  const _AddChildDialog(
      {required this.repository, required this.motherId, this.editing});

  final ChildHealthRepository repository;
  final String motherId;

  /// When set, the form corrects this child's details and asks for a reason.
  final ChildProfile? editing;

  @override
  State<_AddChildDialog> createState() => _AddChildDialogState();
}

class _AddChildDialogState extends State<_AddChildDialog> {
  late final _name = TextEditingController(text: widget.editing?.name);
  late final _weight = TextEditingController(
      text: widget.editing?.birthWeightKg?.toStringAsFixed(2));
  late final _length = TextEditingController(
      text: widget.editing?.birthLengthCm?.toStringAsFixed(1));
  late final _place = TextEditingController(text: widget.editing?.placeOfBirth);
  final _reason = TextEditingController();
  late ChildSex? _sex = widget.editing?.sex;
  late DateTime? _dob = widget.editing?.dateOfBirth;

  bool get _correcting => widget.editing != null;
  bool _saving = false;
  String? _confirmedUnusual;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _weight.dispose();
    _length.dispose();
    _place.dispose();
    _reason.dispose();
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
                : (_weight.text.trim().isNotEmpty &&
                        (weight == null || weight < 0.3 || weight > 7))
                    ? 'Birth weight must be between 0.3 and 7 kg.'
                    : (_length.text.trim().isNotEmpty &&
                            (length == null || length < 20 || length > 65))
                        ? 'Birth length must be between 20 and 65 cm.'
                        : _correcting && _reason.text.trim().length < 5
                            ? 'Say why the details are being corrected (at least 5 characters).'
                            : null;
    if (problem != null) return setState(() => _error = problem);
    final unusual = [
      if (weight != null && (weight < 1.0 || weight > 5.5))
        '${weight.toStringAsFixed(2)} kg',
      if (length != null && (length < 40 || length > 58))
        '${length.toStringAsFixed(1)} cm',
    ];
    if (unusual.isNotEmpty && _confirmedUnusual != unusual.join()) {
      return setState(() {
        _confirmedUnusual = unusual.join();
        _error =
            'Birth ${unusual.join(' and ')} is unusual. Check the value on the card. '
            'If it is right, tap ${_correcting ? 'Save correction' : 'Add child'} again to save it.';
      });
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = _correcting
          ? await widget.repository.correctBirthDetails(
              childId: widget.editing!.id,
              name: _name.text,
              sex: _sex!,
              dateOfBirth: _dob!,
              birthWeightKg: weight,
              birthLengthCm: length,
              placeOfBirth: _place.text.trim().isEmpty ? null : _place.text.trim(),
              reason: _reason.text,
            )
          : await widget.repository.createChild(
              motherId: widget.motherId,
              name: _name.text,
              sex: _sex!,
              dateOfBirth: _dob!,
              birthWeightKg: weight,
              birthLengthCm: length,
            );
      if (mounted) Navigator.of(context).pop(id);
    } on ChildHealthException catch (error) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return _FormDialog(
      title: _correcting ? 'Correct birth details' : 'Add child',
      subtitle: _correcting
          ? 'The change is saved with your name and the reason, and updates the mother’s DawaMom card.'
          : 'Children under five on this mother’s record.',
      error: _error,
      saving: _saving,
      saveLabel: _correcting ? 'Save correction' : 'Add child',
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
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimalOnly,
              decoration:
                  _numberDecoration('Birth weight', 'kg', helper: 'Optional'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _length,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimalOnly,
              decoration:
                  _numberDecoration('Birth length', 'cm', helper: 'Optional'),
            ),
          ),
        ]),
        if (_correcting) ...[
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('correct-birth-place'),
            controller: _place,
            decoration: const InputDecoration(
                labelText: 'Place of birth', helperText: 'Optional'),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('correct-birth-reason'),
            controller: _reason,
            maxLength: 500,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Reason for the correction',
              hintText: 'For example: date copied wrongly from the under-five card',
            ),
          ),
        ],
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
  late VaccineScheduleEntry? _dose = widget.initial ?? widget.card.next?.entry;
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
    final date =
        _date == null ? null : DateTime(_date!.year, _date!.month, _date!.day);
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
      if (mounted)
        setState(() {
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
      subtitle:
          '${widget.child.name} · facility and clinician are recorded from your account.',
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
                child: Text(
                    '${entry.doseLabel} · ${vaccineVisitLabel(entry.ageInDays)}'),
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
      builder: (_) =>
          _RecordMeasurementDialog(repository: repository, child: child),
    ) ??
    false;

class _RecordMeasurementDialog extends StatefulWidget {
  const _RecordMeasurementDialog(
      {required this.repository, required this.child});

  final ChildHealthRepository repository;
  final ChildProfile child;

  @override
  State<_RecordMeasurementDialog> createState() =>
      _RecordMeasurementDialogState();
}

class _RecordMeasurementDialogState extends State<_RecordMeasurementDialog> {
  final _weight = TextEditingController();
  final _length = TextEditingController();
  final _muac = TextEditingController();
  final _head = TextEditingController();
  late DateTime _date = DateTime.now();
  late MeasurementPosition _position = MeasurementDraft.defaultPosition(
      widget.child.dateOfBirth, DateTime.now());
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
      if (controller.text.trim().isNotEmpty &&
          _parse(controller.text) == null) {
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
    final problem = draft.validate(
        dateOfBirth: widget.child.dateOfBirth, now: DateTime.now());
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository
          .recordMeasurement(childId: widget.child.id, draft: draft);
      if (mounted) Navigator.of(context).pop(true);
    } on ChildHealthException catch (error) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) => _FormDialog(
        title: 'Record measurement',
        subtitle:
            '${widget.child.name} · enter any of weight, length/height, head circumference and MUAC.',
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
                _position = MeasurementDraft.defaultPosition(
                    widget.child.dateOfBirth, value);
              }
            }),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('record-growth-weight'),
            controller: _weight,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _decimalOnly,
            decoration:
                _numberDecoration('Weight', 'kg', helper: '0.5 to 30 kg'),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('record-growth-length'),
            controller: _length,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _decimalOnly,
            decoration: _numberDecoration('Length / height', 'cm',
                helper: '30 to 125 cm'),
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
            decoration: _numberDecoration('MUAC', 'cm',
                helper: 'Optional, 6 to 59 months'),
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
      if (mounted)
        setState(() {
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

// ---------------------------------------------------------------------------
// Record today's visit: vaccines and measurements in one step
// ---------------------------------------------------------------------------

/// What was saved at a visit, for the confirmation message.
@immutable
class VisitSaved {
  const VisitSaved({
    required this.doses,
    required this.measured,
    this.nextVisit,
    this.booked = false,
  });

  final List<String> doses;
  final bool measured;
  final DateTime? nextVisit;

  /// True when [nextVisit] was booked as an appointment, not just suggested.
  final bool booked;

  String get summary {
    final parts = [
      if (doses.isNotEmpty)
        '${doses.length == 1 ? '1 vaccine' : '${doses.length} vaccines'} recorded',
      if (measured) 'measurement recorded',
    ];
    final next = nextVisit == null
        ? ''
        : booked
            ? ' Next visit booked for ${dateTimeFormat('EEE d MMM y', nextVisit!)}.'
            : ' Next visit: ${dateTimeFormat('d MMM y', nextVisit!)}.';
    return '${parts.isEmpty ? 'Saved' : parts.join(', ')}.$next'
        .replaceFirstMapped(RegExp(r'^[a-z]'), (m) => m[0]!.toUpperCase());
  }
}

Future<VisitSaved?> showRecordVisitDialog(
  BuildContext context, {
  required ChildHealthRepository repository,
  required ChildProfile child,
  required CatchUpPlan plan,
  required WhoGrowthReference? reference,
}) =>
    showDialog<VisitSaved>(
      context: context,
      builder: (_) => _RecordVisitDialog(
        repository: repository,
        child: child,
        plan: plan,
        reference: reference,
      ),
    );

class _RecordVisitDialog extends StatefulWidget {
  const _RecordVisitDialog({
    required this.repository,
    required this.child,
    required this.plan,
    required this.reference,
  });

  final ChildHealthRepository repository;
  final ChildProfile child;
  final CatchUpPlan plan;
  final WhoGrowthReference? reference;

  @override
  State<_RecordVisitDialog> createState() => _RecordVisitDialogState();
}

class _RecordVisitDialogState extends State<_RecordVisitDialog> {
  late final Set<String> _ticked = {
    for (final d in widget.plan.giveToday) d.entry.key
  };
  final _batches = <String, TextEditingController>{};
  final _weight = TextEditingController();
  final _length = TextEditingController();
  final _muac = TextEditingController();
  final _head = TextEditingController();
  late DateTime _date = DateTime.now();
  bool _showBatches = false;
  bool _saving = false;
  String? _error;
  final _saved = <String>{};
  bool _measurementSaved = false;

  /// Booking the next visit is on by default when the schedule has one.
  late bool _book = widget.plan.nextVisitDate != null;
  late DateTime _nextDate = _defaultNextDate();
  String _nextTime = '08:00';
  bool _booked = false;

  static const _visitTimes = ['08:00', '09:00', '10:00', '11:00', '14:00'];

  DateTime _defaultNextDate() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final next = widget.plan.nextVisitDate;
    return next == null || next.isBefore(tomorrow)
        ? DateTime(now.year, now.month, now.day + 28)
        : next;
  }

  /// Doses the booked visit is for: any not given today, then the next ones.
  List<String> get _nextDoses => [
        for (final d in widget.plan.giveToday)
          if (!_ticked.contains(d.entry.key)) d.entry.doseLabel,
        for (final d in widget.plan.nextVisitDoses) d.entry.doseLabel,
      ];

  @override
  void initState() {
    super.initState();
    for (final c in [_weight, _length, _muac, _head]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [..._batches.values, _weight, _length, _muac, _head]) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _batch(String key) =>
      _batches.putIfAbsent(key, TextEditingController.new);

  MeasurementDraft? get _draft {
    final values =
        [_weight, _length, _muac, _head].map((c) => _parse(c.text)).toList();
    if (values.every((v) => v == null)) return null;
    final day = DateTime(_date.year, _date.month, _date.day);
    return MeasurementDraft(
      measuredOn: day,
      position: MeasurementDraft.defaultPosition(widget.child.dateOfBirth, day),
      weightKg: values[0],
      lengthHeightCm: values[1],
      muacCm: values[2],
      headCircumferenceCm: values[3],
    );
  }

  Future<void> _save() async {
    for (final (controller, label) in [
      (_weight, 'Weight'),
      (_length, 'Length or height'),
      (_muac, 'MUAC'),
      (_head, 'Head circumference'),
    ]) {
      if (controller.text.trim().isNotEmpty &&
          _parse(controller.text) == null) {
        return setState(() => _error = '$label must be a number.');
      }
    }
    final draft = _draft;
    final doses = [
      for (final d in widget.plan.giveToday)
        if (_ticked.contains(d.entry.key) && !_saved.contains(d.entry.key)) d,
    ];
    if (doses.isEmpty && draft == null && _saved.isEmpty && !_book) {
      return setState(() => _error =
          'Tick a vaccine, enter a measurement or book the next visit.');
    }
    final problem = draft?.validate(
        dateOfBirth: widget.child.dateOfBirth, now: DateTime.now());
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _saving = true;
      _error = null;
    });
    final day = DateTime(_date.year, _date.month, _date.day);
    try {
      // One call per dose; a dose already saved is not sent again on retry.
      for (final dose in doses) {
        final batch = _batches[dose.entry.key]?.text.trim();
        await widget.repository.recordImmunization(
          childId: widget.child.id,
          dose: dose.entry,
          dateGiven: day,
          batchNumber: batch == null || batch.isEmpty ? null : batch,
        );
        _saved.add(dose.entry.key);
      }
      if (draft != null && !_measurementSaved) {
        await widget.repository
            .recordMeasurement(childId: widget.child.id, draft: draft);
        _measurementSaved = true;
      }
      if (_book && !_booked) {
        await widget.repository.bookChildVisit(
          child: widget.child,
          date: _nextDate,
          startTime: _nextTime,
          doses: _nextDoses,
        );
        _booked = true;
      }
      if (!mounted) return;
      final given =
          widget.plan.giveToday.where((d) => _saved.contains(d.entry.key));
      Navigator.of(context).pop(VisitSaved(
        doses: [for (final d in given) d.entry.doseLabel],
        measured: _measurementSaved,
        nextVisit: _booked
            ? _nextDate
            : given.length == widget.plan.giveToday.length
                ? widget.plan.nextVisitDate
                : null,
        booked: _booked,
      ));
    } on ChildHealthException catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _saved.isEmpty
              ? error.message
              : '${error.message} Saved so far: ${[
                  for (final d in widget.plan.giveToday)
                    if (_saved.contains(d.entry.key)) d.entry.doseLabel
                ].join(', ')}. Save again to record the rest.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final today = plan.giveToday;
    return _FormDialog(
      title: 'Record today’s visit',
      subtitle:
          '${widget.child.name} · facility and clinician are recorded from your account.',
      error: _error,
      saving: _saving,
      saveLabel: 'Save visit',
      onSave: _save,
      children: [
        _DateField(
          fieldKey: const ValueKey('visit-date'),
          label: 'Visit date',
          value: _date,
          first: widget.child.dateOfBirth,
          onPicked: (value) => setState(() => _date = value),
        ),
        const SizedBox(height: 20),
        _section(
            'Vaccines',
            today.isEmpty
                ? 'No vaccine can be given today.'
                : 'Ticked: due or late and allowed today. Untick any not given.'),
        for (final dose in today)
          _VisitDoseTile(
            key: ValueKey('visit-dose-${dose.entry.key}'),
            dose: dose,
            ticked: _ticked.contains(dose.entry.key),
            saved: _saved.contains(dose.entry.key),
            enabled: !_saving && !_saved.contains(dose.entry.key),
            onChanged: (value) => setState(() => value
                ? _ticked.add(dose.entry.key)
                : _ticked.remove(dose.entry.key)),
            batch: _showBatches && _ticked.contains(dose.entry.key)
                ? _batch(dose.entry.key)
                : null,
          ),
        if (today.isNotEmpty && !_showBatches)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('visit-add-batches'),
              onPressed: () => setState(() => _showBatches = true),
              icon: const Icon(Icons.qr_code_2_outlined, size: 18),
              label: const Text('Add batch numbers'),
            ),
          ),
        if (plan.nextVisitDate != null && today.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Next possible doses: ${plan.nextVisitDoses.map((d) => d.entry.doseLabel).join(', ')} '
              'from ${dateTimeFormat('d MMM y', plan.nextVisitDate!)}.',
              style: DawaTextStyles.secondary,
            ),
          ),
        const SizedBox(height: 20),
        _section('Measurements',
            'Optional. Lying length under 2 years, standing height from 2 years.'),
        Wrap(spacing: 12, runSpacing: 12, children: [
          _numberField(_weight, 'Weight', 'kg', 'visit-weight'),
          _numberField(_length, 'Length or height', 'cm', 'visit-length'),
          _numberField(_muac, 'MUAC', 'cm', 'visit-muac'),
          _numberField(_head, 'Head', 'cm', 'visit-head'),
        ]),
        _liveAssessment(),
        const SizedBox(height: 20),
        _nextVisit(),
      ],
    );
  }

  Widget _nextVisit() {
    final now = DateTime.now();
    final doses = _nextDoses;
    return Column(
      key: const ValueKey('visit-next'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _section(
            'Next visit',
            doses.isEmpty
                ? 'Book the next check so it is on your appointments list.'
                : 'For ${doses.join(', ')}.'),
        CheckboxListTile(
          key: const ValueKey('visit-book-next'),
          value: _book,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Book the next visit'),
          subtitle: Text(_booked
              ? 'Booked.'
              : 'Shows on Appointments and on Home if it is missed.'),
          onChanged: _saving || _booked
              ? null
              : (value) => setState(() => _book = value ?? false),
        ),
        if (_book)
          Wrap(spacing: 12, runSpacing: 12, children: [
            SizedBox(
              width: 220,
              child: _DateField(
                fieldKey: const ValueKey('visit-next-date'),
                label: 'Next visit date',
                value: _nextDate,
                first: DateTime(now.year, now.month, now.day + 1),
                last: DateTime(now.year + 1, now.month, now.day),
                onPicked: _booked
                    ? (_) {}
                    : (value) => setState(() => _nextDate = value),
              ),
            ),
            SizedBox(
              width: 140,
              child: DropdownButtonFormField<String>(
                key: const ValueKey('visit-next-time'),
                value: _nextTime,
                decoration: const InputDecoration(labelText: 'Time'),
                items: [
                  for (final t in _visitTimes)
                    DropdownMenuItem(value: t, child: Text(t)),
                ],
                onChanged: _saving || _booked
                    ? null
                    : (value) => setState(() => _nextTime = value ?? _nextTime),
              ),
            ),
          ]),
      ],
    );
  }

  Widget _section(String title, String hint) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: DawaTextStyles.cardTitle),
          const SizedBox(height: 2),
          Text(hint, style: DawaTextStyles.secondary),
        ]),
      );

  Widget _numberField(TextEditingController controller, String label,
          String unit, String key) =>
      SizedBox(
        width: 134,
        child: TextField(
          key: ValueKey(key),
          controller: controller,
          enabled: !_saving && !_measurementSaved,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))
          ],
          decoration: InputDecoration(labelText: label, suffixText: unit),
        ),
      );

  Widget _liveAssessment() {
    final draft = _draft;
    final reference = widget.reference;
    if (draft == null || reference == null) return const SizedBox.shrink();
    if (draft.validate(
            dateOfBirth: widget.child.dateOfBirth, now: DateTime.now()) !=
        null) {
      return const SizedBox.shrink();
    }
    final assessment = GrowthAssessment.of(
      child: widget.child,
      measurement: GrowthMeasurement(
        id: 'draft',
        childId: widget.child.id,
        measuredOn: draft.measuredOn,
        weightKg: draft.weightKg,
        lengthHeightCm: draft.lengthHeightCm,
        position: draft.position,
        muacCm: draft.muacCm,
        headCircumferenceCm: draft.headCircumferenceCm,
      ),
      reference: reference,
    );
    final flags = assessment.flags;
    final muac = assessment.muac;
    String z(String name, double? value) => value == null
        ? ''
        : '$name ${value >= 0 ? '+' : '−'}${value.abs().toStringAsFixed(1)}';
    final scores = [
      z('WAZ', assessment.waz),
      z('HAZ', assessment.haz),
      z('WHZ', assessment.whz),
      z('HCZ', assessment.hcz),
    ].where((s) => s.isNotEmpty).join(' · ');
    final concern = flags.any((f) => f.severe) || muac == MuacZone.red;
    return Padding(
      key: const ValueKey('visit-live-assessment'),
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (scores.isNotEmpty)
                Text(scores, style: DawaTextStyles.secondary),
              for (final flag in flags)
                ClinicalStatusChip(
                  label: flag.label,
                  tone: flag.severe
                      ? ClinicalStatusTone.danger
                      : ClinicalStatusTone.warning,
                  icon: Icons.priority_high_rounded,
                ),
              if (muac == MuacZone.red)
                const ClinicalStatusChip(
                    label: 'MUAC red zone', tone: ClinicalStatusTone.danger),
              if (muac == MuacZone.yellow)
                const ClinicalStatusChip(
                    label: 'MUAC yellow zone',
                    tone: ClinicalStatusTone.warning),
              if (assessment.withinReference)
                const ClinicalStatusChip(
                  label: 'Within reference range',
                  tone: ClinicalStatusTone.success,
                  icon: Icons.check_rounded,
                ),
              if (concern)
                Text(
                    'Check the measurement again. If it is right, assess for referral.',
                    style: DawaTextStyles.secondary.copyWith(
                        color: DawaTokens.statusDangerText,
                        fontWeight: FontWeight.w600)),
            ]),
      ),
    );
  }
}

class _VisitDoseTile extends StatelessWidget {
  const _VisitDoseTile({
    super.key,
    required this.dose,
    required this.ticked,
    required this.saved,
    required this.enabled,
    required this.onChanged,
    this.batch,
  });

  final VaccineDoseView dose;
  final bool ticked;
  final bool saved;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final TextEditingController? batch;

  @override
  Widget build(BuildContext context) {
    final late = dose.status == VaccineDoseStatus.overdue;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CheckboxListTile(
        value: saved || ticked,
        onChanged: enabled ? (v) => onChanged(v ?? false) : null,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(dose.entry.doseLabel,
            style: DawaTextStyles.body.copyWith(fontWeight: FontWeight.w600)),
        subtitle: Text(
          saved
              ? 'Saved'
              : '${vaccineVisitLabel(dose.entry.ageInDays)} dose · '
                  '${late ? 'late since' : 'due'} ${dateTimeFormat('d MMM y', dose.dueDate)}',
          style: DawaTextStyles.secondary.copyWith(
              color: late && !saved ? DawaTokens.statusWarningText : null),
        ),
      ),
      if (batch != null)
        Padding(
          padding: const EdgeInsets.only(left: 48, bottom: 8),
          child: TextField(
            controller: batch,
            enabled: enabled,
            decoration: InputDecoration(
              labelText: '${dose.entry.doseLabel} batch',
              helperText: 'Optional',
              isDense: true,
            ),
          ),
        ),
    ]);
  }
}
