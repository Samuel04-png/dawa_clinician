import 'package:flutter/material.dart';

import '/components/clinical_navigation_shell.dart';
import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/clinic_access/data/clinic_access_repository.dart';

/// Admin screen for per-clinic access: which district each clinic is in, who
/// the district officers are, and clinician accounts that are not in a clinic
/// yet (they only see patients they registered themselves).
class ClinicAccessAdminWidget extends StatefulWidget {
  const ClinicAccessAdminWidget(
      {super.key, this.repository, this.wrapInShell = true});

  final ClinicAccessRepository? repository;
  final bool wrapInShell;

  static String routeName = 'ClinicAccessAdmin';
  static String routePath = '/clinicAccessAdmin';

  @override
  State<ClinicAccessAdminWidget> createState() =>
      _ClinicAccessAdminWidgetState();
}

class _ClinicAccessAdminWidgetState extends State<ClinicAccessAdminWidget> {
  late final ClinicAccessRepository _repository =
      widget.repository ?? ClinicAccessRepository();

  bool _loading = true;
  bool? _admin;
  String? _error;
  ClinicAccessOverview? _data;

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
      final data = await _repository.load();
      if (!mounted) return;
      setState(() {
        _admin = true;
        _data = data;
        _loading = false;
      });
    } on ClinicAccessException catch (error) {
      if (!mounted) return;
      setState(() {
        _admin = true;
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _openSheet(
      Widget Function(BuildContext) builder, String savedMessage) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: DawaTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(DawaTokens.radiusXl)),
      ),
      builder: builder,
    );
    if (saved != true || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(savedMessage)));
    await _load();
  }

  void _editClinic(ClinicEntry clinic) => _openSheet(
        (_) => _TextSheet(
          title: 'District for ${clinic.name}',
          explanation:
              'District officers for this district can read this clinic’s patients.',
          fieldLabel: 'District',
          fieldKey: const ValueKey('clinic-district-field'),
          initial: clinic.district ?? '',
          suggestions: _data?.districts ?? const [],
          allowEmpty: true,
          onSave: (value) => _repository.setClinicDistrict(clinic.id, value),
        ),
        'District saved for ${clinic.name}.',
      );

  void _addOfficer() => _openSheet(
        (_) => _OfficerSheet(
          suggestions: _data?.districts ?? const [],
          onSave: (email, district) =>
              _repository.setDistrictOfficer(email, district),
        ),
        'District officer saved.',
      );

  Future<void> _removeOfficer(DistrictOfficer officer) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove district officer?'),
        content: Text(
            '${officer.email} will no longer see patients in ${officer.district}.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await _repository.setDistrictOfficer(officer.email, null);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('${officer.email} is no longer a district officer.')),
      );
      await _load();
    } on ClinicAccessException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _assignClinic(UnassignedClinician clinician) => _openSheet(
        (_) => _ClinicPickerSheet(
          clinician: clinician,
          clinics: _data?.clinics ?? const [],
          onSave: (clinicId) =>
              _repository.setClinicianClinic(clinician.id, clinicId),
        ),
        '${clinician.displayName} added to the clinic.',
      );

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
                      child: Text('Clinics and access',
                          style: DawaTextStyles.pageTitle)),
                  const SizedBox(height: 4),
                  Text(
                    'Clinicians see a mother and her children when she is registered at their clinic, '
                    'has a visit there, was referred there, or her Child Health ID was scanned there. '
                    'Admins see everyone.',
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
            child: Center(child: CircularProgressIndicator())),
      ];
    }
    if (_admin == false) {
      return const [
        ClinicalInlineBanner(
          tone: ClinicalBannerTone.info,
          title: 'Admins only',
          message: 'Only workspace admins can change clinic access.',
        ),
      ];
    }
    if (_error != null || _data == null) {
      return [
        ClinicalInlineBanner(
          tone: ClinicalBannerTone.warning,
          title: 'Not loaded',
          message: _error ?? 'Clinic access could not be loaded.',
          actionLabel: 'Try again',
          onAction: _load,
        ),
      ];
    }
    final data = _data!;
    return [
      if (data.unassigned.isNotEmpty) ...[
        _Heading('Clinicians not in a clinic',
            trailing: '${data.unassigned.length}'),
        const SizedBox(height: 4),
        Text(
          'They only see patients they registered themselves. Add them to a clinic.',
          style: DawaTextStyles.secondary
              .copyWith(color: DawaTokens.textSecondary),
        ),
        const SizedBox(height: 8),
        _ListCard(
          key: const ValueKey('access-unassigned'),
          children: [
            for (final clinician in data.unassigned)
              _Row(
                key: ValueKey('access-unassigned-${clinician.id}'),
                title: clinician.displayName,
                subtitle: [clinician.title, clinician.phone]
                    .whereType<String>()
                    .join(' · '),
                action: 'Add to clinic',
                onTap: () => _assignClinic(clinician),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
      _Heading('Clinics', trailing: '${data.clinics.length}'),
      const SizedBox(height: 8),
      _ListCard(
        key: const ValueKey('access-clinics'),
        children: [
          for (final clinic in data.clinics)
            _Row(
              key: ValueKey('access-clinic-${clinic.id}'),
              title: clinic.name,
              subtitle: clinic.district == null
                  ? 'No district set'
                  : 'District: ${clinic.district}',
              muted: clinic.district == null,
              action: 'Set district',
              onTap: () => _editClinic(clinic),
            ),
        ],
      ),
      const SizedBox(height: 24),
      _Heading('District officers',
          trailing: data.officers.isEmpty ? null : '${data.officers.length}'),
      const SizedBox(height: 4),
      Text(
        'Read-only access to every patient linked to a clinic in their district.',
        style:
            DawaTextStyles.secondary.copyWith(color: DawaTokens.textSecondary),
      ),
      const SizedBox(height: 8),
      if (data.officers.isNotEmpty) ...[
        _ListCard(
          key: const ValueKey('access-officers'),
          children: [
            for (final officer in data.officers)
              _Row(
                title: officer.email,
                subtitle: officer.district,
                action: 'Remove',
                icon: Icons.person_remove_outlined,
                onTap: () => _removeOfficer(officer),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const ValueKey('access-add-officer'),
          onPressed: _addOfficer,
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          icon: const Icon(Icons.person_add_alt_outlined),
          label: const Text('Add district officer'),
        ),
      ),
    ];
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.trailing});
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

class _ListCard extends StatelessWidget {
  const _ListCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DawaCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0) const Divider(height: 1, color: DawaTokens.border),
            child,
          ],
        ]),
      );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.title,
    required this.subtitle,
    required this.action,
    required this.onTap,
    this.muted = false,
    this.icon = Icons.chevron_right_rounded,
  });

  final String title;
  final String subtitle;
  final String action;
  final VoidCallback onTap;
  final bool muted;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '$title. $subtitle. $action',
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: DawaTextStyles.cardTitle),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(subtitle,
                              style: DawaTextStyles.secondary.copyWith(
                                color: muted
                                    ? DawaTokens.textMuted
                                    : DawaTokens.textSecondary,
                              )),
                        ],
                      ]),
                ),
                const SizedBox(width: 12),
                Icon(icon, color: DawaTokens.textMuted),
              ]),
            ),
          ),
        ),
      );
}

