import '/components/clinical_care_ui.dart';
import 'package:flutter/material.dart';

import '/components/dawa_design_system.dart';
import '/features/referrals/data/referral_repository.dart';

/// Opens the "Refer to another clinic" sheet. Returns the receiving clinic's
/// name when the referral was sent.
Future<String?> showReferChildSheet(
  BuildContext context, {
  required String childId,
  required String childName,
  ReferralRepository? repository,
}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // On a wide screen the sheet stays a readable width, centred.
      constraints: const BoxConstraints(maxWidth: 640),
      backgroundColor: DawaTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(DawaTokens.radiusXl)),
      ),
      builder: (_) => ReferChildSheet(
        childId: childId,
        childName: childName,
        repository: repository ?? ReferralRepository(),
      ),
    );

class ReferChildSheet extends StatefulWidget {
  const ReferChildSheet(
      {super.key,
      required this.childId,
      required this.childName,
      required this.repository});

  final String childId;
  final String childName;
  final ReferralRepository repository;

  @override
  State<ReferChildSheet> createState() => _ReferChildSheetState();
}

class _ReferChildSheetState extends State<ReferChildSheet> {
  final _reason = TextEditingController();
  late Future<(String?, List<ReferralClinic>)> _clinics = _loadClinics();
  String? _clinicId;
  ReferralUrgency _urgency = ReferralUrgency.routine;
  bool _saving = false;
  String? _problem;

  Future<(String?, List<ReferralClinic>)> _loadClinics() async {
    final results = await Future.wait(
        [widget.repository.myClinicId(), widget.repository.clinics()]);
    return (results[0] as String?, results[1] as List<ReferralClinic>);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send(List<ReferralClinic> clinics) async {
    final reason = _reason.text.trim();
    if (_clinicId == null) {
      setState(() => _problem = 'Choose the clinic to refer to.');
      return;
    }
    if (reason.length < 5) {
      setState(() => _problem = 'Give a reason of at least 5 characters.');
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.repository.create(
        childId: widget.childId,
        toClinicId: _clinicId!,
        urgency: _urgency,
        reason: reason,
      );
      if (!mounted) return;
      Navigator.of(context)
          .pop(clinics.firstWhere((c) => c.id == _clinicId).name);
    } on ReferralException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: FutureBuilder<(String?, List<ReferralClinic>)>(
            future: _clinics,
            builder: (context, snapshot) {
              final children = <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                        color: DawaTokens.borderStrong,
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text('Refer ${widget.childName}',
                      style: DawaTextStyles.pageTitle),
                ),
                const SizedBox(height: 4),
                Text(
                  'Staff at the clinic you choose can open this child’s record and the mother’s record.',
                  style: DawaTextStyles.secondary
                      .copyWith(color: DawaTokens.textSecondary),
                ),
                const SizedBox(height: 16),
              ];
              if (snapshot.connectionState != ConnectionState.done) {
                children.add(const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                ));
              } else if (snapshot.hasError) {
                children.addAll([
                  Text('Clinics could not be loaded. Check your connection.',
                      style: DawaTextStyles.body
                          .copyWith(color: DawaTokens.statusDangerText)),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => setState(() => _clinics = _loadClinics()),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48)),
                    child: const Text('Try again'),
                  ),
                ]);
              } else {
                final (myClinic, all) = snapshot.data!;
                final others = all.where((c) => c.id != myClinic).toList();
                if (myClinic == null) {
                  children.add(Text(
                    'Your account is not linked to a clinic. Ask an admin to add you to one before referring.',
                    style: DawaTextStyles.body,
                  ));
                } else if (others.isEmpty) {
                  children.add(Text(
                      'There are no other clinics to refer to yet.',
                      style: DawaTextStyles.body));
                } else {
                  children.addAll(_form(others));
                }
              }
              children.addAll([
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: const Text('Cancel'),
                ),
              ]);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              );
            },
          ),
        ),
      );

  List<Widget> _form(List<ReferralClinic> clinics) => [
        Text('Refer to', style: DawaTextStyles.cardTitle),
        RadioGroup<String>(
          groupValue: _clinicId,
          onChanged: (value) {
            if (!_saving) setState(() => _clinicId = value);
          },
          child: Column(children: [
            for (final clinic in clinics)
              RadioListTile<String>(
                key: ValueKey('refer-clinic-${clinic.id}'),
                value: clinic.id,
                contentPadding: EdgeInsets.zero,
                title: Text(clinic.name, style: DawaTextStyles.body),
                subtitle:
                    clinic.district == null ? null : Text(clinic.district!),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Text('How urgent?', style: DawaTextStyles.cardTitle),
        const SizedBox(height: 8),
        SegmentedButton<ReferralUrgency>(
          key: const ValueKey('refer-urgency'),
          segments: [
            for (final urgency in ReferralUrgency.values)
              ButtonSegment(value: urgency, label: Text(urgency.label)),
          ],
          selected: {_urgency},
          showSelectedIcon: false,
          // The selected segment takes the urgency's own colour, matching
          // the chips on the referrals list.
          style: SegmentedButton.styleFrom(
            minimumSize: const Size(0, 48),
            selectedBackgroundColor: switch (_urgency) {
              ReferralUrgency.emergency => DawaTokens.statusDangerBg,
              ReferralUrgency.urgent => DawaTokens.statusWarningBg,
              _ => DawaTokens.brandPrimaryPale,
            },
            selectedForegroundColor: switch (_urgency) {
              ReferralUrgency.emergency => DawaTokens.statusDangerText,
              ReferralUrgency.urgent => DawaTokens.statusWarningText,
              _ => DawaTokens.brandPrimary,
            },
            side: const BorderSide(color: DawaTokens.borderStrong),
          ),
          onSelectionChanged: _saving
              ? null
              : (value) {
                  value.first == ReferralUrgency.emergency
                      ? ClinicalFeedback.warn()
                      : ClinicalFeedback.select();
                  setState(() => _urgency = value.first);
                },
        ),
        if (_urgency == ReferralUrgency.emergency) ...[
          const SizedBox(height: 8),
          Text(
            'For an emergency, also phone the clinic and arrange transport now. The referral does not alert them.',
            style: DawaTextStyles.secondary.copyWith(
              color: DawaTokens.statusWarningText,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('refer-reason'),
          controller: _reason,
          enabled: !_saving,
          minLines: 3,
          maxLines: 5,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Reason for referral',
            helperText: 'What you found and what you need the clinic to do',
            helperMaxLines: 2,
            alignLabelWithHint: true,
          ),
        ),
        if (_problem != null) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(_problem!,
                style: DawaTextStyles.secondary.copyWith(
                    color: DawaTokens.statusDangerText,
                    fontWeight: FontWeight.w600)),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('refer-send'),
          onPressed: _saving ? null : () => _send(clinics),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Send referral'),
        ),
      ];
}
