import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/partner_model.dart';
import '../services/firestore_service.dart';
import '../services/memo_pdf.dart' show formatRupees;
import '../widgets/charge_lines_editor.dart';

/// Add or edit one trip done by a partner's truck. Every value is editable;
/// commission %, discount % and charge lines start from the partner's defaults.
class PartnerTripFormScreen extends StatefulWidget {
  final List<Partner> partners;
  final String? partnerId;
  final PartnerTrip? trip; // editing
  final PartnerTrip? copyFrom; // "New trip from this"
  final DateTime? date;

  const PartnerTripFormScreen({
    super.key,
    required this.partners,
    this.partnerId,
    this.trip,
    this.copyFrom,
    this.date,
  });

  @override
  State<PartnerTripFormScreen> createState() => _PartnerTripFormScreenState();
}

class _PartnerTripFormScreenState extends State<PartnerTripFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _service = FirestoreService();
  final _dateFmt = DateFormat('dd MMM yyyy');
  final _shortDate = DateFormat('dd-MM-yy');

  String? _partnerId;
  late DateTime _date;
  final _vehicle = TextEditingController();
  final _ref = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _party = TextEditingController();
  final _weight = TextEditingController();
  final _rate = TextEditingController();
  final _hire = TextEditingController();
  final _advance = TextEditingController();
  final _commPct = TextEditingController();
  final _commAmt = TextEditingController();
  final _discPct = TextEditingController();
  final _note = TextEditingController();
  final _vehicleFocus = FocusNode();
  final List<ChargeLineRow> _rows = [];

  // Hire follows weight x rate, and commission follows the %, until typed over.
  bool _hireEdited = false;
  bool _commEdited = false;
  bool _busy = false;
  List<PartnerTrip> _history = [];

  bool get _isEdit => widget.trip != null;

  Partner? get _partner =>
      widget.partners.where((p) => p.id == _partnerId).firstOrNull;

  @override
  void initState() {
    super.initState();
    final src = widget.trip ?? widget.copyFrom;
    _partnerId = src?.partnerId ?? widget.partnerId;
    if (_partner == null && widget.partners.length == 1) {
      _partnerId = widget.partners.first.id;
    }
    _date = widget.trip?.date ?? widget.date ?? DateTime.now();

    final start =
        src ??
        (_partner != null
            ? PartnerTrip.forPartner(_partner!, date: _date)
            : PartnerTrip(partnerId: '', date: _date, charges: standardCharges()));
    _vehicle.text = start.vehicleNo;
    _from.text = start.from;
    _to.text = start.to;
    _party.text = start.party;
    _weight.text = numText(start.weightTons);
    _rate.text = numText(start.ratePerTon);
    _commPct.text = numText(start.commissionPct);
    _discPct.text = numText(start.discountPct);
    _note.text = start.note;
    _hire.text = numText(start.hire);
    _advance.text = numText(start.advance);
    // A copy is a different load, so it gets its own memo / LR number.
    if (widget.copyFrom == null) _ref.text = start.refNo;
    for (final c in start.charges) {
      _addRow(c.copy());
    }
    _hireEdited = start.ratePerTon > 0 && start.hire != start.weightHire;
    _commEdited = start.commissionOverride != null;
    _commAmt.text = numText(start.commissionOverride ?? 0);
    _syncAuto();

    for (final c in [_weight, _rate, _hire, _advance, _commPct, _discPct, _from, _to]) {
      c.addListener(_refresh);
    }
    _loadHistory();
  }

  @override
  void dispose() {
    for (final c in [
      _vehicle, _ref, _from, _to, _party, _weight, _rate,
      _hire, _advance, _commPct, _commAmt, _discPct, _note,
    ]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    _vehicleFocus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final id = _partnerId;
    if (id == null) return;
    try {
      final h = await _service.getPartnerTripsOnce(id);
      if (mounted && id == _partnerId) setState(() => _history = h);
    } catch (_) {
      // Suggestions only; the form works without them.
    }
  }

  void _addRow(TripCharge c) {
    final r = ChargeLineRow(c);
    r.amount.addListener(_refresh);
    r.label.addListener(_refresh);
    _rows.add(r);
  }

  void _syncAuto() {
    final weight = parseNum(_weight.text), rate = parseNum(_rate.text);
    if (!_hireEdited && rate > 0 && weight > 0) {
      final t = numText((weight * rate).roundToDouble());
      if (_hire.text != t) _hire.text = t;
    }
    if (!_commEdited) {
      final t = numText(_collect().percentCommission);
      if (_commAmt.text != t) _commAmt.text = t;
    }
  }

  void _refresh() {
    _syncAuto();
    if (mounted) setState(() {});
  }

  /// New trips switch to the chosen partner's rates and charge lines.
  void _selectPartner(String? id) {
    _partnerId = id;
    final p = _partner;
    if (p != null && !_isEdit) {
      _commPct.text = numText(p.commissionPct);
      _discPct.text = numText(p.discountPct);
      _commEdited = false;
      for (final r in _rows) {
        r.dispose();
      }
      _rows.clear();
      for (final c in p.charges) {
        _addRow(c.copy());
      }
    }
    _history = [];
    _loadHistory();
    _refresh();
  }

  PartnerTrip _collect() {
    final old = widget.trip;
    final t = PartnerTrip(
      id: old?.id ?? '',
      partnerId: _partnerId ?? '',
      date: _date,
      vehicleNo: _vehicle.text.trim().toUpperCase().replaceAll(' ', ''),
      from: _from.text.trim(),
      to: _to.text.trim(),
      refNo: _ref.text.trim(),
      party: _party.text.trim(),
      weightTons: parseNum(_weight.text),
      ratePerTon: parseNum(_rate.text),
      hire: parseNum(_hire.text),
      advance: parseNum(_advance.text),
      commissionPct: parseNum(_commPct.text),
      discountPct: parseNum(_discPct.text),
      charges: [for (final r in _rows) ?r.toCharge()],
      note: _note.text.trim(),
      createdAt: old?.createdAt,
    );
    // Typing the same figure the % gives is not a custom amount.
    final typed = parseNum(_commAmt.text);
    if (_commEdited && typed != t.percentCommission) t.commissionOverride = typed;
    return t;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save({bool next = false}) async {
    if (_partnerId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose the partner')),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill the fields marked in red')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final saved = await _service.savePartnerTrip(_collect());
      if (!mounted) return;
      if (next) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PartnerTripFormScreen(
              partners: widget.partners,
              partnerId: saved.partnerId,
              date: saved.date,
            ),
          ),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Trip saved · net Rs. ${formatRupees(saved.net)}')),
        );
      } else {
        Navigator.pop(context, saved);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save trip: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _sameRoute(PartnerTrip t) =>
      t.from.trim().toLowerCase() == _from.text.trim().toLowerCase() &&
      t.to.trim().toLowerCase() == _to.text.trim().toLowerCase();

  String? get _routeHint {
    if (_from.text.trim().isEmpty || _to.text.trim().isEmpty) return null;
    final last = _history
        .where((t) => t.id != widget.trip?.id && _sameRoute(t))
        .firstOrNull;
    if (last == null) return null;
    return 'Last on this route (${_shortDate.format(last.date)}): '
        'hire Rs. ${formatRupees(last.hire)}, advance Rs. ${formatRupees(last.advance)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _collect();
    final hint = _routeHint;
    final partner = _partner;

    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Edit Trip' : 'New Partner Trip')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(theme, 'Partner & truck'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<String>(
                    initialValue: partner?.id,
                    isExpanded: true,
                    decoration: _deco('Partner'),
                    items: [
                      for (final p in widget.partners)
                        DropdownMenuItem(value: p.id, child: Text(p.name)),
                    ],
                    validator: (v) => v == null ? 'Required' : null,
                    onChanged: _selectPartner,
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.calendar_today_rounded),
                  title: const Text('Loading date'),
                  subtitle: Text(_dateFmt.format(_date)),
                  trailing: const Icon(Icons.edit_calendar_rounded),
                  onTap: _pickDate,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: _vehicleField()),
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: _field(_ref, 'Memo / LR no.')),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _field(_from, 'From', required: true)),
                    const SizedBox(width: 12),
                    Expanded(child: _field(_to, 'To', required: true)),
                  ],
                ),
                if (hint != null) _hintRow(theme, hint),
                _field(_party, 'Party / consignor (optional)'),
                _section(theme, 'Hire'),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _field(
                        _weight,
                        'Weight (tons)',
                        keyboard: const TextInputType.numberWithOptions(decimal: true),
                        validator: numberCheck,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _field(
                        _rate,
                        'Rate per ton',
                        money: true,
                        helper: 'Blank = fixed hire',
                      ),
                    ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _field(
                        _hire,
                        'Hire',
                        money: true,
                        helper: t.ratePerTon > 0 && t.weightTons > 0
                            ? (_hireEdited ? 'Typed over weight x rate' : 'Weight x rate')
                            : null,
                        onChanged: (_) => _hireEdited = true,
                        validator: (v) => parseNum(v ?? '') <= 0 ? 'Enter hire' : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _field(
                        _advance,
                        'Advance',
                        money: true,
                        validator: (v) => parseNum(v ?? '') > parseNum(_hire.text)
                            ? 'More than hire'
                            : null,
                      ),
                    ),
                  ],
                ),
                _section(theme, 'Our commission'),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: _field(
                        _commPct,
                        'Commission %',
                        helper: 'On hire',
                        keyboard: const TextInputType.numberWithOptions(decimal: true),
                        validator: _pctCheck,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: _field(
                        _commAmt,
                        'Commission amount',
                        money: true,
                        helper: t.isCustomCommission
                            ? '${numText(t.commissionPct)}% = Rs. ${formatRupees(t.percentCommission)}'
                            : 'Type to use a fixed amount',
                        onChanged: (_) {
                          _commEdited = true;
                          setState(() {});
                        },
                      ),
                    ),
                  ],
                ),
                if (t.isCustomCommission)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () {
                        _commEdited = false;
                        _refresh();
                      },
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: Text(
                        'Use ${numText(t.commissionPct)}% (Rs. ${formatRupees(t.percentCommission)})',
                      ),
                    ),
                  ),
                _section(theme, 'Charges'),
                ChargeLinesEditor(
                  rows: _rows,
                  suggestions: partner?.charges ?? standardCharges(),
                  onChanged: _refresh,
                  onAdd: (c) {
                    _addRow(c);
                    _refresh();
                  },
                  onRemove: (r) {
                    _rows.remove(r);
                    r.dispose();
                    _refresh();
                  },
                ),
                const SizedBox(height: 12),
                _field(
                  _discPct,
                  'Discount % on balance',
                  helper: 'Blank = no discount',
                  keyboard: const TextInputType.numberWithOptions(decimal: true),
                  validator: _pctCheck,
                ),
                _field(_note, 'Note (optional)', maxLines: 3),
                _summary(theme, t),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              if (!_isEdit) ...[
                OutlinedButton(
                  onPressed: _busy ? null : () => _save(next: true),
                  child: const Text('Save & next'),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : _save,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_rounded),
                  label: Text('Save · Net Rs. ${formatRupees(t.net)}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _pctCheck(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null;
    final p = double.tryParse(s);
    return p == null || p < 0 || p > 100 ? '0 to 100' : null;
  }

  Widget _summary(ThemeData theme, PartnerTrip t) {
    Widget row(String l, String v, {bool bold = false, Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l,
              style: TextStyle(fontWeight: bold ? FontWeight.w700 : null),
            ),
          ),
          Text(
            v,
            style: TextStyle(fontWeight: bold ? FontWeight.w700 : null, color: color),
          ),
        ],
      ),
    );
    final red = Colors.red.shade700, green = Colors.green.shade700;
    return Card(
      elevation: 0,
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            row('Hire', 'Rs. ${formatRupees(t.hire)}'),
            row('Advance paid', '- ${formatRupees(t.advance)}'),
            row('Balance', 'Rs. ${formatRupees(t.balance)}', bold: true),
            const Divider(),
            for (final c in t.charges.where((c) => c.adds && c.amount != 0))
              row(c.label, '+ ${formatRupees(c.amount)}', color: green),
            row(
              t.isCustomCommission
                  ? 'Commission (fixed)'
                  : 'Commission (${numText(t.commissionPct)}%)',
              '- ${formatRupees(t.commission)}',
              color: red,
            ),
            for (final c in t.charges.where((c) => !c.adds && c.amount != 0))
              row(c.label, '- ${formatRupees(c.amount)}', color: red),
            if (t.discount != 0)
              row('Discount (${numText(t.discountPct)}%)', '- ${formatRupees(t.discount)}', color: red),
            const Divider(),
            row('Net payable to partner', 'Rs. ${formatRupees(t.net)}', bold: true),
          ],
        ),
      ),
    );
  }

  Widget _hintRow(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Icon(Icons.history_rounded, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
      ],
    ),
  );

  // Vehicle number with this partner's past vehicles as suggestions.
  Widget _vehicleField() {
    final vehicles = <String>{for (final t in _history) t.vehicleNo}
      ..removeWhere((v) => v.isEmpty);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: RawAutocomplete<String>(
        textEditingController: _vehicle,
        focusNode: _vehicleFocus,
        optionsBuilder: (value) {
          final q = value.text.trim().toUpperCase().replaceAll(' ', '');
          return vehicles.where((v) => q.isEmpty || v.contains(q)).take(6);
        },
        fieldViewBuilder: (context, controller, focusNode, onSubmit) => TextFormField(
          controller: controller,
          focusNode: focusNode,
          textCapitalization: TextCapitalization.characters,
          decoration: _deco('Vehicle no.'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 260),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  for (final v in options)
                    ListTile(title: Text(v), onTap: () => onSelected(v)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _deco(String label, {String? helper, String? prefix}) =>
      InputDecoration(
        labelText: label,
        helperText: helper,
        prefixText: prefix,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      );

  Widget _section(ThemeData theme, String title) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(
      title,
      style: theme.textTheme.titleSmall?.copyWith(
        color: theme.colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _field(
    TextEditingController c,
    String label, {
    bool required = false,
    bool money = false,
    int maxLines = 1,
    String? helper,
    TextInputType? keyboard,
    FormFieldValidator<String>? validator,
    ValueChanged<String>? onChanged,
  }) => Padding(
    key: ValueKey('field-$label'),
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      onChanged: onChanged,
      maxLines: maxLines,
      minLines: 1,
      textCapitalization: money ? TextCapitalization.none : TextCapitalization.words,
      keyboardType: money
          ? const TextInputType.numberWithOptions(decimal: true)
          : keyboard ?? (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
      decoration: _deco(label, helper: helper, prefix: money ? '₹ ' : null),
      validator: (v) {
        final s = (v ?? '').trim();
        if (required && s.isEmpty) return 'Required';
        if (money && numberCheck(v) != null) return 'Enter a number';
        return validator?.call(v);
      },
    ),
  );
}
