import 'package:flutter/material.dart';

import '../models/partner_model.dart';
import '../services/firestore_service.dart';
import '../services/memo_pdf.dart' show formatRupees;
import '../services/partner_statement_pdf.dart' show monthLabel;
import 'partner_form_screen.dart';
import 'partner_statement_screen.dart';
import 'partner_trip_form_screen.dart';

/// Month view of trucks hired from partners: what each partner is owed and
/// what is still due. Tap a partner for its statement.
class PartnerPaymentsScreen extends StatefulWidget {
  const PartnerPaymentsScreen({super.key});

  @override
  State<PartnerPaymentsScreen> createState() => _PartnerPaymentsScreenState();
}

class _PartnerPaymentsScreenState extends State<PartnerPaymentsScreen> {
  final _service = FirestoreService();
  late final Stream<List<Partner>> _partnersStream = _service.getPartners();
  DateTime _month = monthStart(DateTime.now());
  late Stream<List<PartnerTrip>> _trips;
  late Stream<List<Settlement>> _settlements;
  List<Partner> _partners = [];

  String get _key => monthKey(_month);

  @override
  void initState() {
    super.initState();
    _listenMonth();
  }

  void _listenMonth() {
    _trips = _service.getPartnerTripsForMonth(_key);
    _settlements = _service.getSettlements(_key);
  }

  void _shiftMonth(int by) => setState(() {
    _month = DateTime(_month.year, _month.month + by);
    _listenMonth();
  });

  Future<Partner?> _openPartner([Partner? p]) => Navigator.push<Partner>(
    context,
    MaterialPageRoute(builder: (_) => PartnerFormScreen(partner: p)),
  );

  Future<void> _addTrip() async {
    if (_partners.isEmpty) {
      final p = await _openPartner();
      if (p == null || !mounted) return;
      _partners = [p];
    }
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PartnerTripFormScreen(
          partners: _partners,
          date: tripDateIn(_key),
        ),
      ),
    );
  }

  void _openStatement(Partner p) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PartnerStatementScreen(
        partner: p,
        month: _key,
        partners: _partners,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCurrent = _key == monthKey(DateTime.now());
    return Scaffold(
      appBar: AppBar(
        title: const Text('Partner Payments'),
        actions: [
          IconButton(
            tooltip: 'Add partner',
            icon: const Icon(Icons.person_add_alt_1_rounded),
            onPressed: () => _openPartner(),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Previous month',
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: () => _shiftMonth(-1),
                  ),
                  Expanded(
                    child: Text(
                      monthLabel(_key),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: isCurrent ? null : () => _shiftMonth(1),
                  ),
                ],
              ),
            ),
            Expanded(
              child: StreamBuilder<List<Partner>>(
                stream: _partnersStream,
                builder: (context, pSnap) => StreamBuilder<List<PartnerTrip>>(
                  stream: _trips,
                  builder: (context, tSnap) => StreamBuilder<List<Settlement>>(
                    stream: _settlements,
                    builder: (context, sSnap) {
                      final err = pSnap.error ?? tSnap.error ?? sSnap.error;
                      if (err != null) return Center(child: Text('Error: $err'));
                      if (!pSnap.hasData || !tSnap.hasData || !sSnap.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      _partners = pSnap.data!;
                      return _body(theme, tSnap.data!, sSnap.data!);
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addTrip,
        icon: const Icon(Icons.add_road_rounded),
        label: const Text('Add Trip'),
      ),
    );
  }

  Widget _body(ThemeData theme, List<PartnerTrip> trips, List<Settlement> settlements) {
    if (_partners.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.handshake_rounded, size: 56, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              const Text(
                'Add the partners you hire trucks from.\n'
                'Each trip then shows our commission and the balance to pay them.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _openPartner(),
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Add partner'),
              ),
            ],
          ),
        ),
      );
    }

    final statements = [
      for (final p in _partners)
        (
          p,
          MonthStatement(
            partnerId: p.id,
            month: _key,
            trips: trips.where((t) => t.partnerId == p.id).toList(),
            settlement: settlements.where((s) => s.partnerId == p.id).firstOrNull,
          ),
        ),
    ];
    final active = statements.where((e) => e.$2.status != PayStatus.noTrips).toList()
      ..sort((a, b) => b.$2.due.compareTo(a.$2.due));
    final idle = statements.where((e) => e.$2.status == PayStatus.noTrips).toList();

    double sum(double Function(MonthStatement s) f) =>
        active.fold(0.0, (a, e) => a + f(e.$2));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
      children: [
        Card(
          elevation: 0,
          color: theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                _stat(theme, 'Trips', '${sum((s) => s.trips.length.toDouble()).toInt()}'),
                _stat(theme, 'Our commission', formatRupees(sum((s) => s.commission))),
                _stat(theme, 'Payable', formatRupees(sum((s) => s.payable))),
                _stat(theme, 'Due', formatRupees(sum((s) => s.due > 0 ? s.due : 0))),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final (p, s) in active)
          _PartnerCard(partner: p, stmt: s, theme: theme, onTap: () => _openStatement(p)),
        if (idle.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
            child: Text(
              'No trips in ${monthLabel(_key)}',
              style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          for (final (p, s) in idle)
            _PartnerCard(partner: p, stmt: s, theme: theme, onTap: () => _openStatement(p)),
        ],
      ],
    );
  }

  Widget _stat(ThemeData theme, String label, String value) => Expanded(
    child: Column(
      children: [
        FittedBox(
          child: Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        Text(label, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
      ],
    ),
  );
}

class _PartnerCard extends StatelessWidget {
  final Partner partner;
  final MonthStatement stmt;
  final ThemeData theme;
  final VoidCallback onTap;

  const _PartnerCard({
    required this.partner,
    required this.stmt,
    required this.theme,
    required this.onTap,
  });

  Color get _color => switch (stmt.status) {
    PayStatus.noTrips => Colors.grey,
    PayStatus.due => Colors.red,
    PayStatus.partlyPaid => Colors.orange,
    PayStatus.paid => Colors.green,
  };

  @override
  Widget build(BuildContext context) {
    final s = stmt;
    final idle = s.status == PayStatus.noTrips;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: theme.colorScheme.secondaryContainer,
                child: Text(
                  partner.name.isEmpty ? '?' : partner.name[0].toUpperCase(),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      partner.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      idle
                          ? 'Commission ${_pct(partner.commissionPct)}%'
                          : '${s.trips.length} trip${s.trips.length == 1 ? '' : 's'} · '
                                'commission ${formatRupees(s.commission)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (!idle)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Rs. ${formatRupees(s.status == PayStatus.paid ? s.payable : s.due)}',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: _color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        s.status.label,
                        style: TextStyle(fontSize: 11, color: _color, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _pct(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
}
