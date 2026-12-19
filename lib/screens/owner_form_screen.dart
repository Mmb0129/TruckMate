import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/tax_profile.dart';
import '../models/truck_model.dart';
import '../services/firestore_service.dart';
import '../services/tax_profile_service.dart';

/// Camera or gallery; returns the photo bytes or null if cancelled.
Future<Uint8List?> pickPhoto(BuildContext context, String title) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded),
            title: const Text('Take photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return null;
  final file = await ImagePicker().pickImage(source: source, maxWidth: 2400);
  return file?.readAsBytes();
}

class OwnerFormScreen extends StatefulWidget {
  final Declarant? owner;
  final bool firstOwner;
  const OwnerFormScreen({super.key, this.owner, this.firstOwner = false});

  @override
  State<OwnerFormScreen> createState() => _OwnerFormScreenState();
}

class _VehicleRow {
  final reg = TextEditingController();
  final date = TextEditingController();
  final type = TextEditingController();
  _VehicleRow(DeclVehicle v) {
    reg.text = v.regNo;
    date.text = v.regDate;
    type.text = v.type;
  }
  DeclVehicle get value => DeclVehicle(
    regNo: reg.text.trim().toUpperCase().replaceAll(' ', ''),
    regDate: date.text.trim(),
    type: type.text.trim(),
  );
  void dispose() {
    reg.dispose();
    date.dispose();
    type.dispose();
  }
}

class _OwnerFormScreenState extends State<OwnerFormScreen> {
  final _service = FirestoreService();
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _relative = TextEditingController();
  final _pan = TextEditingController();
  final _business = TextEditingController();
  final _address = TextEditingController();
  final _mobile = TextEditingController();
  final _place = TextEditingController();
  final _jurisdiction = TextEditingController();
  final _verification = TextEditingController();
  final List<_VehicleRow> _vehicles = [];
  late final Stream<List<TruckModel>> _trucks = _service.getTrucks();

  String _relation = 'S/o';
  bool _primary = false;
  bool _busy = false;
  Uint8List? _panPhoto; // newly picked, saved on Save
  Uint8List? _sign;
  Uint8List? _savedPan; // already on the phone
  Uint8List? _savedSign;

  bool get _isEdit => widget.owner != null;

