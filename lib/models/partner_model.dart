// Partner payments: trucks hired from partner transporters.
//
// Per trip:   balance    = hire - advance
//             commission = hire x commission %   (or a typed amount)
//             discount   = balance x discount %
//             net        = balance + added charges - commission - deducted charges - discount
// Per month:  payable    = sum of trip nets + adjustments;  due = payable - payments

const defaultCommissionPct = 3.0;

/// "2026-12" for any day in December 2026.
String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

DateTime monthStart(DateTime d) => DateTime(d.year, d.month);

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

DateTime _date(Object? v) =>
    (v is String ? DateTime.tryParse(v) : null) ?? DateTime(2000);

double _d(Object? v) => (v as num?)?.toDouble() ?? 0;

enum ChargeSign { deduct, add }

extension ChargeSignText on ChargeSign {
  String get label => this == ChargeSign.deduct ? 'Deduct' : 'Add';
  String get symbol => this == ChargeSign.deduct ? '-' : '+';
}

/// One charge on a trip, e.g. Loading mamul (deduct 330) or Extra (add 650).
class TripCharge {
  String label;
  ChargeSign sign;
  double amount;

  TripCharge(this.label, {this.sign = ChargeSign.deduct, this.amount = 0});

  bool get adds => sign == ChargeSign.add;

  TripCharge copy() => TripCharge(label, sign: sign, amount: amount);

  Map<String, dynamic> toMap() => {
    'label': label,
    'sign': sign.name,
    'amount': amount,
  };

  factory TripCharge.fromMap(Map<String, dynamic> m) => TripCharge(
    m['label'] ?? '',
    sign: _enumByName(ChargeSign.values, m['sign'], ChargeSign.deduct),
    amount: _d(m['amount']),
  );
}

/// The columns seen on partners' sheets; a new partner starts with these.
List<TripCharge> standardCharges() => [
  TripCharge('Loading mamul'),
  TripCharge('Unloading mamul'),
  TripCharge('Challan mamul'),
  TripCharge('TDS / Late'),
  TripCharge('Extra', sign: ChargeSign.add),
  TripCharge('Halting', sign: ChargeSign.add),
];

/// A transporter we hire trucks from. Its rates and charges prefill each new trip.
class Partner {
  String id;
  String name;
  String phone;
  String address;
  String note;
  double commissionPct;
  double discountPct; // on the balance; 0 = none
  List<TripCharge> charges; // default lines and amounts for a new trip

  Partner({
    this.id = '',
    this.name = '',
    this.phone = '',
    this.address = '',
    this.note = '',
    this.commissionPct = defaultCommissionPct,
    this.discountPct = 0,
    List<TripCharge>? charges,
  }) : charges = charges ?? standardCharges();

  Map<String, dynamic> toMap() => {
    'name': name,
    'phone': phone,
    'address': address,
    'note': note,
    'commissionPct': commissionPct,
    'discountPct': discountPct,
    'charges': charges.map((c) => c.toMap()).toList(),
    'updatedAt': DateTime.now().toIso8601String(),
  };

  factory Partner.fromMap(String id, Map<String, dynamic> d) => Partner(
    id: id,
    name: d['name'] ?? '',
    phone: d['phone'] ?? '',
    address: d['address'] ?? '',
    note: d['note'] ?? '',
    commissionPct: (d['commissionPct'] as num?)?.toDouble() ?? defaultCommissionPct,
    discountPct: _d(d['discountPct']),
    charges: d['charges'] is List
        ? (d['charges'] as List)
              .map((c) => TripCharge.fromMap(Map<String, dynamic>.from(c)))
              .toList()
        : null,
  );
}

/// One load carried by a partner's truck.
class PartnerTrip {
  String id;
  String partnerId;
  DateTime date; // loading date; decides the month it is settled in
  String vehicleNo;
  String from;
  String to;
  String refNo; // memo / LR number
  String party; // consignor, optional
  double weightTons; // 0 = fixed hire
  double ratePerTon; // 0 = fixed hire
  double hire;
  double advance;
  double commissionPct;
  double? commissionOverride; // typed amount instead of the %
  double discountPct;
  List<TripCharge> charges;
  String note;
  DateTime? createdAt;

  PartnerTrip({
    this.id = '',
    required this.partnerId,
    required this.date,
    this.vehicleNo = '',
    this.from = '',
    this.to = '',
    this.refNo = '',
    this.party = '',
    this.weightTons = 0,
    this.ratePerTon = 0,
    this.hire = 0,
    this.advance = 0,
    this.commissionPct = defaultCommissionPct,
    this.commissionOverride,
    this.discountPct = 0,
    List<TripCharge>? charges,
    this.note = '',
    this.createdAt,
  }) : charges = charges ?? [];

