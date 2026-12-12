import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '/features/child_health/domain/child_records.dart';
import '/features/child_health/domain/child_vaccine_card.dart';

// Shared printable card: keep identical in DawaMom and DawaClinician
// (lib/features/child_health/presentation/child_health_card_pdf.dart).
//
// A4, black text on white with one brand tint, so it prints clearly on a
// basic office printer and photocopies well. No HIV or other sensitive
// programme data ever goes on this card.

/// Everything the printable card shows. Each app maps its own models here.
class ChildHealthCardPdfData {
  const ChildHealthCardPdfData({
    required this.childName,
    required this.sex,
    required this.dateOfBirth,
    required this.card,
    required this.measurements,
    required this.generatedOn,
    required this.generatedFrom,
    this.childHealthId,
    this.birthWeightKg,
    this.birthLengthCm,
    this.placeOfBirth,
    this.motherName,
  });

  final String childName;
  final ChildSex sex;
  final DateTime dateOfBirth;
  final String? childHealthId;
  final double? birthWeightKg;
  final double? birthLengthCm;
  final String? placeOfBirth;
  final String? motherName;
  final ChildVaccineCard card;

  /// Active (not voided) measurements, oldest first.
  final List<
          ({DateTime on, double? weightKg, double? lengthCm, double? muacCm})>
      measurements;
  final DateTime generatedOn;

  /// Where the card was made, e.g. "DawaClinician · Chawama Health Post".
  final String generatedFrom;
}

/// Fonts are passed in so each app can load them from its own assets.
class ChildHealthCardFonts {
  const ChildHealthCardFonts({required this.regular, required this.bold});

  final ByteData regular;
  final ByteData bold;
}

const _brand = PdfColor.fromInt(0xFF1E3A8A);
const _tint = PdfColor.fromInt(0xFFEEF2FB);
const _rule = PdfColor.fromInt(0xFFCBD5E1);
const _muted = PdfColor.fromInt(0xFF475569);

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String cardDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

String cardAge(int ageInDays) {
  if (ageInDays == 0) return 'Birth';
  if (ageInDays < 56) return '${(ageInDays / 7).round()} weeks';
  final months = (ageInDays / 30.4375).round();
  return months < 24 || months % 12 != 0
      ? '$months months'
      : '${months ~/ 12} years';
}

String doseStatusText(VaccineDoseView dose) => switch (dose.status) {
      VaccineDoseStatus.given => 'Given',
      VaccineDoseStatus.overdue => 'Overdue',
      VaccineDoseStatus.dueToday => 'Due today',
      VaccineDoseStatus.upcoming => 'Due ${cardDate(dose.dueDate)}',
      VaccineDoseStatus.missed => 'Not given',
      VaccineDoseStatus.windowPassed => 'Window passed',
    };

/// Builds the card as PDF bytes.
Future<Uint8List> buildChildHealthCardPdf(
  ChildHealthCardPdfData data,
  ChildHealthCardFonts fonts,
) async {
  final regular = pw.Font.ttf(fonts.regular);
  final bold = pw.Font.ttf(fonts.bold);
  final doc = pw.Document(
    title: 'Child health card - ${data.childName}',
    author: data.generatedFrom,
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
  );

  final vaccines = [
    for (final d in data.card.doses)
      if (d.entry.category == ChildScheduleCategory.vaccine) d,
  ];
  final supplements = [
    for (final d in data.card.doses)
      if (d.entry.category != ChildScheduleCategory.vaccine) d,
  ];
  final next = data.card.nextVisit;

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: pw.Text(
                '${data.childName} · Child health card (continued)',
                style: const pw.TextStyle(fontSize: 9, color: _muted),
              ),
            ),
      footer: (context) => pw.Container(
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: const pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: _rule, width: .6)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Text(
                'Printed ${cardDate(data.generatedOn)} from ${data.generatedFrom}. '
                'A copy of the clinic record; bring the child\'s card to every visit.',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
            ),
            pw.Text('Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ],
        ),
      ),
      build: (context) => [
        _header(data),
        pw.SizedBox(height: 14),
        _details(data),
        if (next.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          _nextVisit(next, data.card.today),
        ],
        pw.SizedBox(height: 16),
        _sectionTitle('Immunisations'),
        _doseTable(vaccines),
        if (supplements.isNotEmpty) ...[
          pw.SizedBox(height: 16),
          _sectionTitle('Vitamin A and deworming'),
          _doseTable(supplements),
        ],
        pw.SizedBox(height: 16),
        _sectionTitle('Growth'),
        _growthTable(data),
      ],
    ),
  );
  return doc.save();
}

