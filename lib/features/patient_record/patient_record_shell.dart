import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw show Barcode, BarcodeBar;
import 'package:url_launcher/url_launcher.dart';

import '/components/clinical_care_ui.dart';
import '/components/dawa_design_system.dart';
import 'patient_record_model.dart';

/// The mother's record, laid out for a busy clinic:
/// a sticky header (who, how to reach her, where her data comes from),
/// the care plan on the left, tabs in the centre and, on wide screens,
/// the timeline on the right.
class PatientRecordShell extends StatefulWidget {
  const PatientRecordShell({
    super.key,
    required this.summary,
    required this.carePlan,
    required this.timeline,
    required this.tabBuilder,
    required this.onBack,
    required this.onRecordVisit,
    required this.onRefer,
    this.onPrint,
    this.now,
    this.carePlanLoading = false,
    this.initialTab = PatientRecordTab.overview,
  });

  final PatientShellSummary summary;
  final List<PatientCareItem> carePlan;
  final List<PatientTimelineEvent> timeline;
  final Widget Function(BuildContext context, PatientRecordTab tab) tabBuilder;
  final VoidCallback onBack;
  final VoidCallback onRecordVisit;
  final VoidCallback onRefer;
  final VoidCallback? onPrint;
  final DateTime? now;
  final bool carePlanLoading;
  final PatientRecordTab initialTab;

  @override
  State<PatientRecordShell> createState() => _PatientRecordShellState();
}

