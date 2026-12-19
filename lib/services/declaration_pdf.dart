import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models/tax_profile.dart';
import 'letterhead.dart';
import 'tax_profile_service.dart' show AttestedCopy;

enum DeclMode {
  /// Typed declaration with the signature image (self-declaration).
  plain,

  /// Blank top for printing on stamp paper; signed in ink, then notarised.
  stampPaper,

  /// The notarised copy (photo/scan) added by the user.
  notarised,
}

/// One owner's declaration with the images stored on the phone.
class DeclarantPack {
  final Declarant d;
  final Uint8List? sign;
  final Uint8List? pan;
  final AttestedCopy? attested;
  const DeclarantPack(this.d, {this.sign, this.pan, this.attested});
}

const declTitle = 'DECLARATION FOR NON-DEDUCTION OF TAX AT SOURCE';
const declSection =
    'Under Section 393(4) of the Income-tax Act, 2025 '
    '(corresponding to Section 194C(6) of the Income-tax Act, 1961)';

String declPreamble(FinancialYear fy) =>
    'To be furnished to the payer by a transporter engaged in the business of '
    'plying, hiring or leasing goods carriages and not owning more than ten goods '
    'carriages at any time during the Financial Year ${fy.label} (${fy.range}).';

// Space left at the top for the stamp paper's printed design.
const _stampTopGap = 240.0;
const _line = PdfColor.fromInt(0xFFB8C0D4);

final _dateFmt = DateFormat('dd-MM-yyyy');

/// Builds one PDF with, for each owner, the declaration page(s) then the PAN copy.
/// [rasterize] turns a scanned PDF into page images (Printing.raster on the phone).
Future<Uint8List> buildDeclarationPdf(
  List<DeclarantPack> packs,
  FinancialYear fy, {
  required DeclMode mode,
  DateTime? date,
  Future<List<Uint8List>> Function(Uint8List pdf)? rasterize,
}) async {
  final k = await PdfKit.load();
  final doc = pw.Document(title: 'TDS Declaration FY ${fy.label}');
  final day = _dateFmt.format(date ?? DateTime.now());

  for (final p in packs) {
    if (mode == DeclMode.notarised && p.attested != null) {
      final pages = p.attested!.isPdf
          ? await (rasterize ?? _raster)(p.attested!.bytes)
          : [p.attested!.bytes];
      for (final img in pages) {
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(18),
            build: (_) => pw.Center(
              child: pw.Image(pw.MemoryImage(img), fit: pw.BoxFit.contain),
            ),
          ),
        );
      }
    } else {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.fromLTRB(
            44,
            mode == DeclMode.stampPaper ? _stampTopGap : 30,
            44,
            30,
          ),
          build: (_) => _declarationPage(
            k,
            p,
            fy,
            day,
            withLetterhead:
                mode == DeclMode.plain && p.d.businessName.trim().isNotEmpty,
            withSignImage: mode == DeclMode.plain,
            compact: mode == DeclMode.stampPaper,
          ),
        ),
      );
    }
    if (p.pan != null) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(48),
          build: (_) => _panPage(k, p),
        ),
      );
    }
  }
  return doc.save();
}

Future<List<Uint8List>> _raster(Uint8List pdf) async => [
  await for (final page in Printing.raster(pdf, dpi: 150)) await page.toPng(),
];