/// Shared bottom-sheet frame: handle, title, explanation, content, save.
class _SheetFrame extends StatelessWidget {
  const _SheetFrame({
    required this.title,
    required this.explanation,
    required this.children,
    required this.saving,
    required this.problem,
    required this.onSave,
    this.saveLabel = 'Save',
  });

  final String title;
  final String explanation;
  final List<Widget> children;
  final bool saving;
  final String? problem;
  final VoidCallback? onSave;
  final String saveLabel;

  @override
  Widget build(BuildContext context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  child: Text(title, style: DawaTextStyles.pageTitle)),
              const SizedBox(height: 4),
              Text(explanation,
                  style: DawaTextStyles.secondary
                      .copyWith(color: DawaTokens.textSecondary)),
              const SizedBox(height: 16),
              ...children,
              if (problem != null) ...[
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(problem!,
                      style: DawaTextStyles.secondary.copyWith(
                        color: DawaTokens.statusDangerText,
                        fontWeight: FontWeight.w600,
                      )),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('access-sheet-save'),
                onPressed: saving ? null : onSave,
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(saveLabel),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed:
                    saving ? null : () => Navigator.of(context).pop(false),
                style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      );
}

Widget _suggestionChips(List<String> suggestions,
        TextEditingController controller, VoidCallback changed) =>
    suggestions.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in suggestions)
                ActionChip(
                  label: Text(s),
                  onPressed: () {
                    controller.text = s;
                    changed();
                  },
                ),
            ]),
          );

