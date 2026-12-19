import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../models/partner_model.dart';
import '../services/firestore_service.dart';
import '../services/memo_pdf.dart' show formatRupees;
import '../services/partner_statement_pdf.dart';
import '../widgets/charge_lines_editor.dart';
import 'partner_form_screen.dart';
import 'partner_trip_form_screen.dart';

/// A trip date inside [month]: today if it is the current month, else the 1st.
DateTime tripDateIn(String month) {
  final now = DateTime.now();
  return monthKey(now) == month ? now : DateTime.parse('$month-01');
}

/// One partner's month: trips with their deductions, adjustments, payments, share.
class PartnerStatementScreen extends StatefulWidget {
  final Partner partner;
  final String month;
  final List<Partner> partners;

  const PartnerStatementScreen({
    super.key,
    required this.partner,
    required this.month,
    required this.partners,
  });

  @override
  State<PartnerStatementScreen> createState() => _PartnerStatementScreenState();
}

class _PartnerStatementScreenState extends State<PartnerStatementScreen> {
  final _service = FirestoreService();
  final _dateFmt = DateFormat('dd MMM');
  late Partner _partner = widget.partner;
  late final Stream<List<PartnerTrip>> _trips = _service
      .getPartnerTripsForMonth(widget.month)
      .map((all) => all.where((t) => t.partnerId == widget.partner.id).toList());
  late final Stream<Settlement> _settlement = _service.getSettlement(
    widget.partner.id,
    widget.month,
  );
  MonthStatement? _stmt;
  bool _sharing = false;

