import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/trip_model.dart';
import '../models/truck_model.dart';
import '../models/memo_model.dart';
import '../models/partner_model.dart';
import '../models/quote_model.dart';
import '../models/tax_profile.dart';

class FirestoreService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final auth = FirebaseAuth.instance;

  String get uid {
    final u = auth.currentUser;
    if (u == null) {
      throw StateError('No logged-in user. Make sure to login first.');
    }
    return u.uid;
  }

  Future<void> addTruck(String truckNumber, String driverName) async {
    await _db.collection('users').doc(uid).collection('trucks').add({
      'truckNumber': truckNumber,
      'driverName': driverName,
    });
  }

  Future<void> addTrip(String truckId, TripModel trip) async {
    await _db
        .collection('users').doc(uid)
        .collection('trucks').doc(truckId)
        .collection('trips')
        .add(trip.toMap());
  }

  Future<void> updateTrip(String truckId, TripModel trip) async {
    await _db
        .collection('users').doc(uid)
        .collection('trucks').doc(truckId)
        .collection('trips').doc(trip.id)
        .update(trip.toMap());
  }

  Future<void> deleteTrip(String truckId, String tripId) async {
    await _db
        .collection('users').doc(uid)
        .collection('trucks').doc(truckId)
        .collection('trips').doc(tripId)
        .delete();
  }

  Stream<List<TripModel>> getTrips(String truckId) {
    return _db
        .collection('users').doc(uid)
        .collection('trucks').doc(truckId)
        .collection('trips')
        .snapshots()
        .map((s) => s.docs.map((d) => TripModel.fromMap(d.id, d.data())).toList());
  }

  Stream<List<TruckModel>> getTrucks() {
    return _db
        .collection('users').doc(uid)
        .collection('trucks')
        .snapshots()
        .map((s) => s.docs.map((d) => TruckModel.fromMap(d.id, d.data())).toList());
  }

  // ── Memos ──

  CollectionReference<Map<String, dynamic>> get _memos =>
      _db.collection('users').doc(uid).collection('memos');

  DocumentReference<Map<String, dynamic>> get _counters =>
      _db.collection('users').doc(uid).collection('meta').doc('counters');

  /// Saves a new memo with the next memo number (assigned in a transaction
  /// so two memos never share a number). Returns the memo with id and number.
  Future<MemoModel> createMemo(MemoModel memo) async {
    final ref = _memos.doc();
    await _db.runTransaction((tx) async {
      final counter = await tx.get(_counters);
      final next = ((counter.data()?['memoNo'] ?? 0) as num).toInt() + 1;
      memo.memoNo = next;
      memo.createdAt = DateTime.now();
      tx.set(_counters, {'memoNo': next}, SetOptions(merge: true));
      tx.set(ref, memo.toMap());
    });
    memo.id = ref.id;
    return memo;
  }

  Future<void> updateMemo(MemoModel memo) async {
    await _memos.doc(memo.id).update(memo.toMap());
  }

  Future<void> deleteMemo(String memoId) async {
    await _memos.doc(memoId).delete();
  }

  Stream<List<MemoModel>> getMemos() {
    return _memos
        .orderBy('memoNo', descending: true)
        .snapshots()
        .map((s) => s.docs.map((d) => MemoModel.fromMap(d.id, d.data())).toList());
  }

  Future<int> getNextMemoNo() async {
    final counter = await _counters.get();
    return ((counter.data()?['memoNo'] ?? 0) as num).toInt() + 1;
  }

  /// Sets the number the next new memo will get (e.g. to continue a paper series).
  Future<void> setNextMemoNo(int next) async {
    await _counters.set({'memoNo': next - 1}, SetOptions(merge: true));
  }

  // ── Quotations ──
  // Numbered by the 'quoteNo' field of the same counters doc; merge keeps memoNo intact.

  CollectionReference<Map<String, dynamic>> get _quotes =>
      _db.collection('users').doc(uid).collection('quotes');

  Future<QuoteModel> createQuote(QuoteModel quote) async {
    final ref = _quotes.doc();
    await _db.runTransaction((tx) async {
      final counter = await tx.get(_counters);
      final next = ((counter.data()?['quoteNo'] ?? 0) as num).toInt() + 1;
      quote.quoteNo = next;
      quote.createdAt = DateTime.now();
      tx.set(_counters, {'quoteNo': next}, SetOptions(merge: true));
      tx.set(ref, quote.toMap());
    });
    quote.id = ref.id;
    return quote;
  }

  Future<void> updateQuote(QuoteModel quote) async {
    await _quotes.doc(quote.id).update(quote.toMap());
  }

  Future<void> deleteQuote(String quoteId) async {
    await _quotes.doc(quoteId).delete();
  }

  Stream<List<QuoteModel>> getQuotes() {
    return _quotes
        .orderBy('quoteNo', descending: true)
        .snapshots()
        .map((s) => s.docs.map((d) => QuoteModel.fromMap(d.id, d.data())).toList());
  }

  Future<int> getNextQuoteNo() async {
    final counter = await _counters.get();
    return ((counter.data()?['quoteNo'] ?? 0) as num).toInt() + 1;
  }

  Future<void> setNextQuoteNo(int next) async {
    await _counters.set({'quoteNo': next - 1}, SetOptions(merge: true));
  }

  // ── TDS declaration (Section 393(4), formerly 194C(6)) ──

  CollectionReference<Map<String, dynamic>> get _declarants =>
      _db.collection('users').doc(uid).collection('declarants');

  CollectionReference<Map<String, dynamic>> get _declarations =>
      _db.collection('users').doc(uid).collection('declarations');

  Stream<List<Declarant>> getDeclarants() {
    return _declarants.snapshots().map((s) {
      final list = s.docs.map((d) => Declarant.fromMap(d.id, d.data())).toList();
      list.sort((a, b) => a.isPrimary == b.isPrimary
          ? a.name.compareTo(b.name)
          : (a.isPrimary ? -1 : 1));
      return list;
    });
  }

  Future<List<Declarant>> getDeclarantsOnce() => getDeclarants().first;

  /// Saves the owner; returns it with its id. Only one owner can be primary.
  Future<Declarant> saveDeclarant(Declarant d) async {
    final ref = d.id.isEmpty ? _declarants.doc() : _declarants.doc(d.id);
    final batch = _db.batch();
    if (d.isPrimary) {
      final others = await _declarants.where('isPrimary', isEqualTo: true).get();
      for (final o in others.docs) {
        if (o.id != ref.id) batch.update(o.reference, {'isPrimary': false});
      }
    }
    batch.set(ref, d.toMap());
    await batch.commit();
    d.id = ref.id;
    return d;
  }

  Future<void> deleteDeclarant(String id) => _declarants.doc(id).delete();

  Stream<List<DeclarationRecord>> getDeclarations(String fy) {
    return _declarations
        .where('fy', isEqualTo: fy)
        .snapshots()
        .map((s) => s.docs.map((d) => DeclarationRecord.fromMap(d.data())).toList());
  }

  Future<void> saveDeclaration(DeclarationRecord r) =>
      _declarations.doc(r.key).set(r.toMap());

  Future<void> deleteDeclaration(DeclarationRecord r) =>
      _declarations.doc(r.key).delete();

  // ── Partner payments (trucks hired from partners) ──
  // Trips are one flat collection with a 'month' field, so a month across all
  // partners is a single equality query (no composite index needed).

  CollectionReference<Map<String, dynamic>> get _partners =>
      _db.collection('users').doc(uid).collection('partners');

  CollectionReference<Map<String, dynamic>> get _partnerTrips =>
      _db.collection('users').doc(uid).collection('partnerTrips');

  CollectionReference<Map<String, dynamic>> get _settlements =>
      _db.collection('users').doc(uid).collection('partnerSettlements');

  Stream<List<Partner>> getPartners() => _partners.snapshots().map(
    (s) =>
        s.docs.map((d) => Partner.fromMap(d.id, d.data())).toList()..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        ),
  );

  Future<Partner> savePartner(Partner p) async {
    final ref = p.id.isEmpty ? _partners.doc() : _partners.doc(p.id);
    await ref.set(p.toMap());
    p.id = ref.id;
    return p;
  }

  /// Refuses while the partner still has trips, so no statement loses its partner.
  Future<void> deletePartner(String id) async {
    final trips = await _partnerTrips
        .where('partnerId', isEqualTo: id)
        .limit(1)
        .get();
    if (trips.docs.isNotEmpty) {
      throw StateError('This partner has trips. Delete their trips first.');
    }
    await _partners.doc(id).delete();
  }

  Stream<List<PartnerTrip>> getPartnerTripsForMonth(String month) =>
      _partnerTrips
          .where('month', isEqualTo: month)
          .snapshots()
          .map((s) => s.docs.map((d) => PartnerTrip.fromMap(d.id, d.data())).toList());

  /// All trips of one partner (vehicle suggestions in the trip form).
  Future<List<PartnerTrip>> getPartnerTripsOnce(String partnerId) async {
    final s = await _partnerTrips.where('partnerId', isEqualTo: partnerId).get();
    return s.docs.map((d) => PartnerTrip.fromMap(d.id, d.data())).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  Future<PartnerTrip> savePartnerTrip(PartnerTrip t) async {
    final ref = t.id.isEmpty ? _partnerTrips.doc() : _partnerTrips.doc(t.id);
    t.createdAt ??= DateTime.now();
    await ref.set(t.toMap());
    t.id = ref.id;
    return t;
  }

  Future<void> deletePartnerTrip(String id) => _partnerTrips.doc(id).delete();

  Stream<List<Settlement>> getSettlements(String month) => _settlements
      .where('month', isEqualTo: month)
      .snapshots()
      .map((s) => s.docs.map((d) => Settlement.fromMap(d.data())).toList());

  Stream<Settlement> getSettlement(String partnerId, String month) => _settlements
      .doc(Settlement.keyFor(partnerId, month))
      .snapshots()
      .map(
        (d) => d.exists
            ? Settlement.fromMap(d.data()!)
            : Settlement(partnerId: partnerId, month: month),
      );

  Future<void> saveSettlement(Settlement s) =>
      _settlements.doc(s.key).set(s.toMap());
}
