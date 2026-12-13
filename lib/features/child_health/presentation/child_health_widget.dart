import '/components/clinical_care_ui.dart';
import '/features/child_health/presentation/child_health_book.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '/components/clinical_navigation_shell.dart';
import '/components/clinical_tab_bar.dart';
import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/components/missing_patient_context.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/catch_up_plan.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/child_vaccine_card.dart';
import '/features/child_health/domain/who_growth.dart';
import '/features/child_health/presentation/child_health_card_pdf.dart';
import '/features/child_health/presentation/child_health_dialogs.dart';
import '/features/child_health/presentation/growth_chart.dart';
import '/features/referrals/data/referral_repository.dart';
import '/features/referrals/presentation/refer_child_sheet.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/features/child_health/domain/growth_trend.dart';
export '/features/child_health/domain/growth_trend.dart' show GrowthTrend;

/// A child's under-five record: immunisation card and growth against the WHO
/// reference, reached from the mother's patient record.
class ChildHealthWidget extends StatefulWidget {
  const ChildHealthWidget({
    super.key,
    required this.childId,
    this.repository,
    this.reference,
    this.wrapInShell = true,
    this.referralRepository,
    this.openBook = false,
  });

  /// Opens on the Health book tab, e.g. after scanning the card's QR code.
  final bool openBook;

  final String? childId;
  final ChildHealthRepository? repository;
  final ReferralRepository? referralRepository;

  /// Injected in tests; otherwise loaded from the bundled WHO tables.
  final WhoGrowthReference? reference;

  /// Widget tests render the page body without the device-aware shell.
  final bool wrapInShell;

  static String routeName = 'ChildHealth';
  static String routePath = '/childHealth';

  @override
  State<ChildHealthWidget> createState() => _ChildHealthWidgetState();
}

class _ChildHealthWidgetState extends State<ChildHealthWidget> {
  late final ChildHealthRepository _repository =
      widget.repository ?? ChildHealthRepository();
  late Future<(ChildHealthRecord, WhoGrowthReference)> _data = _load();
  late Future<List<BirthCorrection>> _corrections =
      _repository.loadBirthCorrections(widget.childId!);
  late int _tab = widget.openBook ? 2 : 0;
  GrowthIndicator _chart = GrowthIndicator.weightForAge;
  WhoGrowthReference? _reference;

  Future<(ChildHealthRecord, WhoGrowthReference)> _load() async {
    final results = await Future.wait<dynamic>([
      _repository.loadChild(widget.childId!),
      widget.reference == null
          ? WhoGrowthReference.load()
          : Future.value(widget.reference),
    ]);
    _reference = results[1] as WhoGrowthReference;
    return (results[0] as ChildHealthRecord, results[1] as WhoGrowthReference);
  }

  Future<void> _recordVisit(ChildHealthRecord record) async {
    final saved = await showRecordVisitDialog(
      context,
      repository: _repository,
      child: record.child,
      plan: CatchUpPlan.of(record.card(DateTime.now())),
      reference: _reference,
    );
    if (saved != null && mounted) {
      _reload();
      _toast(saved.summary);
      await _offerVisitAttended(record);
    }
  }

  void _reload() => setState(() {
        _data = _load();
        _corrections = _repository.loadBirthCorrections(widget.childId!);
      });

  Future<void> _correctBirth(ChildHealthRecord record) async {
    final saved = await showCorrectBirthDialog(context,
        repository: _repository, child: record.child);
    if (saved && mounted) {
      _reload();
      _toast('Birth details corrected. The mother’s DawaMom card updates after sync.');
    }
  }

  Future<void> _recordDose(ChildHealthRecord record,
      {VaccineScheduleEntry? dose}) async {
    final saved = await showRecordDoseDialog(
      context,
      repository: _repository,
      child: record.child,
      card: record.allDosesCard(DateTime.now()),
      initial: dose,
    );
    if (saved && mounted) {
      _reload();
      _toast(
          'Dose recorded · syncing to the mother’s DawaMom card.');
      await _offerVisitAttended(record);
    }
  }

  /// If the mother booked a child-health visit for today or earlier that is
  /// still open, offer to mark it attended (syncs to DawaMom).
  Future<void> _offerVisitAttended(ChildHealthRecord record) async {
    List<OpenChildVisit> visits;
    try {
      visits = await _repository.loadOpenChildVisits(record.child.motherId);
    } catch (_) {
      return;
    }
    if (visits.isEmpty || !mounted) return;
    final visit = visits.last;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark the visit attended?'),
        content: Text(
          'The mother booked a child health visit for ${dateTimeFormat('d MMM y', visit.date)}'
          '${visit.reason == null ? '' : ' (${visit.reason})'}. Marking it attended updates her DawaMom app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const ValueKey('child-visit-attended'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Mark attended'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await _repository.markVisitAttended(visit.id);
      if (mounted) _toast('Visit marked attended.');
    } on ChildHealthException catch (error) {
      if (mounted) showClinicalProblem(context, error.message);
    }
  }