class _PatientRecordShellState extends State<PatientRecordShell>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: PatientRecordTab.values.length,
    vsync: this,
    initialIndex: widget.initialTab.index,
  )..addListener(_onTab);

  PatientRecordTab get _tab => PatientRecordTab.values[_tabs.index];

  void _onTab() {
    if (_tabs.indexIsChanging) return;
    ClinicalFeedback.select();
    setState(() {});
  }

  void open(PatientRecordTab tab) {
    _tabs.animateTo(tab.index,
        duration: ClinicalMotion.resolve(context, ClinicalMotion.standard));
  }

  @override
  void dispose() {
    _tabs
      ..removeListener(_onTab)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now();
    return LayoutBuilder(builder: (context, size) {
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
      final wide = size.maxWidth >= 1180 && !largeText;
      final medium = size.maxWidth >= 820 && !largeText;
      final pad = size.maxWidth < 600 ? 16.0 : 24.0;
      final tabs = PatientRecordTab.values
          .where((t) => !(wide && t == PatientRecordTab.timeline))
          .toList();
      final centre = _Centre(
        tabs: tabs,
        controller: _tabs,
        current: _tab,
        builder: (context, tab) => tab == PatientRecordTab.timeline
            ? _TimelineCard(events: widget.timeline, now: now)
            : widget.tabBuilder(context, tab),
      );
      final carePlan = _CarePlanCard(
        items: widget.carePlan,
        loading: widget.carePlanLoading,
        onOpen: open,
      );
      return Column(children: [
        _Header(
          summary: widget.summary,
          now: now,
          lastSeen: lastSeenLine(widget.timeline, now),
          pad: pad,
          onBack: widget.onBack,
          onRecordVisit: widget.onRecordVisit,
          onRefer: widget.onRefer,
          onPrint: widget.onPrint,
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 32),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: medium
                    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: wide ? 300 : 270, child: carePlan),
                        const SizedBox(width: 20),
                        Expanded(child: centre),
                        if (wide) ...[
                          const SizedBox(width: 20),
                          SizedBox(
                              width: 320,
                              child: _TimelineCard(
                                  events: widget.timeline, now: now, compact: true)),
                        ],
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        carePlan,
                        const SizedBox(height: 16),
                        centre,
                      ]),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.summary,
    required this.now,
    required this.lastSeen,
    required this.pad,
    required this.onBack,
    required this.onRecordVisit,
    required this.onRefer,
    required this.onPrint,
  });

  final PatientShellSummary summary;
  final DateTime now;
  final String? lastSeen;
  final double pad;
  final VoidCallback onBack;
  final VoidCallback onRecordVisit;
  final VoidCallback onRefer;
  final VoidCallback? onPrint;

  Future<void> _call(BuildContext context) async {
    ClinicalFeedback.tap();
    final uri = Uri(scheme: 'tel', path: summary.phone.replaceAll(RegExp(r'[^+\d]'), ''));
    try {
      if (!await launchUrl(uri)) throw Exception();
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: summary.phone));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Phone number copied')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = <Widget>[
      if (summary.ageYears != null)
        Text('${summary.ageYears} years', style: DawaTextStyles.secondary),
      if (summary.phone.trim().isNotEmpty)
        InkWell(
          key: const ValueKey('record-call'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => _call(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.call_outlined, size: 15, color: DawaTokens.brandPrimary),
              const SizedBox(width: 4),
              Text(summary.phone,
                  style: DawaTextStyles.secondary.copyWith(
                      color: DawaTokens.brandPrimary, fontWeight: FontWeight.w600)),
            ]),
          ),
        )
      else
        Text('No phone recorded',
            style: DawaTextStyles.secondary.copyWith(color: DawaTokens.statusWarningText)),
      if (summary.clinicName.trim().isNotEmpty)
        Text(summary.clinicName, style: DawaTextStyles.secondary),
    ];
    final actions = Wrap(spacing: 8, runSpacing: 8, children: [
      FilledButton.icon(
        key: const ValueKey('record-visit'),
        onPressed: () {
          ClinicalFeedback.tap();
          onRecordVisit();
        },
        style: FilledButton.styleFrom(
            backgroundColor: DawaTokens.brandPrimary, minimumSize: const Size(0, 44)),
        icon: const Icon(Icons.edit_note_rounded, size: 18),
        label: const Text('Record visit'),
      ),
      OutlinedButton.icon(
        key: const ValueKey('record-refer'),
        onPressed: () {
          ClinicalFeedback.tap();
          onRefer();
        },
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
        label: const Text('Refer'),
      ),
      if (onPrint != null)
        OutlinedButton.icon(
          key: const ValueKey('record-print'),
          onPressed: onPrint,
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
          icon: const Icon(Icons.description_outlined, size: 18),
          label: const Text('Full record'),
        ),
    ]);
    return Material(
      key: const ValueKey('record-header'),
      color: DawaTokens.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: DawaTokens.border))),
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 14),
          child: LayoutBuilder(builder: (context, size) {
            final identity = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClinicalAvatar(name: summary.displayName, size: 52, fromApp: summary.onDawaMom),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(summary.displayName,
                            style: DawaTextStyles.pageTitle.copyWith(fontSize: 22)),
                      ),
                      PatientSourceBadge(onDawaMom: summary.onDawaMom),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (var i = 0; i < meta.length; i++) ...[
                        if (i > 0) Text('·', style: DawaTextStyles.secondary),
                        meta[i],
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(spacing: 14, runSpacing: 4, children: [
                    if (summary.onDawaMom) FreshnessLine(syncedAt: summary.syncedAt, now: now),
                    if (lastSeen != null)
                      Text(lastSeen!,
                          key: const ValueKey('record-last-seen'),
                          style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
                  ]),
                ]),
              ),
            ]);
            final back = TextButton.icon(
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('Patients'),
              style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                  minimumSize: const Size(48, 36)),
            );
            if (size.maxWidth < 900) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                back,
                identity,
                const SizedBox(height: 12),
                actions,
              ]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              back,
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(child: identity),
                const SizedBox(width: 16),
                actions,
              ]),
            ]);
          }),
        ),
      ),
    );
  }
}

class _Centre extends StatelessWidget {
  const _Centre({
    required this.tabs,
    required this.controller,
    required this.current,
    required this.builder,
  });

  final List<PatientRecordTab> tabs;
  final TabController controller;
  final PatientRecordTab current;
  final Widget Function(BuildContext, PatientRecordTab) builder;

