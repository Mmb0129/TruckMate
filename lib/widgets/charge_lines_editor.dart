import 'package:flutter/material.dart';

import '../models/partner_model.dart';

/// 1500 -> "1500", 0 -> "", 2.5 -> "2.5".
String numText(double v) =>
    v == 0 ? '' : (v == v.roundToDouble() ? v.toInt().toString() : '$v');

double parseNum(String t) => double.tryParse(t.replaceAll(',', '').trim()) ?? 0;

String? numberCheck(String? v) {
  final t = (v ?? '').trim();
  return t.isNotEmpty && double.tryParse(t.replaceAll(',', '')) == null
      ? 'Number'
      : null;
}

/// Text controllers for one charge line; the owning screen disposes them.
class ChargeLineRow {
  final label = TextEditingController();
  final amount = TextEditingController();
  ChargeSign sign;

  ChargeLineRow(TripCharge c) : sign = c.sign {
    label.text = c.label;
    amount.text = numText(c.amount);
  }

  /// Null when the line has no name (it is then dropped on save).
  TripCharge? toCharge() {
    final l = label.text.trim();
    if (l.isEmpty) return null;
    return TripCharge(l, sign: sign, amount: parseNum(amount.text));
  }

  void dispose() {
    label.dispose();
    amount.dispose();
  }
}

/// Editable list of charge lines: name, add/deduct, amount.
/// The parent keeps the rows and rebuilds through [onChanged].
class ChargeLinesEditor extends StatelessWidget {
  final List<ChargeLineRow> rows;
  final VoidCallback onChanged;
  final void Function(ChargeLineRow row) onRemove;
  final void Function(TripCharge c) onAdd;

  /// Lines offered as quick-add chips when not already in [rows].
  final List<TripCharge> suggestions;
  final String amountLabel;

  const ChargeLinesEditor({
    super.key,
    required this.rows,
    required this.onChanged,
    required this.onRemove,
    required this.onAdd,
    this.suggestions = const [],
    this.amountLabel = 'Amount',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final present = rows.map((r) => r.label.text.trim().toLowerCase()).toSet();
    final missing = suggestions
        .where((s) => !present.contains(s.label.toLowerCase()))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in rows)
          Padding(
            key: ObjectKey(r),
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: TextFormField(
                    controller: r.label,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _deco('Charge'),
                  ),
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: _SignButton(
                    sign: r.sign,
                    onTap: () {
                      r.sign = r.sign == ChargeSign.add
                          ? ChargeSign.deduct
                          : ChargeSign.add;
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: r.amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: _deco(amountLabel, prefix: '₹ '),
                    validator: numberCheck,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => onRemove(r),
                ),
              ],
            ),
          ),
        Text(
          'Tap − / + to switch between deducting from and adding to the balance.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final s in missing)
              ActionChip(
                avatar: const Icon(Icons.add, size: 16),
                label: Text(s.label),
                onPressed: () => onAdd(s.copy()),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 16),
              label: const Text('Other'),
              onPressed: () => onAdd(TripCharge('')),
            ),
          ],
        ),
      ],
    );
  }

  static InputDecoration _deco(String label, {String? prefix}) =>
      InputDecoration(
        labelText: label,
        prefixText: prefix,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      );
}

class _SignButton extends StatelessWidget {
  final ChargeSign sign;
  final VoidCallback onTap;
  const _SignButton({required this.sign, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final adds = sign == ChargeSign.add;
    final color = adds ? Colors.green.shade700 : Colors.red.shade700;
    return Tooltip(
      message: adds ? 'Adds to balance' : 'Deducted from balance',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            adds ? '+' : '−',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}
