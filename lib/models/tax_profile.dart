/// Indian financial year (April to March), e.g. 2026-27.
class FinancialYear {
  final int startYear;
  const FinancialYear(this.startYear);

  factory FinancialYear.of(DateTime d) =>
      FinancialYear(d.month >= 4 ? d.year : d.year - 1);

  /// "2026-27"
  String get label =>
      '$startYear-${((startYear + 1) % 100).toString().padLeft(2, '0')}';

  /// "01-04-2026 to 31-03-2027"
  String get range => '01-04-$startYear to 31-03-${startYear + 1}';

  FinancialYear get previous => FinancialYear(startYear - 1);
  FinancialYear get next => FinancialYear(startYear + 1);

  @override
  bool operator ==(Object other) =>
      other is FinancialYear && other.startYear == startYear;

  @override
  int get hashCode => startYear.hashCode;
}

class DeclVehicle {
  String regNo;
  String regDate; // as printed on the RC, e.g. 26-03-2002
  String type; // e.g. Articulated Vehicle

  DeclVehicle({
    this.regNo = '',
    this.regDate = '',
    this.type = 'Articulated Vehicle',
  });

  Map<String, dynamic> toMap() => {
    'regNo': regNo,
    'regDate': regDate,
    'type': type,
  };

  factory DeclVehicle.fromMap(Map<String, dynamic> m) => DeclVehicle(
    regNo: m['regNo'] ?? '',
    regDate: m['regDate'] ?? '',
    type: m['type'] ?? '',
  );
}

final panPattern = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$');
final _rcDate = RegExp(r'^\d{2}-\d{2}-\d{4}$');

const maxGoodsCarriages = 10;
const relations = ['S/o', 'D/o', 'W/o'];

/// A vehicle owner who gives the transporter's TDS non-deduction declaration.
/// PAN photo, signature and notarised copy are not here: they stay as files on the phone.
class Declarant {
  String id;
  bool isPrimary; // the business owner: their PAN goes on quotations
  String name; // as on PAN
  String relation; // S/o, D/o or W/o
  String relativeName; // father's (or husband's) name
  String pan;
  String businessName; // empty = not a proprietor
  String address;
  String mobile;
  String place;
  String jurisdiction; // assessing officer ward/circle, optional
  List<DeclVehicle> vehicles;
  String verificationText; // template: {name} {relation} {asBusiness} {fy}

  Declarant({
    this.id = '',
    this.isPrimary = false,
    this.name = '',
    this.relation = 'S/o',
    this.relativeName = '',
    this.pan = '',
    this.businessName = '',
    this.address = '',
    this.mobile = '',
    this.place = 'Chennai',
    this.jurisdiction = '',
    List<DeclVehicle>? vehicles,
    String? verificationText,
  }) : vehicles = vehicles ?? [],
       verificationText = verificationText ?? defaultVerification;

  static const defaultVerification =
      'I, {name}, {relation}{asBusiness}, do hereby declare that I am engaged in '
      'the business of plying, hiring or leasing goods carriages; that I do not own '
      'more than ten goods carriages at any time during the Financial Year {fy}; and '
      'that the particulars given above are true, correct and complete to the best '
      'of my knowledge and belief. I undertake to inform you immediately if the '
      'number of goods carriages owned by me exceeds ten during the year.';

  /// "D/o Mariadurai"
  String get relationLine => '$relation ${relativeName.trim()}';

  String verificationFor(FinancialYear fy) => verificationText
      .replaceAll('{name}', name.trim())
      .replaceAll('{relation}', relationLine)
      .replaceAll(
        '{asBusiness}',
        businessName.trim().isEmpty
            ? ''
            : ', proprietor of ${businessName.trim()}',
      )
      .replaceAll('{fy}', fy.label);

  /// Individual PANs have P as the 4th letter.
  bool get panIsIndividual => pan.length == 10 && pan[3] == 'P';

  List<DeclVehicle> get filledVehicles =>
      vehicles.where((v) => v.regNo.trim().isNotEmpty).toList();

