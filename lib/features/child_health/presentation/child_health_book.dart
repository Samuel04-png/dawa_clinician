import 'package:flutter/material.dart';

import '/components/clinical_care_ui.dart';
import '/components/dawa_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/child_health_id.dart';
import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/child_vaccine_card.dart';

/// Paper and ink for the digital under-five book. Our own design: a warm
/// record page with ruled rows and dated stamps, not a copy of any printed card.
abstract final class BookInk {
  static const paper = Color(0xFFFFFDF7);
  static const paperEdge = Color(0xFFEDE6D6);
  static const rule = Color(0xFFEAE3D2);
  static const ink = Color(0xFF14213D);
  static const inkSoft = Color(0xFF4B5671);
  static const band = Color(0xFF16307A);
  static const stamp = Color(0xFF15803D);
  static const due = Color(0xFFB45309);
  static const late = Color(0xFFB42318);
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _d(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
String _num(double? v, String unit) => v == null ? '—' : '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)} $unit';

/// The full under-five health book for one child, as clinicians see it.
class ChildHealthBook extends StatelessWidget {
  const ChildHealthBook({
    super.key,
    required this.record,
    required this.today,
    this.motherName,
    this.onRecordVisit,
    this.onRecordDose,
    this.onRecordMeasurement,
  });

  final ChildHealthRecord record;
  final DateTime today;
  final String? motherName;
  final VoidCallback? onRecordVisit;
  final ValueChanged<VaccineDoseView>? onRecordDose;
  final VoidCallback? onRecordMeasurement;

  @override
  Widget build(BuildContext context) {
    final child = record.child;
    final vaccines = record.card(today);
    final supplements = record.supplementCard(today);
    final growth = record.activeMeasurements.reversed.toList();
    final sections = <Widget>[
      _BookHeader(child: child, today: today, motherName: motherName, card: vaccines),
      _Section(
        number: '01',
        title: 'Birth',
        child: _Facts(facts: [
          ('Date of birth', _d(child.dateOfBirth)),
          ('Sex', child.sex == ChildSex.female ? 'Female' : 'Male'),
          ('Birth weight', _num(child.birthWeightKg, 'kg') + (child.lowBirthWeight ? '  · low birth weight' : '')),
          ('Birth length', _num(child.birthLengthCm, 'cm')),
          ('Place of birth', child.placeOfBirth?.trim().isNotEmpty == true ? child.placeOfBirth! : '—'),
          ('Registered by', child.fromDawaMom ? 'Mother, in DawaMom' : 'Clinic'),
        ]),
      ),
      _Section(
        number: '02',
        title: 'Immunisation register',
        trailing: Text('${vaccines.givenCount} of ${vaccines.doses.length} given',
            style: _small.copyWith(fontWeight: FontWeight.w700)),
        child: _Register(card: vaccines, onRecordDose: onRecordDose, keyPrefix: 'book-vaccine'),
      ),
      _Section(
        number: '03',
        title: 'Vitamin A and deworming',
        child: supplements.isEmpty
            ? Text('No supplement rounds are scheduled.', style: _small)
            : _Register(card: supplements, onRecordDose: onRecordDose, keyPrefix: 'book-supplement'),
      ),
      _Section(
        number: '04',
        title: 'Growth record',
        trailing: onRecordMeasurement == null
            ? null
            : TextButton.icon(
                onPressed: onRecordMeasurement,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add measurement')),
        child: growth.isEmpty
            ? Text('No measurements yet. Weigh and measure at the next visit.', style: _small)
            : _GrowthTable(rows: growth.take(12).toList()),
      ),
    ];
    return Semantics(
      label: 'Under-five health book for ${child.name}',
      child: Container(
        key: const ValueKey('child-health-book'),
        decoration: BoxDecoration(
          color: BookInk.paper,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: BookInk.paperEdge),
          boxShadow: const [
            BoxShadow(color: Color(0x14000000), blurRadius: 24, offset: Offset(0, 10)),
            BoxShadow(color: Color(0x0A000000), blurRadius: 2, offset: Offset(0, 1)),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < sections.length; i++) _Reveal(index: i, child: sections[i]),
          if (onRecordVisit != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
              child: FilledButton.icon(
                key: const ValueKey('book-record-visit'),
                onPressed: onRecordVisit,
                style: FilledButton.styleFrom(
                    backgroundColor: BookInk.band, minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.edit_note_rounded),
                label: const Text('Update the book: record today’s visit'),
              ),
            ),
        ]),
      ),
    );
  }
}

TextStyle get _small => DawaTextStyles.secondary.copyWith(fontSize: 12.5, color: BookInk.inkSoft);

/// Sections settle in one after another; instant under reduced motion.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (still) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 360 + index * 70),
      curve: Interval(index * .12 > .6 ? .6 : index * .12, 1, curve: Curves.easeOutCubic),
      builder: (context, t, c) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: c),
      ),
      child: child,
    );
  }
}