pw.Widget _header(ChildHealthCardPdfData data) => pw.Container(
      padding: const pw.EdgeInsets.all(14),
      decoration: const pw.BoxDecoration(
        color: _tint,
        borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(data.childName,
                    style: pw.TextStyle(
                        fontSize: 22, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Text(
                  '${data.sex == ChildSex.female ? 'Girl' : 'Boy'} · born ${cardDate(data.dateOfBirth)}',
                  style: const pw.TextStyle(fontSize: 11),
                ),
                pw.SizedBox(height: 10),
                pw.Text('Child health card',
                    style: pw.TextStyle(
                        fontSize: 10,
                        color: _brand,
                        fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
          if (data.childHealthId != null)
            pw.Column(
              children: [
                pw.Container(
                  width: 78,
                  height: 78,
                  padding: const pw.EdgeInsets.all(4),
                  color: PdfColors.white,
                  child: pw.BarcodeWidget(
                    barcode: pw.Barcode.qrCode(),
                    data: data.childHealthId!,
                    drawText: false,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(data.childHealthId!,
                    style: pw.TextStyle(
                        fontSize: 9, fontWeight: pw.FontWeight.bold)),
                pw.Text('Child Health ID',
                    style: const pw.TextStyle(fontSize: 7, color: _muted)),
              ],
            ),
        ],
      ),
    );

pw.Widget _details(ChildHealthCardPdfData data) {
  String kg(double? v) =>
      v == null ? 'Not recorded' : '${v.toStringAsFixed(2)} kg';
  String cm(double? v) =>
      v == null ? 'Not recorded' : '${v.toStringAsFixed(1)} cm';
  final items = [
    if (data.motherName != null) ('Mother', data.motherName!),
    ('Birth weight', kg(data.birthWeightKg)),
    ('Birth length', cm(data.birthLengthCm)),
    ('Place of birth', data.placeOfBirth ?? 'Not recorded'),
  ];
  return pw.Wrap(
    spacing: 24,
    runSpacing: 8,
    children: [
      for (final (label, value) in items)
        pw.SizedBox(
          width: 150,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(label,
                  style: const pw.TextStyle(fontSize: 8, color: _muted)),
              pw.SizedBox(height: 2),
              pw.Text(value, style: const pw.TextStyle(fontSize: 11)),
            ],
          ),
        ),
    ],
  );
}

pw.Widget _nextVisit(List<VaccineDoseView> next, DateTime today) {
  final late = next.first.dueDate.isBefore(today);
  return pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: _brand, width: 1),
      borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
    ),
    child: pw.Row(
      children: [
        pw.Text(late ? 'Catch up now  ' : 'Next visit  ',
            style: pw.TextStyle(
                fontSize: 11, fontWeight: pw.FontWeight.bold, color: _brand)),
        pw.Expanded(
          child: pw.Text(
            '${late ? 'overdue since ' : ''}${cardDate(next.first.dueDate)} · '
            '${next.map((d) => d.entry.doseLabel).join(', ')}',
            style: const pw.TextStyle(fontSize: 11),
          ),
        ),
      ],
    ),
  );
}

pw.Widget _sectionTitle(String text) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6),
      child: pw.Text(text,
          style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
    );

pw.Widget _cell(String text, {bool bold = false, PdfColor? color}) =>
    pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color,
        ),
      ),
    );

pw.TableRow _headRow(List<String> labels) => pw.TableRow(
      decoration: const pw.BoxDecoration(color: _tint),
      children: [for (final l in labels) _cell(l, bold: true)],
    );

pw.Widget _doseTable(List<VaccineDoseView> doses) {
  if (doses.isEmpty) {
    return pw.Text('No doses on the schedule.',
        style: const pw.TextStyle(fontSize: 9));
  }
  return pw.Table(
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: _rule, width: .5),
      bottom: pw.BorderSide(color: _rule, width: .5),
    ),
    columnWidths: const {
      0: pw.FlexColumnWidth(1.3),
      1: pw.FlexColumnWidth(1.6),
      2: pw.FlexColumnWidth(1.6),
      3: pw.FlexColumnWidth(3),
    },
    children: [
      _headRow(['Age', 'Dose', 'Date given', 'Where given · batch']),
      for (final dose in doses)
        pw.TableRow(children: [
          _cell(cardAge(dose.entry.ageInDays)),
          _cell(dose.entry.doseLabel, bold: true),
          dose.record == null
              ? _cell(doseStatusText(dose),
                  color: dose.status == VaccineDoseStatus.overdue
                      ? PdfColors.red800
                      : _muted)
              : _cell(cardDate(dose.record!.dateGiven)),
          _cell(dose.record == null
              ? ''
              : [
                  dose.record!.facilityName,
                  dose.record!.batchNumber,
                ]
                  .whereType<String>()
                  .where((s) => s.trim().isNotEmpty)
                  .join(' · ')),
        ]),
    ],
  );
}

pw.Widget _growthTable(ChildHealthCardPdfData data) {
  if (data.measurements.isEmpty) {
    return pw.Text('No measurements recorded yet.',
        style: const pw.TextStyle(fontSize: 9));
  }
  // Newest first; the most recent 12 fit on the first page with the doses.
  final rows = data.measurements.reversed.take(12).toList();
  return pw.Table(
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: _rule, width: .5),
      bottom: pw.BorderSide(color: _rule, width: .5),
    ),
    children: [
      _headRow(['Date', 'Age', 'Weight', 'Length / height', 'MUAC']),
      for (final m in rows)
        pw.TableRow(children: [
          _cell(cardDate(m.on)),
          _cell(cardAge(m.on.difference(data.dateOfBirth).inDays)),
          _cell(
              m.weightKg == null ? '' : '${m.weightKg!.toStringAsFixed(2)} kg'),
          _cell(
              m.lengthCm == null ? '' : '${m.lengthCm!.toStringAsFixed(1)} cm'),
          _cell(m.muacCm == null ? '' : '${m.muacCm!.toStringAsFixed(1)} cm'),
        ]),
    ],
  );
}
