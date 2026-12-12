import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;
import '/backend/supabase/supabase_config.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '/application/create_mom/create_patient_modal_widget.dart';
import '/features/referrals/presentation/referrals_widget.dart';
import '/application/home/data/home_dashboard_repository.dart';
import '/application/home/widgets/home_dashboard_content.dart';
import '/application/patient_details/patient_details_widget.dart';
import '/features/child_health/presentation/child_health_report_widget.dart';
import '/features/child_health/presentation/child_lookup_widget.dart';
import '/backend/backend.dart';
import '/components/navigation_design_system.dart';
import '/components/workspace_page_header.dart';
import '/components/workspace_shell.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/services/edge_device/edge_device_manager.dart';
import 'patient_registry_filters.dart';
import '/components/clinical_care_ui.dart';
import '/components/dawa_design_system.dart';
export 'moms_model.dart';

class MomsWidget extends StatefulWidget {
  const MomsWidget({super.key, this.repository, this.deviceManager, this.now});
  final HomeDashboardRepository? repository;
  final EdgeDeviceManager? deviceManager;
  final DateTime Function()? now;
  static String routeName = 'Moms';
  static String routePath = '/moms';
  @override
  State<MomsWidget> createState() => _MomsWidgetState();
}

class _MomsWidgetState extends State<MomsWidget> {
  late final repository = widget.repository ??
      const SupabaseHomeDashboardRepository(includeRegistryFields: true);
  final searchController = TextEditingController();
  final searchFocus = FocusNode();
  AsyncSnapshot<List<DashboardPatient>> patients =
      const AsyncSnapshot.waiting();
  PatientRegistryFilter filter = PatientRegistryFilter.all;
  int request = 0;
  StreamSubscription<AuthState>? authSubscription;
  Timer? _searchDebounce;

