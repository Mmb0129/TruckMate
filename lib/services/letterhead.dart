import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

// Letterhead details, as on the visiting card.
const bizName = 'MMM Trailer Service';
const bizTagline = 'Expert in the art of Moving...';
const bizAddress = 'No. 4688/4, 12th St, MMDA Mathur, Chennai - 600068';
const bizPhones = '9384943004, 9842596918';
const bizEmail = 'mmmtrailerservice@gmail.com';
const bizWebsite = 'www.mmmtrailerservice.com';

const pdfNavy = PdfColor.fromInt(0xFF0D1B4C);
const pdfOrange = PdfColor.fromInt(0xFFF57C00);
const pdfGrey = PdfColor.fromInt(0xFF5F6368);

/// Fonts and logo shared by the quotation and declaration PDFs, loaded once.
class PdfKit {
  final Uint8List logo;
  final pw.TextStyle base; // Noto with Tamil fallback, for typed text
  final pw.TextStyle bold; // Helvetica-Bold, for fixed English labels
  final pw.TextStyle small;

  PdfKit._(this.logo, this.base, this.bold, this.small);

  static PdfKit? _cache;

  static Future<PdfKit> load() async {
    if (_cache != null) return _cache!;
    final logo = (await rootBundle.load(
      'assets/quote_logo.jpg',
    )).buffer.asUint8List();
    final font = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
    );
    final tamil = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSansTamil-Regular.ttf'),
    );
    final base = pw.TextStyle(font: font, fontFallback: [tamil], fontSize: 10);
    return _cache = PdfKit._(
      logo,
      base,
      pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 10),
      base.copyWith(fontSize: 8.5, color: pdfGrey),
    );
  }
}

pw.Widget letterhead(PdfKit k) => pw.Column(
  children: [
    pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.ClipRRect(
          horizontalRadius: 6,
          verticalRadius: 6,
          child: pw.Image(pw.MemoryImage(k.logo), width: 150),
        ),
        pw.SizedBox(width: 16),
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                bizName.toUpperCase(),
                style: k.bold.copyWith(fontSize: 17, color: pdfNavy),
              ),
              pw.Text(
                bizTagline,
                style: k.base.copyWith(fontSize: 9, color: pdfOrange),
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                bizAddress,
                style: k.small,
                textAlign: pw.TextAlign.right,
              ),
              pw.Text('Ph: $bizPhones', style: k.small),
              pw.Text('$bizEmail  |  $bizWebsite', style: k.small),
            ],
          ),
        ),
      ],
    ),
    pw.SizedBox(height: 8),
    pw.Container(height: 3, color: pdfNavy),
    pw.Container(height: 1.5, color: pdfOrange),
  ],
);
