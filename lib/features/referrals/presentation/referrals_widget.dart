import 'package:flutter/material.dart';

import '/components/clinical_navigation_shell.dart';
import '/components/clinical_tab_bar.dart';
import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/presentation/child_health_widget.dart';
import '/features/referrals/data/referral_repository.dart';
import '/flutter_flow/flutter_flow_util.dart';

/// Referrals between clinics: what other clinics sent here (Incoming) and what
/// this clinic sent (Sent). Tap a referral to accept, decline, complete or
/// cancel it.
class ReferralsWidget extends StatefulWidget {
  const ReferralsWidget(
      {super.key, this.repository, this.wrapInShell = true, this.onOpenChild});

  final ReferralRepository? repository;
  final bool wrapInShell;

  /// Overridable for tests; defaults to opening the child health record.
  final void Function(BuildContext context, String childId)? onOpenChild;

  static String routeName = 'Referrals';
  static String routePath = '/referrals';

  @override
  State<ReferralsWidget> createState() => _ReferralsWidgetState();
}

class _ReferralsWidgetState extends State<ReferralsWidget> {
  late final ReferralRepository _repository =
      widget.repository ?? ReferralRepository();
  bool _loading = true;
  String? _error;
  ReferralInbox? _inbox;
  int _tab = 0;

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
    try {
      final inbox = await _repository.inbox();
      if (!mounted) return;
      setState(() {
        _inbox = inbox;
        _loading = false;
      });
    } on ReferralException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error =
            'Referrals could not be loaded. Check your connection and try again.';
        _loading = false;
      });
    }
  }

  void _openChild(String childId) {
    final open = widget.onOpenChild;
    if (open != null) {
      open(context, childId);
    } else {
      context.pushNamed(ChildHealthWidget.routeName,
          queryParameters: {'childId': childId});
    }
  }

  Future<void> _openReferral(Referral referral) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: DawaTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(DawaTokens.radiusXl)),
      ),
      builder: (_) =>
          _ReferralSheet(referral: referral, repository: _repository),
    );
    if (!mounted || result == null) return;
    if (result == 'open') {
      _openChild(referral.childId);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final inbox = _inbox;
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
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: const Text('Patients'),
                    ),
                  ),
                  Semantics(
                      header: true,
                      child:
                          Text('Referrals', style: DawaTextStyles.pageTitle)),
                  const SizedBox(height: 4),
                  Text(
                    'Children referred between clinics. To refer a child, open their child health record '
                    'and choose Refer.',
                    style: DawaTextStyles.secondary
                        .copyWith(color: DawaTokens.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null || inbox == null)
                    ClinicalInlineBanner(
                      tone: ClinicalBannerTone.warning,
                      title: 'Referrals not loaded',
                      message: _error ?? 'Referrals could not be loaded.',
                      actionLabel: 'Try again',
                      onAction: _load,
                    )
                  else ...[
                    if (inbox.myClinicId == null) ...[
                      const ClinicalInlineBanner(
                        tone: ClinicalBannerTone.info,
                        title: 'No clinic on your account',
                        message:
                            'Ask an admin to add you to a clinic to send and receive referrals.',
                      ),
                      const SizedBox(height: 16),
                    ],
                    ClinicalTabBar(
                      tabs: [
                        ClinicalTab(
                          'Incoming',
                          icon: Icons.move_to_inbox_outlined,
                          trailing: inbox.openIncoming == 0
                              ? null
                              : _CountBadge(inbox.openIncoming),
                        ),
                        const ClinicalTab('Sent', icon: Icons.outbox_outlined),
                      ],
                      activeIndex: _tab,
                      onSelected: (index) => setState(() => _tab = index),
                    ),
                    const SizedBox(height: 16),
                    ..._list(_tab == 0 ? inbox.incoming : inbox.sent),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return widget.wrapInShell ? ClinicalNavigationShell(child: body) : body;
  }

  List<Widget> _list(List<Referral> referrals) {
    if (referrals.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            _tab == 0
                ? 'No referrals to this clinic yet.'
                : 'This clinic has not referred any children yet.',
            style:
                DawaTextStyles.body.copyWith(color: DawaTokens.textSecondary),
          ),
        ),
      ];
    }
    return [
      DawaCard(
        key: ValueKey(_tab == 0 ? 'referrals-incoming' : 'referrals-sent'),
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final (index, referral) in referrals.indexed) ...[
            if (index > 0) const Divider(height: 1, color: DawaTokens.border),
            _ReferralRow(
                referral: referral, onTap: () => _openReferral(referral)),
          ],
        ]),
      ),
    ];
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge(this.count);
  final int count;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: DawaTokens.brandPrimary,
          borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
        ),
        child: Text('$count',
            style: DawaTextStyles.label
                .copyWith(color: DawaTokens.textInverse, letterSpacing: 0)),
      );
}

