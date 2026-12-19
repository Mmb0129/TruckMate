import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../models/memo_model.dart';
import '../models/quote_model.dart';
import '../models/tax_profile.dart';
import '../services/declaration_pdf.dart';
import '../services/firestore_service.dart';
import '../services/tax_profile_service.dart';
import 'owner_form_screen.dart';

class DeclarationsScreen extends StatefulWidget {
  const DeclarationsScreen({super.key});

  @override
  State<DeclarationsScreen> createState() => _DeclarationsScreenState();
}

class _Party {
  final String name;
  final String email;
  const _Party(this.name, this.email);
}

/// Everything needed to build one owner's pages.
Future<DeclarantPack> loadPack(Declarant d, FinancialYear fy) async =>
    DeclarantPack(
      d,
      sign: await readSignature(d.id),
      pan: await readPanPhoto(d.id),
      attested: await readAttested(d.id, fy),
    );

class _DeclarationsScreenState extends State<DeclarationsScreen> {
  final _service = FirestoreService();
  final _dateFmt = DateFormat('dd-MM-yyyy');

  FinancialYear _fy = FinancialYear.of(DateTime.now());
  late final Stream<List<Declarant>> _owners = _service.getDeclarants();
  Stream<List<DeclarationRecord>> _records = const Stream.empty();
  StreamSubscription<List<MemoModel>>? _memoSub;
  StreamSubscription<List<QuoteModel>>? _quoteSub;
  List<MemoModel> _memos = [];
  List<QuoteModel> _quotes = [];
  int _filesVersion = 0; // bump to reload on-phone file status

  @override
  void initState() {
    super.initState();
    _records = _service.getDeclarations(_fy.label);
    _memoSub = _service.getMemos().listen(
      (m) => setState(() => _memos = m),
      onError: (_) {},
    );
    _quoteSub = _service.getQuotes().listen(
      (q) => setState(() => _quotes = q),
      onError: (_) {},
    );
  }

  @override
  void dispose() {
    _memoSub?.cancel();
    _quoteSub?.cancel();
    super.dispose();
  }

  void _setFy(FinancialYear fy) => setState(() {
    _fy = fy;
    _records = _service.getDeclarations(fy.label);
  });