  @override
  Widget build(BuildContext context) {
    // On wide screens Timeline lives in its own column; if it was selected
    // before the window grew, fall back to Overview.
    final shown = tabs.contains(current) ? current : PatientRecordTab.overview;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: DawaTokens.border))),
        child: TabBar(
          key: const ValueKey('record-tabs'),
          controller: controller,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: DawaTokens.brandPrimary,
          unselectedLabelColor: DawaTokens.textSecondary,
          labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
          indicatorColor: DawaTokens.brandPrimary,
          indicatorWeight: 3,
          indicatorSize: TabBarIndicatorSize.label,
          dividerColor: Colors.transparent,
          tabs: [
            for (final t in PatientRecordTab.values)
              Tab(
                key: ValueKey('record-tab-${t.name}'),
                height: 44,
                text: t.label,
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      AnimatedSwitcher(
        duration: ClinicalMotion.resolve(context, ClinicalMotion.standard),
        switchInCurve: ClinicalMotion.curve,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, if (current != null) current],
        ),
        child: KeyedSubtree(
          key: ValueKey('record-panel-${shown.name}'),
          child: builder(context, shown),
        ),
      ),
    ]);
  }
}

class _CarePlanCard extends StatelessWidget {
  const _CarePlanCard({required this.items, required this.loading, required this.onOpen});

  final List<PatientCareItem> items;
  final bool loading;
  final ValueChanged<PatientRecordTab> onOpen;

  @override
  Widget build(BuildContext context) {
    return DawaCard(
      key: const ValueKey('record-care-plan'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Care plan', style: DawaTextStyles.cardTitle),
        const SizedBox(height: 2),
        Text('What needs doing, most urgent first',
            style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
        const SizedBox(height: 10),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LinearProgressIndicator(minHeight: 2),
          )
        else if (items.isEmpty)
          Padding(
            key: const ValueKey('care-plan-empty'),
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              const Icon(Icons.check_circle_outline_rounded,
                  size: 18, color: DawaTokens.statusSuccessText),
              const SizedBox(width: 8),
              Expanded(
                  child: Text('Nothing waiting on this record.',
                      style: DawaTextStyles.secondary)),
            ]),
          )
        else
          for (final item in items) _CareRow(item: item, onOpen: onOpen),
      ]),
    );
  }
}

class _CareRow extends StatelessWidget {
  const _CareRow({required this.item, required this.onOpen});

  final PatientCareItem item;
  final ValueChanged<PatientRecordTab> onOpen;

