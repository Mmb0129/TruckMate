import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:truckmate/models/tax_profile.dart';
import 'package:truckmate/services/declaration_pdf.dart';
import 'package:truckmate/services/tax_profile_service.dart'
    show cleanSignature, AttestedCopy;

Declarant _owner({String pan = 'ABCPZ1234K', List<DeclVehicle>? vehicles}) =>
    Declarant(
      id: 'o1',
      isPrimary: true,
      name: 'Test Owner',
      relation: 'S/o',
      relativeName: 'Test Father',
      pan: pan,
      businessName: 'MMM Trailer Service',
      address: 'No. 1, Test Street, Chennai - 600001',
      mobile: '9000000000',
      vehicles:
          vehicles ??
          [
            DeclVehicle(regNo: 'TN00AA0001', regDate: '01-01-2002'),
            DeclVehicle(regNo: 'TN00AA0002', regDate: '02-02-2004'),
          ],
    );

Uint8List _png(int w, int h, {required bool dark}) {
  final im = img.Image(width: w, height: h);
  img.fill(
    im,
    color: dark ? img.ColorRgb8(0, 0, 0) : img.ColorRgb8(235, 235, 230),
  );
  img.fillRect(
    im,
    x1: w ~/ 4,
    y1: h ~/ 3,
    x2: w * 3 ~/ 4,
    y2: h * 2 ~/ 3,
    color: img.ColorRgb8(90, 70, 200),
  );
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('financial year runs April to March', () {
    expect(FinancialYear.of(DateTime(2026, 3, 31)).label, '2025-26');
    expect(FinancialYear.of(DateTime(2026, 4, 1)).label, '2026-27');
    expect(
      FinancialYear.of(DateTime(2026, 11, 19)).range,
      '01-04-2026 to 31-03-2027',
    );
    expect(const FinancialYear(2099).label, '2099-00');
  });

  test('April-May reminder until something is sent for the new year', () {
    final unsent = [DeclarationRecord(fy: '2027-28', partyName: 'SKL')];
    final sent = [
      DeclarationRecord(
        fy: '2027-28',
        partyName: 'SKL',
        sentAt: DateTime(2027, 4, 3),
      ),
    ];
    expect(showDeclarationReminder(DateTime(2027, 4, 2), []), isTrue);
    expect(showDeclarationReminder(DateTime(2027, 5, 20), unsent), isTrue);
    expect(showDeclarationReminder(DateTime(2027, 4, 5), sent), isFalse);
    expect(showDeclarationReminder(DateTime(2027, 6, 1), []), isFalse);
  });

  test('PAN checks', () {
    expect(_owner().problems, isEmpty);
    expect(_owner().panIsIndividual, isTrue);
    expect(_owner(pan: 'ABCFZ1234K').panIsIndividual, isFalse); // firm
    expect(
      _owner(pan: 'abc123').problems,
      contains('PAN must look like ABCDE1234F'),
    );
  });

  test('vehicle rules: at least one, at most ten, dates DD-MM-YYYY', () {
    expect(_owner(vehicles: []).problems, contains('Add at least one vehicle'));
    final eleven = [
      for (var i = 0; i < 11; i++)
        DeclVehicle(regNo: 'TN00X$i', regDate: '01-01-2000'),
    ];
    expect(_owner(vehicles: eleven).problems.single, contains('not eligible'));
    expect(
      _owner(
        vehicles: [DeclVehicle(regNo: 'TN00X1', regDate: '2000/01/01')],
      ).problems,
      ['Registration date of TN00X1 must be DD-MM-YYYY'],
    );
    // Blank rows are ignored rather than rejected.
    expect(
      _owner(
        vehicles: [
          DeclVehicle(regNo: 'TN00X1', regDate: '01-01-2000'),
          DeclVehicle(),
        ],
      ).problems,
      isEmpty,
    );
  });

  test(
    'verification wording: proprietor clause only when a trade name is set',
    () {
      const fy = FinancialYear(2026);
      final owner = _owner();
      expect(
        owner.verificationFor(fy),
        startsWith(
          'I, Test Owner, S/o Test Father, proprietor of MMM Trailer Service, do hereby',
        ),
      );
      expect(owner.verificationFor(fy), contains('Financial Year 2026-27'));
      owner
        ..relation = 'D/o'
        ..businessName = '';
      expect(
        owner.verificationFor(fy),
        startsWith('I, Test Owner, D/o Test Father, do hereby'),
      );
    },
  );

  test('Firestore round trip and records', () {
    final back = Declarant.fromMap('x', _owner().toMap());
    expect(back.pan, 'ABCPZ1234K');
    expect(back.vehicles.length, 2);
    expect(back.isPrimary, isTrue);
    expect(Declarant.fromMap('y', {'relation': '??'}).relation, 'S/o');

    final r = DeclarationRecord(
      fy: '2026-27',
      partyName: 'S.K.L Logistics ',
      declarantIds: ['o1'],
    );
    expect(r.key, '2026-27_s_k_l_logistics');
    expect(DeclarationRecord.fromMap(r.toMap()).declarantIds, ['o1']);
  });

  test('cleaning an already-cleaned signature keeps the ink', () {
    final once = cleanSignature(_png(200, 90, dark: false));
    final twice = img.decodePng(cleanSignature(once))!;
    expect(
      twice.getPixel(twice.width ~/ 2, twice.height ~/ 2).a,
      greaterThan(200),
    );
  });

  test('signature cleaning works on dark and light backgrounds', () {
    for (final dark in [true, false]) {
      final out = img.decodePng(cleanSignature(_png(200, 90, dark: dark)))!;
      expect(out.numChannels, 4);
      expect(out.width, lessThan(200)); // cropped to the ink
      expect(out.getPixel(out.width ~/ 2, out.height ~/ 2).a, greaterThan(200));
      expect(out.getPixel(0, 0).a, 0);
    }
  });

  test('email text lists each owner with vehicles', () {
    final body = declarationEmailBody([_owner()], const FinancialYear(2026));
    expect(body, contains('Section 393(4)'));
    expect(
      body,
      contains('- Test Owner, PAN ABCPZ1234K: TN00AA0001, TN00AA0002'),
    );
    expect(
      declarationFileName(const FinancialYear(2026)),
      'TDS_Declaration_393(4)_FY2026-27.pdf',
    );
  });

  test('builds plain, stamp-paper and notarised PDFs', () async {
    // Optional real images for a local visual check (never committed).
    Uint8List? fromEnv(String k) {
      final p = Platform.environment[k];
      return p == null ? null : File(p).readAsBytesSync();
    }

    final sign = cleanSignature(
      fromEnv('DECL_SIGN') ?? _png(300, 100, dark: true),
    );
    final pan = fromEnv('DECL_PAN') ?? _png(500, 310, dark: false);
    final owner = _owner();
    final second = Declarant(
      id: 'o2',
      name: 'Second Owner',
      relation: 'D/o',
      relativeName: 'Her Father',
      pan: 'XYZPQ9876L',
      address: 'Chennai',
      vehicles: [DeclVehicle(regNo: 'TN00BB0003', regDate: '03-03-2000')],
    );
    const fy = FinancialYear(2026);
    final packs = [
      DeclarantPack(owner, sign: sign, pan: pan),
      DeclarantPack(second, sign: sign, pan: pan),
    ];

    final plain = await buildDeclarationPdf(
      packs,
      fy,
      mode: DeclMode.plain,
      date: DateTime(2026, 11, 19),
    );
    expect(plain.length, lessThan(1024 * 1024));
    final stamp = await buildDeclarationPdf(
      [DeclarantPack(owner)],
      fy,
      mode: DeclMode.stampPaper,
    );
    expect(stamp.length, greaterThan(1000));

    // A notarised scan that is a PDF goes through the rasterizer.
    var rasterized = false;
    final notarised = await buildDeclarationPdf(
      [
        DeclarantPack(
          owner,
          pan: pan,
          attested: AttestedCopy(stamp, true, DateTime(2026)),
        ),
      ],
      fy,
      mode: DeclMode.notarised,
      rasterize: (_) async {
        rasterized = true;
        return [_png(600, 840, dark: false)];
      },
    );
    expect(rasterized, isTrue);
    expect(notarised.length, greaterThan(1000));

    final out = Platform.environment['DECL_PDF_OUT'];
    if (out != null) {
      await File(out).writeAsBytes(plain);
      await File(out.replaceAll('.pdf', '_stamp.pdf')).writeAsBytes(stamp);
    }
  });
}
