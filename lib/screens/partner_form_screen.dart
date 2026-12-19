import 'package:flutter/material.dart';

import '../models/partner_model.dart';
import '../services/firestore_service.dart';
import '../widgets/charge_lines_editor.dart';

/// Add or edit a partner and the defaults that prefill each of its trips.
/// Pops with the saved [Partner], or null if cancelled or deleted.
class PartnerFormScreen extends StatefulWidget {
  final Partner? partner;
  const PartnerFormScreen({super.key, this.partner});

  @override
  State<PartnerFormScreen> createState() => _PartnerFormScreenState();
}

class _PartnerFormScreenState extends State<PartnerFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _service = FirestoreService();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _note = TextEditingController();
  final _commission = TextEditingController();
  final _discount = TextEditingController();
  final List<ChargeLineRow> _rows = [];
  bool _busy = false;

  bool get _isEdit => widget.partner != null;

  @override
  void initState() {
    super.initState();
    final p = widget.partner ?? Partner();
    _name.text = p.name;
    _phone.text = p.phone;
    _address.text = p.address;
    _note.text = p.note;
    _commission.text = numText(p.commissionPct);
    _discount.text = numText(p.discountPct);
    for (final c in p.charges) {
      _addRow(c);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _address, _note, _commission, _discount]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _addRow(TripCharge c) {
    final r = ChargeLineRow(c);
    r.label.addListener(_refresh);
    _rows.add(r);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _resetCharges() {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    for (final c in standardCharges()) {
      _addRow(c);
    }
    setState(() {});
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final p = Partner(
        id: widget.partner?.id ?? '',
        name: _name.text.trim(),
        phone: _phone.text.trim(),
        address: _address.text.trim(),
        note: _note.text.trim(),
        commissionPct: parseNum(_commission.text),
        discountPct: parseNum(_discount.text),
        charges: [for (final r in _rows) ?r.toCharge()],
      );
      final saved = await _service.savePartner(p);
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save partner: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete partner?'),
        content: Text('${widget.partner!.name} will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _service.deletePartner(widget.partner!.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is StateError ? e.message : 'Could not delete: $e'),
          ),
        );
      }
    }
  }

  String? _pctCheck(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return null;
    final p = double.tryParse(t);
    return p == null || p < 0 || p > 100 ? '0 to 100' : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Partner' : 'New Partner'),
        actions: [
          if (_isEdit)
            IconButton(
              tooltip: 'Delete partner',
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : _delete,
            ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(theme, 'Partner'),
                _field(
                  _name,
                  'Transport / owner name',
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
                ),
                _field(_phone, 'Phone', keyboard: TextInputType.phone),
                _field(_address, 'Address', maxLines: 3),
                _section(theme, 'Rates (prefilled on every new trip)'),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _field(
                        _commission,
                        'Commission %',
                        helper: 'On hire. Usually 3',
                        keyboard: const TextInputType.numberWithOptions(decimal: true),
                        validator: _pctCheck,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _field(
                        _discount,
                        'Discount %',
                        helper: 'On balance. Blank = none',
                        keyboard: const TextInputType.numberWithOptions(decimal: true),
                        validator: _pctCheck,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: _section(theme, 'Charges (default amounts)')),
                    TextButton.icon(
                      onPressed: _resetCharges,
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('Standard'),
                    ),
                  ],
                ),
                ChargeLinesEditor(
                  rows: _rows,
                  amountLabel: 'Default',
                  suggestions: standardCharges(),
                  onChanged: _refresh,
                  onAdd: (c) => setState(() => _addRow(c)),
                  onRemove: (r) => setState(() {
                    _rows.remove(r);
                    r.dispose();
                  }),
                ),
                _section(theme, 'Note'),
                _field(_note, 'Note (optional)', maxLines: 3),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _busy ? null : _save,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_rounded),
            label: const Text('Save Partner'),
          ),
        ),
      ),
    );
  }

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
    String? helper,
    int maxLines = 1,
    TextInputType? keyboard,
    FormFieldValidator<String>? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      maxLines: maxLines,
      minLines: 1,
      keyboardType: keyboard ?? (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
      textCapitalization: TextCapitalization.words,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}