  /// The query the list is filtered by: the field value 250 ms after typing
  /// stops, so a long registry does not re-filter on every key.
  String _query = '';

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    setState(() {}); // Show or hide the clear button straight away.
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value);
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    searchController.clear();
    setState(() => _query = '');
  }
  DateTime get now => (widget.now?.call() ?? DateTime.now()).toLocal();

  @override
  void initState() {
    super.initState();
    FFAppState().selectedPage = 'Patients';
    final source = repository;
    if (source is SupabaseHomeDashboardRepository) {
      final client = source.client ?? supabaseClient;
      var userId = client.auth.currentUser?.id;
      authSubscription = client.auth.onAuthStateChange.listen((event) {
        final nextUserId = event.session?.user.id;
        if (!mounted || userId == nextUserId) return;
        userId = nextUserId;
        searchController.clear();
        _query = '';
        filter = PatientRegistryFilter.all;
        // Clear the previous account's data immediately. Generation tracking
        // prevents an older in-flight request from restoring it.
        unawaited(_reload());
      });
    }
    _reload();
  }

  @override
  void dispose() {
    request++;
    _searchDebounce?.cancel();
    authSubscription?.cancel();
    searchController.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final current = ++request;
    setState(() => patients = const AsyncSnapshot.waiting());
    try {
      final records = await repository.loadPatients();
      if (mounted && current == request)
        setState(() =>
            patients = AsyncSnapshot.withData(ConnectionState.done, records));
      unawaited(_fillChildrenCounts(current, records));
    } catch (error) {
      if (mounted && current == request)
        setState(() =>
            patients = AsyncSnapshot.withError(ConnectionState.done, error));
    }
  }

  Future<void> _fillChildrenCounts(
      int current, List<DashboardPatient> records) async {
    final source = repository;
    if (source is! SupabaseHomeDashboardRepository) return;
    try {
      final counts =
          await source.loadChildrenCounts([for (final p in records) p.id]);
      if (!mounted || current != request || counts.isEmpty) return;
      setState(() => patients = AsyncSnapshot.withData(ConnectionState.done, [
            for (final p in records) p.withChildrenCount(counts[p.id] ?? 0)
          ]));
    } catch (_) {
      // Counts are a convenience; the list is complete without them.
    }
  }

  Future<void> _newPatient() async {
    final result = await showDialog<CreatePatientModalResult>(
        context: context, builder: (_) => const CreatePatientModalWidget());
    if (!mounted) return;
    if (result?.existingPatientReference != null) {
      await _openReference(result!.existingPatientReference!);
    } else if (result?.created == true) {
      await _reload();
    }
  }

  Future<void> _openReference(DocumentReference reference,
      {String? firstEncounterId}) async {
    FFAppState().makingFIrstEncounter = false;
    await context.pushNamed(PatientDetailsWidget.routeName, queryParameters: {
      'momDetails': serializeParam(reference, ParamType.DocumentReference)!,
      if (firstEncounterId != null)
        'firstEncounter': serializeParam(
            FirstEncounterRecord.collection.doc(firstEncounterId),
            ParamType.DocumentReference)!,
    });
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) => WorkspaceShell(
        currentPage: 'Patients',
        onRefresh: _reload,
        headerBuilder: (openNavigation) => WorkspacePageHeader(
            title: 'Patients',
            subtitle: 'Manage patient records and clinical history.',
            onOpenNavigation: openNavigation,
            deviceManager: widget.deviceManager,
            action: Wrap(spacing: 10, runSpacing: 10, children: [
              OutlinedButton.icon(
                  key: const ValueKey('patients-referrals'),
                  onPressed: () => context.pushNamed(ReferralsWidget.routeName),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text('Referrals'),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)))),
              OutlinedButton.icon(
                  key: const ValueKey('patients-find-child'),
                  onPressed: () => context.pushNamed(ChildLookupWidget.routeName),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: const Text('Find child'),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)))),
              OutlinedButton.icon(
                  key: const ValueKey('patients-child-health-report'),
                  onPressed: () =>
                      context.pushNamed(ChildHealthReportWidget.routeName),
                  icon: const Icon(Icons.insights_outlined, size: 18),
                  label: const Text('Child health report'),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)))),
              FilledButton.icon(
                onPressed: _newPatient,
                icon: const Icon(PhosphorIconsRegular.userPlus, size: 18),
                label: const Text('New Patient'),
                style: FilledButton.styleFrom(
                    backgroundColor: NavigationTokens.brand,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)))),
            ])),
        slivers: _slivers(),
      );

  List<Widget> _slivers() {
    final records = patients.data;
    final searched = records
            ?.where((p) => registryMatchesSearch(p, _query))
            .toList() ??
        [];
    final visible =
        searched.where((p) => registryMatchesFilter(p, filter, now)).toList();
    return [
      SliverToBoxAdapter(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _metrics(records),
        const SizedBox(height: 24),
        _searchAndFilters(),
        const SizedBox(height: 16),
      ])),
      if (patients.hasError)
        SliverToBoxAdapter(
            child: _surface(DashboardMessage(
                title: 'Patient registry unavailable',
                message: dashboardError(patients.error, 'patient records'),
                onRetry: _reload)))
      else if (records == null)
        SliverToBoxAdapter(
            child: _surface(const DashboardSkeleton(
                rows: 6, label: 'Loading patient records')))
      else if (visible.isEmpty)
        SliverToBoxAdapter(
            child: _surface(records.isEmpty
                ? const DashboardMessage(
                    title: 'No patients registered yet',
                    message: 'Use New Patient to register a patient.')
                : DashboardMessage(
                    key: const ValueKey('patients-no-match'),
                    title: _query.trim().isEmpty
                        ? 'No patients in this filter'
                        : 'No match for \u2018${_query.trim()}\u2019',
                    message: _query.trim().isEmpty
                        ? 'Choose All to see every patient.'
                        : 'Try the Child Health ID or scan the QR on the mother\u2019s phone.',
                    action: Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton.icon(
                          key: const ValueKey('patients-no-match-scan'),
                          onPressed: () {
                            ClinicalFeedback.tap();
                            context.pushNamed(ChildLookupWidget.routeName);
                          },
                          style: FilledButton.styleFrom(
                              backgroundColor: NavigationTokens.brand,
                              minimumSize: const Size(0, 44)),
                          icon: const Icon(Icons.qr_code_scanner_rounded,
                              size: 18),
                          label: const Text('Scan QR')),
                      TextButton(
                          onPressed: () {
                            _clearSearch();
                            setState(() => filter = PatientRegistryFilter.all);
                            searchFocus.requestFocus();
                          },
                          style: TextButton.styleFrom(
                              minimumSize: const Size(0, 44)),
                          child: const Text('Clear search and filters')),
                    ]))))
      else ...[
        SliverToBoxAdapter(
            child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Text(
                          'Showing ${visible.length} of ${records.length} patients',
                          style: DashboardStyles.secondary),
                      TextButton.icon(
                          onPressed: _reload,
                          icon: const Icon(PhosphorIconsRegular.arrowClockwise,
                              size: 16),
                          label: const Text('Refresh')),
                    ]))),
        SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
          final patient = visible[index];
          return RegistryPatientRow(
              key: ValueKey(patient.id),
              patient: patient,
              now: now,
              first: index == 0,
              last: index == visible.length - 1,
              onOpen: () => _openReference(
                  MotherRecord.collection.doc(patient.id),
                  firstEncounterId: patient.firstEncounterId));
        }, childCount: visible.length)),
      ],
    ];
  }

  Widget _surface(Widget child) => Material(
      color: NavigationTokens.surface,
      shape: DashboardStyles.shape,
      child: child);

  Widget _metrics(List<DashboardPatient>? records) =>
      LayoutBuilder(builder: (context, size) {
        final values = [
          records?.length,
          records?.where((p) => p.missingFields.isNotEmpty).length,
          records?.where((p) => p.firstEncounterId != null).length
        ];
        final labels = [
          'Total patients',
          'Needs completion',
          'With first encounter'
        ];
        final short = ['Patients', 'To complete', 'First visit'];
        final details = [
          'Visible to your account',
          'Required registration details',
          'Linked first encounter'
        ];
        final icons = [
          PhosphorIconsRegular.users,
          PhosphorIconsRegular.notePencil,
          PhosphorIconsRegular.clipboardText
        ];
        final stack = MediaQuery.textScalerOf(context).scale(14) > 21;
        final cards = [
          for (var i = 0; i < 3; i++)
            DashboardMetric(
                label: labels[i],
                shortLabel: short[i],
                value: values[i]?.toString(),
                detail: details[i],
                icon: icons[i],
                loading: patients.connectionState == ConnectionState.waiting,
                explanation: patients.hasError
                    ? 'Patient data unavailable. Retry the registry request.'
                    : null,
                onTap: records == null
                    ? null
                    : () => setState(() => filter = [
                          PatientRegistryFilter.all,
                          PatientRegistryFilter.needsCompletion,
                          PatientRegistryFilter.firstEncounter
                        ][i]))
        ];
        if (stack)
          return Column(children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              cards[i]
            ]
          ]);
        return IntrinsicHeight(
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: cards[i])
          ]
        ]));
      });

  Widget _searchAndFilters() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
            controller: searchController,
            focusNode: searchFocus,
            onChanged: _onSearchChanged,
            onSubmitted: (value) {
              _searchDebounce?.cancel();
              setState(() => _query = value);
            },
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.search,
            style: DashboardStyles.body,
            decoration: InputDecoration(
                labelText: 'Search patients',
                hintText: 'Name, patient ID, phone, NRC or location',
                filled: true,
                fillColor: Colors.white,
                prefixIcon: const Icon(PhosphorIconsRegular.magnifyingGlass,
                    size: 20, color: NavigationTokens.secondary),
                suffixIcon: searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _clearSearch();
                          searchFocus.requestFocus();
                        },
                        icon: const Icon(PhosphorIconsRegular.x, size: 18)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: NavigationTokens.border)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                        color: NavigationTokens.brand, width: 2)),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12)))),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 0, children: [
          for (final option in PatientRegistryFilter.values)
            Tooltip(
                message: option.description,
                child: ChoiceChip(
                  label: Text(option.label),
                  selected: filter == option,
                  showCheckmark: false,
                  onSelected: (_) {
                    if (filter != option) ClinicalFeedback.select();
                    setState(() => filter = option);
                  },
                  selectedColor: NavigationTokens.selected,
                  backgroundColor: Colors.white,
                  side: BorderSide(
                      color: filter == option
                          ? NavigationTokens.brand.withValues(alpha: .4)
                          : NavigationTokens.border),
                  labelStyle: DashboardStyles.secondary.copyWith(
                      color: filter == option
                          ? NavigationTokens.brand
                          : NavigationTokens.secondary,
                      fontWeight: FontWeight.w500),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ))
        ]),
        if (filter != PatientRegistryFilter.all) ...[
          const SizedBox(height: 8),
          Text(filter.description, style: DashboardStyles.secondary),
        ],
      ]);
}