  /// Problems that stop a declaration from being made; empty when ready.
  List<String> get problems => [
    if (name.trim().isEmpty) 'Name is missing',
    if (relativeName.trim().isEmpty) "Father's / husband's name is missing",
    if (!panPattern.hasMatch(pan)) 'PAN must look like ABCDE1234F',
    if (address.trim().isEmpty) 'Address is missing',
    if (filledVehicles.isEmpty) 'Add at least one vehicle',
    if (filledVehicles.length > maxGoodsCarriages)
      'More than $maxGoodsCarriages vehicles: not eligible under Section 393(4)',
    for (final v in filledVehicles)
      if (!_rcDate.hasMatch(v.regDate.trim()))
        'Registration date of ${v.regNo} must be DD-MM-YYYY',
  ];

  bool get isReady => problems.isEmpty;

  Map<String, dynamic> toMap() => {
    'isPrimary': isPrimary,
    'name': name,
    'relation': relation,
    'relativeName': relativeName,
    'pan': pan,
    'businessName': businessName,
    'address': address,
    'mobile': mobile,
    'place': place,
    'jurisdiction': jurisdiction,
    'vehicles': vehicles.map((v) => v.toMap()).toList(),
    'verificationText': verificationText,
    'updatedAt': DateTime.now().toIso8601String(),
  };

  factory Declarant.fromMap(String id, Map<String, dynamic> d) => Declarant(
    id: id,
    isPrimary: d['isPrimary'] ?? false,
    name: d['name'] ?? '',
    relation: relations.contains(d['relation']) ? d['relation'] : 'S/o',
    relativeName: d['relativeName'] ?? '',
    pan: d['pan'] ?? '',
    businessName: d['businessName'] ?? '',
    address: d['address'] ?? '',
    mobile: d['mobile'] ?? '',
    place: d['place'] ?? '',
    jurisdiction: d['jurisdiction'] ?? '',
    vehicles: ((d['vehicles'] as List?) ?? [])
        .map((v) => DeclVehicle.fromMap(Map<String, dynamic>.from(v)))
        .toList(),
    verificationText:
        (d['verificationText'] as String?)?.trim().isNotEmpty == true
        ? d['verificationText']
        : null,
  );
}

/// April–May reminder: shown until at least one party has the new year's declaration.
bool showDeclarationReminder(
  DateTime now,
  List<DeclarationRecord> currentYear,
) =>
    (now.month == 4 || now.month == 5) &&
    currentYear.every((r) => r.sentAt == null);

/// What was sent to one party for one financial year.
class DeclarationRecord {
  String fy;
  String partyName;
  String partyEmail;
  List<String> declarantIds; // whose declarations were included
  bool notarised;
  DateTime? sentAt;
  String sentVia;

  DeclarationRecord({
    required this.fy,
    required this.partyName,
    this.partyEmail = '',
    List<String>? declarantIds,
    this.notarised = false,
    this.sentAt,
    this.sentVia = '',
  }) : declarantIds = declarantIds ?? [];

  static String keyFor(String fy, String party) =>
      '${fy}_${party.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';

  String get key => keyFor(fy, partyName);

  Map<String, dynamic> toMap() => {
    'fy': fy,
    'partyName': partyName,
    'partyEmail': partyEmail,
    'declarantIds': declarantIds,
    'notarised': notarised,
    'sentAt': sentAt?.toIso8601String(),
    'sentVia': sentVia,
  };

  factory DeclarationRecord.fromMap(Map<String, dynamic> d) =>
      DeclarationRecord(
        fy: d['fy'] ?? '',
        partyName: d['partyName'] ?? '',
        partyEmail: d['partyEmail'] ?? '',
        declarantIds: List<String>.from(d['declarantIds'] ?? const []),
        notarised: d['notarised'] ?? false,
        sentAt: d['sentAt'] != null ? DateTime.tryParse(d['sentAt']) : null,
        sentVia: d['sentVia'] ?? '',
      );
}