  Future<void> _printCard(ChildHealthRecord record) async {
    final today = DateTime.now();
    final child = record.child;
    try {
      final bytes = await buildChildHealthCardPdf(
        ChildHealthCardPdfData(
          childName: child.name,
          sex: child.sex,
          dateOfBirth: child.dateOfBirth,
          childHealthId: child.childHealthId,
          birthWeightKg: child.birthWeightKg,
          birthLengthCm: child.birthLengthCm,
          placeOfBirth: child.placeOfBirth,
          card: record.allDosesCard(today),
          measurements: [
            for (final m in record.activeMeasurements)
              (
                on: m.measuredOn,
                weightKg: m.weightKg,
                lengthCm: m.lengthHeightCm,
                muacCm: m.muacCm
              ),
          ],
          generatedOn: today,
          generatedFrom: 'DawaClinician',
        ),
        ChildHealthCardFonts(
          regular: await rootBundle.load('assets/fonts/Poppins-Regular.ttf'),
          bold: await rootBundle.load('assets/fonts/Poppins-SemiBold.ttf'),
        ),
      );
      await Printing.layoutPdf(
        name: 'Child health card - ${child.name}.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'The card could not be prepared. Check the printer or try again.'),
      ));
    }
  }

  Future<void> _recordMeasurement(ChildHealthRecord record) async {
    final saved = await showRecordMeasurementDialog(
      context,
      repository: _repository,
      child: record.child,
    );
    if (saved && mounted) {
      setState(() => _tab = 1);
      _reload();
      _toast('Measurement recorded.');
    }
  }

  Future<void> _void(
      ChildRecordKind kind, String id, String description) async {
    final saved = await showVoidRecordDialog(
      context,
      repository: _repository,
      kind: kind,
      recordId: id,
      description: description,
    );
    if (saved && mounted) {
      _reload();
      _toast('Entry voided. The history keeps it with your reason.');
    }
  }

  void _toast(String message) => showClinicalSaved(context, message);

  @override
  Widget build(BuildContext context) {
    if (widget.childId == null || widget.childId!.isEmpty) {
      return const MissingPatientContext();
    }
    final body = Material(
      color: Colors.transparent,
      child: FutureBuilder<(ChildHealthRecord, WhoGrowthReference)>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text('Loading child record…', style: DawaTextStyles.secondary),
              ]),
            );
          }
          if (snapshot.hasError || snapshot.data == null) {
            return ClinicalEmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Child record unavailable',
              message: 'Check your connection and try again.',
              actionLabel: 'Retry',
              onAction: _reload,
            );
          }
          final (record, reference) = snapshot.data!;
          return LayoutBuilder(builder: (context, size) {
            final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
            final padding = size.maxWidth < 600 ? 16.0 : 24.0;
            final columns = size.maxWidth - padding * 2 >= 760 && !largeText;
            final profile = _ProfileCard(
              record: record,
              reference: reference,
              corrections: _corrections,
              onCorrect: () => _correctBirth(record),
            );
            final workspace = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClinicalTabBar(
                  tabs: const [
                    ClinicalTab('Immunisation', icon: Icons.vaccines_outlined),
                    ClinicalTab('Growth', icon: Icons.monitor_weight_outlined),
                    ClinicalTab('Health book', icon: Icons.menu_book_outlined),
                  ],
                  activeIndex: _tab,
                  onSelected: (index) {
                    ClinicalFeedback.select();
                    setState(() => _tab = index);
                  },
                ),
                const SizedBox(height: 16),
                if (_tab == 2)
                  ChildHealthBook(
                    key: ValueKey('book-${record.child.id}'),
                    record: record,
                    today: DateTime.now(),
                    onRecordVisit: () => _recordVisit(record),
                    onRecordDose: (dose) => _recordDose(record, dose: dose.entry),
                    onRecordMeasurement: () => _recordMeasurement(record),
                  )
                else if (_tab == 0)
                  _ImmunisationTab(
                    record: record,
                    onRecordVisit: () => _recordVisit(record),
                    onRecordOne: () => _recordDose(record),
                    onRecord: (dose) => _recordDose(record, dose: dose),
                    onVoid: (dose) => _void(
                      ChildRecordKind.immunization,
                      dose.id,
                      '${dose.vaccineCode} dose ${dose.doseNumber} on ${dateTimeFormat('d MMM y', dose.dateGiven)}',
                    ),
                  )
                else
                  _GrowthTab(
                    record: record,
                    reference: reference,
                    chart: _chart,
                    onChart: (value) => setState(() => _chart = value),
                    onRecord: () => _recordMeasurement(record),
                    onVoid: (m) => _void(
                      ChildRecordKind.growth,
                      m.id,
                      'Measurement on ${dateTimeFormat('d MMM y', m.measuredOn)}',
                    ),
                  ),
              ],
            );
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
                      _header(record),
                      const SizedBox(height: 20),
                      if (columns)
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                  width: size.maxWidth >= 1100 ? 288 : 250,
                                  child: profile),
                              const SizedBox(width: 20),
                              Expanded(child: workspace),
                            ])
                      else ...[
                        profile,
                        const SizedBox(height: 20),
                        workspace,
                      ],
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

  Future<void> _refer(ChildHealthRecord record) async {
    final clinic = await showReferChildSheet(
      context,
      childId: record.child.id,
      childName: record.child.name,
      repository: widget.referralRepository,
    );
    if (clinic == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          'Referral sent to $clinic. Their staff can now open this record.'),
    ));
  }

  Widget _header(ChildHealthRecord record) {
    final heading =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextButton.icon(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.arrow_back_rounded, size: 16),
        label: const Text('Patient record'),
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          alignment: Alignment.centerLeft,
          minimumSize: const Size(48, 36),
        ),
      ),
      Semantics(
        header: true,
        child: Text('Child health record', style: DawaTextStyles.pageTitle),
      ),
    ]);
    final actions = Wrap(spacing: 10, runSpacing: 10, children: [
      OutlinedButton.icon(
        key: const ValueKey('child-refer'),
        onPressed: () => _refer(record),
        icon: const Icon(Icons.send_outlined, size: 18),
        label: const Text('Refer'),
      ),
      OutlinedButton.icon(
        key: const ValueKey('child-print-card'),
        onPressed: () => _printCard(record),
        icon: const Icon(Icons.print_outlined, size: 18),
        label: const Text('Print card'),
      ),
      FilledButton.icon(
        key: const ValueKey('child-record-visit'),
        onPressed: () => _recordVisit(record),
        icon: const Icon(Icons.assignment_turned_in_outlined, size: 18),
        label: const Text('Record today’s visit'),
      ),
    ]);
    return LayoutBuilder(builder: (context, size) {
      if (size.maxWidth < 860 ||
          MediaQuery.textScalerOf(context).scale(14) > 21) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 12), actions],
        );
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: heading),
        const SizedBox(width: 16),
        actions,
      ]);
    });
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.record,
    required this.reference,
    required this.corrections,
    required this.onCorrect,
  });

  final ChildHealthRecord record;
  final WhoGrowthReference reference;
  final Future<List<BirthCorrection>> corrections;
  final VoidCallback onCorrect;

  @override
  Widget build(BuildContext context) {
    final child = record.child;
    final today = DateTime.now();
    final plan = CatchUpPlan.of(record.card(today));
    final growth = GrowthTrend.of(record, reference);
    final birth = [
      if (child.birthWeightKg != null)
        '${child.birthWeightKg!.toStringAsFixed(2)} kg',
      if (child.birthLengthCm != null)
        '${child.birthLengthCm!.toStringAsFixed(1)} cm',
      if (child.placeOfBirth != null) child.placeOfBirth!,
    ];
    final (ClinicalStatusTone tone, IconData icon) = switch (plan.standing) {
      ImmunisationStanding.catchingUp => (
          ClinicalStatusTone.warning,
          Icons.update_rounded
        ),
      ImmunisationStanding.dueToday => (
          ClinicalStatusTone.info,
          Icons.today_outlined
        ),
      ImmunisationStanding.noSchedule => (
          ClinicalStatusTone.neutral,
          Icons.remove_rounded
        ),
      _ => (ClinicalStatusTone.success, Icons.check_rounded),
    };
    return DawaCard(
      key: const ValueKey('child-summary'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            DawaAvatarCircle(name: child.name, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(child.name,
                        style: DawaTextStyles.cardTitle.copyWith(fontSize: 20)),
                    Text(
                      '${child.sex == ChildSex.female ? 'Girl' : 'Boy'} · ${ChildAge.label(child.dateOfBirth, today)}',
                      style: DawaTextStyles.secondary,
                    ),
                  ]),
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ClinicalStatusChip(label: plan.headline, tone: tone, icon: icon),
            for (final flag in growth.flags)
              ClinicalStatusChip(
                label: flag.label,
                tone: flag.severe
                    ? ClinicalStatusTone.danger
                    : ClinicalStatusTone.warning,
                icon: Icons.priority_high_rounded,
              ),
            if (child.lowBirthWeight)
              const ClinicalStatusChip(
                label: 'Low birth weight',
                tone: ClinicalStatusTone.warning,
                icon: Icons.priority_high_rounded,
              ),
            if (child.fromDawaMom)
              const ClinicalStatusChip(
                  label: 'Added by mother in DawaMom',
                  tone: ClinicalStatusTone.info),
          ]),
          const Divider(height: 24, color: DawaTokens.border),
          _field(
            'Next vaccines',
            plan.giveToday.isNotEmpty
                ? 'Today · ${plan.giveToday.length == 1 ? '1 dose' : '${plan.giveToday.length} doses'}'
                : plan.nextVisitDate == null
                    ? 'None due'
                    : '${dateTimeFormat('d MMM y', plan.nextVisitDate!)} · '
                        '${plan.nextVisitDoses.map((d) => d.entry.doseLabel).join(', ')}',
            Icons.event_outlined,
          ),
          _field('Growth', growth.summary, Icons.monitor_weight_outlined,
              key: const ValueKey('child-summary-growth')),
          _field(
              'Born',
              '${dateTimeFormat('d MMM y', child.dateOfBirth)}'
                  '${birth.isEmpty ? '' : '\n${birth.join(' · ')}'}',
              Icons.cake_outlined),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: child.fromDawaMom
                ? Text(
                    'Entered by the mother. She corrects these in DawaMom: Track, Baby, Birth details.',
                    key: const ValueKey('child-birth-mother-owned'),
                    style: DawaTextStyles.secondary.copyWith(fontSize: 12),
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('child-correct-birth'),
                      style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 40)),
                      onPressed: onCorrect,
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Correct birth details'),
                    ),
                  ),
          ),
          FutureBuilder<List<BirthCorrection>>(
            future: corrections,
            builder: (context, snapshot) {
              final list = snapshot.data ?? const <BirthCorrection>[];
              if (list.isEmpty) return const SizedBox.shrink();
              return _field(
                list.length == 1 ? 'Correction' : 'Corrections (${list.length})',
                [
                  for (final c in list.take(3))
                    '${dateTimeFormat('d MMM y', c.at)}${c.byName == null ? '' : ' · ${c.byName}'}\n'
                        '${c.changes.join('; ')}\nReason: ${c.reason}',
                ].join('\n\n'),
                Icons.history_rounded,
                key: const ValueKey('child-birth-corrections'),
              );
            },
          ),
          if (child.childHealthId != null)
            _field('Child Health ID', child.childHealthId!,
                Icons.qr_code_2_outlined),
        ],
      ),
    );
  }

  Widget _field(String label, String value, IconData icon, {Key? key}) =>
      Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: DawaTokens.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label,
                  style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
              const SizedBox(height: 2),
              Text(value, style: DawaTextStyles.body),
            ]),
          ),
        ]),
      );
}