class RegistryPatientRow extends StatelessWidget {
  const RegistryPatientRow(
      {super.key,
      required this.patient,
      required this.now,
      required this.onOpen,
      this.first = false,
      this.last = false});
  final DashboardPatient patient;
  final DateTime now;
  final VoidCallback onOpen;
  final bool first, last;

  /// "Pregnant", "Postnatal" or nothing, from what DawaMom last shared.
  static String? stageLabel(DashboardPatient p) => switch (p.pregnancyStatus) {
        'pregnant' => 'Pregnant',
        'postnatal' || 'postpartum' || 'delivered' => 'Postnatal',
        _ => null,
      };

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
        final wide = size.maxWidth >= 860 &&
            MediaQuery.textScalerOf(context).scale(14) <= 21;
        final age = registryPatientAge(patient, now);
        final stage = stageLabel(patient);
        final kids = patient.childrenCount;
        final lastSeen = patient.activityAt == null
            ? null
            : clinicalAgo(patient.activityAt!, now);
        final chips = Wrap(spacing: 6, runSpacing: 6, children: [
          if (age != null)
            ClinicalChip(
                label: '$age yrs',
                semanticLabel: '$age years old',
                color: DawaTokens.textSecondary,
                background: DawaTokens.surfaceTertiary),
          if (stage != null)
            ClinicalChip(
                label: stage,
                color: DawaTokens.brandPrimary,
                background: DawaTokens.brandPrimaryPale),
          if (kids != null && kids > 0)
            ClinicalChip(
                key: const ValueKey('row-children'),
                label: kids == 1 ? '1 child' : '$kids children',
                icon: Icons.child_care_rounded,
                color: DawaTokens.statusSuccessText,
                background: DawaTokens.statusSuccessBg),
          if (patient.imported) const PatientSourceBadge(onDawaMom: true),
        ]);
        final status = patient.missingFields.isEmpty
            ? null
            : Text('Missing ${patient.missingFields.join(', ')}',
                style: DashboardStyles.secondary
                    .copyWith(color: NavigationTokens.warning));
        final identity = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(patient.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: DashboardStyles.body.copyWith(
                      fontWeight: FontWeight.w600, fontSize: 15)),
              const SizedBox(height: 6),
              chips,
            ]);
        final secondary = Column(
            crossAxisAlignment:
                wide ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                  lastSeen == null ? 'No visits yet' : 'Last update $lastSeen',
                  style: DashboardStyles.secondary),
              if (patient.identifier.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                    'ID ${readableRecordId(patient.identifier, patient.id, fromApp: patient.imported)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashboardStyles.secondary),
              ],
              if (status != null) ...[const SizedBox(height: 2), status],
            ]);
        final radius = BorderRadius.vertical(
            top: first ? const Radius.circular(14) : Radius.zero,
            bottom: last ? const Radius.circular(14) : Radius.zero);
        return Semantics(
            button: true,
            label: [
              'Open patient record: ${patient.displayName}',
              if (age != null) '$age years',
              if (stage != null) stage,
              if (kids != null && kids > 0)
                kids == 1 ? '1 child' : '$kids children',
              if (patient.imported) 'on DawaMom',
            ].join(', '),
            excludeSemantics: true,
            child: Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: radius,
                    side: const BorderSide(color: NavigationTokens.border)),
                child: InkWell(
                  onTap: () {
                    ClinicalFeedback.tap();
                    onOpen();
                  },
                  borderRadius: radius,
                  hoverColor: NavigationTokens.hover,
                  focusColor: NavigationTokens.selected,
                  splashColor: NavigationTokens.pressed,
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ClinicalAvatar(
                                name: patient.displayName,
                                size: 44,
                                fromApp: patient.imported),
                            const SizedBox(width: 14),
                            if (wide) ...[
                              Expanded(flex: 6, child: identity),
                              const SizedBox(width: 16),
                              Expanded(flex: 3, child: secondary),
                            ] else
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    identity,
                                    const SizedBox(height: 8),
                                    secondary,
                                  ])),
                            const SizedBox(width: 12),
                            const Icon(PhosphorIconsRegular.caretRight,
                                size: 18, color: NavigationTokens.secondary),
                          ])),
                )));
      });
}