class _BookHeader extends StatelessWidget {
  const _BookHeader({required this.child, required this.today, required this.card, this.motherName});
  final ChildProfile child;
  final DateTime today;
  final ChildVaccineCard card;
  final String? motherName;

  @override
  Widget build(BuildContext context) {
    final id = child.childHealthId;
    final due = card.overdue.length + card.dueToday.length;
    final identity = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('UNDER-FIVE HEALTH BOOK',
          style: _small.copyWith(color: const Color(0xFFC7D2FE), letterSpacing: 1.6, fontWeight: FontWeight.w700, fontSize: 11)),
      const SizedBox(height: 8),
      Text(child.name,
          key: const ValueKey('book-child-name'),
          style: DawaTextStyles.pageTitle.copyWith(color: Colors.white, fontSize: 26, height: 1.15)),
      const SizedBox(height: 4),
      Text('${ChildAge.label(child.dateOfBirth, today)} · born ${_d(child.dateOfBirth)}',
          style: DawaTextStyles.body.copyWith(color: const Color(0xFFE0E7FF))),
      if (motherName?.trim().isNotEmpty == true) ...[
        const SizedBox(height: 2),
        Text('Mother: $motherName', style: DawaTextStyles.body.copyWith(color: const Color(0xFFE0E7FF))),
      ],
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _BandChip(
          icon: due > 0 ? Icons.notification_important_rounded : Icons.verified_rounded,
          label: due > 0 ? '$due ${due == 1 ? 'dose' : 'doses'} due now' : (card.isComplete ? 'Schedule complete' : 'Up to date'),
          warm: due > 0,
        ),
        if (child.fromDawaMom) const _BandChip(icon: Icons.phone_iphone_rounded, label: 'Linked to DawaMom'),
      ]),
    ]);
    final qr = id == null
        ? null
        : Container(
            key: const ValueKey('book-qr'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 92,
                height: 92,
                child: CustomPaint(painter: ClinicalQrPainter(ChildHealthId.qrPayload(id))),
              ),
              const SizedBox(height: 6),
              SelectableText(id,
                  style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w700, color: BookInk.ink, letterSpacing: .5)),
            ]),
          );
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [BookInk.band, Color(0xFF1E40AF)],
        ),
      ),
      child: LayoutBuilder(builder: (context, size) {
        if (qr == null) return identity;
        if (size.maxWidth < 420) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [identity, const SizedBox(height: 16), qr]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: identity),
          const SizedBox(width: 16),
          qr,
        ]);
      }),
    );
  }
}

class _BandChip extends StatelessWidget {
  const _BandChip({required this.icon, required this.label, this.warm = false});
  final IconData icon;
  final String label;
  final bool warm;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: warm ? const Color(0xFFFEF3C7) : Colors.white.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: warm ? BookInk.due : Colors.white),
          const SizedBox(width: 6),
          Text(label,
              style: _small.copyWith(
                  color: warm ? BookInk.due : Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
        ]),
      );
}