// ---------------------------------------------------------------------------
// Immunisation
// ---------------------------------------------------------------------------

class _ImmunisationTab extends StatelessWidget {
  const _ImmunisationTab({
    required this.record,
    required this.onRecordVisit,
    required this.onRecordOne,
    required this.onRecord,
    required this.onVoid,
  });

  final ChildHealthRecord record;
  final VoidCallback onRecordVisit;
  final VoidCallback onRecordOne;
  final ValueChanged<VaccineScheduleEntry> onRecord;
  final ValueChanged<ImmunizationRecord> onVoid;

  @override
  Widget build(BuildContext context) {
    final card = record.card(DateTime.now());
    final plan = CatchUpPlan.of(card);
    final voided = record.immunizations.where((d) => d.isVoided).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TodayPlanCard(
            plan: plan, onRecordVisit: onRecordVisit, onRecordOne: onRecordOne),
        const SizedBox(height: 16),
        _VisitTimeline(card: card, onRecord: onRecord, onVoid: onVoid),
        const SizedBox(height: 16),
        _SupplementCard(record: record, onRecord: onRecord, onVoid: onVoid),
        if (voided.isNotEmpty) ...[
          const SizedBox(height: 16),
          _VoidedList(
            title: 'Corrections',
            entries: [
              for (final dose in voided)
                (
                  '${dose.vaccineCode} ${dose.doseNumber} · ${dateTimeFormat('d MMM y', dose.dateGiven)}',
                  dose.voided!,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// "What do I give this child today?" answered first, in one block.
class _TodayPlanCard extends StatelessWidget {
  const _TodayPlanCard({
    required this.plan,
    required this.onRecordVisit,
    required this.onRecordOne,
  });

  final CatchUpPlan plan;
  final VoidCallback onRecordVisit;
  final VoidCallback onRecordOne;

  @override
  Widget build(BuildContext context) {
    final (ClinicalStatusTone tone, IconData icon) = switch (plan.standing) {
      ImmunisationStanding.catchingUp => (
          ClinicalStatusTone.warning,
          Icons.update_rounded
        ),
      ImmunisationStanding.dueToday => (
          ClinicalStatusTone.info,
          Icons.today_outlined
        ),
      ImmunisationStanding.complete => (
          ClinicalStatusTone.success,
          Icons.verified_outlined
        ),
      _ => (ClinicalStatusTone.success, Icons.check_rounded),
    };
    String doses(List<VaccineDoseView> list) =>
        list.map((d) => d.entry.doseLabel).join(', ');
    final next = plan.nextVisitDate;
    final title = switch (plan.standing) {
      ImmunisationStanding.catchingUp => 'Catch-up plan',
      ImmunisationStanding.dueToday => 'Due today',
      ImmunisationStanding.complete => 'Routine vaccines complete',
      ImmunisationStanding.noSchedule => 'No vaccine schedule',
      ImmunisationStanding.onTrack => 'Up to date',
    };
    return DawaCard(
      key: const ValueKey('child-due-list'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title,
                  style: DawaTextStyles.cardTitle.copyWith(fontSize: 18)),
              ClinicalStatusChip(label: plan.headline, tone: tone, icon: icon),
            ],
          ),
          const SizedBox(height: 14),
          if (plan.giveToday.isNotEmpty) ...[
            _PlanLine(
              key: const ValueKey('plan-give-today'),
              label: 'Give today',
              value: doses(plan.giveToday),
              strong: true,
            ),
            if (plan.standing == ImmunisationStanding.catchingUp)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'All of these can be given at this visit. Doses of the same vaccine are given at least 4 weeks apart.',
                  style: DawaTextStyles.secondary,
                ),
              ),
          ],
          if (next != null)
            _PlanLine(
              key: const ValueKey('plan-next-visit'),
              label: plan.giveToday.isEmpty ? 'Next visit' : 'Then',
              value:
                  '${dateTimeFormat('d MMM y', next)} · ${doses(plan.nextVisitDoses)}',
            ),
          if (plan.standing == ImmunisationStanding.complete)
            Text(
                'All routine doses are recorded. Continue growth monitoring to 5 years.',
                style: DawaTextStyles.body),
          if (plan.windowClosed.isNotEmpty)
            _PlanLine(
              key: const ValueKey('plan-window-closed'),
              label: 'Window closed',
              value:
                  '${doses(plan.windowClosed)} · too old to give now, not counted as late',
              muted: true,
            ),
          if (plan.standing != ImmunisationStanding.complete &&
              plan.standing != ImmunisationStanding.noSchedule) ...[
            const SizedBox(height: 8),
            Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (plan.giveToday.isNotEmpty)
                    FilledButton.icon(
                      key: const ValueKey('plan-record-visit'),
                      onPressed: onRecordVisit,
                      icon: const Icon(Icons.assignment_turned_in_outlined,
                          size: 18),
                      label: Text(plan.giveToday.length == 1
                          ? 'Record today’s dose'
                          : 'Record today’s ${plan.giveToday.length} doses'),
                    ),
                  TextButton(
                    key: const ValueKey('child-record-vaccine'),
                    onPressed: onRecordOne,
                    child: const Text('Record one dose'),
                  ),
                ]),
          ],
        ],
      ),
    );
  }
}

