import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:truckmate/models/partner_model.dart';
import 'package:truckmate/services/partner_statement_pdf.dart';

// The expected figures below are copied from the partners' own sheets
// (TN30F0559 April 2022, RPM Transport, AML Trailer Service).

PartnerTrip trip(
  double hire,
  double advance, {
  double pct = 3,
  double loading = 0,
  double unloading = 0,
  double challan = 0,
  double extra = 0,
  double discountPct = 0,
  DateTime? date,
}) => PartnerTrip(
  partnerId: 'p1',
  date: date ?? DateTime(2022, 4, 10),
  hire: hire,
  advance: advance,
  commissionPct: pct,
  discountPct: discountPct,
  charges: [
    TripCharge('Loading mamul', amount: loading),
    TripCharge('Unloading mamul', amount: unloading),
    TripCharge('Challan mamul', amount: challan),
    TripCharge('Extra', sign: ChargeSign.add, amount: extra),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new partner: 3% commission and the usual sheet columns', () {
    final p = Partner(name: 'RPM Transport');
    expect(p.commissionPct, 3);
    expect(p.discountPct, 0);
    expect(p.charges.map((c) => c.label), [
      'Loading mamul',
      'Unloading mamul',
      'Challan mamul',
      'TDS / Late',
      'Extra',
      'Halting',
    ]);
    final t = PartnerTrip.forPartner(p..id = 'x', date: DateTime(2026, 12, 1));
    expect(t.partnerId, 'x');
    expect(t.commissionPct, 3);
    // The trip gets its own copy of the lines, not the partner's.
    t.charges.first.amount = 500;
    expect(p.charges.first.amount, 0);
  });

  test('TN30F0559 sheet, April 2022: every row and the total', () {
    // hire, advance, extra, loading, unloading, printed net
    final rows = [
      [14000, 7000, 0, 380, 0, 6200],
      [11000, 6000, 0, 330, 0, 4340],
      [11000, 6500, 650, 330, 0, 4490],
      [9000, 4000, 0, 280, 200, 4250],
      [12000, 6000, 0, 330, 240, 5070],
      [12000, 6000, 0, 330, 240, 5070],
      [13000, 6000, 0, 330, 280, 6000],
      [3000, 1000, 0, 80, 80, 1750],
      [3000, 1000, 0, 80, 80, 1750],
      [11000, 6000, 0, 330, 200, 4140],
      for (var i = 0; i < 5; i++) [12000, 6000, 0, 330, 240, 5070],
      [14000, 7000, 0, 380, 280, 5920],
      [13000, 7000, 0, 330, 240, 5040],
    ];
    final trips = [
      for (final r in rows)
        trip(
          r[0].toDouble(),
          r[1].toDouble(),
          extra: r[2].toDouble(),
          loading: r[3].toDouble(),
          unloading: r[4].toDouble(),
        ),
    ];
    for (var i = 0; i < rows.length; i++) {
      expect(trips[i].net, rows[i][5], reason: 'row ${i + 1}');
    }
    // Row 1: COM 420 and SUM 800 as printed.
    expect(trips[0].commission, 420);
    expect(trips[0].deductions, 800);

    final s = MonthStatement(
      partnerId: 'p1',
      month: '2022-04',
      trips: trips,
      settlement: Settlement(
        partnerId: 'p1',
        month: '2022-04',
        adjustments: [Adjustment(date: DateTime(2022, 4, 30), amount: -1100)],
      ),
    );
    expect(s.tripsNet, 79370);
    expect(s.payable, 78270);
    expect(s.status, PayStatus.due);

    s.settlement.payments.add(
      Payment(date: DateTime(2022, 5, 2), mode: PayMode.cash, amount: 78270),
    );
    expect(s.due, 0);
    expect(s.status, PayStatus.paid);
  });

  test('RPM Transport: 4% commission, 4% discount on balance', () {
    final t = trip(22000, 17000, pct: 4, loading: 500, challan: 150, discountPct: 4);
    expect(t.balance, 5000);
    expect(t.commission, 880);
    expect(t.discount, 200);
    expect(t.net, 3270);
  });

  test('AML Trailer Service: 8 trips plus a 4,000 adjustment', () {
    final rows = [
      [14000, 12000, 250, 1280],
      [24000, 22000, 400, 830],
      [16000, 14000, 300, 1170],
      [15000, 13100, 300, 1100],
      [11000, 9000, 200, 1420],
      [20000, 15000, 300, 4050],
      [20000, 15000, 300, 4050],
      [10000, 8000, 200, 1450],
    ];
    final trips = [
      for (final r in rows)
        trip(r[0].toDouble(), r[1].toDouble(), loading: r[2].toDouble(), challan: 50),
    ];
    for (var i = 0; i < rows.length; i++) {
      expect(trips[i].net, rows[i][3], reason: 'row ${i + 1}');
    }
    final s = MonthStatement(
      partnerId: 'p1',
      month: '2026-11',
      trips: trips,
      settlement: Settlement(
        partnerId: 'p1',
        month: '2026-11',
        adjustments: [Adjustment(date: DateTime(2026, 12, 10), note: 'Paid to third party', amount: 4000)],
      ),
    );
    expect(s.tripsNet, 15350);
    expect(s.payable, 19350);
  });

  test('per-ton hire: 40 T x 1,600', () {
    final t = PartnerTrip(partnerId: 'p', date: DateTime(2026, 12, 10), weightTons: 40, ratePerTon: 1600);
    expect(t.weightHire, 64000);
  });

  test('typed commission amount replaces the %', () {
    final t = trip(14000, 7000);
    expect(t.commission, 420);
    t.commissionOverride = 500;
    expect(t.isCustomCommission, isTrue);
    expect(t.commission, 500);
    expect(t.net, 7000 - 500);
  });

  test('part payment and overpayment', () {
    final s = MonthStatement(
      partnerId: 'p',
      month: '2026-12',
      trips: [trip(12000, 6000, loading: 330, unloading: 240)], // net 5070
      settlement: Settlement(
        partnerId: 'p',
        month: '2026-12',
        payments: [Payment(date: DateTime(2026, 12, 20), amount: 3000)],
      ),
    );
    expect(s.due, 2070);
    expect(s.status, PayStatus.partlyPaid);
    s.settlement.payments.add(Payment(date: DateTime(2026, 12, 21), amount: 3000));
    expect(s.due, -930);
    expect(s.status, PayStatus.paid);
    expect(MonthStatement(partnerId: 'p', month: '2026-12', trips: []).status, PayStatus.noTrips);
  });

  test('statement columns: only charges that were used, additions first', () {
    final s = MonthStatement(
      partnerId: 'p',
      month: '2022-04',
      trips: [
        trip(11000, 6500, extra: 650, loading: 330, date: DateTime(2022, 4, 2)),
        trip(9000, 4000, loading: 280, unloading: 200, date: DateTime(2022, 4, 1)),
      ],
    );
    expect(s.trips.first.hire, 9000, reason: 'sorted oldest first');
    expect(s.chargeColumns.map((c) => '${c.sign.symbol}${c.label}'), [
      '+Extra',
      '-Loading mamul',
      '-Unloading mamul',
    ]);
    expect(s.columnTotal(s.chargeColumns[1]), 610);
    expect(s.commonCommissionPct, 3);
    s.trips.first.commissionOverride = 100;
    expect(s.commonCommissionPct, isNull);
  });

  test('month key follows the loading date', () {
    final t = trip(1, 0, date: DateTime(2026, 3, 31));
    expect(t.month, '2026-03');
    t.date = DateTime(2026, 4, 1);
    expect(t.month, '2026-04');
    expect(monthLabel('2026-12'), 'December 2026');
  });

  test('Firestore round trip', () {
    final p = Partner(name: 'AML', phone: '98', commissionPct: 4, discountPct: 2);
    final p2 = Partner.fromMap('id1', p.toMap());
    expect(p2.name, 'AML');
    expect(p2.commissionPct, 4);
    expect(p2.discountPct, 2);
    expect(p2.charges.length, 6);
    expect(p2.charges[4].sign, ChargeSign.add);

    final t = trip(22000, 17000, pct: 4, loading: 500, challan: 150, discountPct: 4)
      ..vehicleNo = 'TN04AK0779'
      ..commissionOverride = 900;
    final m = t.toMap();
    expect(m['month'], '2022-04');
    final t2 = PartnerTrip.fromMap('t1', m);
    expect(t2.vehicleNo, 'TN04AK0779');
    expect(t2.commissionOverride, 900);
    expect(t2.net, t.net);

    final st = Settlement(
      partnerId: 'p',
      month: '2026-12',
      adjustments: [Adjustment(date: DateTime(2026, 12, 30), note: 'Diesel', amount: -1100)],
      payments: [Payment(date: DateTime(2027, 1, 2), mode: PayMode.upi, amount: 5000)],
    );
    final st2 = Settlement.fromMap(st.toMap());
    expect(st2.key, 'p_2026-12');
    expect(st2.adjustments.single.amount, -1100);
    expect(st2.payments.single.mode, PayMode.upi);
  });

  test('old or partial documents still load', () {
    final t = PartnerTrip.fromMap('x', {'hire': 1000});
    expect(t.commissionPct, 3);
    expect(t.date.year, 2000); // missing date does not crash the list
    expect(t.charges, isEmpty);
    expect(Partner.fromMap('y', {}).charges.length, 6);
    expect(Settlement.fromMap({}).payments, isEmpty);
  });

  test('builds the statement PDF', () async {
    final p = Partner(id: 'p', name: 'RPM Transport');
    final s = MonthStatement(
      partnerId: 'p',
      month: '2026-10',
      trips: [
        trip(22000, 17000, pct: 4, loading: 500, challan: 150, discountPct: 4, date: DateTime(2026, 10, 26))
          ..vehicleNo = 'TN04AK0779'
          ..from = 'Naidupet'
          ..to = 'Satyavedu',
        trip(11000, 6500, extra: 650, loading: 330, date: DateTime(2026, 10, 28))
          ..vehicleNo = 'TN30F0559'
          ..from = 'Irungattukottai'
          ..to = 'Manali',
      ],
      settlement: Settlement(
        partnerId: 'p',
        month: '2026-10',
        adjustments: [Adjustment(date: DateTime(2026, 10, 30), note: 'Diesel advance', amount: -1100)],
        payments: [Payment(date: DateTime(2026, 11, 12), mode: PayMode.bank, amount: 3000)],
      ),
    );
    final bytes = await buildStatementPdf(p, s, printedOn: DateTime(2026, 11, 12));
    expect(bytes.length, greaterThan(10000));
    expect(statementFileName(p, s.month), 'Statement_RPM_Transport_2026-10.pdf');

    // Set PARTNER_PDF_OUT to save the sample for a visual check.
    final out = Platform.environment['PARTNER_PDF_OUT'];
    if (out != null) await File(out).writeAsBytes(bytes);
  });
}