  List<Partner> get _partners => [
    for (final p in widget.partners) p.id == _partner.id ? _partner : p,
  ];

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? Colors.red : null),
    );
  }

  Future<void> _editPartner() async {
    final p = await Navigator.push<Partner>(
      context,
      MaterialPageRoute(builder: (_) => PartnerFormScreen(partner: _partner)),
    );
    if (p != null) {
      setState(() => _partner = p);
    } else if (mounted) {
      // Deleted (or cancelled): leave if the partner no longer exists.
      final still = await _service.getPartners().first;
      if (mounted && !still.any((x) => x.id == _partner.id)) Navigator.pop(context);
    }
  }

  void _openTrip({PartnerTrip? trip, PartnerTrip? copyFrom}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PartnerTripFormScreen(
          partners: _partners,
          partnerId: _partner.id,
          trip: trip,
          copyFrom: copyFrom,
          date: tripDateIn(widget.month),
        ),
      ),
    );
  }

  Future<void> _deleteTrip(PartnerTrip t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete trip?'),
        content: Text('${t.vehicleNo} · ${t.from} → ${t.to} · net Rs. ${formatRupees(t.net)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _service.deletePartnerTrip(t.id);
    } catch (e) {
      _toast('Could not delete: $e', error: true);
    }
  }

  void _tripActions(PartnerTrip t) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        void run(VoidCallback action) {
          Navigator.pop(ctx);
          action();
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  '${t.vehicleNo} · ${_dateFmt.format(t.date)}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text('${t.from} → ${t.to} · net Rs. ${formatRupees(t.net)}'),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Edit'),
                onTap: () => run(() => _openTrip(trip: t)),
              ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('New trip from this'),
                subtitle: const Text('Same truck, route and charges'),
                onTap: () => run(() => _openTrip(copyFrom: t)),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text('Delete', style: TextStyle(color: Colors.red)),
                onTap: () => run(() => _deleteTrip(t)),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _saveSettlement(void Function(Settlement s) change) async {
    final s = _stmt?.settlement;
    if (s == null) return;
    change(s);
    try {
      await _service.saveSettlement(s);
    } catch (e) {
      _toast('Could not save: $e', error: true);
    }
  }

  Future<void> _addAdjustment() async {
    final r = await showDialog<_Entry>(
      context: context,
      builder: (_) => const _EntryDialog(payment: false),
    );
    if (r == null) return;
    await _saveSettlement(
      (s) => s.adjustments.add(
        Adjustment(date: r.date, note: r.note, amount: r.adds ? r.amount : -r.amount),
      ),
    );
  }

  Future<void> _addPayment() async {
    final due = _stmt?.due ?? 0;
    final r = await showDialog<_Entry>(
      context: context,
      builder: (_) => _EntryDialog(payment: true, amount: due > 0 ? due : 0),
    );
    if (r == null) return;
    await _saveSettlement(
      (s) => s.payments.add(
        Payment(date: r.date, mode: r.mode, amount: r.amount, note: r.note),
      ),
    );
  }

  Future<bool> _confirmRemove(String what) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Remove $what?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
          ],
        ),
      ) ==
      true;

  Future<void> _share() async {
    final s = _stmt;
    if (s == null || s.trips.isEmpty) {
      _toast('Add a trip first');
      return;
    }
    final via = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 8, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Share ${monthLabel(widget.month)} statement',
              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.image_rounded, color: Colors.blue),
              title: const Text('Image (JPG)'),
              subtitle: const Text('Opens directly in WhatsApp chat'),
              onTap: () => Navigator.pop(ctx, 'jpg'),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.red),
              title: const Text('PDF'),
              subtitle: const Text('Best for printing and records'),
              onTap: () => Navigator.pop(ctx, 'pdf'),
            ),
            ListTile(
              leading: const Icon(Icons.print_rounded),
              title: const Text('View / Print / Save PDF'),
              onTap: () => Navigator.pop(ctx, 'print'),
            ),
          ],
        ),
      ),
    );
    if (via == null) return;
    setState(() => _sharing = true);
    try {
      switch (via) {
        case 'jpg':
          await shareStatementJpg(_partner, s);
        case 'pdf':
          await shareStatementPdf(_partner, s);
        case 'print':
          await Printing.layoutPdf(
            name: statementFileName(_partner, s.month),
            onLayout: (_) => buildStatementPdf(_partner, s),
          );
      }
    } catch (e) {
      _toast('Could not share statement: $e', error: true);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_partner.name),
            Text(monthLabel(widget.month), style: theme.textTheme.bodySmall),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Partner rates & charges',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _editPartner,
          ),
        ],
      ),
      body: StreamBuilder<List<PartnerTrip>>(
        stream: _trips,
        builder: (context, tripSnap) => StreamBuilder<Settlement>(
          stream: _settlement,
          builder: (context, setSnap) {
            final err = tripSnap.error ?? setSnap.error;
            if (err != null) return Center(child: Text('Error: $err'));
            if (!tripSnap.hasData || !setSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final s = _stmt = MonthStatement(
              partnerId: _partner.id,
              month: widget.month,
              trips: tripSnap.data!,
              settlement: setSnap.data!,
            );
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
              children: [
                _summaryCard(theme, s),
                _header(theme, 'Trips (${s.trips.length})'),
                if (s.trips.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('No trips this month. Tap "Add trip".', textAlign: TextAlign.center),
                  ),
                for (final t in s.trips)
                  _TripCard(trip: t, theme: theme, onTap: () => _tripActions(t)),
                _header(
                  theme,
                  'Adjustments',
                  action: TextButton.icon(
                    onPressed: _addAdjustment,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add'),
                  ),
                ),
                if (s.settlement.adjustments.isEmpty)
                  _muted(theme, 'e.g. diesel or cash given during the month (−), or money owed to them (+)'),
                for (final a in s.settlement.adjustments)
                  _entryTile(
                    theme,
                    icon: a.amount < 0 ? Icons.remove_circle_outline : Icons.add_circle_outline,
                    color: a.amount < 0 ? Colors.red.shade700 : Colors.green.shade700,
                    title: a.note.isEmpty ? 'Adjustment' : a.note,
                    subtitle: DateFormat('dd MMM yyyy').format(a.date),
                    amount: '${a.amount < 0 ? '- ' : '+ '}${formatRupees(a.amount.abs())}',
                    onRemove: () async {
                      if (await _confirmRemove('adjustment')) {
                        await _saveSettlement((x) => x.adjustments.remove(a));
                      }
                    },
                  ),
                _header(
                  theme,
                  'Payments',
                  action: TextButton.icon(
                    onPressed: _addPayment,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Record'),
                  ),
                ),
                if (s.settlement.payments.isEmpty) _muted(theme, 'Nothing paid yet for this month.'),
                for (final p in s.settlement.payments)
                  _entryTile(
                    theme,
                    icon: Icons.payments_outlined,
                    color: theme.colorScheme.primary,
                    title: '${p.mode.label}${p.note.isEmpty ? '' : ' · ${p.note}'}',
                    subtitle: DateFormat('dd MMM yyyy').format(p.date),
                    amount: formatRupees(p.amount),
                    onRemove: () async {
                      if (await _confirmRemove('payment')) {
                        await _saveSettlement((x) => x.payments.remove(p));
                      }
                    },
                  ),
              ],
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: () => _openTrip(),
                icon: const Icon(Icons.add_road_rounded),
                label: const Text('Add trip'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _sharing ? null : _share,
                  icon: _sharing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.share_rounded),
                  label: const Text('Share statement'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _summaryCard(ThemeData theme, MonthStatement s) {
    Widget row(String l, String v, {bool bold = false, Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(l, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null))),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null, color: color)),
        ],
      ),
    );
    final red = Colors.red.shade700, green = Colors.green.shade700;
    final pct = s.commonCommissionPct;
    return Card(
      elevation: 0,
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            row('Hire (${s.trips.length} trips)', formatRupees(s.hire)),
            row('Advance paid', '- ${formatRupees(s.advance)}'),
            row('Balance', formatRupees(s.balance), bold: true),
            if (s.additions != 0) row('Added charges', '+ ${formatRupees(s.additions)}', color: green),
            row(
              pct == null ? 'Our commission' : 'Our commission (${numText(pct)}%)',
              '- ${formatRupees(s.commission)}',
              color: red,
            ),
            if (s.chargeDeductions != 0)
              row('Mamul & other charges', '- ${formatRupees(s.chargeDeductions)}', color: red),
            if (s.discount != 0) row('Discount', '- ${formatRupees(s.discount)}', color: red),
            const Divider(),
            row('Trips total', formatRupees(s.tripsNet)),
            if (s.adjustmentsTotal != 0)
              row(
                'Adjustments',
                '${s.adjustmentsTotal < 0 ? '- ' : '+ '}${formatRupees(s.adjustmentsTotal.abs())}',
              ),
            row('Payable', 'Rs. ${formatRupees(s.payable)}', bold: true),
            if (s.paid != 0) ...[
              row('Paid', '- ${formatRupees(s.paid)}'),
              row(
                s.due > 0 ? 'Balance due' : (s.due == 0 ? 'Fully paid' : 'Paid in excess'),
                'Rs. ${formatRupees(s.due.abs())}',
                bold: true,
                color: s.due > 0 ? red : green,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(ThemeData theme, String title, {Widget? action}) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );

  Widget _muted(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
    ),
  );

  Widget _entryTile(
    ThemeData theme, {
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required String amount,
    required VoidCallback onRemove,
  }) => Card(
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 8),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: ListTile(
      leading: Icon(icon, color: color),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(amount, style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: onRemove,
          ),
        ],
      ),
    ),
  );
}