class _PlanLine extends StatelessWidget {
  const _PlanLine({
    super.key,
    required this.label,
    required this.value,
    this.strong = false,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool strong;
  final bool muted;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 112,
            child: Text(label, style: DawaTextStyles.secondary),
          ),
          Expanded(
            child: Text(
              value,
              style: DawaTextStyles.body.copyWith(
                fontWeight: strong ? FontWeight.w600 : null,
                color: muted ? DawaTokens.textSecondary : null,
              ),
            ),
          ),
        ]),
      );
}

enum _VisitState { done, late, today, upcoming }

/// The schedule as clinic contacts: finished visits fold to one line, late and
/// due visits open, future visits show their date.
class _VisitTimeline extends StatefulWidget {
  const _VisitTimeline(
      {required this.card, required this.onRecord, required this.onVoid});

  final ChildVaccineCard card;
  final ValueChanged<VaccineScheduleEntry> onRecord;
  final ValueChanged<ImmunizationRecord> onVoid;

  @override
  State<_VisitTimeline> createState() => _VisitTimelineState();
}

class _VisitTimelineState extends State<_VisitTimeline> {
  final _open = <int>{};
  bool _showAllUpcoming = false;

  static _VisitState _state(VaccineAgeGroup group) {
    final statuses = group.doses.map((d) => d.status).toSet();
    if (statuses.contains(VaccineDoseStatus.overdue)) return _VisitState.late;
    if (statuses.contains(VaccineDoseStatus.dueToday)) return _VisitState.today;
    if (statuses.contains(VaccineDoseStatus.upcoming))
      return _VisitState.upcoming;
    return _VisitState.done;
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.card.groups;
    var upcomingShown = 0;
    final rows = <Widget>[];
    for (final group in groups) {
      final state = _state(group);
      if (state == _VisitState.upcoming) {
        upcomingShown++;
        if (upcomingShown > 2 && !_showAllUpcoming) continue;
      }
      // Only visits due today open by themselves; the plan card above already
      // says what to give, so late visits stay folded to one line.
      final open =
          state == _VisitState.today || _open.contains(group.ageInDays);
      rows.add(_VisitRow(
        key: ValueKey('visit-${group.ageInDays}'),
        group: group,
        state: state,
        open: open,
        onToggle: state == _VisitState.today
            ? null
            : () => setState(() => _open.contains(group.ageInDays)
                ? _open.remove(group.ageInDays)
                : _open.add(group.ageInDays)),
        onRecord: widget.onRecord,
        onVoid: widget.onVoid,
        isLast: false,
      ));
    }
    final hidden = upcomingShown - 2;
    return DawaCard(
      key: const ValueKey('child-visit-timeline'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Immunisation visits', style: DawaTextStyles.cardTitle),
          Text('Active schedule · verify against current MoH guidance',
              style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
          const SizedBox(height: 12),
          ...rows,
          if (hidden > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('visit-show-later'),
                onPressed: () =>
                    setState(() => _showAllUpcoming = !_showAllUpcoming),
                child: Text(_showAllUpcoming
                    ? 'Show fewer'
                    : 'Show $hidden later visits'),
              ),
            ),
        ],
      ),
    );
  }
}