class _Section extends StatelessWidget {
  const _Section({required this.number, required this.title, required this.child, this.trailing});
  final String number;
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: BookInk.rule))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(number,
                style: const TextStyle(
                    fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w700, color: BookInk.due)),
            const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: DawaTextStyles.cardTitle.copyWith(color: BookInk.ink)),
              ),
            ),
            if (trailing != null) trailing!,
          ]),
          const SizedBox(height: 12),
          child,
        ]),
      );
}

class _Facts extends StatelessWidget {
  const _Facts({required this.facts});
  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
        final cols = size.maxWidth >= 560 ? 3 : (size.maxWidth >= 340 ? 2 : 1);
        final w = (size.maxWidth - (cols - 1) * 16) / cols;
        return Wrap(spacing: 16, runSpacing: 12, children: [
          for (final (label, value) in facts)
            SizedBox(
              width: w,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label.toUpperCase(), style: _small.copyWith(fontSize: 10.5, letterSpacing: .8)),
                const SizedBox(height: 2),
                Text(value, style: DawaTextStyles.body.copyWith(color: BookInk.ink, fontWeight: FontWeight.w600)),
              ]),
            ),
        ]);
      });
}

/// The immunisation register: one ruled row per dose, grouped by visit age.
class _Register extends StatelessWidget {
  const _Register({required this.card, required this.keyPrefix, this.onRecordDose});
  final ChildVaccineCard card;
  final String keyPrefix;
  final ValueChanged<VaccineDoseView>? onRecordDose;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, size) {
      final wide = size.maxWidth >= 640 && MediaQuery.textScalerOf(context).scale(14) <= 18;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (wide)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              for (final (label, flex) in const [
                ('Antigen', 3),
                ('Due', 2),
                ('Given', 3),
                ('Batch', 2),
                ('Given by · facility', 4),
              ])
                Expanded(
                  flex: flex,
                  child: Text(label.toUpperCase(), style: _small.copyWith(fontSize: 10.5, letterSpacing: .8)),
                ),
            ]),
          ),
        for (final group in card.groups) ...[
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            color: const Color(0xFFF6F1E4),
            child: Text(vaccineVisitLabel(group.ageInDays),
                style: _small.copyWith(fontWeight: FontWeight.w700, color: BookInk.ink)),
          ),
          for (final dose in group.doses)
            _DoseRow(
              key: ValueKey('$keyPrefix-${dose.entry.vaccineCode}-${dose.entry.doseNumber}'),
              dose: dose,
              wide: wide,
              onRecord: onRecordDose == null || dose.status == VaccineDoseStatus.given
                  ? null
                  : () => onRecordDose!(dose),
            ),
        ],
      ]);
    });
  }
}

class _DoseRow extends StatelessWidget {
  const _DoseRow({super.key, required this.dose, required this.wide, this.onRecord});
  final VaccineDoseView dose;
  final bool wide;
  final VoidCallback? onRecord;