class _TripCard extends StatelessWidget {
  final PartnerTrip trip;
  final ThemeData theme;
  final VoidCallback onTap;
  const _TripCard({required this.trip, required this.theme, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = trip;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${DateFormat('dd MMM').format(t.date)} · ${t.vehicleNo}',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    'Rs. ${formatRupees(t.net)}',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '${t.from} → ${t.to}${t.refNo.isEmpty ? '' : ' · #${t.refNo}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                'Hire ${formatRupees(t.hire)} − Adv ${formatRupees(t.advance)} = '
                'Bal ${formatRupees(t.balance)}  ·  '
                'Deductions ${formatRupees(t.deductions)}'
                '${t.additions == 0 ? '' : '  ·  Added ${formatRupees(t.additions)}'}',
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Entry {
  final DateTime date;
  final String note;
  final double amount;
  final bool adds;
  final PayMode mode;
  const _Entry(this.date, this.note, this.amount, this.adds, this.mode);
}

/// Adjustment (amount with add/deduct) or payment (amount with mode).
/// Owns its controllers so they are disposed only after the dialog has closed.
class _EntryDialog extends StatefulWidget {
  final bool payment;
  final double amount;
  const _EntryDialog({required this.payment, this.amount = 0});

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  bool _adds = false;
  PayMode _mode = PayMode.cash;

  @override
  void initState() {
    super.initState();
    _amount.text = numText(widget.amount);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final amount = parseNum(_amount.text);
    return AlertDialog(
      title: Text(widget.payment ? 'Record payment' : 'Add adjustment'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_rounded),
              title: Text(DateFormat('dd MMM yyyy').format(_date)),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                );
                if (d != null) setState(() => _date = d);
              },
            ),
            if (widget.payment)
              DropdownButtonFormField<PayMode>(
                initialValue: _mode,
                decoration: const InputDecoration(labelText: 'Paid by'),
                items: [
                  for (final m in PayMode.values)
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (m) => setState(() => _mode = m ?? PayMode.cash),
              )
            else
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Deduct'), icon: Icon(Icons.remove)),
                  ButtonSegment(value: true, label: Text('Add'), icon: Icon(Icons.add)),
                ],
                selected: {_adds},
                onSelectionChanged: (s) => setState(() => _adds = s.first),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: !widget.payment,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: widget.payment ? 'Note (optional)' : 'Reason',
                hintText: widget.payment ? 'e.g. cheque no.' : 'e.g. Diesel advance',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: amount <= 0
              ? null
              : () => Navigator.pop(
                  context,
                  _Entry(_date, _note.text.trim(), amount, _adds, _mode),
                ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
