import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/user_service.dart';
import 'owner_form_screen.dart' show pickPhoto;

final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Change owner name, business name, email and profile photo.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _owner = TextEditingController();
  final _company = TextEditingController();
  final _email = TextEditingController();
  final _user = FirebaseAuth.instance.currentUser!;
  late final _doc = FirebaseFirestore.instance.collection('users').doc(_user.uid);

  String? _avatarUrl;
  bool _loading = true;
  bool _busy = false;
  bool _photoBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = (await _doc.get()).data() ?? {};
      _owner.text = d['ownerName'] as String? ?? '';
      _company.text = d['companyName'] as String? ?? '';
      _email.text = d['email'] as String? ?? '';
      _avatarUrl = d['avatarUrl'] as String?;
    } catch (e) {
      _toast('Could not load profile: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _owner.dispose();
    _company.dispose();
    _email.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await _doc.set({
        'ownerName': _owner.text.trim(),
        'companyName': _company.text.trim(),
        'email': _email.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (!mounted) return;
      _toast('Profile saved');
      Navigator.pop(context);
    } catch (e) {
      _toast('Could not save profile: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePhoto() async {
    final bytes = await pickPhoto(context, 'Profile photo');
    if (bytes == null) return;
    setState(() => _photoBusy = true);
    try {
      await UserService().uploadAvatarBytes(_user.uid, bytes);
      final d = (await _doc.get()).data() ?? {};
      if (mounted) setState(() => _avatarUrl = d['avatarUrl'] as String?);
    } catch (e) {
      _toast('Could not upload photo: $e');
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _removePhoto() async {
    setState(() => _photoBusy = true);
    try {
      await UserService().removeAvatar(_user.uid);
      if (mounted) setState(() => _avatarUrl = null);
    } catch (e) {
      _toast('Could not remove photo: $e');
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Edit Profile')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 120),
                  children: [
                    Center(
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CircleAvatar(
                            radius: 52,
                            backgroundColor: cs.surfaceContainerHighest,
                            backgroundImage: _avatarUrl != null
                                ? NetworkImage(_avatarUrl!)
                                : const AssetImage('assets/avatar_truck.png')
                                      as ImageProvider,
                          ),
                          if (_photoBusy) const CircularProgressIndicator(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: _photoBusy ? null : _changePhoto,
                          icon: const Icon(Icons.photo_camera_rounded, size: 18),
                          label: const Text('Change photo'),
                        ),
                        if (_avatarUrl != null)
                          TextButton.icon(
                            onPressed: _photoBusy ? null : _removePhoto,
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: const Text('Remove'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _field(_owner, 'Owner name', required: true),
                    _field(
                      _company,
                      'Business name',
                      required: true,
                      helper: 'Shown on the Home screen',
                    ),
                    _field(
                      _email,
                      'Email',
                      keyboard: TextInputType.emailAddress,
                      caps: TextCapitalization.none,
                      validator: (v) {
                        final t = (v ?? '').trim();
                        return t.isEmpty || _emailRe.hasMatch(t) ? null : 'Invalid email';
                      },
                    ),
                    TextFormField(
                      initialValue: _user.phoneNumber ?? '',
                      enabled: false,
                      decoration: InputDecoration(
                        labelText: 'Phone (login)',
                        helperText: 'Your login number cannot be changed here',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _busy || _loading ? null : _save,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_rounded),
            label: const Text('Save Profile'),
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController c,
    String label, {
    bool required = false,
    String? helper,
    TextInputType? keyboard,
    TextCapitalization caps = TextCapitalization.words,
    FormFieldValidator<String>? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: c,
      keyboardType: keyboard,
      textCapitalization: caps,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      validator: (v) {
        if (required && (v ?? '').trim().isEmpty) return 'Required';
        return validator?.call(v);
      },
    ),
  );
}