class _VisitRow extends StatelessWidget {
  const _VisitRow({
    super.key,
    required this.group,
    required this.state,
    required this.open,
    required this.onToggle,
    required this.onRecord,
    required this.onVoid,
    required this.isLast,
  });

  final VaccineAgeGroup group;
  final _VisitState state;
  final bool open;
  final VoidCallback? onToggle;
  final ValueChanged<VaccineScheduleEntry> onRecord;
  final ValueChanged<ImmunizationRecord> onVoid;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final (Color color, Color background, IconData icon) = switch (state) {
      _VisitState.done => (
          DawaTokens.statusSuccessText,
          DawaTokens.statusSuccessBg,
          Icons.check_rounded
        ),
      _VisitState.late => (
          DawaTokens.statusWarningText,
          DawaTokens.statusWarningBg,
          Icons.priority_high_rounded
        ),
      _VisitState.today => (
          DawaTokens.brandPrimary,
          DawaTokens.brandPrimaryPale,
          Icons.today_outlined
        ),
      _VisitState.upcoming => (
          DawaTokens.textMuted,
          DawaTokens.surfaceTertiary,
          Icons.schedule_rounded
        ),
    };
    final names = group.doses.map((d) => d.entry.doseLabel).join(', ');
    final given = group.doses
        .where((d) => d.record != null)
        .map((d) => d.record!.dateGiven)
        .toList()
      ..sort();
    String labels(VaccineDoseStatus status) => group.doses
        .where((d) => d.status == status)
        .map((d) => d.entry.doseLabel)
        .join(', ');
    final givenNames = labels(VaccineDoseStatus.given);
    final closedNames = labels(VaccineDoseStatus.windowPassed);
    final summary = switch (state) {
      // Only doses actually given are named as given; a dose whose window
      // closed is said so, never shown as given.
      _VisitState.done => [
          if (givenNames.isNotEmpty)
            '$givenNames · given ${dateTimeFormat('d MMM y', given.last)}'
          else
            names,
          if (closedNames.isNotEmpty) 'window closed: $closedNames',
        ].join(' · '),
      _VisitState.late => [
          'Late: ${labels(VaccineDoseStatus.overdue)}',
          if (givenNames.isNotEmpty) 'given: $givenNames',
          if (closedNames.isNotEmpty) 'window closed: $closedNames',
        ].join(' · '),
      _VisitState.today => 'Due today',
      _VisitState.upcoming =>
        '$names · from ${dateTimeFormat('d MMM y', group.doses.first.dueDate)}',
    };
    final header = InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration:
                  BoxDecoration(color: background, shape: BoxShape.circle),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vaccineVisitLabel(group.ageInDays),
                      style: DawaTextStyles.body.copyWith(
                        fontWeight: FontWeight.w600,
                        color: state == _VisitState.upcoming
                            ? DawaTokens.textSecondary
                            : null,
                      ),
                    ),
                    Text(
                      summary,
                      style: DawaTextStyles.secondary.copyWith(
                        color: state == _VisitState.late
                            ? DawaTokens.statusWarningText
                            : null,
                        fontWeight:
                            state == _VisitState.late ? FontWeight.w600 : null,
                      ),
                    ),
                  ]),
            ),
            if (onToggle != null)
              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  color: DawaTokens.textMuted),
          ]),
        ),
      ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      header,
      if (open)
        Padding(
          padding: const EdgeInsets.only(left: 44, bottom: 8),
          child: Column(children: [
            for (final dose in group.doses)
              _DoseRow(
                dose: dose,
                trailing: dose.record != null
                    ? IconButton(
                        tooltip: 'Mark as entered in error',
                        icon: const Icon(Icons.more_horiz_rounded),
                        onPressed: () => onVoid(dose.record!),
                      )
                    : dose.status == VaccineDoseStatus.overdue ||
                            dose.status == VaccineDoseStatus.dueToday
                        ? TextButton(
                            key: ValueKey('record-${dose.entry.key}'),
                            onPressed: () => onRecord(dose.entry),
                            child: const Text('Record'),
                          )
                        : null,
              ),
          ]),
        ),
      const Divider(height: 1, color: DawaTokens.border),
    ]);
  }
}

class _DoseRow extends StatelessWidget {
  const _DoseRow({required this.dose, this.trailing});

