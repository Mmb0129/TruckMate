import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models/partner_model.dart';
import '../utils/amount_in_words.dart';
import 'letterhead.dart';
import 'memo_pdf.dart' show formatRupees;

const _line = PdfColor.fromInt(0xFFCFD5E3);
const _tint = PdfColor.fromInt(0xFFF1F4FA);

final _dateFmt = DateFormat('dd-MM-yy');
final _longDate = DateFormat('dd-MM-yyyy');

Uint8List? _signCache;

/// "December 2026" for "2026-12".
String monthLabel(String month) =>
    DateFormat('MMMM yyyy').format(DateTime.parse('$month-01'));

String _pct(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

String _signed(double v) =>
    v < 0 ? '- ${formatRupees(-v)}' : '+ ${formatRupees(v)}';

Future<Uint8List> buildStatementPdf(
  Partner partner,
  MonthStatement s, {
  DateTime? printedOn,
}) async {
  _signCache ??=
      (await rootBundle.load('assets/memo_sign.png')).buffer.asUint8List();
  final k = await PdfKit.load();
  final cellStyle = k.base.copyWith(fontSize: 8);
  final headStyle = k.bold.copyWith(fontSize: 7.5, color: PdfColors.white);
  final totalStyle = k.bold.copyWith(fontSize: 8);

  pw.Widget cell(String t, {pw.TextStyle? style, bool right = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        child: pw.Text(
          t,
          style: style ?? cellStyle,
          textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
        ),
      );

  String amt(double v) => v == 0 ? '-' : formatRupees(v);

  final cols = s.chargeColumns;
  final showDisc = s.discount != 0;
  final comPct = s.commonCommissionPct;
  final discPct = s.commonDiscountPct;

  // Money columns: hire, adv, bal, + adds, com, deducts, disc, net.
  final adds = cols.where((c) => c.sign == ChargeSign.add).toList();
  final deducts = cols.where((c) => c.sign == ChargeSign.deduct).toList();
  final moneyCount = 3 + adds.length + 1 + deducts.length + (showDisc ? 1 : 0) + 1;
  // Landscape A4 is 782 pt wide inside the margins; the route column gets the rest.
  final moneyW = ((782 - 176 - 110) / moneyCount).clamp(34.0, 54.0);

  final headers = <String>[
    'S.No',
    'Date',
    'Vehicle',
    'From - To',
    'Ref',
    'Hire',
    'Adv',
    'Bal',
    for (final c in adds) '+ ${c.label}',
    comPct == null ? 'Com' : 'Com ${_pct(comPct)}%',
    for (final c in deducts) c.label,
    if (showDisc) discPct == null ? 'Disc' : 'Disc ${_pct(discPct)}%',
    'Net',
  ];

  double colAmt(PartnerTrip t, ChargeColumn c) => t.charges
      .where((x) => x.label == c.label && x.sign == c.sign)
      .fold(0.0, (a, x) => a + x.amount);

  final table = pw.Table(
    border: pw.TableBorder.all(color: _line, width: 0.5),
    columnWidths: {
      0: const pw.FixedColumnWidth(26),
      1: const pw.FixedColumnWidth(42),
      2: const pw.FixedColumnWidth(66),
      3: const pw.FlexColumnWidth(),
      4: const pw.FixedColumnWidth(42),
      for (var i = 5; i < headers.length; i++) i: pw.FixedColumnWidth(moneyW),
    },
    children: [
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(color: pdfNavy),
        children: [
          for (var i = 0; i < headers.length; i++)
            cell(headers[i], style: headStyle, right: i >= 5),
        ],
      ),
      for (var i = 0; i < s.trips.length; i++)
        () {
          final t = s.trips[i];
          return pw.TableRow(
            children: [
              cell('${i + 1}'),
              cell(_dateFmt.format(t.date)),
              cell(t.vehicleNo),
              cell('${t.from} - ${t.to}'),
              cell(t.refNo),
              cell(amt(t.hire), right: true),
              cell(amt(t.advance), right: true),
              cell(amt(t.balance), right: true),
              for (final c in adds) cell(amt(colAmt(t, c)), right: true),
              cell(amt(t.commission), right: true),
              for (final c in deducts) cell(amt(colAmt(t, c)), right: true),
              if (showDisc) cell(amt(t.discount), right: true),
              cell(formatRupees(t.net), style: totalStyle, right: true),
            ],
          );
        }(),
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: _tint),
        children: [
          cell(''),
          cell(''),
          cell(''),
          cell('TOTAL (${s.trips.length} trip${s.trips.length == 1 ? '' : 's'})', style: totalStyle),
          cell(''),
          cell(amt(s.hire), style: totalStyle, right: true),
          cell(amt(s.advance), style: totalStyle, right: true),
          cell(amt(s.balance), style: totalStyle, right: true),
          for (final c in adds) cell(amt(s.columnTotal(c)), style: totalStyle, right: true),
          cell(amt(s.commission), style: totalStyle, right: true),
          for (final c in deducts) cell(amt(s.columnTotal(c)), style: totalStyle, right: true),
          if (showDisc) cell(amt(s.discount), style: totalStyle, right: true),
          cell(formatRupees(s.tripsNet), style: totalStyle, right: true),
        ],
      ),
    ],
  );

  pw.Widget sumRow(String label, String value, {bool bold = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
    child: pw.Row(
      children: [
        pw.Expanded(child: pw.Text(label, style: bold ? k.bold : k.base)),
        pw.Text(value, style: bold ? k.bold : k.base),
      ],
    ),
  );

  final payments = s.settlement.payments;
  final summary = pw.Container(
    width: 290,
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: pdfOrange, width: 0.8),
      borderRadius: pw.BorderRadius.circular(6),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        sumRow('Trips total', formatRupees(s.tripsNet)),
        for (final a in s.settlement.adjustments)
          sumRow(
            '${_dateFmt.format(a.date)}  ${a.note.isEmpty ? 'Adjustment' : a.note}',
            _signed(a.amount),
          ),
        pw.Divider(color: _line, height: 8),
        sumRow('PAYABLE', 'Rs. ${formatRupees(s.payable)}', bold: true),
        for (final p in payments)
          sumRow(
            'Paid ${_dateFmt.format(p.date)} (${p.mode.label}${p.note.isEmpty ? '' : ', ${p.note}'})',
            '- ${formatRupees(p.amount)}',
          ),
        if (payments.isNotEmpty) ...[
          pw.Divider(color: _line, height: 8),
          sumRow(
            s.due == 0 ? 'FULLY PAID' : (s.due > 0 ? 'BALANCE DUE' : 'PAID IN EXCESS'),
            'Rs. ${formatRupees(s.due.abs())}',
            bold: true,
          ),
        ],
      ],
    ),
  );

  final doc = pw.Document(title: 'Statement ${partner.name} ${monthLabel(s.month)}');
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(30, 22, 30, 20),
      header: (ctx) => ctx.pageNumber == 1
          ? pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: letterhead(k),
            )
          : pw.SizedBox(),
      footer: (ctx) => pw.Row(
        children: [
          pw.Text('This is a computer-generated statement.', style: k.small),
          pw.Spacer(),
          if (ctx.pagesCount > 1)
            pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: k.small),
        ],
      ),
      build: (_) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'PAYMENT STATEMENT',
                  style: k.bold.copyWith(fontSize: 16, color: pdfNavy),
                ),
                pw.Text(
                  'To: ${partner.name}',
                  style: k.base.copyWith(fontSize: 12),
                ),
              ],
            ),
            pw.Spacer(),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Month: ${monthLabel(s.month)}', style: k.bold),
                pw.Text(
                  'Date: ${_longDate.format(printedOn ?? DateTime.now())}',
                  style: k.base,
                ),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 8),
        table,
        pw.SizedBox(height: 10),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Net per trip = Balance (Hire - Advance)'
                    '${adds.isEmpty ? '' : ' + additions'}'
                    ' - Commission on hire'
                    '${deducts.isEmpty ? '' : ' - charges'}'
                    '${showDisc ? ' - Discount on balance' : ''}',
                    style: k.small,
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(amountInWords(s.payable), style: k.base.copyWith(color: pdfGrey)),
                ],
              ),
            ),
            pw.SizedBox(width: 16),
            pw.Inseparable(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  summary,
                  pw.SizedBox(height: 8),
                  pw.Text('For $bizName', style: k.bold),
                  pw.Image(pw.MemoryImage(_signCache!), width: 100),
                  pw.Text('Authorised Signatory', style: k.small),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
  return doc.save();
}