  /// A new trip with the partner's commission, discount and charge lines filled in.
  factory PartnerTrip.forPartner(Partner p, {required DateTime date}) =>
      PartnerTrip(
        partnerId: p.id,
        date: date,
        commissionPct: p.commissionPct,
        discountPct: p.discountPct,
        charges: p.charges.map((c) => c.copy()).toList(),
      );

  String get month => monthKey(date);

  /// Hire from weight x rate, for per-ton loads.
  double get weightHire => (weightTons * ratePerTon).roundToDouble();

  double get balance => hire - advance;

  double get percentCommission => (hire * commissionPct / 100).roundToDouble();

  double get commission => commissionOverride ?? percentCommission;

  bool get isCustomCommission => commissionOverride != null;

  double get discount => (balance * discountPct / 100).roundToDouble();

  double get additions =>
      charges.where((c) => c.adds).fold(0.0, (s, c) => s + c.amount);

  double get chargeDeductions =>
      charges.where((c) => !c.adds).fold(0.0, (s, c) => s + c.amount);

  /// Everything taken off the balance (the SUM column on the sheets).
  double get deductions => commission + chargeDeductions + discount;

  /// What we pay the partner for this trip.
  double get net => balance + additions - deductions;

  double chargeAmount(String label) => charges
      .where((c) => c.label == label)
      .fold(0.0, (s, c) => s + c.amount);

  Map<String, dynamic> toMap() => {
    'partnerId': partnerId,
    'date': date.toIso8601String(),
    'month': month,
    'vehicleNo': vehicleNo,
    'from': from,
    'to': to,
    'refNo': refNo,
    'party': party,
    'weightTons': weightTons,
    'ratePerTon': ratePerTon,
    'hire': hire,
    'advance': advance,
    'commissionPct': commissionPct,
    'commissionOverride': commissionOverride,
    'discountPct': discountPct,
    'charges': charges.map((c) => c.toMap()).toList(),
    'note': note,
    'net': net, // stored for reading in the Firestore console
    'createdAt': (createdAt ?? DateTime.now()).toIso8601String(),
    'updatedAt': DateTime.now().toIso8601String(),
  };

  factory PartnerTrip.fromMap(String id, Map<String, dynamic> d) => PartnerTrip(
    id: id,
    partnerId: d['partnerId'] ?? '',
    date: _date(d['date']),
    vehicleNo: d['vehicleNo'] ?? '',
    from: d['from'] ?? '',
    to: d['to'] ?? '',
    refNo: d['refNo'] ?? '',
    party: d['party'] ?? '',
    weightTons: _d(d['weightTons']),
    ratePerTon: _d(d['ratePerTon']),
    hire: _d(d['hire']),
    advance: _d(d['advance']),
    commissionPct: (d['commissionPct'] as num?)?.toDouble() ?? defaultCommissionPct,
    commissionOverride: (d['commissionOverride'] as num?)?.toDouble(),
    discountPct: _d(d['discountPct']),
    charges: ((d['charges'] as List?) ?? [])
        .map((c) => TripCharge.fromMap(Map<String, dynamic>.from(c)))
        .toList(),
    note: d['note'] ?? '',
    createdAt: d['createdAt'] is String ? DateTime.tryParse(d['createdAt']) : null,
  );
}

/// A month-level change to what is payable, e.g. -1,100 "Diesel advance".
class Adjustment {
  DateTime date;
  String note;
  double amount; // + adds to payable, - reduces it

  Adjustment({required this.date, this.note = '', this.amount = 0});

  Map<String, dynamic> toMap() => {
    'date': date.toIso8601String(),
    'note': note,
    'amount': amount,
  };

  factory Adjustment.fromMap(Map<String, dynamic> m) => Adjustment(
    date: _date(m['date']),
    note: m['note'] ?? '',
    amount: _d(m['amount']),
  );
}

enum PayMode { cash, bank, upi, cheque }

extension PayModeText on PayMode {
  String get label => switch (this) {
    PayMode.cash => 'Cash',
    PayMode.bank => 'Bank transfer',
    PayMode.upi => 'UPI',
    PayMode.cheque => 'Cheque',
  };
}

class Payment {
  DateTime date;
  PayMode mode;
  double amount;
  String note;

  Payment({
    required this.date,
    this.mode = PayMode.cash,
    this.amount = 0,
    this.note = '',
  });

  Map<String, dynamic> toMap() => {
    'date': date.toIso8601String(),
    'mode': mode.name,
    'amount': amount,
    'note': note,
  };

  factory Payment.fromMap(Map<String, dynamic> m) => Payment(
    date: _date(m['date']),
    mode: _enumByName(PayMode.values, m['mode'], PayMode.cash),
    amount: _d(m['amount']),
    note: m['note'] ?? '',
  );
}