  final VaccineDoseView dose;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final record = dose.record;
    final (String label, ClinicalStatusTone tone, IconData icon) =
        switch (dose.status) {
      VaccineDoseStatus.given => (
          'Given',
          ClinicalStatusTone.success,
          Icons.check_rounded
        ),
      VaccineDoseStatus.overdue => (
          'Late',
          ClinicalStatusTone.warning,
          Icons.event_busy_outlined
        ),
      VaccineDoseStatus.dueToday => (
          'Due today',
          ClinicalStatusTone.info,
          Icons.today_outlined
        ),
      VaccineDoseStatus.upcoming => (
          'Upcoming',
          ClinicalStatusTone.neutral,
          Icons.schedule_rounded
        ),
      VaccineDoseStatus.missed => (
          'Missed round',
          ClinicalStatusTone.neutral,
          Icons.remove_rounded
        ),
      VaccineDoseStatus.windowPassed => (
          windowPassedLabel(dose.entry),
          ClinicalStatusTone.neutral,
          Icons.block_rounded
        ),
    };
    final detail = record == null
        ? 'Due ${dateTimeFormat('d MMM y', dose.dueDate)}'
        : [
            'Given ${dateTimeFormat('d MMM y', record.dateGiven)}',
            if (record.facilityName != null) record.facilityName!,
            if (record.batchNumber != null) 'Batch ${record.batchNumber}',
            if (record.recordedByName != null) record.recordedByName!,
          ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(dose.entry.doseLabel,
                style:
                    DawaTextStyles.body.copyWith(fontWeight: FontWeight.w600)),
            Text(detail, style: DawaTextStyles.secondary),
          ]),
        ),
        const SizedBox(width: 8),
        ClinicalStatusChip(label: label, tone: tone, icon: icon),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

class _VoidedList extends StatelessWidget {
  const _VoidedList({required this.title, required this.entries});

  final String title;
  final List<(String, VoidInfo)> entries;

  @override
  Widget build(BuildContext context) => DawaCard(
        key: const ValueKey('child-voided-entries'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: DawaTextStyles.cardTitle),
            Text(
                'Entered in error · kept for the record, hidden from the mother',
                style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
            const SizedBox(height: 8),
            for (final (what, info) in entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(what,
                          style: DawaTextStyles.body.copyWith(
                            decoration: TextDecoration.lineThrough,
                            color: DawaTokens.textMuted,
                          )),
                      Text(
                        'Voided ${dateTimeFormat('d MMM y', info.at)}'
                        '${info.byName == null ? '' : ' by ${info.byName}'} · ${info.reason}',
                        style: DawaTextStyles.secondary,
                      ),
                    ]),
              ),
          ],
        ),
      );
}

// ---------------------------------------------------------------------------
// Growth
// ---------------------------------------------------------------------------

const _chartPalette = GrowthChartPalette(
  median: DawaTokens.brandPrimary,
  reference: DawaTokens.statusWarning,
  severe: DawaTokens.statusDanger,
  band: DawaTokens.brandPrimaryPale,
  point: DawaTokens.textPrimary,
  grid: DawaTokens.border,
  label: DawaTokens.textMuted,
  surface: DawaTokens.surface,
);

class _GrowthTab extends StatelessWidget {
  const _GrowthTab({
    required this.record,
    required this.reference,
    required this.chart,
    required this.onChart,
    required this.onRecord,
    required this.onVoid,
  });

  final ChildHealthRecord record;
  final WhoGrowthReference reference;
  final GrowthIndicator chart;
  final ValueChanged<GrowthIndicator> onChart;
  final VoidCallback onRecord;
  final ValueChanged<GrowthMeasurement> onVoid;