(String, ClinicalStatusTone) _urgencyChip(ReferralUrgency urgency) =>
    switch (urgency) {
      ReferralUrgency.routine => ('Routine', ClinicalStatusTone.neutral),
      ReferralUrgency.urgent => ('Urgent', ClinicalStatusTone.warning),
      ReferralUrgency.emergency => ('Emergency', ClinicalStatusTone.warning),
    };

ClinicalStatusTone _statusTone(ReferralStatus status) => switch (status) {
      ReferralStatus.sent => ClinicalStatusTone.info,
      ReferralStatus.accepted => ClinicalStatusTone.info,
      ReferralStatus.completed => ClinicalStatusTone.success,
      ReferralStatus.declined ||
      ReferralStatus.cancelled =>
        ClinicalStatusTone.neutral,
    };

String _direction(Referral referral) => referral.incoming
    ? 'From ${referral.fromClinic}'
    : 'To ${referral.toClinic}';

class _ReferralRow extends StatelessWidget {
  const _ReferralRow({required this.referral, required this.onTap});

  final Referral referral;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (urgencyLabel, urgencyTone) = _urgencyChip(referral.urgency);
    return Semantics(
      button: true,
      label:
          '${referral.childName}, ${urgencyLabel.toLowerCase()} referral, ${_direction(referral)}, '
          '${referral.status.label}. ${referral.reason}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('referral-${referral.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(referral.childName, style: DawaTextStyles.cardTitle),
                    const SizedBox(height: 2),
                    Text(
                        '${_direction(referral)} · ${dateTimeFormat('d MMM', referral.createdAt)}',
                        style: DawaTextStyles.secondary
                            .copyWith(color: DawaTokens.textSecondary)),
                    const SizedBox(height: 6),
                    Text(referral.reason,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: DawaTextStyles.body.copyWith(height: 1.4)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      if (referral.urgency != ReferralUrgency.routine)
                        ClinicalStatusChip(
                          label: urgencyLabel,
                          tone: urgencyTone,
                          icon: Icons.priority_high_rounded,
                        ),
                      ClinicalStatusChip(
                          label: referral.status.label,
                          tone: _statusTone(referral.status)),
                    ]),
                  ]),
            ),
            const SizedBox(width: 8),
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.chevron_right_rounded,
                  color: DawaTokens.textMuted),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ReferralSheet extends StatefulWidget {
  const _ReferralSheet({required this.referral, required this.repository});

  final Referral referral;
  final ReferralRepository repository;

  @override
  State<_ReferralSheet> createState() => _ReferralSheetState();
}

class _ReferralSheetState extends State<_ReferralSheet> {
  final _note = TextEditingController();
  ReferralAction? _pending;
  bool _saving = false;
  String? _problem;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  static String _actionLabel(ReferralAction action) => switch (action) {
        ReferralAction.accept => 'Accept',
        ReferralAction.decline => 'Decline',
        ReferralAction.complete => 'Mark completed',
        ReferralAction.cancel => 'Cancel referral',
      };

  static bool _needsNote(ReferralAction action) =>
      action == ReferralAction.decline || action == ReferralAction.cancel;

  static String _done(ReferralAction action) => switch (action) {
        ReferralAction.accept => 'Referral accepted.',
        ReferralAction.decline =>
          'Referral declined. The sending clinic will see your reason.',
        ReferralAction.complete =>
          'Referral completed. The sending clinic will see the outcome.',
        ReferralAction.cancel => 'Referral cancelled.',
      };