  @override
  Widget build(BuildContext context) {
    final r = dose.record;
    final status = switch (dose.status) {
      VaccineDoseStatus.given => null,
      VaccineDoseStatus.overdue => ('Late', BookInk.late),
      VaccineDoseStatus.dueToday => ('Due today', BookInk.due),
      VaccineDoseStatus.upcoming => ('Upcoming', BookInk.inkSoft),
      VaccineDoseStatus.missed => ('Missed round', BookInk.inkSoft),
      VaccineDoseStatus.windowPassed => (windowPassedLabel(dose.entry), BookInk.inkSoft),
    };
    final given = r == null
        ? (status == null
            ? const SizedBox.shrink()
            : Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
                Text(status.$1, textAlign: TextAlign.end, style: _small.copyWith(color: status.$2, fontWeight: FontWeight.w700)),
                if (onRecord != null) ...[
                  InkWell(
                    onTap: onRecord,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text('Record', style: _small.copyWith(color: BookInk.band, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ]))
        : _Stamp(date: r.dateGiven);
    final name = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(dose.entry.doseLabel.isEmpty ? dose.entry.vaccineName : dose.entry.doseLabel,
          style: DawaTextStyles.body.copyWith(color: BookInk.ink, fontWeight: FontWeight.w600)),
      if (dose.entry.vaccineName != dose.entry.doseLabel && dose.entry.doseLabel.isNotEmpty)
        Text(dose.entry.vaccineName, style: _small, maxLines: 1, overflow: TextOverflow.ellipsis),
    ]);
    final byFacility = [r?.recordedByName, r?.facilityName].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');
    final row = wide
        ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(flex: 3, child: name),
            Expanded(flex: 2, child: Text(_d(dose.dueDate), style: _small)),
            Expanded(flex: 3, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: given)),
            Expanded(flex: 2, child: Text(r?.batchNumber?.trim().isNotEmpty == true ? r!.batchNumber! : '—', style: _small)),
            Expanded(flex: 4, child: Text(byFacility.isEmpty ? '—' : byFacility, style: _small)),
          ])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                name,
                const SizedBox(height: 2),
                Text(
                  [
                    'Due ${_d(dose.dueDate)}',
                    if (r?.batchNumber?.trim().isNotEmpty == true) 'Batch ${r!.batchNumber}',
                    if (byFacility.isNotEmpty) byFacility,
                  ].join(' · '),
                  style: _small,
                ),
              ]),
            ),
            const SizedBox(width: 8),
            // Long statuses ("Birth dose window passed") wrap under each
            // other instead of pushing Record off a narrow phone.
            r == null ? ConstrainedBox(constraints: const BoxConstraints(maxWidth: 136), child: given) : given,
          ]);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: BookInk.rule))),
      child: row,
    );
  }
}

/// A dated "given" stamp, slightly turned, that presses in when shown.
class _Stamp extends StatelessWidget {
  const _Stamp({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) == true;
    final stamp = Transform.rotate(
      angle: -.05,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          border: Border.all(color: BookInk.stamp, width: 1.5),
          borderRadius: BorderRadius.circular(6),
          color: BookInk.stamp.withValues(alpha: .06),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.check_rounded, size: 13, color: BookInk.stamp),
          const SizedBox(width: 4),
          Text('GIVEN ${_d(date).toUpperCase()}',
              style: const TextStyle(
                  fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.w700, color: BookInk.stamp, letterSpacing: .3)),
        ]),
      ),
    );
    if (still) return stamp;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.25, end: 1),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutBack,
      builder: (context, s, c) => Transform.scale(scale: s, child: Opacity(opacity: ((1.25 - s) / .25).clamp(0.0, 1.0), child: c)),
      child: stamp,
    );
  }
}

class _GrowthTable extends StatelessWidget {
  const _GrowthTable({required this.rows});
  final List<GrowthMeasurement> rows;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            for (final h in const ['Date', 'Weight', 'Length', 'MUAC', 'Head'])
              Expanded(child: Text(h.toUpperCase(), style: _small.copyWith(fontSize: 10.5, letterSpacing: .8))),
          ]),
        ),
        for (final m in rows)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: BookInk.rule))),
            child: Row(children: [
              Expanded(child: Text(_d(m.measuredOn), style: _small.copyWith(color: BookInk.ink))),
              Expanded(child: Text(_num(m.weightKg, 'kg'), style: _small.copyWith(color: BookInk.ink))),
              Expanded(child: Text(_num(m.lengthHeightCm, 'cm'), style: _small.copyWith(color: BookInk.ink))),
              Expanded(child: Text(_num(m.muacCm, 'cm'), style: _small.copyWith(color: BookInk.ink))),
              Expanded(child: Text(_num(m.headCircumferenceCm, 'cm'), style: _small.copyWith(color: BookInk.ink))),
            ]),
          ),
      ]);
}