  @override
  Widget build(BuildContext context) {
    final (fg, bg, label) = switch (item.tone) {
      CareTone.now => (DawaTokens.statusDangerText, DawaTokens.statusDangerBg, 'Now'),
      CareTone.soon => (DawaTokens.statusWarningText, DawaTokens.statusWarningBg, 'Soon'),
      CareTone.info => (DawaTokens.brandPrimary, DawaTokens.brandPrimaryPale, 'Next'),
    };
    return Semantics(
      button: item.target != null,
      label: '$label. ${item.title}. ${item.detail}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey(item.key),
        borderRadius: BorderRadius.circular(10),
        onTap: item.target == null
            ? null
            : () {
                ClinicalFeedback.tap();
                onOpen(item.target!);
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
              child: Icon(item.icon, size: 18, color: fg),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.title,
                    style: DawaTextStyles.body.copyWith(fontWeight: FontWeight.w600, fontSize: 14)),
                const SizedBox(height: 2),
                Text(item.detail, style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
              ]),
            ),
            const SizedBox(width: 6),
            ClinicalChip(label: label, color: fg, background: bg),
          ]),
        ),
      ),
    );
  }
}

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.events, required this.now, this.compact = false});

  final List<PatientTimelineEvent> events;
  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final shown = compact ? events.take(12).toList() : events;
    return DawaCard(
      key: ValueKey(compact ? 'record-timeline-side' : 'record-timeline'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Timeline', style: DawaTextStyles.cardTitle),
        const SizedBox(height: 2),
        Text('Mother and children, newest first',
            style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          Text('Nothing recorded yet.', style: DawaTextStyles.secondary)
        else
          for (var i = 0; i < shown.length; i++)
            _TimelineRow(event: shown[i], now: now, last: i == shown.length - 1),
        if (compact && events.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Text('${events.length - shown.length} older entries',
                style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
          ),
      ]),
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.event, required this.now, required this.last});

  final PatientTimelineEvent event;
  final DateTime now;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final dot = ClinicalSourceColors.fg(context, fromApp: event.fromApp);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 16,
          child: Column(children: [
            const SizedBox(height: 5),
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            if (!last)
              Expanded(child: Container(width: 1.5, color: DawaTokens.border)),
          ]),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(event.title,
                  style: DawaTextStyles.body.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                SourcePill(fromApp: event.fromApp, at: event.at, now: now),
                if (event.by != null)
                  Text('by ${event.by}', style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
                if (event.detail != null && event.detail!.trim().isNotEmpty)
                  Text(event.detail!, style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// For a mother who is not on DawaMom: say so plainly and offer to invite her.
class NoDawaMomDataCard extends StatelessWidget {
  const NoDawaMomDataCard({super.key, required this.summary});

  final PatientShellSummary summary;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('record-no-dawamom'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: ClinicalSourceColors.bg(context, fromApp: false),
          borderRadius: BorderRadius.circular(DawaTokens.radiusLg),
        ),
        child: LayoutBuilder(builder: (context, size) {
          final text = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline_rounded, size: 20, color: DawaTokens.brandPrimary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('No DawaMom data yet. Record here.',
                    style: DawaTextStyles.body.copyWith(fontWeight: FontWeight.w600, fontSize: 14)),
                const SizedBox(height: 2),
                Text('Everything on this record was entered at the clinic.',
                    style: DawaTextStyles.secondary.copyWith(fontSize: 12)),
              ]),
            ),
          ]);
          final invite = TextButton.icon(
            key: const ValueKey('record-invite'),
            onPressed: () => showInviteToDawaMomSheet(context, summary),
            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
            label: const Text('Invite to DawaMom'),
          );
          if (size.maxWidth < 520 || MediaQuery.textScalerOf(context).scale(14) > 21) {
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              text,
              const SizedBox(height: 6),
              Padding(padding: const EdgeInsets.only(left: 22), child: invite),
            ]);
          }
          return Row(children: [Expanded(child: text), const SizedBox(width: 8), invite]);
        }),
      );
}

/// QR and SMS text to invite a mother. Creates nothing on the server.
Future<void> showInviteToDawaMomSheet(BuildContext context, PatientShellSummary summary) {
  ClinicalFeedback.tap();
  final message =
      'Hello ${summary.firstName}, your clinic uses DawaMom for your visits and your baby\'s vaccines. '
      'Get the app here: $dawaMomInviteLink';
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        key: const ValueKey('invite-sheet'),
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Invite ${summary.firstName} to DawaMom', style: DawaTextStyles.cardTitle),
          const SizedBox(height: 4),
          Text('She scans the code with her phone camera. Nothing is sent or saved until she signs up.',
              style: DawaTextStyles.secondary),
          const SizedBox(height: 16),
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: DawaTokens.border),
              ),
              child: SizedBox.square(
                dimension: 180,
                child: CustomPaint(painter: _QrPainter(dawaMomInviteLink)),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: DawaTokens.surfaceSecondary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(message, style: DawaTextStyles.body.copyWith(fontSize: 13)),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: [
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: message));
                ClinicalFeedback.success();
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Invite text copied')));
                }
              },
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy text'),
            ),
            if (summary.phone.trim().isNotEmpty)
              FilledButton.icon(
                key: const ValueKey('invite-sms'),
                onPressed: () async {
                  ClinicalFeedback.tap();
                  final uri = Uri(
                    scheme: 'sms',
                    path: summary.phone.replaceAll(RegExp(r'[^+\d]'), ''),
                    queryParameters: {'body': message},
                  );
                  try {
                    await launchUrl(uri);
                  } catch (_) {}
                },
                style: FilledButton.styleFrom(
                    backgroundColor: DawaTokens.brandPrimary, minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.sms_outlined, size: 18),
                label: const Text('Open SMS'),
              ),
          ]),
        ]),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF0F172A);
    for (final e in pw.Barcode.qrCode().make(data, width: size.width, height: size.height)) {
      if (e is pw.BarcodeBar && e.black) {
        canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}