pw.Widget _declarationPage(
  PdfKit k,
  DeclarantPack p,
  FinancialYear fy,
  String day, {
  required bool withLetterhead,
  required bool withSignImage,
  bool compact = false,
}) {
  final d = p.d;
  final size = compact ? 9.5 : 10.5;
  final gap = compact ? 0.6 : 1.0;
  final base = k.base.copyWith(fontSize: size, lineSpacing: compact ? 1 : 2);
  final bold = k.bold.copyWith(fontSize: size);
  final value = k.base.copyWith(
    fontSize: size + 0.5,
  ); // typed values may be Tamil

  pw.Widget cell(String t, {pw.TextStyle? style, pw.TextAlign? align}) =>
      pw.Padding(
        padding: pw.EdgeInsets.symmetric(
          horizontal: 6,
          vertical: compact ? 2.5 : 5,
        ),
        child: pw.Text(t, style: style ?? base, textAlign: align),
      );

  String orDash(String s) => s.trim().isEmpty ? '-' : s.trim();

  final fields = [
    ['Name of the owner (as per PAN)', d.name],
    ["Father's / Husband's name", d.relativeName],
    ['PAN', d.pan],
    ['Address', d.address],
    ['Trade name (if any)', orDash(d.businessName)],
    ['Mobile', orDash(d.mobile)],
    ['If assessed to tax, assessment jurisdiction', orDash(d.jurisdiction)],
  ];

  final vehicles = d.filledVehicles;

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      if (withLetterhead) ...[letterhead(k), pw.SizedBox(height: 14)],
      pw.Center(
        child: pw.Text(
          declTitle,
          style: bold.copyWith(
            fontSize: 13,
            decoration: pw.TextDecoration.underline,
          ),
        ),
      ),
      pw.SizedBox(height: 4),
      pw.Center(
        child: pw.Text(
          declSection,
          style: k.small.copyWith(fontSize: 9),
          textAlign: pw.TextAlign.center,
        ),
      ),
      pw.SizedBox(height: 10 * gap),
      pw.Text(declPreamble(fy), style: base, textAlign: pw.TextAlign.justify),
      pw.SizedBox(height: 10 * gap),
      pw.Table(
        columnWidths: {
          0: const pw.FixedColumnWidth(24),
          1: const pw.FixedColumnWidth(190),
          2: const pw.FlexColumnWidth(),
        },
        children: [
          for (var i = 0; i < fields.length; i++)
            pw.TableRow(
              children: [
                cell('${i + 1}.'),
                cell(fields[i][0]),
                cell(': ${fields[i][1]}', style: value),
              ],
            ),
        ],
      ),
      pw.SizedBox(height: 6),
      pw.Text(
        '${fields.length + 1}. Particulars of the goods carriages owned during the '
        'Financial Year ${fy.label}:',
        style: base,
      ),
      pw.SizedBox(height: 6),
      pw.Table(
        border: pw.TableBorder.all(color: _line, width: 0.7),
        columnWidths: {
          0: const pw.FixedColumnWidth(40),
          1: const pw.FlexColumnWidth(3),
          2: const pw.FlexColumnWidth(3),
          3: const pw.FlexColumnWidth(3),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFF1F4FA),
            ),
            children: [
              cell('S.No', style: bold, align: pw.TextAlign.center),
              cell('Registration Number', style: bold),
              cell('Vehicle Type', style: bold),
              cell('Date of Registration', style: bold),
            ],
          ),
          for (var i = 0; i < vehicles.length; i++)
            pw.TableRow(
              children: [
                cell('${i + 1}', align: pw.TextAlign.center),
                cell(vehicles[i].regNo.toUpperCase(), style: bold),
                cell(orDash(vehicles[i].type)),
                cell(vehicles[i].regDate),
              ],
            ),
        ],
      ),
      pw.SizedBox(height: 14 * gap),
      pw.Center(
        child: pw.Text(
          'VERIFICATION',
          style: bold.copyWith(decoration: pw.TextDecoration.underline),
        ),
      ),
      pw.SizedBox(height: 6),
      pw.Text(
        d.verificationFor(fy),
        style: base,
        textAlign: pw.TextAlign.justify,
      ),
      pw.SizedBox(height: 18 * gap),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Place : ${orDash(d.place)}', style: base),
              pw.Text('Date   : $day', style: base),
            ],
          ),
          pw.Spacer(),
          pw.Column(
            children: [
              if (withSignImage && p.sign != null)
                pw.Image(pw.MemoryImage(p.sign!), height: 42)
              else
                pw.SizedBox(height: 42),
              pw.Container(width: 170, height: 0.7, color: PdfColors.grey600),
              pw.SizedBox(height: 3),
              pw.Text('(Signature)', style: k.small),
              pw.Text(d.name, style: value),
              if (d.businessName.trim().isNotEmpty)
                pw.Text('Proprietor, ${d.businessName.trim()}', style: k.small),
            ],
          ),
        ],
      ),
    ],
  );
}