  /// Parties from memos and quotes, plus any added by hand, unique by name.
  List<_Party> _parties(List<DeclarationRecord> records) {
    final byKey = <String, _Party>{};
    void add(String name, String email) {
      final n = name.trim();
      if (n.isEmpty) return;
      final k = n.toLowerCase();
      final old = byKey[k];
      if (old == null || (old.email.isEmpty && email.isNotEmpty))
        byKey[k] = _Party(n, email);
    }

    for (final r in records) {
      add(r.partyName, r.partyEmail);
    }
    for (final q in _quotes) {
      add(q.customerName, q.customerEmail);
    }
    for (final m in _memos) {
      add(m.transportName, '');
    }
    return byKey.values.toList();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? Colors.red : null),
    );
  }

  Future<void> _openOwner({Declarant? owner, bool first = false}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OwnerFormScreen(owner: owner, firstOwner: first),
      ),
    );
    setState(() => _filesVersion++);
  }

  Future<void> _printStampPaper(Declarant d) async {
    await Printing.layoutPdf(
      name: 'Stamp paper - ${d.name} - FY ${_fy.label}',
      onLayout: (_) => buildDeclarationPdf(
        [DeclarantPack(d)],
        _fy,
        mode: DeclMode.stampPaper,
      ),
    );
  }

  Future<void> _addAttested(Declarant d) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Notarised copy for FY ${_fy.label}',
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Photo of the notarised page'),
              onTap: () => Navigator.pop(ctx, 'photo'),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_rounded),
              title: const Text('Scanned PDF'),
              onTap: () => Navigator.pop(ctx, 'pdf'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      if (choice == 'photo') {
        final b = await pickPhoto(context, 'Notarised page');
        if (b == null) return;
        await saveAttested(d.id, _fy, b, isPdf: false);
      } else {
        final r = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
          withData: true,
        );
        final bytes = r?.files.single.bytes;
        if (bytes == null) return;
        await saveAttested(d.id, _fy, bytes, isPdf: true);
      }
      setState(() => _filesVersion++);
      _toast('Notarised copy saved on this phone');
    } catch (e) {
      _toast('Could not save: $e', error: true);
    }
  }

  Future<void> _removeAttested(Declarant d) async {
    await removeAttested(d.id, _fy);
    setState(() => _filesVersion++);
  }

  Future<void> _addParty() async {
    final result = await showDialog<_Party>(
      context: context,
      builder: (_) => const _AddPartyDialog(),
    );
    if (result == null) return;
    await _service.saveDeclaration(
      DeclarationRecord(
        fy: _fy.label,
        partyName: result.name,
        partyEmail: result.email,
      ),
    );
  }

  Future<void> _openSend(
    _Party party,
    DeclarationRecord? record,
    List<Declarant> owners,
  ) async {
    final ready = owners.where((o) => o.isReady).toList();
    if (ready.isEmpty) {
      _toast(
        'Complete at least one owner first (PAN, vehicles, dates)',
        error: true,
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _SendSheet(
        party: party,
        record: record,
        owners: ready,
        fy: _fy,
        onToast: _toast,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('TDS Declarations'),
        actions: [
          IconButton(
            tooltip: 'Add party',
            icon: const Icon(Icons.person_add_alt_1_rounded),
            onPressed: _addParty,
          ),
        ],
      ),
      body: SafeArea(
        child: StreamBuilder<List<Declarant>>(
          stream: _owners,
          builder: (context, ownerSnap) {
            if (ownerSnap.hasError)
              return Center(child: Text('Error: ${ownerSnap.error}'));
            if (!ownerSnap.hasData)
              return const Center(child: CircularProgressIndicator());
            final owners = ownerSnap.data!;
            return StreamBuilder<List<DeclarationRecord>>(
              stream: _records,
              builder: (context, recSnap) {
                final records = recSnap.data ?? const <DeclarationRecord>[];
                final byKey = {
                  for (final r in records) r.partyName.trim().toLowerCase(): r,
                };
                final parties = _parties(records)
                  ..sort((a, b) {
                    final sa = byKey[a.name.toLowerCase()]?.sentAt != null;
                    final sb = byKey[b.name.toLowerCase()]?.sentAt != null;
                    return sa == sb ? a.name.compareTo(b.name) : (sa ? 1 : -1);
                  });
                final sent = parties
                    .where((p) => byKey[p.name.toLowerCase()]?.sentAt != null)
                    .length;

                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  children: [
                    _fyBar(theme),
                    _infoCard(theme),
                    _heading(
                      theme,
                      'Owners',
                      trailing: TextButton.icon(
                        onPressed: () => _openOwner(first: owners.isEmpty),
                        icon: const Icon(Icons.add),
                        label: const Text('Add owner'),
                      ),
                    ),
                    if (owners.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'Add each vehicle owner (name and PAN as on the PAN card, '
                          'vehicles as on the RC).',
                        ),
                      ),
                    for (final o in owners) _ownerCard(theme, o),
                    _heading(
                      theme,
                      'Parties · $sent of ${parties.length} sent for FY ${_fy.label}',
                    ),
                    if (parties.isEmpty)
                      const Text(
                        'Parties from your memos and quotations appear here.',
                      ),
                    for (final p in parties)
                      _partyTile(theme, p, byKey[p.name.toLowerCase()], owners),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _fyBar(ThemeData theme) => Row(
    children: [
      IconButton(
        tooltip: 'Previous year',
        onPressed: () => _setFy(_fy.previous),
        icon: const Icon(Icons.chevron_left_rounded),
      ),
      Expanded(
        child: Column(
          children: [
            Text(
              'FY ${_fy.label}',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(_fy.range, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
      IconButton(
        tooltip: 'Next year',
        onPressed: () => _setFy(_fy.next),
        icon: const Icon(Icons.chevron_right_rounded),
      ),
    ],
  );

  Widget _infoCard(ThemeData theme) => Card(
    elevation: 0,
    color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
    margin: const EdgeInsets.symmetric(vertical: 8),
    child: const Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        'Section 393(4) of the Income-tax Act, 2025 (old 194C(6)): with this declaration '
        'and PAN, parties should not deduct TDS from your hire payments. A plain signed '
        'declaration is enough by law; use the notarised copy only for parties who insist.',
      ),
    ),
  );

  Widget _heading(ThemeData theme, String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            t,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _ownerCard(ThemeData theme, Declarant o) {
    final problems = o.problems;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        child: FutureBuilder<DeclarantPack>(
          key: ValueKey('${o.id}-${_fy.label}-$_filesVersion'),
          future: loadPack(o, _fy),
          builder: (context, snap) {
            final pack = snap.data;
            Widget check(String label, bool ok) => Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
                    size: 16,
                    color: ok ? Colors.green : Colors.orange,
                  ),
                  const SizedBox(width: 4),
                  Text(label, style: theme.textTheme.bodySmall),
                ],
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        o.name.isEmpty ? '(no name)' : o.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (o.isPrimary)
                      const Chip(
                        label: Text('Main'),
                        visualDensity: VisualDensity.compact,
                      ),
                    IconButton(
                      tooltip: 'Edit',
                      onPressed: () => _openOwner(owner: o),
                      icon: const Icon(Icons.edit_rounded),
                    ),
                  ],
                ),
                Text(
                  '${o.relationLine}  ·  PAN ${o.pan}',
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  o.filledVehicles.map((v) => v.regNo.toUpperCase()).join(', '),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 6),
                if (problems.isNotEmpty)
                  Text(
                    problems.join(' · '),
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                if (pack != null)
                  Wrap(
                    runSpacing: 4,
                    children: [
                      check('PAN photo', pack.pan != null),
                      check('Signature', pack.sign != null),
                      check(
                        pack.attested == null
                            ? 'Notarised copy (optional)'
                            : 'Notarised copy ${_dateFmt.format(pack.attested!.added)}',
                        pack.attested != null,
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: problems.isEmpty
                          ? () => _printStampPaper(o)
                          : null,
                      icon: const Icon(Icons.print_rounded, size: 18),
                      label: const Text('Print for stamp paper'),
                    ),
                    TextButton.icon(
                      onPressed: () => _addAttested(o),
                      icon: const Icon(Icons.verified_rounded, size: 18),
                      label: Text(
                        pack?.attested == null
                            ? 'Add notarised copy'
                            : 'Replace',
                      ),
                    ),
                    if (pack?.attested != null)
                      TextButton(
                        onPressed: () => _removeAttested(o),
                        child: const Text('Remove'),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _partyTile(
    ThemeData theme,
    _Party p,
    DeclarationRecord? r,
    List<Declarant> owners,
  ) {
    final sent = r?.sentAt != null;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          sent ? Icons.mark_email_read_rounded : Icons.outgoing_mail,
          color: sent ? Colors.green : theme.colorScheme.primary,
        ),
        title: Text(p.name),
        subtitle: Text(
          sent
              ? 'Sent ${_dateFmt.format(r!.sentAt!)} via ${r.sentVia}'
                    '${r.notarised ? ' · notarised' : ''}'
              : 'Not sent${p.email.isEmpty ? '' : ' · ${p.email}'}',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _openSend(p, r, owners),
      ),
    );
  }
}

/// Home-screen reminder each April–May to send the new year's declarations.
class DeclarationReminder extends StatelessWidget {
  const DeclarationReminder({super.key});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    if (now.month != 4 && now.month != 5) return const SizedBox();
    final fy = FinancialYear.of(now);
    return StreamBuilder<List<DeclarationRecord>>(
      stream: FirestoreService().getDeclarations(fy.label),
      builder: (context, snap) {
        if (!snap.hasData || !showDeclarationReminder(now, snap.data!))
          return const SizedBox();
        final theme = Theme.of(context);
        return Card(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          color: theme.colorScheme.tertiaryContainer,
          child: ListTile(
            leading: const Icon(Icons.notification_important_rounded),
            title: Text('Send TDS declarations for FY ${fy.label}'),
            subtitle: const Text(
              'So parties don\'t deduct TDS from your hire payments',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DeclarationsScreen()),
            ),
          ),
        );
      },
    );
  }
}

class _SendSheet extends StatefulWidget {
  final _Party party;
  final DeclarationRecord? record;
  final List<Declarant> owners;
  final FinancialYear fy;
  final void Function(String, {bool error}) onToast;

  const _SendSheet({
    required this.party,
    required this.record,
    required this.owners,
    required this.fy,
    required this.onToast,
  });

  @override
  State<_SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<_SendSheet> {
  final _service = FirestoreService();
  late final _email = TextEditingController(text: widget.party.email);
  late final Set<String> _chosen = widget.owners.map((o) => o.id).toSet();
  bool _notarised = false;
  bool _busy = false;
  Map<String, DeclarantPack> _packs = {};

  @override
  void initState() {
    super.initState();
    Future.wait(widget.owners.map((o) => loadPack(o, widget.fy))).then((list) {
      if (mounted) setState(() => _packs = {for (final p in list) p.d.id: p});
    });
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  List<DeclarantPack> get _selected => widget.owners
      .where((o) => _chosen.contains(o.id))
      .map((o) => _packs[o.id]!)
      .toList();

  bool get _allNotarised =>
      _selected.isNotEmpty && _selected.every((p) => p.attested != null);

  List<String> get _missing => [
    for (final p in _selected) ...[
      if (p.pan == null) 'PAN photo of ${p.d.name}',
      if (!(_notarised && _allNotarised) && p.sign == null)
        'signature of ${p.d.name}',
    ],
  ];

  Future<Uint8List> _build() => buildDeclarationPdf(
    _selected,
    widget.fy,
    mode: _notarised && _allNotarised ? DeclMode.notarised : DeclMode.plain,
  );

  Future<void> _record(String via) async {
    await _service.saveDeclaration(
      DeclarationRecord(
        fy: widget.fy.label,
        partyName: widget.party.name,
        partyEmail: _email.text.trim(),
        declarantIds: _chosen.toList(),
        notarised: _notarised && _allNotarised,
        sentAt: DateTime.now(),
        sentVia: via,
      ),
    );
  }

  Future<void> _send(String via) async {
    setState(() => _busy = true);
    try {
      final pdf = await _build();
      final owners = _selected.map((p) => p.d).toList();
      final done = via == 'email'
          ? await emailDeclaration(
              pdf,
              widget.fy,
              owners,
              to: _email.text.trim(),
            )
          : await shareDeclaration(pdf, widget.fy);
      if (done) {
        await _record(via == 'email' ? 'email' : 'share');
        if (mounted) Navigator.pop(context);
        widget.onToast('Marked as sent to ${widget.party.name}');
      }
    } catch (e) {
      widget.onToast('Could not send: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview() => Printing.layoutPdf(
    name: declarationFileName(widget.fy),
    onLayout: (_) => _build(),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loaded = _packs.length == widget.owners.length;
    final missing = loaded ? _missing : const <String>[];
    final canSend = loaded && _chosen.isNotEmpty && missing.isEmpty && !_busy;
    final sent = widget.record?.sentAt != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        20,
        16,
        16 +
            MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).viewPadding.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Send declaration to ${widget.party.name}',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text('FY ${widget.fy.label}', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            for (final o in widget.owners)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _chosen.contains(o.id),
                title: Text(o.name),
                subtitle: Text(
                  o.filledVehicles.map((v) => v.regNo.toUpperCase()).join(', '),
                ),
                onChanged: (v) => setState(
                  () => v == true ? _chosen.add(o.id) : _chosen.remove(o.id),
                ),
              ),
            const SizedBox(height: 4),
            SegmentedButton<bool>(
              segments: [
                const ButtonSegment(
                  value: false,
                  label: Text('Signed (plain)'),
                ),
                ButtonSegment(
                  value: true,
                  label: const Text('Notarised copy'),
                  enabled: loaded && _allNotarised,
                ),
              ],
              selected: {_notarised && _allNotarised},
              onSelectionChanged: (s) => setState(() => _notarised = s.first),
            ),
            if (loaded && !_allNotarised)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Notarised copy: add it on the owner card first.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (missing.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Missing: ${missing.join(', ')}. Add it in the owner\'s details.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: 'Party email (for Gmail)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                IconButton.outlined(
                  tooltip: 'Preview',
                  onPressed: canSend ? _preview : null,
                  icon: const Icon(Icons.visibility_rounded),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: canSend ? () => _send('share') : null,
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('WhatsApp / share'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: canSend ? () => _send('email') : null,
                    icon: const Icon(Icons.email_rounded),
                    label: const Text('Gmail'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          await _record('by hand');
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: const Text('Mark as given by hand'),
                ),
                const Spacer(),
                if (sent)
                  TextButton(
                    onPressed: () async {
                      await _service.saveDeclaration(
                        DeclarationRecord(
                          fy: widget.fy.label,
                          partyName: widget.party.name,
                          partyEmail: _email.text.trim(),
                        ),
                      );
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Mark not sent'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AddPartyDialog extends StatefulWidget {
  const _AddPartyDialog();

  @override
  State<_AddPartyDialog> createState() => _AddPartyDialogState();
}

class _AddPartyDialogState extends State<_AddPartyDialog> {
  final _name = TextEditingController();
  final _email = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add party'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Party name'),
        ),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email (optional)'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_name.text.trim().isEmpty) return;
          Navigator.pop(context, _Party(_name.text.trim(), _email.text.trim()));
        },
        child: const Text('Add'),
      ),
    ],
  );
}