  Future<void> _run(ReferralAction action) async {
    // Decline, cancel and complete open a note field first.
    if (action != ReferralAction.accept && _pending != action) {
      setState(() {
        _pending = action;
        _problem = null;
      });
      return;
    }
    final note = _note.text.trim();
    if (_needsNote(action) && note.length < 5) {
      setState(() => _problem = 'Say why, in at least 5 characters.');
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.repository
          .update(widget.referral.id, action, note: note.isEmpty ? null : note);
      if (mounted) Navigator.of(context).pop(_done(action));
    } on ReferralException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.referral;
    final (urgencyLabel, _) = _urgencyChip(r.urgency);
    final pending = _pending;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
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
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Semantics(
                header: true,
                child: Text(r.childName, style: DawaTextStyles.pageTitle)),
            if (r.childDateOfBirth != null)
              Text(ChildAge.label(r.childDateOfBirth!, DateTime.now()),
                  style: DawaTextStyles.secondary
                      .copyWith(color: DawaTokens.textSecondary)),
            const SizedBox(height: 16),
            _detail('Status', r.status.label),
            _detail('Urgency', urgencyLabel),
            _detail('From', r.fromClinic),
            _detail('To', r.toClinic),
            _detail(
                'Sent',
                [
                  dateTimeFormat('d MMM y, HH:mm', r.createdAt),
                  if (r.createdByName != null) 'by ${r.createdByName}',
                ].join(' ')),
            _detail('Reason', r.reason),
            if (r.respondedAt != null)
              _detail(
                r.status == ReferralStatus.completed ? 'Outcome' : 'Reply',
                [
                  if (r.responseNote != null) r.responseNote!,
                  [
                    if (r.respondedByName != null) r.respondedByName!,
                    dateTimeFormat('d MMM y', r.respondedAt!),
                  ].join(' · '),
                ].join('\n'),
              ),
            if (pending != null) ...[
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('referral-note'),
                controller: _note,
                enabled: !_saving,
                autofocus: true,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: switch (pending) {
                    ReferralAction.decline => 'Why are you declining?',
                    ReferralAction.cancel => 'Why are you cancelling?',
                    _ => 'Outcome (optional)',
                  },
                  helperText: pending == ReferralAction.complete
                      ? 'For example: seen, treated, sent home with a follow-up date'
                      : 'The other clinic will see this',
                  alignLabelWithHint: true,
                ),
              ),
            ],
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(_problem!,
                    style: DawaTextStyles.secondary.copyWith(
                        color: DawaTokens.statusDangerText,
                        fontWeight: FontWeight.w600)),
              ),
            ],
            const SizedBox(height: 16),
            for (final action in r.actions)
              if (pending == null || pending == action)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: action == ReferralAction.accept ||
                          action == ReferralAction.complete ||
                          pending == action
                      ? FilledButton(
                          key: ValueKey('referral-${action.name}'),
                          onPressed: _saving ? null : () => _run(action),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            backgroundColor: action == ReferralAction.decline ||
                                    action == ReferralAction.cancel
                                ? DawaTokens.statusDangerText
                                : null,
                          ),
                          child: _saving &&
                                  (pending == action ||
                                      action == ReferralAction.accept)
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : Text(pending == action
                                  ? 'Confirm: ${_actionLabel(action).toLowerCase()}'
                                  : _actionLabel(action)),
                        )
                      : OutlinedButton(
                          key: ValueKey('referral-${action.name}'),
                          onPressed: _saving ? null : () => _run(action),
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48)),
                          child: Text(_actionLabel(action)),
                        ),
                ),
            OutlinedButton.icon(
              key: const ValueKey('referral-open-child'),
              onPressed:
                  _saving ? null : () => Navigator.of(context).pop('open'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              icon: const Icon(Icons.child_care_outlined, size: 18),
              label: const Text('Open child health record'),
            ),
            if (pending != null)
              TextButton(
                onPressed:
                    _saving ? null : () => setState(() => _pending = null),
                style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                child: const Text('Back'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 84,
            child: Text(label,
                style: DawaTextStyles.secondary
                    .copyWith(color: DawaTokens.textSecondary)),
          ),
          Expanded(
              child: Text(value,
                  style: DawaTextStyles.body.copyWith(height: 1.45))),
        ]),
      );
}