  @override
  void initState() {
    super.initState();
    final o =
        widget.owner ??
        Declarant(
          isPrimary: widget.firstOwner,
          businessName: widget.firstOwner ? 'MMM Trailer Service' : '',
          address: widget.firstOwner
              ? 'No. 4688/4, 12th St, MMDA Mathur, Chennai - 600068'
              : '',
          mobile: widget.firstOwner ? '9384943004' : '',
        );
    _name.text = o.name;
    _relation = o.relation;
    _relative.text = o.relativeName;
    _pan.text = o.pan;
    _business.text = o.businessName;
    _address.text = o.address;
    _mobile.text = o.mobile;
    _place.text = o.place;
    _jurisdiction.text = o.jurisdiction;
    _verification.text = o.verificationText;
    _primary = o.isPrimary;
    for (final v in o.vehicles) {
      _vehicles.add(_VehicleRow(v));
    }
    if (_vehicles.isEmpty) _vehicles.add(_VehicleRow(DeclVehicle()));
    if (_isEdit) {
      readPanPhoto(
        o.id,
      ).then((b) => mounted ? setState(() => _savedPan = b) : null);
      readSignature(
        o.id,
      ).then((b) => mounted ? setState(() => _savedSign = b) : null);
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _relative,
      _pan,
      _business,
      _address,
      _mobile,
      _place,
      _jurisdiction,
      _verification,
    ]) {
      c.dispose();
    }
    for (final v in _vehicles) {
      v.dispose();
    }
    super.dispose();
  }

  Declarant _collect() => Declarant(
    id: widget.owner?.id ?? '',
    isPrimary: _primary,
    name: _name.text.trim(),
    relation: _relation,
    relativeName: _relative.text.trim(),
    pan: _pan.text.trim().toUpperCase(),
    businessName: _business.text.trim(),
    address: _address.text.trim(),
    mobile: _mobile.text.trim(),
    place: _place.text.trim(),
    jurisdiction: _jurisdiction.text.trim(),
    vehicles: _vehicles
        .map((v) => v.value)
        .where((v) => v.regNo.isNotEmpty)
        .toList(),
    verificationText: _verification.text.trim().isEmpty
        ? null
        : _verification.text.trim(),
  );

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final d = _collect();
    final problems = d.problems;
    if (problems.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Please fix'),
          content: Text(problems.map((p) => '• $p').join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    if (!d.panIsIndividual && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Not an individual PAN'),
          content: const Text(
            'The 4th letter of an individual\'s PAN is "P". This PAN looks like a firm or '
            'company PAN. Save anyway?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Check again'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      final saved = await _service.saveDeclarant(d);
      if (_panPhoto != null) await savePanPhoto(saved.id, _panPhoto!);
      if (_sign != null) await saveSignature(saved.id, _sign!);
      clearPanFooterCache();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save: $e'),
            backgroundColor: Colors.red,
          ),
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
        title: Text('Delete ${widget.owner!.name}?'),
        content: const Text(
          'Their PAN photo, signature and notarised copies on this phone are removed too.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _service.deleteDeclarant(widget.owner!.id);
    await deleteOwnerFiles(widget.owner!.id);
    clearPanFooterCache();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _pickPan() async {
    final b = await pickPhoto(context, 'PAN card photo');
    if (b != null) setState(() => _panPhoto = b);
  }

  Future<void> _pickSign() async {
    final b = await pickPhoto(context, 'Signature on white paper');
    if (b == null) return;
    try {
      final cleaned = cleanSignature(b);
      setState(() => _sign = cleaned);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not read photo: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pan = _panPhoto ?? _savedPan;
    // Picked signatures are shown already cleaned; saved ones were cleaned on save.
    final sign = _sign ?? _savedSign;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit owner' : 'Add owner'),
        actions: [
          if (_isEdit)
            IconButton(
              tooltip: 'Delete owner',
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : _delete,
            ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(theme, 'As on PAN card'),
                _field(
                  _name,
                  'Name (as on PAN)',
                  caps: TextCapitalization.characters,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 96,
                      child: DropdownButtonFormField<String>(
                        initialValue: _relation,
                        decoration: _deco('Relation'),
                        items: [
                          for (final r in relations)
                            DropdownMenuItem(value: r, child: Text(r)),
                        ],
                        onChanged: (v) =>
                            setState(() => _relation = v ?? 'S/o'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _field(
                        _relative,
                        "Father's / husband's name",
                        caps: TextCapitalization.characters,
                      ),
                    ),
                  ],
                ),
                _field(
                  _pan,
                  'PAN',
                  caps: TextCapitalization.characters,
                  helper: 'e.g. ABCDE1234F (4th letter P for individuals)',
                ),
                _section(theme, 'Other details'),
                _field(
                  _business,
                  'Trade name (if proprietor)',
                  helper: 'Blank for owners who are not the proprietor',
                ),
                _field(_address, 'Address', maxLines: 3),
                Row(
                  children: [
                    Expanded(
                      child: _field(
                        _mobile,
                        'Mobile',
                        keyboard: TextInputType.phone,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: _field(_place, 'Place of signing')),
                  ],
                ),
                _field(
                  _jurisdiction,
                  'Tax jurisdiction (optional)',
                  helper:
                      'Assessing officer ward/circle from the e-filing portal',
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _primary,
                  title: const Text('Main business owner'),
                  subtitle: const Text('This PAN is printed on quotations'),
                  onChanged: (v) => setState(() => _primary = v),
                ),
                _section(theme, 'Vehicles owned (as per RC)'),
                for (final v in _vehicles) _vehicleCard(v),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(
                      () => _vehicles.add(_VehicleRow(DeclVehicle())),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Add vehicle'),
                  ),
                ),
                _truckSuggestions(),
                _section(
                  theme,
                  'PAN card photo & signature (stay on this phone)',
                ),
                Row(
                  children: [
                    Expanded(
                      child: _imageTile('PAN card', pan, _pickPan, height: 110),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _imageTile(
                        'Signature',
                        sign,
                        _pickSign,
                        height: 110,
                      ),
                    ),
                  ],
                ),
                _section(theme, 'Declaration wording'),
                _field(
                  _verification,
                  'Verification text',
                  maxLines: 8,
                  caps: TextCapitalization.sentences,
                  helper:
                      '{name} {relation} {asBusiness} {fy} are filled in automatically',
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(
                      () => _verification.text = Declarant.defaultVerification,
                    ),
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: const Text('Reset to standard wording'),
                  ),
                ),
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
            label: const Text('Save owner'),
          ),
        ),
      ),
    );
  }

  Widget _vehicleCard(_VehicleRow v) {
    return Card(
      key: ObjectKey(v),
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 0),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _field(
                    v.reg,
                    'Registration no.',
                    caps: TextCapitalization.characters,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() {
                    _vehicles.remove(v);
                    v.dispose();
                  }),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _field(
                      v.date,
                      'Date of reg.',
                      helper: 'DD-MM-YYYY',
                      keyboard: TextInputType.datetime,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: _field(v.type, 'Vehicle type')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Trucks from the Trucks screen that aren't listed yet, one tap to add.
  Widget _truckSuggestions() => StreamBuilder<List<TruckModel>>(
    stream: _trucks,
    builder: (context, snap) {
      final listed = _vehicles.map((v) => v.value.regNo).toSet();
      final missing = (snap.data ?? [])
          .map((t) => t.truckNumber.toUpperCase().replaceAll(' ', ''))
          .where((n) => n.isNotEmpty && !listed.contains(n))
          .toList();
      if (missing.isEmpty) return const SizedBox();
      return Wrap(
        spacing: 8,
        children: [
          for (final n in missing)
            ActionChip(
              avatar: const Icon(Icons.local_shipping_rounded, size: 16),
              label: Text(n),
              onPressed: () => setState(() {
                final empty = _vehicles.where((v) => v.reg.text.trim().isEmpty);
                if (empty.isNotEmpty) {
                  empty.first.reg.text = n;
                } else {
                  _vehicles.add(_VehicleRow(DeclVehicle(regNo: n)));
                }
              }),
            ),
        ],
      );
    },
  );

  Widget _imageTile(
    String label,
    Uint8List? bytes,
    VoidCallback onTap, {
    double height = 100,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        padding: const EdgeInsets.all(8),
        child: bytes == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.add_a_photo_rounded),
                  const SizedBox(height: 6),
                  Text('Add $label', style: theme.textTheme.bodySmall),
                ],
              )
            : Image.memory(bytes, fit: BoxFit.contain),
      ),
    );
  }

  InputDecoration _deco(String label, {String? helper}) => InputDecoration(
    labelText: label,
    helperText: helper,
    helperMaxLines: 2,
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
    int maxLines = 1,
    String? helper,
    TextInputType? keyboard,
    TextCapitalization caps = TextCapitalization.words,
  }) => Padding(
    key: ValueKey('field-$label-${identityHashCode(c)}'),
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      maxLines: maxLines,
      minLines: 1,
      textCapitalization: caps,
      keyboardType:
          keyboard ??
          (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
      decoration: _deco(label, helper: helper),
    ),
  );
}