class _TextSheet extends StatefulWidget {
  const _TextSheet({
    required this.title,
    required this.explanation,
    required this.fieldLabel,
    required this.fieldKey,
    required this.initial,
    required this.suggestions,
    required this.onSave,
    this.allowEmpty = false,
  });

  final String title;
  final String explanation;
  final String fieldLabel;
  final Key fieldKey;
  final String initial;
  final List<String> suggestions;
  final bool allowEmpty;
  final Future<void> Function(String value) onSave;

  @override
  State<_TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<_TextSheet> {
  late final _controller = TextEditingController(text: widget.initial);
  bool _saving = false;
  String? _problem;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = _controller.text.trim();
    if (!widget.allowEmpty && value.isEmpty) {
      setState(() => _problem = 'Enter a ${widget.fieldLabel.toLowerCase()}.');
      return;
    }
    if (value.isNotEmpty && (value.length < 2 || value.length > 80)) {
      setState(() => _problem = 'Use 2 to 80 characters.');
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.onSave(value);
      if (mounted) Navigator.of(context).pop(true);
    } on ClinicAccessException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _SheetFrame(
        title: widget.title,
        explanation: widget.explanation,
        saving: _saving,
        problem: _problem,
        onSave: _save,
        children: [
          TextField(
            key: widget.fieldKey,
            controller: _controller,
            enabled: !_saving,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: widget.fieldLabel,
              helperText: widget.allowEmpty ? 'Leave empty to clear it' : null,
            ),
          ),
          _suggestionChips(
              widget.suggestions, _controller, () => setState(() {})),
        ],
      );
}

class _OfficerSheet extends StatefulWidget {
  const _OfficerSheet({required this.suggestions, required this.onSave});

  final List<String> suggestions;
  final Future<void> Function(String email, String district) onSave;

  @override
  State<_OfficerSheet> createState() => _OfficerSheetState();
}

class _OfficerSheetState extends State<_OfficerSheet> {
  final _email = TextEditingController();
  final _district = TextEditingController();
  bool _saving = false;
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _district.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final email = _email.text.trim();
    final district = _district.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _problem = 'Enter the email the officer signs in with.');
      return;
    }
    if (district.length < 2 || district.length > 80) {
      setState(() => _problem = 'Enter the district.');
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.onSave(email, district);
      if (mounted) Navigator.of(context).pop(true);
    } on ClinicAccessException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _SheetFrame(
        title: 'Add district officer',
        explanation:
            'They can read patients linked to any clinic in the district. They cannot '
            'change records. They need a DawaClinician account first.',
        saving: _saving,
        problem: _problem,
        onSave: _save,
        saveLabel: 'Add officer',
        children: [
          TextField(
            key: const ValueKey('officer-email'),
            controller: _email,
            enabled: !_saving,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('officer-district'),
            controller: _district,
            enabled: !_saving,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'District'),
          ),
          _suggestionChips(
              widget.suggestions, _district, () => setState(() {})),
        ],
      );
}

class _ClinicPickerSheet extends StatefulWidget {
  const _ClinicPickerSheet(
      {required this.clinician, required this.clinics, required this.onSave});

  final UnassignedClinician clinician;
  final List<ClinicEntry> clinics;
  final Future<void> Function(String clinicId) onSave;

  @override
  State<_ClinicPickerSheet> createState() => _ClinicPickerSheetState();
}

class _ClinicPickerSheetState extends State<_ClinicPickerSheet> {
  String? _clinicId;
  bool _saving = false;
  String? _problem;

  Future<void> _save() async {
    if (_clinicId == null) {
      setState(() => _problem = 'Choose a clinic.');
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.onSave(_clinicId!);
      if (mounted) Navigator.of(context).pop(true);
    } on ClinicAccessException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _SheetFrame(
        title: 'Add ${widget.clinician.displayName} to a clinic',
        explanation: 'They will see that clinic’s patients.',
        saving: _saving,
        problem: _problem,
        onSave: _save,
        saveLabel: 'Add to clinic',
        children: [
          RadioGroup<String>(
            groupValue: _clinicId,
            onChanged: (value) {
              if (!_saving) setState(() => _clinicId = value);
            },
            child: Column(children: [
              for (final clinic in widget.clinics)
                RadioListTile<String>(
                  key: ValueKey('clinic-choice-${clinic.id}'),
                  value: clinic.id,
                  contentPadding: EdgeInsets.zero,
                  title: Text(clinic.name, style: DawaTextStyles.cardTitle),
                  subtitle:
                      clinic.district == null ? null : Text(clinic.district!),
                ),
            ]),
          ),
        ],
      );
}