pw.Widget _panPage(PdfKit k, DeclarantPack p) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.center,
  children: [
    pw.Text('COPY OF PAN CARD', style: k.bold.copyWith(fontSize: 13)),
    pw.SizedBox(height: 4),
    pw.Text(
      '${p.d.name}  ·  PAN ${p.d.pan}',
      style: k.small.copyWith(fontSize: 10),
    ),
    pw.SizedBox(height: 20),
    pw.Container(
      width: 380,
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _line)),
      child: pw.Image(pw.MemoryImage(p.pan!), fit: pw.BoxFit.contain),
    ),
    pw.SizedBox(height: 24),
    pw.Text('Self-attested', style: k.bold),
    if (p.sign != null) pw.Image(pw.MemoryImage(p.sign!), height: 42),
    pw.Text(p.d.name, style: k.base),
  ],
);

String declarationFileName(FinancialYear fy) =>
    'TDS_Declaration_393(4)_FY${fy.label}.pdf';

String declarationEmailSubject(FinancialYear fy) =>
    'TDS non-deduction declaration u/s 393(4) - FY ${fy.label} - $bizName';

String declarationEmailBody(List<Declarant> owners, FinancialYear fy) => [
  'Dear Sir/Madam,',
  '',
  'Please find attached our declaration for non-deduction of tax at source under '
      'Section 393(4) of the Income-tax Act, 2025 (corresponding to Section 194C(6) '
      'of the Income-tax Act, 1961) for the Financial Year ${fy.label}, along with '
      'a copy of the PAN card.',
  '',
  for (final o in owners)
    '- ${o.name}, PAN ${o.pan}: ${o.filledVehicles.map((v) => v.regNo.toUpperCase()).join(', ')}',
  '',
  'Kindly make freight/hire payments without TDS deduction for this financial year.',
  '',
  'Regards,',
  bizName,
  'Ph: $bizPhones',
].join('\n');

Future<File> _writeTemp(String name, List<int> bytes) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

/// Share sheet (WhatsApp etc.). False when the user closed it without choosing an app.
Future<bool> shareDeclaration(Uint8List pdf, FinancialYear fy) async {
  final file = await _writeTemp(declarationFileName(fy), pdf);
  final r = await Share.shareXFiles([
    XFile(file.path, mimeType: 'application/pdf'),
  ], text: 'TDS declaration u/s 393(4) for FY ${fy.label} - $bizName');
  return r.status != ShareResultStatus.dismissed;
}

/// Gmail pre-filled with the PDF; falls back to the share sheet without a mail app.
Future<bool> emailDeclaration(
  Uint8List pdf,
  FinancialYear fy,
  List<Declarant> owners, {
  String to = '',
}) async {
  final file = await _writeTemp(declarationFileName(fy), pdf);
  try {
    await FlutterEmailSender.send(
      Email(
        subject: declarationEmailSubject(fy),
        body: declarationEmailBody(owners, fy),
        recipients: [if (to.isNotEmpty) to],
        cc: const [bizEmail],
        attachmentPaths: [file.path],
      ),
    );
    return true;
  } on FlutterEmailSenderNotAvailableException {
    final r = await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/pdf')],
      subject: declarationEmailSubject(fy),
      text: declarationEmailBody(owners, fy),
    );
    return r.status != ShareResultStatus.dismissed;
  }
}