/// Adjustments and payments for one partner and month.
class Settlement {
  String partnerId;
  String month;
  List<Adjustment> adjustments;
  List<Payment> payments;

  Settlement({
    required this.partnerId,
    required this.month,
    List<Adjustment>? adjustments,
    List<Payment>? payments,
  }) : adjustments = adjustments ?? [],
       payments = payments ?? [];

  static String keyFor(String partnerId, String month) => '${partnerId}_$month';

  String get key => keyFor(partnerId, month);

  Map<String, dynamic> toMap() => {
    'partnerId': partnerId,
    'month': month,
    'adjustments': adjustments.map((a) => a.toMap()).toList(),
    'payments': payments.map((p) => p.toMap()).toList(),
    'updatedAt': DateTime.now().toIso8601String(),
  };

  factory Settlement.fromMap(Map<String, dynamic> d) => Settlement(
    partnerId: d['partnerId'] ?? '',
    month: d['month'] ?? '',
    adjustments: ((d['adjustments'] as List?) ?? [])
        .map((a) => Adjustment.fromMap(Map<String, dynamic>.from(a)))
        .toList(),
    payments: ((d['payments'] as List?) ?? [])
        .map((p) => Payment.fromMap(Map<String, dynamic>.from(p)))
        .toList(),
  );
}

enum PayStatus { noTrips, due, partlyPaid, paid }

extension PayStatusText on PayStatus {
  String get label => switch (this) {
    PayStatus.noTrips => 'No trips',
    PayStatus.due => 'Due',
    PayStatus.partlyPaid => 'Part paid',
    PayStatus.paid => 'Paid',
  };
}

/// A charge column on the statement: only labels with an amount on some trip.
class ChargeColumn {
  final String label;
  final ChargeSign sign;
  const ChargeColumn(this.label, this.sign);
}

/// One partner's month: trips, totals, adjustments and payments.
class MonthStatement {
  final String partnerId;
  final String month;
  final List<PartnerTrip> trips; // oldest first
  final Settlement settlement;

  MonthStatement({
    required this.partnerId,
    required this.month,
    required List<PartnerTrip> trips,
    Settlement? settlement,
  }) : trips = [...trips]..sort((a, b) => a.date.compareTo(b.date)),
       settlement =
           settlement ?? Settlement(partnerId: partnerId, month: month);

  double _sum(double Function(PartnerTrip t) f) =>
      trips.fold(0.0, (s, t) => s + f(t));

  double get hire => _sum((t) => t.hire);
  double get advance => _sum((t) => t.advance);
  double get balance => _sum((t) => t.balance);
  double get commission => _sum((t) => t.commission);
  double get discount => _sum((t) => t.discount);
  double get additions => _sum((t) => t.additions);
  double get chargeDeductions => _sum((t) => t.chargeDeductions);
  double get deductions => _sum((t) => t.deductions);
  double get tripsNet => _sum((t) => t.net);

  double get adjustmentsTotal =>
      settlement.adjustments.fold(0.0, (s, a) => s + a.amount);

  double get payable => tripsNet + adjustmentsTotal;

  double get paid => settlement.payments.fold(0.0, (s, p) => s + p.amount);

  double get due => payable - paid;

  PayStatus get status {
    if (trips.isEmpty && settlement.adjustments.isEmpty) return PayStatus.noTrips;
    if (paid <= 0) return PayStatus.due;
    return due <= 0 ? PayStatus.paid : PayStatus.partlyPaid;
  }

  /// Added charges first (they sit next to the balance), then deductions,
  /// each in the order they first appear.
  List<ChargeColumn> get chargeColumns {
    final seen = <String>{};
    final adds = <ChargeColumn>[];
    final deducts = <ChargeColumn>[];
    for (final t in trips) {
      for (final c in t.charges) {
        if (c.amount == 0 || c.label.trim().isEmpty) continue;
        if (!seen.add('${c.sign.name}|${c.label}')) continue;
        (c.adds ? adds : deducts).add(ChargeColumn(c.label, c.sign));
      }
    }
    return [...adds, ...deducts];
  }

  double columnTotal(ChargeColumn col) => _sum(
    (t) => t.charges
        .where((c) => c.label == col.label && c.sign == col.sign)
        .fold(0.0, (s, c) => s + c.amount),
  );

  /// The single rate when every trip uses the same one, for the column header.
  double? get commonCommissionPct => trips.any((t) => t.isCustomCommission)
      ? null
      : _common((t) => t.commissionPct);
  double? get commonDiscountPct => _common((t) => t.discountPct);

  double? _common(double Function(PartnerTrip t) f) {
    if (trips.isEmpty) return null;
    final first = f(trips.first);
    return trips.every((t) => f(t) == first) ? first : null;
  }
}
