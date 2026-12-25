import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'profile_photo_validation.dart';

typedef PhotoDirectory = Future<Directory> Function();

/// One private, persistent file per account. Independent of finance storage.
class LocalProfilePhotoStore extends ChangeNotifier {
  LocalProfilePhotoStore({PhotoDirectory? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  final PhotoDirectory _directory;

  Future<File> _file(String uid) async {
    if (uid.isEmpty) throw ArgumentError('A user ID is required.');
    final name = base64Url.encode(utf8.encode(uid)).replaceAll('=', '');
    final root = await _directory();
    return File(p.join(root.path, 'profile_photos', '$name.image'));
  }

  Future<File?> photo(String uid) async {
    final file = await _file(uid);
    return await file.exists() ? file : null;
  }

  Future<void> save(String uid, Uint8List bytes) async {
    if (profilePhotoContentType(bytes) == null) {
      throw const FormatException('Unsupported or oversized image.');
    }
    final file = await _file(uid);
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.pending');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
    notifyListeners();
  }

  Future<void> remove(String uid) async {
    final file = await _file(uid);
    if (await file.exists()) await file.delete();
    notifyListeners();
  }
}