  @override
  Widget build(BuildContext context) {
    final child = record.child;
    final active = record.activeMeasurements;
    final voided = record.measurements.where((m) => m.isVoided).toList();
    // The birth measurement is the first point, so the chart is never blank.
    final birth = child.birthWeightKg == null && child.birthLengthCm == null
        ? null
        : GrowthMeasurement(
            id: 'birth',
            childId: child.id,
            measuredOn: child.dateOfBirth,
            weightKg: child.birthWeightKg,
            lengthHeightCm: child.birthLengthCm,
            position: MeasurementPosition.lying,
          );
    final trend = GrowthTrend.of(record, reference);
    final plotted = [if (birth != null) birth, ...active];
    final assessments = {
      for (final m in plotted)
        m.id: GrowthAssessment.of(
            child: child, measurement: m, reference: reference),
    };
    final latest = active.isEmpty ? null : active.last;
    // Weight-for-length under 24 months, weight-for-height from 24 months,
    // following the latest measurement (or the child's age today).
    final shown = chart.byLength
        ? (latest == null ? null : assessments[latest.id]!.whzIndicator) ??
            (DateTime.now().difference(child.dateOfBirth).inDays <
                    GrowthThresholds.lengthToHeightAgeDays
                ? GrowthIndicator.weightForLength
                : GrowthIndicator.weightForHeight)
        : chart;
    final points = [
      for (final m in plotted) growthChartPoint(shown, m, assessments[m.id]!),
    ].whereType<(double, double)>().toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (latest != null)
          _LatestAssessment(
              measurement: latest, assessment: assessments[latest.id]!)
        else
          DawaCard(
            key: const ValueKey('child-growth-first'),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('No clinic measurement yet',
                      style: DawaTextStyles.cardTitle),
                  const SizedBox(height: 4),
                  Text(
                    birth == null
                        ? 'Weigh and measure the child at this visit to start the chart.'
                        : 'The chart starts from the birth details. Weigh and measure the child at this visit to see the growth trend.',
                    style: DawaTextStyles.body,
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      key: const ValueKey('child-growth-record-first'),
                      onPressed: onRecord,
                      icon: const Icon(Icons.straighten_rounded, size: 18),
                      label: const Text('Record measurement'),
                    ),
                  ),
                ]),
          ),
        if (trend.action != null) ...[
          const SizedBox(height: 16),
          DawaCard(
            key: const ValueKey('child-growth-trend-action'),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.trending_flat_rounded,
                  color: DawaTokens.statusWarningText),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trend.summary,
                          style: DawaTextStyles.body
                              .copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text(trend.action!, style: DawaTextStyles.secondary),
                    ]),
              ),
            ]),
          ),
        ],
        const SizedBox(height: 16),
        DawaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(growthChartTitle(shown), style: DawaTextStyles.cardTitle),
              const SizedBox(height: 2),
              Text(
                'WHO Child Growth Standards · ${child.sex == ChildSex.female ? 'girls' : 'boys'} · shaded band −2 to +2 SD',
                style: DawaTextStyles.secondary.copyWith(fontSize: 12),
              ),
              const SizedBox(height: 12),
              // Chips wrap on small phones so every chart stays visible.
              Wrap(
                key: const ValueKey('child-growth-chart-picker'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (indicator, label) in const [
                    (GrowthIndicator.weightForAge, 'Weight'),
                    (GrowthIndicator.lengthHeightForAge, 'Length'),
                    (GrowthIndicator.weightForLength, 'Weight for length'),
                    (GrowthIndicator.headCircumferenceForAge, 'Head'),
                    (GrowthIndicator.bmiForAge, 'BMI'),
                  ])
                    _ChartChip(
                      label: label,
                      selected: (chart.byLength
                              ? GrowthIndicator.weightForLength
                              : chart) ==
                          indicator,
                      onTap: () => onChart(indicator),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (points.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    switch (shown) {
                      GrowthIndicator.headCircumferenceForAge =>
                        'No head circumference recorded yet. Add it with the next measurement.',
                      GrowthIndicator.bmiForAge ||
                      GrowthIndicator.weightForLength ||
                      GrowthIndicator.weightForHeight =>
                        'Needs weight and length or height measured on the same day.',
                      _ => 'Nothing recorded for this chart yet.',
                    },
                    style: DawaTextStyles.secondary,
                  ),
                ),
              GrowthChart(
                key: ValueKey('child-growth-chart-${shown.name}'),
                reference: reference,
                sex: child.sex,
                indicator: shown,
                points: points,
                palette: _chartPalette,
                semanticLabel:
                    '${growthChartTitle(shown)} chart with ${points.length} measurements.',
              ),
              const SizedBox(height: 8),
              GrowthChartLegend(
                palette: _chartPalette,
                style: DawaTextStyles.secondary.copyWith(fontSize: 12),
              ),
            ],
          ),
        ),
        if (active.isNotEmpty) const SizedBox(height: 16),
        if (active.isNotEmpty)
          DawaCard(
            key: const ValueKey('child-growth-history'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Measurements', style: DawaTextStyles.cardTitle),
                Text('Newest first · z-scores against the WHO reference',
                    style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
                const SizedBox(height: 8),
                for (final m in active.reversed) ...[
                  _MeasurementRow(
                    measurement: m,
                    assessment: assessments[m.id]!,
                    onVoid: () => onVoid(m),
                  ),
                  const Divider(height: 1, color: DawaTokens.border),
                ],
              ],
            ),
          ),
        if (voided.isNotEmpty) ...[
          const SizedBox(height: 16),
          _VoidedList(
            title: 'Corrections',
            entries: [
              for (final m in voided)
                (
                  'Measurement · ${dateTimeFormat('d MMM y', m.measuredOn)}',
                  m.voided!
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ChartChip extends StatelessWidget {
  const _ChartChip(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onTap(),
        selectedColor: DawaTokens.brandPrimaryPale,
        backgroundColor: DawaTokens.surface,
        side: BorderSide(
          color: selected ? DawaTokens.brandPrimary : DawaTokens.borderStrong,
          width: selected ? 1.5 : 1,
        ),
        labelStyle: DawaTextStyles.body.copyWith(
          fontSize: 14,
          color: selected ? DawaTokens.brandPrimary : DawaTokens.textSecondary,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
        materialTapTargetSize: MaterialTapTargetSize.padded,
      );
}

String _z(double? z) =>
    z == null ? '—' : (z >= 0 ? '+' : '−') + z.abs().toStringAsFixed(1);

class _LatestAssessment extends StatelessWidget {
  const _LatestAssessment(
      {required this.measurement, required this.assessment});

  final GrowthMeasurement measurement;
  final GrowthAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final flags = assessment.flags;
    final muac = assessment.muac;
    return DawaCard(
      key: const ValueKey('child-growth-latest'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('Latest measurement', style: DawaTextStyles.cardTitle),
              Text(dateTimeFormat('d MMM y', measurement.measuredOn),
                  style: DawaTextStyles.secondary),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 24, runSpacing: 12, children: [
            _metric('WAZ', _z(assessment.waz), 'weight-for-age'),
            _metric('HAZ', _z(assessment.haz), 'length/height-for-age'),
            _metric(
                'WHZ',
                _z(assessment.whz),
                assessment.whzIndicator == GrowthIndicator.weightForHeight
                    ? 'weight-for-height'
                    : 'weight-for-length'),
            if (assessment.baz != null)
              _metric('BAZ', _z(assessment.baz),
                  'BMI-for-age · BMI ${assessment.bmi!.toStringAsFixed(1)}'),
            if (measurement.headCircumferenceCm != null)
              _metric('HCZ', _z(assessment.hcz),
                  'head ${measurement.headCircumferenceCm!.toStringAsFixed(1)} cm'),
            if (measurement.muacCm != null)
              _metric('MUAC', '${measurement.muacCm!.toStringAsFixed(1)} cm',
                  'mid-upper arm'),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final flag in flags)
              _FlagChip(label: flag.label, severe: flag.severe),
            if (muac == MuacZone.red)
              const _FlagChip(label: 'MUAC red zone', severe: true),
            if (muac == MuacZone.yellow)
              const _FlagChip(label: 'MUAC yellow zone', severe: false),
            if (muac == MuacZone.green)
              const ClinicalStatusChip(
                  label: 'MUAC green zone', tone: ClinicalStatusTone.success),
            if (assessment.withinReference)
              const ClinicalStatusChip(
                label: 'Within reference range',
                tone: ClinicalStatusTone.success,
                icon: Icons.check_rounded,
              ),
          ]),
          for (final note in _guidance(flags, muac)) ...[
            const SizedBox(height: 10),
            Text(note, style: DawaTextStyles.secondary),
          ],
        ],
      ),
    );
  }

  static List<String> _guidance(List<GrowthFlag> flags, MuacZone? muac) {
    bool has(Set<GrowthFlagKind> kinds) =>
        flags.any((f) => kinds.contains(f.kind));
    return [
      if (has(const {
            GrowthFlagKind.underweight,
            GrowthFlagKind.stunted,
            GrowthFlagKind.wasted
          }) ||
          muac == MuacZone.red ||
          muac == MuacZone.yellow)
        'Below −2 SD: nutritional assessment recommended. Below −3 SD or MUAC red: '
            'urgent assessment under approved IMAM guidance.',
      if (has(const {GrowthFlagKind.overweight}))
        'Above +2 SD weight-for-length/height: review feeding and the growth trend.',
      if (has(const {GrowthFlagKind.headSmall, GrowthFlagKind.headLarge}))
        'Head circumference outside ±2 SD: re-measure, then assess or refer under local guidance.',
    ];
  }

  Widget _metric(String label, String value, String hint) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style:
                  DawaTextStyles.label.copyWith(color: DawaTokens.textMuted)),
          const SizedBox(height: 4),
          Text(value, style: DawaTextStyles.statNumber.copyWith(fontSize: 22)),
          Text(hint, style: DawaTextStyles.secondary.copyWith(fontSize: 11)),
        ],
      );
}

