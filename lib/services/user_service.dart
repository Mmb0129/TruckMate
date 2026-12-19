import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image/image.dart' as img;

class UserService {
  final _db = FirebaseFirestore.instance;
  final _storage = FirebaseStorage.instance;

  Future<void> uploadAvatar(String uid, File file) async =>
      uploadAvatarBytes(uid, await file.readAsBytes());

  /// Resizes the photo to 512 px, uploads it and saves its URL on the profile.
  Future<void> uploadAvatarBytes(String uid, Uint8List bytes) async {
    final image = img.decodeImage(bytes);
    if (image == null) throw const FormatException('Not an image');
    final small = image.width > 512 ? img.copyResize(image, width: 512) : image;
    final ref = _storage.ref().child('avatars/$uid.jpg');
    await ref.putData(
      Uint8List.fromList(img.encodeJpg(small, quality: 85)),
      SettableMetadata(contentType: 'image/jpeg'),
    );
    final url = await ref.getDownloadURL();
    await _db.collection('users').doc(uid).update({'avatarUrl': url});
  }

  Future<void> removeAvatar(String uid) async {
    await _db.collection('users').doc(uid).update({
      'avatarUrl': null,
    });
  }
}
