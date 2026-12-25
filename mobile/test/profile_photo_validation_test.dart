import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/profile/profile_photo_validation.dart';

void main() {
  test('recognizes supported image signatures', () {
    expect(profilePhotoContentType(Uint8List.fromList([0xff, 0xd8, 0xff])),
        'image/jpeg');
    expect(
        profilePhotoContentType(
            Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0])),
        'image/png');
    expect(
        profilePhotoContentType(Uint8List.fromList('RIFF0000WEBP'.codeUnits)),
        'image/webp');
  });

  test('rejects empty, unsupported and oversized images', () {
    expect(profilePhotoContentType(Uint8List(0)), isNull);
    expect(profilePhotoContentType(Uint8List.fromList([1, 2, 3])), isNull);
    final oversized = Uint8List(maxProfilePhotoBytes + 1);
    oversized.setAll(0, [0xff, 0xd8, 0xff]);
    expect(profilePhotoContentType(oversized), isNull);
  });
}