String statementFileName(Partner p, String month, {String ext = 'pdf'}) {
  final name = p.name.replaceAll(RegExp(r'[^\w\-]+'), '_');
  return 'Statement_${name.isEmpty ? 'Partner' : name}_$month.$ext';
}

Future<File> _writeTemp(String name, List<int> bytes) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

String _shareText(Partner p, MonthStatement s) =>
    '$bizName - Payment statement for ${monthLabel(s.month)} - '
    '${p.name}: Rs. ${formatRupees(s.payable)}';

/// Returns false when the share sheet was closed without picking an app.
Future<bool> shareStatementPdf(Partner p, MonthStatement s) async {
  final file = await _writeTemp(statementFileName(p, s.month), await buildStatementPdf(p, s));
  final r = await Share.shareXFiles(
    [XFile(file.path, mimeType: 'application/pdf')],
    text: _shareText(p, s),
  );
  return r.status != ShareResultStatus.dismissed;
}

/// First page as a JPG, which WhatsApp shows inline.
Future<bool> shareStatementJpg(Partner p, MonthStatement s) async {
  final pdf = await buildStatementPdf(p, s);
  final page = await Printing.raster(pdf, pages: [0], dpi: 170).first;
  final jpg = img.encodeJpg(page.asImage(), quality: 88);
  final file = await _writeTemp(statementFileName(p, s.month, ext: 'jpg'), jpg);
  final r = await Share.shareXFiles(
    [XFile(file.path, mimeType: 'image/jpeg')],
    text: _shareText(p, s),
  );
  return r.status != ShareResultStatus.dismissed;
}