class _MeasurementRow extends StatelessWidget {
  const _MeasurementRow({
    required this.measurement,
    required this.assessment,
    required this.onVoid,
  });

  final GrowthMeasurement measurement;
  final GrowthAssessment assessment;
  final VoidCallback onVoid;

  @override
  Widget build(BuildContext context) {
    final values = [
      if (measurement.weightKg != null)
        '${measurement.weightKg!.toStringAsFixed(2)} kg',
      if (measurement.lengthHeightCm != null)
        '${measurement.lengthHeightCm!.toStringAsFixed(1)} cm '
            '${measurement.position == MeasurementPosition.standing ? 'standing' : 'lying'}',
      if (measurement.headCircumferenceCm != null)
        'head ${measurement.headCircumferenceCm!.toStringAsFixed(1)} cm',
      if (measurement.muacCm != null)
        'MUAC ${measurement.muacCm!.toStringAsFixed(1)} cm',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(dateTimeFormat('d MMM y', measurement.measuredOn),
                style:
                    DawaTextStyles.body.copyWith(fontWeight: FontWeight.w600)),
            Text(values, style: DawaTextStyles.secondary),
            Text(
              'WAZ ${_z(assessment.waz)} · HAZ ${_z(assessment.haz)} · WHZ ${_z(assessment.whz)}'
              '${assessment.hcz == null ? '' : ' · HCZ ${_z(assessment.hcz)}'}'
              '${measurement.recordedByName == null ? '' : ' · ${measurement.recordedByName}'}',
              style: DawaTextStyles.secondary.copyWith(fontSize: 12),
            ),
          ]),
        ),
        IconButton(
          tooltip: 'Mark as entered in error',
          icon: const Icon(Icons.more_horiz_rounded),
          onPressed: onVoid,
        ),
      ]),
    );
  }
}

/// Growth flag chip: amber below −2 SD (or MUAC yellow), red below −3 SD (or
/// MUAC red). Uses the clinical status tokens.
class _FlagChip extends StatelessWidget {
  const _FlagChip({required this.label, required this.severe});

  final String label;
  final bool severe;

  @override
  Widget build(BuildContext context) {
    final foreground =
        severe ? DawaTokens.statusDangerText : DawaTokens.statusWarningText;
    final background =
        severe ? DawaTokens.statusDangerBg : DawaTokens.statusWarningBg;
    final border = severe ? DawaTokens.statusDanger : DawaTokens.statusWarning;
    return Semantics(
      label: 'Growth flag: $label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: border),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(
              severe
                  ? Icons.error_outline_rounded
                  : Icons.priority_high_rounded,
              size: 14,
              color: foreground),
          const SizedBox(width: 5),
          Text(label,
              style: DawaTextStyles.secondary.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w700,
                  fontSize: 12)),
        ]),
      ),
    );
  }
}

/// Vitamin A and deworming rounds on the immunisation tab.
class _SupplementCard extends StatelessWidget {
  const _SupplementCard(
      {required this.record, required this.onRecord, required this.onVoid});

  final ChildHealthRecord record;
  final ValueChanged<VaccineScheduleEntry> onRecord;
  final ValueChanged<ImmunizationRecord> onVoid;

  @override
  Widget build(BuildContext context) {
    final card = record.supplementCard(DateTime.now());
    if (card.isEmpty) return const SizedBox.shrink();
    final ageDays = DateTime.now().difference(record.child.dateOfBirth).inDays;
    final shown = <VaccineAgeGroup>[];
    for (final group in card.groups) {
      shown.add(group);
      if (group.ageInDays > ageDays) break;
    }
    return DawaCard(
      key: const ValueKey('child-supplement-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Vitamin A and deworming', style: DawaTextStyles.cardTitle),
          Text('Every 6 months · verify against Child Health Week guidance',
              style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
          const SizedBox(height: 8),
          for (final group in shown) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Text(vaccineVisitLabel(group.ageInDays).toUpperCase(),
                  style: DawaTextStyles.label
                      .copyWith(color: DawaTokens.textMuted)),
            ),
            for (final dose in group.doses)
              _DoseRow(
                dose: dose,
                trailing: dose.record != null
                    ? IconButton(
                        tooltip: 'Mark as entered in error',
                        icon: const Icon(Icons.more_horiz_rounded),
                        onPressed: () => onVoid(dose.record!),
                      )
                    : (dose.status == VaccineDoseStatus.overdue ||
                            dose.status == VaccineDoseStatus.dueToday)
                        ? TextButton(
                            key: ValueKey('record-${dose.entry.key}'),
                            onPressed: () => onRecord(dose.entry),
                            child: const Text('Record'),
                          )
                        : null,
              ),
          ],
        ],
      ),
    );
  }
}
